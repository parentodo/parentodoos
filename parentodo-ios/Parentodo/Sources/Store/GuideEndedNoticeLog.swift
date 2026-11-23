import Foundation
import Observation

/// S-6 (owner decision 2026-11-22): a Guide add that created no Todo because every item had
/// already ended, at add time or when a queued add was sent late.
struct GuideEndedNotice: Codable, Equatable, Sendable {
    let familyId: String
    let guideId: String
    let guideTitle: String

    var message: String {
        String(
            format: AppStrings.home(
                "home.alert.guide_items_ended.message",
                defaultValue: "All items in “%@” have already ended, so no Todos were added."
            ),
            guideTitle
        )
    }
}

/// The notices not yet dismissed, kept on this device so a late send that happened while
/// Home was not on screen is still shown at the next launch, once.
@Observable @MainActor
final class GuideEndedNoticeLog {
    static let shared = GuideEndedNoticeLog()
    private static let key = "guide_ended_notices"

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var notices: [GuideEndedNotice]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        notices = Self.load(from: defaults)
    }

    /// One notice per family and Guide: two children adding the same ended Guide read as one.
    func record(_ notice: GuideEndedNotice) {
        guard !notices.contains(where: { $0.familyId == notice.familyId && $0.guideId == notice.guideId }) else {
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

    /// A stored list that no longer decodes is dropped: a lost notice is copy, not data.
    private static func load(from defaults: UserDefaults) -> [GuideEndedNotice] {
        guard let data = defaults.data(forKey: key) else { return [] }
        do {
            return try JSONDecoder().decode([GuideEndedNotice].self, from: data)
        } catch {
            CrashLogger.record(DiagnosticEvent(domain: "GuideEndedNoticeLog", code: 1, message: "decode failed"))
            return []
        }
    }

    private func save() {
        do {
            defaults.set(try JSONEncoder().encode(notices), forKey: Self.key)
        } catch {
            CrashLogger.record(DiagnosticEvent(domain: "GuideEndedNoticeLog", code: 2, message: "encode failed"))
        }
    }
}
