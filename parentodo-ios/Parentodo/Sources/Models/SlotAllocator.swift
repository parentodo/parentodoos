import Foundation

// MARK: - Slot Allocator

/// Allocates notification descriptors into the iOS 64-slot budget.
///
/// Fixed pool (repeating): always included — daily habits + briefings.
/// Dynamic pool (one-shot): sorted by priority (critical first), then by date (earliest first).
/// Total budget: 64 slots.
enum SlotAllocator {

    static let totalSlots = 64

    /// Allocate descriptors respecting the 64-slot budget.
    ///
    /// - Parameters:
    ///   - fixed: Repeating descriptors that always occupy a slot (habits, briefings).
    ///   - dynamic: One-shot descriptors sorted by priority then date.
    /// - Returns: Up to 64 descriptors. Fixed always included; dynamic fills remaining capacity.
    static func allocate(
        fixed: [NotificationDescriptor],
        dynamic: [NotificationDescriptor]
    ) -> [NotificationDescriptor] {
        // Fixed pool always included — deduplicated by identifier
        let dedupedFixed = deduplicate(fixed)

        let remaining = max(0, totalSlots - dedupedFixed.count)
        guard remaining > 0 else { return Array(dedupedFixed.prefix(totalSlots)) }

        // Dynamic sorted: priority descending (critical=3 first), then triggerDate ascending
        let sortedDynamic = deduplicate(dynamic).sorted { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority > rhs.priority
            }
            return lhs.triggerDate < rhs.triggerDate
        }

        let allocated = Array(sortedDynamic.prefix(remaining))
        return dedupedFixed + allocated
    }

    // MARK: - Private

    /// Remove duplicates by identifier, keeping first occurrence.
    private static func deduplicate(_ descriptors: [NotificationDescriptor]) -> [NotificationDescriptor] {
        var seen = Set<String>()
        return descriptors.filter { seen.insert($0.identifier).inserted }
    }
}
