import SwiftUI

struct ContentsView: View {
    @State private var selectedSet: TodoSet?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(HardcodedData.todoSets) { todoSet in
                        Button {
                            selectedSet = todoSet
                        } label: {
                            TodoSetCard(todoSet: todoSet)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color.parentodoBg)
            .navigationTitle("コンテンツ")
            .sheet(item: $selectedSet) { todoSet in
                TodoSetDetailView(todoSet: todoSet)
            }
        }
    }
}

// MARK: - Todo Set Card

struct TodoSetCard: View {
    let todoSet: TodoSet

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: todoSet.icon)
                .font(.system(size: 28))
                .foregroundColor(.parentodoPinkDark)
                .frame(width: 56, height: 56)
                .background(Color.parentodoPink.opacity(0.2))
                .cornerRadius(14)

            VStack(alignment: .leading, spacing: 4) {
                Text(todoSet.title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.primary)
                Text(todoSet.subtitle)
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
                Text("\(todoSet.items.count)項目")
                    .font(.system(size: 12))
                    .foregroundColor(.parentodoPinkDark)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .foregroundColor(.gray)
        }
        .padding(16)
        .background(Color.white)
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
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
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}
