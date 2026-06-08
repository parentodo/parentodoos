// swiftlint:disable file_length
import SwiftUI

struct ContentsView: View {
    @Environment(FamilyDataStore.self) private var store
    @State private var selectedGuide: Guide?

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                // Header
                Text(AppStrings.localized("content.guides.title", defaultValue: "Guides"))
                    .font(.system(size: 22, weight: .bold))
                    .padding(.top, 16)

                Text(AppStrings.localized("content.guides.subtitle", defaultValue: "Save many todos at once"))
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .padding(.bottom, 8)

                // Cards
                LazyVStack(spacing: 16) {
                    ForEach(store.browsableGuides) { guide in
                        Button {
                            selectedGuide = guide
                        } label: {
                            GuideCard(guide: guide)
                        }
                        .accessibilityIdentifier("contents-guide-card-\(guide.id)")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .background(Color.parentodoBg)
        .sheet(item: $selectedGuide) { guide in
            GuideDetailView(guide: guide)
        }
    }
}

// MARK: - Guide Card

private struct GuideCard: View {
    let guide: Guide

    var body: some View {
        HStack(spacing: 16) {
            Text(guide.icon)
                .font(.system(size: 32))
                .frame(width: 60, height: 60)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.parentodoPink.opacity(0.2))
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(guide.displayTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)

                Text(guide.displaySubtitle)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)

                Text(
                    String(
                        format: AppStrings.localized("content.guide.item_count", defaultValue: "%d items"),
                        guide.items.count
                    )
                )
                    .font(.system(size: 12))
                    .foregroundColor(.parentodoPinkDark)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.gray.opacity(0.15), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 6, y: 3)
    }
}

// MARK: - Resolved Guide Entry

private struct ResolvedGuideEntry {
    let item: GuideItem
    let window: ResolvedWindow
    let isPast: Bool
}

// MARK: - Guide Detail View

// swiftlint:disable:next type_body_length
private struct GuideDetailView: View {
    private enum Step {
        case todoTitlePreview
        case assignment
    }

    let guide: Guide
    @Environment(FamilyDataStore.self) private var store
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var step: Step = .todoTitlePreview
    @State private var selectedChild: FamilyMemberInfo?
    @State private var isSaving = false
    @State private var savedCount: Int?
    @State private var showDatePicker = false
    @State private var pickedDate = Date.now
    @State private var entryYearAdjust = 0  // -1, 0, +1 for school entry year

    /// Children who don't already have this guide assigned
    private var availableChildren: [FamilyMemberInfo] {
        let assignedIds = Set(
            store.activeGuides
                .filter { $0.sourceGuideId == guide.id }
                .flatMap(\.guideSubscriptions)
                .filter(\.isActive)
                .compactMap(\.subjectMemberId)
        )
        return store.childMembers.filter { !assignedIds.contains($0.id) }
    }

    private var isSchoolGuide: Bool {
        guide.anchorType == .schoolEntryDate
    }

    /// Auto-calculated school entry year (before adjustment)
    private var baseEntryYear: Int? {
        let bd = selectedChild?.birthDate ?? (showDatePicker ? nil : pickedDate)
        guard isSchoolGuide, let bd else { return nil }
        let birthYear = Calendar.current.component(.year, from: bd)
        let offset = guide.schoolSystem?.birthYearOffset ?? 6
        return birthYear + offset
    }

    /// Final entry year with user adjustment
    private var adjustedEntryYear: Int? {
        guard let base = baseEntryYear else { return nil }
        return base + entryYearAdjust
    }

    private var resolvedItems: [ResolvedGuideEntry] {
        guard let child = selectedChild else { return [] }
        let birthDate: Date
        if let bd = child.birthDate {
            birthDate = bd
        } else {
            birthDate = pickedDate
        }
        guard child.birthDate != nil || !showDatePicker else { return [] }

        let anchorDate: Date
        if isSchoolGuide, let year = adjustedEntryYear {
            // Use adjusted entry year override
            anchorDate = ScheduleResolver.resolveAnchorDate(
                anchorType: guide.anchorType,
                birthDate: birthDate,
                isBorn: child.isBorn,
                schoolSystem: guide.schoolSystem,
                schoolEntryYearOverride: year
            )
        } else {
            anchorDate = ScheduleResolver.resolveAnchorDate(
                anchorType: guide.anchorType,
                birthDate: birthDate,
                isBorn: child.isBorn,
                schoolSystem: guide.schoolSystem
            )
        }

        let todayStr = Date.now.isoDateString
        return guide.items.map { item in
            let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
            let isPast = window.windowStart < todayStr
            return ResolvedGuideEntry(item: item, window: window, isPast: isPast)
        }.sorted { $0.item.sortOrder < $1.item.sortOrder }
    }

    private var futureItemCount: Int {
        resolvedItems.count { !$0.isPast }
    }

    var body: some View {
        NavigationStack {
            if step == .todoTitlePreview {
                GuideTodoTitlePreview(
                    guide: guide,
                    primaryTitle: AppStrings.localized("app.action.confirm", defaultValue: "Confirm"),
                    primaryIdentifier: "contents-guide-preview-confirm",
                    closeTitle: AppStrings.localized("app.action.cancel", defaultValue: "Cancel"),
                    closeIdentifier: "contents-guide-preview-cancel",
                    onPrimary: { step = .assignment },
                    onClose: { dismiss() }
                )
                .navigationBarTitleDisplayMode(.inline)
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            // Header
                            VStack(alignment: .leading, spacing: 8) {
                                Text(guide.displayTitle)
                                    .font(.system(size: 22, weight: .bold))
                                Text(guide.displaySubtitle)
                                    .font(.system(size: 14))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, 20)

                        // Child selection
                        VStack(alignment: .leading, spacing: 12) {
                            Text(
                                AppStrings.localized(
                                    "content.assignment.child_birthdate.title",
                                    defaultValue: "Tell us your child's birth date"
                                )
                            )
                                .font(.system(size: 16, weight: .semibold))
                                .padding(.horizontal, 20)

                            if availableChildren.isEmpty {
                                Text(
                                    AppStrings.localized(
                                        "content.assignment.no_available_children",
                                        defaultValue: "This Guide has already been assigned to every child."
                                    )
                                )
                                    .font(.system(size: 14))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 20)
                            } else {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 12) {
                                        ForEach(availableChildren) { child in
                                            ChildDateCard(
                                                child: child,
                                                isSelected: selectedChild?.id == child.id
                                            )
                                            .onTapGesture {
                                                selectedChild = child
                                                entryYearAdjust = 0
                                                if child.birthDate == nil {
                                                    showDatePicker = true
                                                } else {
                                                    showDatePicker = false
                                                }
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                }
                            }

                            // Inline date picker when birthDate is missing
                            if selectedChild != nil && selectedChild?.birthDate == nil {
                                VStack(spacing: 8) {
                                    Text(
                                        String(
                                            format: AppStrings.localized(
                                                "content.assignment.select_birthdate",
                                                defaultValue: "Select %@'s birth date"
                                            ),
                                            selectedChild?.name ?? ""
                                        )
                                    )
                                        .font(.system(size: 14))
                                        .foregroundColor(.secondary)
                                    DatePicker(
                                        AppStrings.localized(
                                            "content.assignment.birthdate_picker",
                                            defaultValue: "Select birth date"
                                        ),
                                        selection: $pickedDate,
                                        in: ...Date.now,
                                        displayedComponents: .date
                                    )
                                    .datePickerStyle(.wheel)
                                    .labelsHidden()
                                    .frame(height: 150)
                                    .clipped()

                                    Button {
                                        showDatePicker = false
                                    } label: {
                                        Text(AppStrings.localized("app.action.confirm", defaultValue: "Confirm"))
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 24)
                                            .padding(.vertical, 8)
                                            .background(Color.parentodoPink)
                                            // swiftlint:disable:next no_magic_number_in_view
                                            .cornerRadius(8)
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }

                        // School entry year adjustment
                        if isSchoolGuide, selectedChild != nil, let entryYear = adjustedEntryYear {
                            let sys = guide.schoolSystem
                            let monthName = Self.monthName(sys?.entryMonth ?? 9)
                            VStack(spacing: 8) {
                                Text(
                                    AppStrings.localized(
                                        "content.assignment.entry_year.title",
                                        defaultValue: "Expected school entry year"
                                    )
                                )
                                    .font(.system(size: 16, weight: .semibold))
                                HStack(spacing: 16) {
                                    Button {
                                        entryYearAdjust -= 1
                                    } label: {
                                        Text("-1")
                                            .font(.system(size: 15, weight: .semibold))
                                            .frame(width: 44, height: 36)
                                            .background(Color.gray.opacity(0.12))
                                            // swiftlint:disable:next no_magic_number_in_view
                                            .cornerRadius(8)
                                    }
                                    .accessibilityLabel(
                                        AppStrings.localized(
                                            "content.assignment.entry_year.decrease",
                                            defaultValue: "Decrease entry year by 1 year"
                                        )
                                    )
                                    .accessibilityIdentifier("contents-entry-year-minus")

                                    Text(entryYearDisplay(entryYear: entryYear, monthName: monthName))
                                        .font(.system(size: 18, weight: .bold))
                                        .monospacedDigit()

                                    Button {
                                        entryYearAdjust += 1
                                    } label: {
                                        Text("+1")
                                            .font(.system(size: 15, weight: .semibold))
                                            .frame(width: 44, height: 36)
                                            .background(Color.gray.opacity(0.12))
                                            // swiftlint:disable:next no_magic_number_in_view
                                            .cornerRadius(8)
                                    }
                                    .accessibilityLabel(
                                        AppStrings.localized(
                                            "content.assignment.entry_year.increase",
                                            defaultValue: "Increase entry year by 1 year"
                                        )
                                    )
                                    .accessibilityIdentifier("contents-entry-year-plus")
                                }
                                if entryYearAdjust != 0 {
                                    Text(entryYearAdjustmentDisplay)
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding(.horizontal, 20)
                        }

                        itemPreview
                    }
                    .padding(.bottom, 80)
                }

                // Bottom buttons
                HStack(spacing: 12) {
                    Button {
                        dismiss()
                    } label: {
                        Text(AppStrings.localized("app.action.close", defaultValue: "Close"))
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.gray.opacity(0.12))
                            .foregroundColor(.primary)
                            .cornerRadius(12)
                    }
                    .accessibilityIdentifier("contents-guide-assignment-close")

                    Button {
                        Task { await saveGuide() }
                    } label: {
                        Text(AppStrings.localized("app.action.save", defaultValue: "Save"))
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                selectedChild != nil && !isSaving
                                    ? Color.parentodoPink : Color.gray.opacity(0.3)
                            )
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }
                    .disabled(selectedChild == nil || isSaving)
                    .accessibilityIdentifier("contents-guide-assignment-save")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color.white)
            }
            .background(Color.parentodoBg)
            .navigationBarTitleDisplayMode(.inline)
            .alert(
                String(
                    format: AppStrings.localized(
                        "content.assignment.save_success",
                        defaultValue: "%d todos\nwere added."
                    ),
                    savedCount ?? 0
                ),
                isPresented: Binding(
                    get: { savedCount != nil },
                    set: { if !$0 { savedCount = nil; dismiss() } }
                )
            ) {
                Button(AppStrings.localized("app.action.confirm", defaultValue: "Confirm")) {
                    savedCount = nil
                    dismiss()
                }
                }
            }
        }
    }

    // MARK: - Save

    private func saveGuide() async {
        guard let child = selectedChild,
              store.familyId != nil else { return }
        let birthDate = child.birthDate ?? pickedDate
        let savedItemCount = futureItemCount

        isSaving = true
        defer { isSaving = false }

        let anchorDate = ScheduleResolver.resolveAnchorDate(
            anchorType: guide.anchorType,
            birthDate: birthDate,
            isBorn: child.isBorn,
            schoolSystem: guide.schoolSystem,
            schoolEntryYearOverride: isSchoolGuide ? adjustedEntryYear : nil
        )

        do {
            try await store.createFromGuide(
                guide: guide,
                memberId: child.id,
                anchorDate: anchorDate
            )

            savedCount = savedItemCount

            // Snapshot listener auto-refreshes todos in the store
        } catch {
            CrashLogger.debugLog("[ContentsView] save error: \(error)")
        }
    }

    // MARK: - Helpers

    private static func monthName(_ month: Int) -> String {
        guard month >= 1 && month <= 12 else { return "\(month)" }
        guard let date = Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2_000, month: month, day: 1)
        ) else {
            return "\(month)"
        }
        return date.formatted(.dateTime.month(.wide))
    }

    private func entryYearDisplay(entryYear: Int, monthName: String) -> String {
        String(
            format: AppStrings.localized(
                "content.assignment.entry_year.value",
                defaultValue: "%2$@ %1$d"
            ),
            entryYear,
            monthName
        )
    }

    private var entryYearAdjustmentDisplay: String {
        let signedAdjustment = entryYearAdjust > 0 ? "+\(entryYearAdjust)" : "\(entryYearAdjust)"
        return String(
            format: AppStrings.localized(
                "content.assignment.entry_year.adjusted",
                defaultValue: "Adjusted %@ years from automatic calculation"
            ),
            signedAdjustment
        )
    }

}

private extension GuideDetailView {
    @ViewBuilder
    var itemPreview: some View {
        if selectedChild != nil {
            GuideItemPreview(items: resolvedItems)
        } else {
            Text(
                AppStrings.localized(
                    "content.assignment.select_child",
                    defaultValue: "Select a child"
                )
            )
                .font(.system(size: 15))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        }
    }
}

private struct GuideItemPreview: View {
    let items: [ResolvedGuideEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if items.contains(where: \.isPast) {
                Text(
                    AppStrings.localized(
                        "content.assignment.past_items_skipped",
                        defaultValue: "Todos whose dates have already passed will not be added."
                    )
                )
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 20)
            }

            VStack(spacing: 0) {
                ForEach(items, id: \.item.id) { entry in
                    HStack {
                        Text(entry.item.displayTitle)
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text(WindowDisplayFormatter.format(entry.window))
                            .font(.system(size: 13))
                    }
                    .foregroundColor(entry.isPast ? .secondary.opacity(0.5) : .primary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)

                    if entry.item.id != items.last?.item.id {
                        Divider().padding(.leading, 20)
                    }
                }
            }
        }
    }
}

// MARK: - Child Date Card

private struct ChildDateCard: View {
    let child: FamilyMemberInfo
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text(child.name)
                .font(.system(size: 14, weight: .semibold))
            if let birthDate = child.birthDate {
                Text(Self.formatDate(birthDate))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected ? Color.parentodoPink.opacity(0.15) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? Color.parentodoPink : Color.gray.opacity(0.2), lineWidth: isSelected ? 2 : 1)
        )
    }

    private static func formatDate(_ date: Date) -> String {
        let cal = Calendar.current
        let y = cal.component(.year, from: date)
        let m = cal.component(.month, from: date)
        let d = cal.component(.day, from: date)
        return "\(y).\(m).\(d)"
    }
}
