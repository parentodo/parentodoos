import Foundation

/// Error messages a parent reads, one property per sentence and catalog key.
enum ErrorText {}

// MARK: - Todo validation

extension ErrorText {
    static var invalidTodoId: String {
        String(
            localized: "todo.error.invalid_id",
            defaultValue: "Unable to create a valid Todo ID. Please try again.",
            table: "Todos"
        )
    }

    static var titleRequired: String {
        String(
            localized: "todo.error.title_required",
            defaultValue: "Enter a Todo title before saving.",
            table: "Todos"
        )
    }

    static var subjectRequired: String {
        String(
            localized: "todo.error.subject_required",
            defaultValue: "Choose a member, Family, or Undetermined before saving this Todo.",
            table: "Todos"
        )
    }

    static var memberOnlySubject: String {
        String(
            localized: "todo.error.member_only_subject",
            defaultValue: "Only member Todos can include a selected member.",
            table: "Todos"
        )
    }

    static var guideAnchorRequired: String {
        String(
            localized: "todo.error.guide_anchor_required",
            defaultValue: "Guide Todos require a valid anchor member before saving.",
            table: "Todos"
        )
    }

    static var guideAnchorOwnerRequired: String {
        String(
            localized: "todo.error.guide_anchor_owner_required",
            defaultValue: "Guide Todos require a valid anchor owner member before saving.",
            table: "Todos"
        )
    }

    static var dateRequired: String {
        String(
            localized: "todo.error.date_required",
            defaultValue: "Choose a date before saving this Todo.",
            table: "Todos"
        )
    }

    static var startAfterEnd: String {
        String(
            localized: "todo.error.start_after_end",
            defaultValue: "Todo schedule start must be on or before the end date.",
            table: "Todos"
        )
    }

    static var activeParentRequired: String {
        String(
            localized: "todo.error.active_parent_required",
            defaultValue: "Choose an active parent before saving this Todo.",
            table: "Todos"
        )
    }

    static var dateRangeInvalid: String {
        String(
            localized: "todo.error.date_range_invalid",
            defaultValue: "Choose a valid date range before saving this Todo.",
            table: "Todos"
        )
    }

    static var titleTooLong: String {
        String(
            localized: "todo.error.title_too_long",
            defaultValue: "Keep the Todo title to 200 characters or fewer.",
            table: "Todos"
        )
    }

    static var customTodoLinkedToGuide: String {
        String(
            localized: "todo.error.custom_todo_linked_to_guide",
            defaultValue: "Custom Todos cannot be linked to a guide.",
            table: "Todos"
        )
    }

    static var memberOrFamilyRequired: String {
        String(
            localized: "todo.error.member_or_family_required",
            defaultValue: "Choose a member or Family before saving this Todo.",
            table: "Todos"
        )
    }

    static var dueDateNeedsSingleDay: String {
        String(
            localized: "todo.error.due_date_single_day",
            defaultValue: "A due date needs a single-day schedule.",
            table: "Todos"
        )
    }

    static var guideMemberRequired: String {
        String(
            localized: "todo.error.guide_member_required",
            defaultValue: "Choose a member before creating guide Todos.",
            table: "Todos"
        )
    }

    static var guideInvalid: String {
        String(
            localized: "todo.error.guide_invalid",
            defaultValue: "Choose a valid guide before creating Todos.",
            table: "Todos"
        )
    }

    static var guideItemsAllEnded: String {
        String(
            localized: "todo.error.guide_items_all_ended",
            defaultValue: "Every Todo in this Guide has already passed, so nothing was added.",
            table: "Todos"
        )
    }

    static var inactiveMember: String {
        String(
            localized: "newedit.error.inactive_member",
            defaultValue: "Choose an active family member before saving.",
            table: "Todos"
        )
    }

    static var familyExcludesMembers: String {
        String(
            localized: "newedit.error.family_excludes_members",
            defaultValue: "Family Todos cannot include selected members.",
            table: "Todos"
        )
    }

    static var undeterminedExcludesMembers: String {
        String(
            localized: "newedit.error.undetermined_excludes_members",
            defaultValue: "Undetermined Todos cannot include selected members.",
            table: "Todos"
        )
    }

    static var dateOnlyScheduleInvalid: String {
        String(
            localized: "todo.error.date_only_schedule_invalid",
            defaultValue: "Choose a valid date-only schedule before saving this Todo.",
            table: "Todos"
        )
    }

    static var todoInvalid: String {
        String(
            localized: "todo.error.todo_invalid",
            defaultValue: "Choose a valid Todo before saving changes.",
            table: "Todos"
        )
    }

    static var statusToggleInvalid: String {
        String(
            localized: "todo.error.status_toggle_invalid",
            defaultValue: "Choose a pending or completed Todo before saving this status change.",
            table: "Todos"
        )
    }

    static var completedByRequired: String {
        String(
            localized: "todo.error.completed_by_required",
            defaultValue: "Completed Todos require the completing parent member before saving.",
            table: "Todos"
        )
    }

    static var completedAtRequired: String {
        String(
            localized: "todo.error.completed_at_required",
            defaultValue: "Completed Todos require a completion time before saving.",
            table: "Todos"
        )
    }

    static var archivedPreviousStatusRequired: String {
        String(
            localized: "todo.error.archived_previous_status_required",
            defaultValue: "Archived Todos require a recoverable previous status before saving.",
            table: "Todos"
        )
    }

    static var archivedPurgeDeadlineRequired: String {
        String(
            localized: "todo.error.archived_purge_deadline_required",
            defaultValue: "Archived Todos require a purge deadline before saving.",
            table: "Todos"
        )
    }
}
