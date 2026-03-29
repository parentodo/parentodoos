import SwiftUI

struct ContentsView: View {
    @State private var selectedSet: TodoSet?

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                // Header
                Text("Todo Sets")
                    .font(.system(size: 22, weight: .bold))
                    .padding(.top, 16)

                Text("Save many todos at once")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                    .padding(.bottom, 8)

                // Cards
                LazyVStack(spacing: 16) {
                    ForEach(HardcodedData.todoSets) { todoSet in
                        Button {
                            selectedSet = todoSet
                        } label: {
                            TodoSetCard(todoSet: todoSet)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .background(Color.parentodoBg)
        .sheet(item: $selectedSet) { todoSet in
            TodoSetDetailView(todoSet: todoSet)
        }
    }
}

// MARK: - Todo Set Card

struct TodoSetCard: View {
    let todoSet: TodoSet

    var body: some View {
        HStack(spacing: 16) {
            // Large illustration area
            TodoSetIllustration(icon: todoSet.icon)
                .frame(width: 80, height: 80)

            // Text content
            VStack(alignment: .leading, spacing: 6) {
                Text(todoSet.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Text(todoSet.description)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(minHeight: 120)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 4)
    }
}

// MARK: - Todo Set Illustration

struct TodoSetIllustration: View {
    let icon: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(illustrationGradient)

            illustrationContent
        }
    }

    private var illustrationGradient: LinearGradient {
        LinearGradient(
            colors: gradientColors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var gradientColors: [Color] {
        switch icon {
        case "stethoscope":
            return [
                Color(red: 0.96, green: 0.92, blue: 0.95),
                Color(red: 0.93, green: 0.88, blue: 0.93)
            ]
        case "bag.fill":
            return [
                Color(red: 0.93, green: 0.95, blue: 0.97),
                Color(red: 0.88, green: 0.92, blue: 0.96)
            ]
        case "heart.fill":
            return [
                Color(red: 0.97, green: 0.93, blue: 0.93),
                Color(red: 0.95, green: 0.89, blue: 0.89)
            ]
        case "syringe":
            return [
                Color(red: 0.93, green: 0.96, blue: 0.93),
                Color(red: 0.89, green: 0.94, blue: 0.89)
            ]
        default:
            return [
                Color(red: 0.96, green: 0.94, blue: 0.92),
                Color(red: 0.94, green: 0.92, blue: 0.9)
            ]
        }
    }

    @ViewBuilder
    private var illustrationContent: some View {
        switch icon {
        case "stethoscope":
            // Mama with stethoscope icon
            VStack(spacing: 2) {
                FeltDollAvatar(style: .mama, size: 44)
                Image(systemName: "stethoscope")
                    .font(.system(size: 14))
                    .foregroundColor(Color(red: 0.7, green: 0.5, blue: 0.65))
            }
        case "bag.fill":
            // Baby with bag icon
            VStack(spacing: 2) {
                FeltDollAvatar(style: .baby, size: 44)
                Image(systemName: "bag.fill")
                    .font(.system(size: 14))
                    .foregroundColor(Color(red: 0.5, green: 0.6, blue: 0.75))
            }
        case "heart.fill":
            // Mama with heart
            VStack(spacing: 2) {
                FeltDollAvatar(style: .mama, size: 44)
                Image(systemName: "heart.fill")
                    .font(.system(size: 14))
                    .foregroundColor(Color(red: 0.85, green: 0.55, blue: 0.55))
            }
        case "syringe":
            // Baby with syringe icon
            VStack(spacing: 2) {
                FeltDollAvatar(style: .baby, size: 44)
                Image(systemName: "syringe")
                    .font(.system(size: 14))
                    .foregroundColor(Color(red: 0.5, green: 0.7, blue: 0.5))
            }
        default:
            Image(systemName: icon)
                .font(.system(size: 32))
                .foregroundColor(.parentodoPinkDark)
        }
    }
}

// MARK: - Todo Set Detail

struct TodoSetDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let todoSet: TodoSet

    var body: some View {
        NavigationStack {
            List {
                ForEach(todoSet.items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.system(size: 16))
                            Text(item.period)
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Image(systemName: "circle")
                            .foregroundColor(.gray.opacity(0.4))
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(todoSet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
