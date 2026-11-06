import Testing
import Foundation
@testable import Parentodo

@Suite("SlotAllocator")
struct SlotAllocatorTests {
    private func makeDescriptor(
        id: String,
        priority: NotificationPriority = .medium,
        triggerDate: Date = Date(),
        repeats: Bool = false
    ) -> NotificationDescriptor {
        NotificationDescriptor(
            identifier: id,
            title: "Title",
            body: "Body",
            triggerDate: triggerDate,
            cadence: repeats ? .daily : .once,
            priority: priority,
            categoryIdentifier: "cat",
            userInfo: [:]
        )
    }

    @Test("Fixed pool always included in output")
    func fixedAlwaysIncluded() {
        let fixed = (1...5).map { makeDescriptor(id: "fixed-\($0)", repeats: true) }
        let dynamic = (1...10).map { makeDescriptor(id: "dyn-\($0)") }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        let ids = Set(result.map(\.identifier))
        for f in fixed {
            #expect(ids.contains(f.identifier))
        }
    }

    @Test("Dynamic pool ordered by priority descending")
    func dynamicPriorityOrdering() {
        let fixed: [NotificationDescriptor] = []
        let low = makeDescriptor(id: "low", priority: .low)
        let critical = makeDescriptor(id: "critical", priority: .critical)
        let high = makeDescriptor(id: "high", priority: .high)
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: [low, high, critical])
        #expect(result[0].identifier == "critical")
        #expect(result[1].identifier == "high")
        #expect(result[2].identifier == "low")
    }

    @Test("Total output never exceeds 64 slots")
    func slotCap64() {
        let fixed = (1...30).map { makeDescriptor(id: "f-\($0)", repeats: true) }
        let dynamic = (1...50).map { makeDescriptor(id: "d-\($0)", priority: .medium) }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count <= 64)
    }

    @Test("Overflow drops lowest priority dynamic descriptors")
    func overflowDropsLowest() {
        // 63 fixed + 5 dynamic → only 1 dynamic slot remains → critical wins
        let fixed = (1...63).map { makeDescriptor(id: "f-\($0)", repeats: true) }
        let dynamic = [
            makeDescriptor(id: "low", priority: .low),
            makeDescriptor(id: "critical", priority: .critical)
        ]
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == 64)
        let ids = Set(result.map(\.identifier))
        #expect(ids.contains("critical"))
        #expect(!ids.contains("low"))
    }

    @Test("Duplicates in fixed pool are deduplicated")
    func fixedDeduplicated() {
        let d = makeDescriptor(id: "dup", repeats: true)
        let result = SlotAllocator.allocate(fixed: [d, d, d], dynamic: [])
        #expect(result.count == 1)
    }

}

@Suite("SlotAllocator.extended")
struct SlotAllocatorExtendedTests {
    private func makeDescriptor(
        id: String,
        priority: NotificationPriority = .medium,
        triggerDate: Date = Date(),
        repeats: Bool = false
    ) -> NotificationDescriptor {
        NotificationDescriptor(
            identifier: id,
            title: "T",
            body: "B",
            triggerDate: triggerDate,
            cadence: repeats ? .daily : .once,
            priority: priority,
            categoryIdentifier: "cat",
            userInfo: [:]
        )
    }

    @Test("Empty fixed and dynamic returns empty result")
    func emptyInputsEmptyResult() {
        let result = SlotAllocator.allocate(fixed: [], dynamic: [])
        #expect(result.isEmpty)
    }

    @Test("Fixed-only fills exactly that many slots")
    func fixedOnlyFillsExactSlots() {
        let fixed = (1...10).map { makeDescriptor(id: "f-\($0)", repeats: true) }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: [])
        #expect(result.count == 10)
    }

    @Test("Duplicate dynamic descriptors are deduplicated")
    func dynamicDuplicatesDeduped() {
        let d = makeDescriptor(id: "dup-dyn", priority: .medium)
        let result = SlotAllocator.allocate(fixed: [], dynamic: [d, d, d])
        #expect(result.count == 1)
    }

    @Test("Same-priority dynamic ordered by triggerDate ascending")
    func samePriorityOrderedByDate() {
        let later = makeDescriptor(id: "later", priority: .high,
                                   triggerDate: Date().addingTimeInterval(7200))
        let sooner = makeDescriptor(id: "sooner", priority: .high,
                                    triggerDate: Date().addingTimeInterval(3600))
        let result = SlotAllocator.allocate(fixed: [], dynamic: [later, sooner])
        #expect(result[0].identifier == "sooner")
        #expect(result[1].identifier == "later")
    }

    @Test("Fixed count exactly at 64 leaves zero dynamic slots")
    func fixedExactly64LeavesNoDynamic() {
        let fixed = (1...64).map { makeDescriptor(id: "f\($0)", repeats: true) }
        let dynamic = [makeDescriptor(id: "overflow")]
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == 64)
        #expect(!result.map(\.identifier).contains("overflow"))
    }

    @Test("Fixed count over 64 is capped to 64 (dedup applied)")
    func fixedOver64CappedTo64() {
        // 70 unique fixed → dedup keeps all 70, but output capped to 64
        let fixed = (1...70).map { makeDescriptor(id: "fx\($0)", repeats: true) }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: [])
        #expect(result.count == 64)
    }

}

@Suite("SlotAllocationLoad")
struct SlotLoadTests {
    private func habitTodo(id: String) -> NotificationDescriptor {
        NotificationDescriptor(
            identifier: "habit_\(id)_initial_daily",
            title: "Habit",
            body: "Body",
            triggerDate: Date(),
            cadence: .daily,
            priority: .medium,
            categoryIdentifier: "dailyHabitCategory",
            userInfo: ["alertType": "initial"]
        )
    }

    private func legalDescriptor(id: String, priority: NotificationPriority = .high) -> NotificationDescriptor {
        NotificationDescriptor(
            identifier: "legal_\(id)",
            title: "Legal",
            body: "Body",
            triggerDate: Date().addingTimeInterval(86400),
            cadence: .once,
            priority: priority,
            categoryIdentifier: "hardLegalCategory",
            userInfo: [:]
        )
    }

    @Test("1 child, 1 guide: all slots allocated without overflow")
    func singleChildSingleGuide() {
        let fixed = [habitTodo(id: "1")]
        let dynamic = (1...10).map { legalDescriptor(id: "\($0)") }
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == 11)
        #expect(result.count <= SlotAllocator.totalSlots)
    }

    @Test("3 children × 3 guides each: 64-slot cap enforced")
    func threeChildrenThreeGuides() {
        // Simulate heavy load: many fixed + many dynamic
        let fixed = (1...9).map { habitTodo(id: "h\($0)") }       // 9 repeating habits
        let dynamic = (1...80).map { legalDescriptor(id: "l\($0)") } // 80 one-shots
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == SlotAllocator.totalSlots)
    }

    @Test("64-slot saturation: fixed fills all slots, dynamic is excluded")
    func saturationDropsDynamic() {
        let fixed = (1...64).map { i in
            NotificationDescriptor(
                identifier: "fixed-\(i)",
                title: "F",
                body: "B",
                triggerDate: Date(),
                cadence: .daily,
                priority: .medium,
                categoryIdentifier: "cat",
                userInfo: [:]
            )
        }
        let dynamic = [legalDescriptor(id: "overflow")]
        let result = SlotAllocator.allocate(fixed: fixed, dynamic: dynamic)
        #expect(result.count == 64)
        #expect(!result.map(\.identifier).contains("legal_overflow"))
    }

}
