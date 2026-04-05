import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState
    @Environment(FamilyDataStore.self) private var store
    @Binding var showNewTodo: Bool
    @Binding var showFilter: Bool
    @State private var isRescheduleExpanded = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("All Todos")
                    .font(.system(size: 22, weight: .bold))

                Spacer()

                Button { showFilter = true } label: {
                    Image(systemName: "checkmark.square")
                        .font(.system(size: 20))
                        .foregroundColor(.primary.opacity(0.6))
                }
                .accessibilityLabel("Complete todos")

                Button { showFilter = true } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 20))
                        .foregroundColor(.primary.opacity(0.6))
                }
                .accessibilityLabel("Filter")
                .padding(.leading, 8)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)

            ScrollView {
                LazyVStack(spacing: 0) {
                    AdBannerView()
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)

                    if !store.rescheduleItems.isEmpty {
                        RescheduleHeaderView(
                            count: store.rescheduleItems.count,
                            isExpanded: $isRescheduleExpanded
                        )

                        if isRescheduleExpanded {
                            ForEach(store.rescheduleItems) { todo in
                                TodoItemRowFigma(todo: todo, memberName: store.members.first { $0.id == todo.assignedMemberId }?.name) {
                                    store.toggleTodo(todo.id)
                                }
                            }
                        }
                    }

                    ForEach(HomeViewModel.nonRescheduleCategories) { category in
                        let items = store.todosFor(category)
                        if !items.isEmpty {
                            TimeSectionHeader(
                                category: category,
                                onAdd: { showNewTodo = true }
                            )

                            ForEach(items) { todo in
                                TodoItemRowFigma(todo: todo, memberName: store.members.first { $0.id == todo.assignedMemberId }?.name) {
                                    store.toggleTodo(todo.id)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 80)
            }
            .background(Color.parentodoBg)
        }
        .task {
            if let uid = appState.currentUserUID {
                await store.loadIfNeeded(uid: uid)
            }
        }
    }
}

// MARK: - Ad Banner Placeholder

struct AdBannerView: View {
    var body: some View {
        if let bannerImage = ImageAsset.adBanner.image {
            bannerImage
                .resizable()
                .scaledToFill()
                .frame(height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.85, green: 0.88, blue: 0.92),
                                Color(red: 0.9, green: 0.92, blue: 0.95)
                            ],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
                    .frame(height: 80)

                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("AD")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.secondary)
                        Text("Supporting your safe family trips.")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.primary.opacity(0.8))
                    }
                    .padding(.leading, 16)

                    Spacer()

                    Image(systemName: "car.fill")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary.opacity(0.5))
                        .padding(.trailing, 16)
                }
            }
        }
    }
}

// MARK: - Reschedule Header (collapsible)

struct RescheduleHeaderView: View {
    let count: Int
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                isExpanded.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Text("Rescheduled")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.primary)

                Text("\(count)")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.primary.opacity(0.6))

                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary.opacity(0.4))

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.white)
        }

        Divider().padding(.leading, 16)
    }
}

// MARK: - Time Section Header (matching Figma: "今日 10/16 水" + pink add button)

struct TimeSectionHeader: View {
    let category: TimeCategory
    let onAdd: () -> Void

    var body: some View {
        HStack {
            Text(category.displayName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.primary)

            if let dateLabel = category.dateLabel {
                Text(dateLabel)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundColor(.primary)
            }

            Spacer()

            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.parentodoPinkDark)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.white)

        Divider().padding(.leading, 16)
    }
}

// MARK: - Todo Item Row (Figma-matched)

struct TodoItemRowFigma: View {
    let todo: Todo
    let memberName: String?
    let onToggle: () -> Void

    private var isCompleted: Bool { todo.status == .done }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: 12) {
                    // Status indicator
                    Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundColor(isCompleted ? .parentodoPinkDark : .gray.opacity(0.3))

                    // Title + member name
                    VStack(alignment: .leading, spacing: 2) {
                        Text(todo.title)
                            .font(.system(size: 16))
                            .foregroundColor(isCompleted ? .secondary : .primary)
                            .strikethrough(isCompleted)
                            .lineLimit(1)

                        if let name = memberName {
                            Text(name)
                                .font(.system(size: 12))
                                .foregroundColor(.parentodoPinkDark)
                        }
                    }

                    Spacer()

                    // Window date display
                    Text(formatWindowDate(todo.windowStart, precision: todo.precision))
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.white)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(todo.title)
            .accessibilityHint(
                isCompleted
                    ? "Completed. Double tap to mark incomplete."
                    : "Double tap to mark complete."
            )

            Divider().padding(.leading, 64)
        }
    }

    private static let currentYear = Calendar.current.component(.year, from: Date())

    private func formatWindowDate(_ isoDate: String, precision: Precision) -> String {
        let parts = isoDate.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else { return isoDate }

        let cal = Calendar.current
        let isCurrentYear = year == Self.currentYear
        let yearPrefix = isCurrentYear ? "" : "\(year). "

        switch precision {
        case .month:
            // "10월" or "2037. 10월"
            let monthName = cal.monthSymbols[month - 1]
            return "\(yearPrefix)\(monthName)"
        case .week:
            // "9월 2째주" or "2037. 9월 2째주"
            let weekOfMonth = (day - 1) / 7 + 1
            let monthName = cal.shortMonthSymbols[month - 1]
            return "\(yearPrefix)\(monthName) \(weekOfMonth)째주"
        default:
            // day / period / year → show exact date, locale-aware
            var comps = DateComponents()
            comps.year = year; comps.month = month; comps.day = day
            guard let date = cal.date(from: comps) else { return isoDate }
            let fmt = DateFormatter()
            fmt.setLocalizedDateFormatFromTemplate(isCurrentYear ? "MdEEE" : "yMdEEE")
            return fmt.string(from: date)
        }
    }
}
