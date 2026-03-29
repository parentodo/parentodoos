import SwiftUI

struct HomeView: View {
    @Binding var showNewTodo: Bool
    @Binding var showFilter: Bool
    @State private var todos = HardcodedData.sampleTodos
    @State private var isRescheduleExpanded = false

    private static let nonRescheduleCategories = TimeCategory.allCases.filter {
        $0 != .reschedule
    }

    private var rescheduleItems: [TodoItem] {
        todos.filter { $0.timeCategory == .reschedule }
    }

    private func todosFor(_ category: TimeCategory) -> [TodoItem] {
        todos.filter { $0.timeCategory == category }
    }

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

                    if !rescheduleItems.isEmpty {
                        RescheduleHeaderView(
                            count: rescheduleItems.count,
                            isExpanded: $isRescheduleExpanded
                        )

                        if isRescheduleExpanded {
                            ForEach(rescheduleItems) { todo in
                                TodoItemRowFigma(todo: todo) {
                                    toggleTodo(todo.id)
                                }
                            }
                        }
                    }

                    ForEach(Self.nonRescheduleCategories) { category in
                        let items = todosFor(category)
                        if !items.isEmpty {
                            TimeSectionHeader(
                                category: category,
                                onAdd: { showNewTodo = true }
                            )

                            ForEach(items) { todo in
                                TodoItemRowFigma(todo: todo) {
                                    toggleTodo(todo.id)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 80)
            }
            .background(Color.parentodoBg)
        }
    }

    private func toggleTodo(_ id: UUID) {
        if let index = todos.firstIndex(where: { $0.id == id }) {
            todos[index].isCompleted.toggle()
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
    let todo: TodoItem
    let onToggle: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: 12) {
                    // Avatar (Figma photo with felt doll fallback)
                    AvatarImageView(
                        style: HardcodedData.avatarStyleForAssignee(todo.assignee),
                        size: 36
                    )

                    // Title
                    Text(todo.title)
                        .font(.system(size: 16))
                        .foregroundColor(todo.isCompleted ? .secondary : .primary)
                        .strikethrough(todo.isCompleted)
                        .lineLimit(1)

                    Spacer()

                    // Right side: time or calendar icon
                    if let timeString = todo.timeString {
                        HStack(spacing: 4) {
                            if let dateString = todo.dateString {
                                Text(dateString)
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                            }
                            Text(timeString)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(.primary.opacity(0.7))
                        }
                    } else if todo.hasCalendarSync {
                        Image(systemName: "calendar.badge.plus")
                            .font(.system(size: 18))
                            .foregroundColor(.secondary.opacity(0.6))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.white)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(todo.title)
            .accessibilityHint(todo.isCompleted ? "Completed. Double tap to mark incomplete." : "Double tap to mark complete.")

            Divider().padding(.leading, 64)
        }
    }
}
