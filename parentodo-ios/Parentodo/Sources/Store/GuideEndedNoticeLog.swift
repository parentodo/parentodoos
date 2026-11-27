import Foundation
import Observation

/// Why a Guide add created no Todo.
enum GuideAddOutcome: Codable, Equatable, Sendable {
    /// S-6 (owner decision 2026-11-22): every item had already ended.
    case itemsEnded
    /// GR-05 or GR-10: the drain refused the add.
    case refused(GuideCreateRefusal)
    /// The add was rejected for another reason.
    case rejected(TodoMutationErrorCode)
}

/// A Guide add that created no Todo: every item had ended, or the add was refused. It is
/// recorded at add time or when a queued add was sent late.
struct GuideEndedNotice: Codable, Equatable, Sendable {
    let familyId: String
    let guideId: String
    let guideTitle: String
    let outcome: GuideAddOutcome

    init(familyId: String, guideId: String, guideTitle: String, outcome: GuideAddOutcome = .itemsEnded) {
        self.familyId = familyId
        self.guideId = guideId
        self.guideTitle = guideTitle
        self.outcome = outcome
    }

    /// A notice stored before `outcome` existed is an S-6 notice.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        familyId = try container.decode(String.self, forKey: .familyId)
        guideId = try container.decode(String.self, forKey: .guideId)
        guideTitle = try container.decode(String.self, forKey: .guideTitle)
        outcome = try container.decodeIfPresent(GuideAddOutcome.self, forKey: .outcome) ?? .itemsEnded
    }

    var title: String {
        switch outcome {
        case .itemsEnded:
            AppStrings.home("home.alert.guide_items_ended.title", defaultValue: "No Todos Added")
        case .refused, .rejected:
            AppStrings.home("home.alert.guide_add_refused.title", defaultValue: "Guide Not Added")
        }
    }

    var message: String {
        switch outcome {
        case .itemsEnded:
            String(
                format: AppStrings.home(
                    "home.alert.guide_items_ended.message",
                    defaultValue: "All items in “%@” have already ended, so no Todos were added."
                ),
                guideTitle
            )
        case .refused(.anchorMismatch):
            String(
                format: AppStrings.home(
                    "home.alert.guide_add_refused.anchor_mismatch",
                    defaultValue: "“%@” was not added because it was already added for this child "
                        + "with a different date."
                ),
                guideTitle
            )
        case .refused(.dateOutOfRange):
            String(
                format: AppStrings.home(
                    "home.alert.guide_add_refused.date_out_of_range",
                    defaultValue: "“%@” was not added because its dates fall outside 1900–2100."
                ),
                guideTitle
            )
        case .rejected(let code):
            Self.rejectionMessage(for: code)
        }
    }

    private static func rejectionMessage(for code: TodoMutationErrorCode) -> String {
        let entry = GuideFailureCopy.create.entry(for: code)
        return AppStrings.family(entry.key, defaultValue: entry.defaultValue)
    }
}

/// The notices not yet dismissed, kept on this device so a late send that happened while
/// Home was not on screen is still shown at the next launch, once.
@Observable @MainActor
final class GuideEndedNoticeLog {
    static let shared = GuideEndedNoticeLog()
    nonisolated static let storageKey = "guide_ended_notices"

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var notices: [GuideEndedNotice]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        notices = Self.load(from: defaults)
    }

    /// One notice per family, Guide and outcome: two children adding the same ended Guide read as
    /// one, and a pending all-ended notice does not hide a refusal of the same Guide.
    func record(_ notice: GuideEndedNotice) {
        guard !notices.contains(where: {
            $0.familyId == notice.familyId && $0.guideId == notice.guideId && $0.outcome == notice.outcome
        }) else {
            return
        }
        notices.append(notice)
        save()
    }

    func pending(familyId: String) -> GuideEndedNotice? {
        notices.first { $0.familyId == familyId }
    }

    func dismiss(_ notice: GuideEndedNotice) {
        notices.removeAll { $0 == notice }
        save()
    }

    func eraseAll() {
        notices = []
        defaults.removeObject(forKey: Self.storageKey)
    }

    /// A stored list that no longer decodes is dropped: a lost notice is copy, not data.
    private static func load(from defaults: UserDefaults) -> [GuideEndedNotice] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        do {
            return try JSONDecoder().decode([GuideEndedNotice].self, from: data)
        } catch {
            CrashLogger.record(DiagnosticEvent(domain: "GuideEndedNoticeLog", code: 1, message: "decode failed"))
            return []
        }
    }

    private func save() {
        do {
            defaults.set(try JSONEncoder().encode(notices), forKey: Self.storageKey)
        } catch {
            CrashLogger.record(DiagnosticEvent(domain: "GuideEndedNoticeLog", code: 2, message: "encode failed"))
        }
    }
}
