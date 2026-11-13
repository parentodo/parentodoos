import SwiftUI
import Testing
import UIKit
@testable import Parentodo

@Suite("Home expanded panel regression")
struct HomeExpandedPanelRegressionTests {
    @Test("no-image panel stays compact")
    @MainActor func noImagePanelIsCompact() {
        let panel = TodoExpansionPanelView(
            memo: nil,
            deleteTitle: "Delete",
            canDelete: true,
            archiveTitle: "Archive",
            canArchive: true,
            canEdit: true,
            onDelete: {},
            onArchive: {},
            onEdit: {},
            onComplete: {},
            intervalStatus: .satisfied
        )

        #expect(measuredHeight(panel) < 200)
    }

    @Test("memo panel stays compact")
    @MainActor func memoPanelStaysCompact() {
        let panel = TodoExpansionPanelView(
            memo: "Keep the stroller by the door.",
            deleteTitle: "Delete",
            canDelete: true,
            archiveTitle: "Archive",
            canArchive: true,
            canEdit: false,
            onDelete: {},
            onArchive: {},
            onEdit: {},
            onComplete: {},
            intervalStatus: .satisfied
        )

        #expect(measuredHeight(panel) < 200)
    }
}

@Suite("Home date sections regression")
struct HomeDateSectionsRegressionTests {
    @Test("populated date buckets match the store and drop empty ones")
    @MainActor func populatedBucketsMatchStore() {
        withCleanHiddenCategories { store in
            let today = Date().isoDateString
            store.todos = [Todo(
                id: "home-section-today", guideId: nil, title: "Today todo",
                scheduleRule: nil, sortOrder: 1,
                windowStart: today, windowEnd: today,
                precision: .day, dueAt: nil, memo: nil,
                status: .pending, completedAt: nil, taskType: nil, createdAt: nil
            )]

            let presented = HomeView.populatedCategories(in: store)

            #expect(presented == [.today])
        }
    }
}

@MainActor
private func withCleanHiddenCategories(_ body: (FamilyDataStore) -> Void) {
    let defaults = UserDefaults.standard
    let key = FamilyDataStore.hiddenHomeCategoriesKey
    let previous = defaults.object(forKey: key)
    defaults.removeObject(forKey: key)
    defer {
        if let previous {
            defaults.set(previous, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
    body(FamilyDataStore())
}

@MainActor
private func measuredHeight<V: View>(_ view: V, width: CGFloat = 393) -> CGFloat {
    UIHostingController(rootView: view).sizeThatFits(
        in: CGSize(width: width, height: .greatestFiniteMagnitude)
    ).height
}
