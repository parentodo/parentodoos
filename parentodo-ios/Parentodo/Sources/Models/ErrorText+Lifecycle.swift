import Foundation

// MARK: - Todo lifecycle

extension ErrorText {
    static var lifecycleTransitionInvalid: String {
        String(
            localized: "todo.lifecycle.error.invalid_transition",
            defaultValue: "This Todo cannot be moved to the requested lifecycle state.",
            table: "Todos"
        )
    }

    static var previousStatusMissing: String {
        String(
            localized: "todo.lifecycle.error.previous_status_missing",
            defaultValue: "This Todo cannot be restored because its previous status is missing.",
            table: "Todos"
        )
    }

    static var deletedAtMissing: String {
        String(
            localized: "todo.lifecycle.error.deleted_at_missing",
            defaultValue: "This deleted Todo is missing its deletion timestamp.",
            table: "Todos"
        )
    }

    static var purgeDeadlineMissing: String {
        String(
            localized: "todo.lifecycle.error.purge_deadline_missing",
            defaultValue: "This archived Todo is missing its purge deadline.",
            table: "Todos"
        )
    }

    static var archivedMemberTodoProtected: String {
        String(
            localized: "todo.lifecycle.error.archived_member_protected",
            defaultValue: "This Todo must be retained while its archived member history is protected.",
            table: "Todos"
        )
    }

    static var permanentDeleteNeedsArchived: String {
        String(
            localized: "todo.lifecycle.error.permanent_delete_needs_archived",
            defaultValue: "Only archived Todos can be permanently deleted.",
            table: "Todos"
        )
    }

    static var permanentDeleteUndoWindow: String {
        String(
            localized: "home.lifecycle.permanent_delete_undo_window",
            defaultValue: "Permanent delete is available after the undo window ends.",
            table: "Home"
        )
    }
}

// MARK: - Family store

extension ErrorText {
    static var actorMemberMissing: String {
        String(
            localized: "store.error.actor_member_missing",
            defaultValue: "Unable to save this Todo change because the active parent member is missing.",
            table: "Family"
        )
    }

    static var familyNotLoaded: String {
        String(
            localized: "store.error.family_not_loaded",
            defaultValue: "Family not loaded. Please try again.",
            table: "Family"
        )
    }

    static var guideUpgradeUnavailable: String {
        String(
            localized: "store.error.guide_upgrade_unavailable",
            defaultValue: "This Guide upgrade is no longer available.",
            table: "Family"
        )
    }

    static var memberUnavailable: String {
        String(
            localized: "store.error.member_unavailable",
            defaultValue: "The selected family member is no longer available.",
            table: "Family"
        )
    }
}

// MARK: - Schedule shift

extension ErrorText {
    static var shiftNoFamily: String {
        String(
            localized: "schedule.shift.error.no_family",
            defaultValue: "No family is selected.",
            table: "ScheduleEdit"
        )
    }

    static var shiftTodoUnavailable: String {
        String(
            localized: "schedule.error.todo_unavailable",
            defaultValue: "The selected Todo is no longer available.",
            table: "Guides"
        )
    }

    static var shiftNotInGuideChain: String {
        String(
            localized: "schedule.shift.error.not_in_guide_chain",
            defaultValue: "This Todo is not part of an active guide chain.",
            table: "ScheduleEdit"
        )
    }

    static var shiftModeUnavailable: String {
        String(
            localized: "schedule.shift.error.mode_unavailable",
            defaultValue: "This Todo cannot be shifted with the selected mode.",
            table: "ScheduleEdit"
        )
    }

    static var shiftIncompleteUpdate: String {
        String(
            localized: "schedule.shift.error.incomplete_update",
            defaultValue: "The server returned an incomplete Todo update.",
            table: "ScheduleEdit"
        )
    }

    static var shiftMissingMemberAnchor: String {
        String(
            localized: "schedule.shift.error.missing_member_anchor",
            defaultValue: "This Guide Todo is missing its Member anchor and cannot be shifted.",
            table: "ScheduleEdit"
        )
    }
}
