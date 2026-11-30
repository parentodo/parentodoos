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

    static var shiftAnchorNeedsReview: String {
        String(
            localized: "schedule.shift.error.anchor_needs_review",
            defaultValue: "This Guide Todo's anchor needs review before it can be shifted.",
            table: "ScheduleEdit"
        )
    }
}

extension ErrorText {
    static var shiftMissingSubscriptionScope: String {
        String(
            localized: "schedule.shift.error.missing_subscription_scope",
            defaultValue: "This Guide Todo is missing its subscription scope and cannot be shifted.",
            table: "ScheduleEdit"
        )
    }

    static var shiftTargetNotPending: String {
        String(
            localized: "schedule.shift.error.target_not_pending",
            defaultValue: "Only a Todo that is still to do can be moved. Nothing was moved.",
            table: "ScheduleEdit"
        )
    }
}

// MARK: - Lifecycle API

extension ErrorText {
    static var lifecycleUnauthenticated: String {
        String(
            localized: "todo.lifecycle_api.error.unauthenticated",
            defaultValue: "Authentication is required.",
            table: "Todos"
        )
    }

    static func lifecycleInvalidRequest(_ message: String) -> String {
        String(
            localized: "todo.lifecycle_api.error.invalid_request",
            defaultValue: "Invalid lifecycle request: \(message)",
            table: "Todos"
        )
    }

    static func lifecycleNetwork(_ message: String) -> String {
        String(
            localized: "todo.lifecycle_api.error.network",
            defaultValue: "Lifecycle API network failure: \(message)",
            table: "Todos"
        )
    }

    static var lifecycleStale: String {
        String(
            localized: "todo.lifecycle_api.error.stale",
            defaultValue: "The lifecycle data changed before this request completed.",
            table: "Todos"
        )
    }

    static var lifecycleScheduleInPast: String {
        String(
            localized: "todo.lifecycle_api.error.schedule_in_past",
            defaultValue: "The Todo was not moved because its new dates are already in the past.",
            table: "Todos"
        )
    }

    /// N-4: a create was never moved, so a refusal for an ended window says it was not added.
    static var customTodoCreateScheduleInPast: String {
        String(
            localized: "store.custom_todo.error.schedule_in_past",
            defaultValue: "The Todo was not added because its dates have already passed.",
            table: "Family"
        )
    }

    static func lifecycleSchema(_ message: String) -> String {
        String(
            localized: "todo.lifecycle_api.error.schema",
            defaultValue: "Invalid lifecycle API response: \(message)",
            table: "Todos"
        )
    }

    static var lifecyclePermissionDenied: String {
        String(
            localized: "todo.lifecycle_api.error.permission_denied",
            defaultValue: "Permission denied by the lifecycle API.",
            table: "Todos"
        )
    }

    static var lifecycleNotFound: String {
        String(
            localized: "todo.lifecycle_api.error.not_found",
            defaultValue: "The lifecycle target was not found.",
            table: "Todos"
        )
    }

    static func lifecycleServer(_ message: String) -> String {
        String(
            localized: "todo.lifecycle_api.error.server",
            defaultValue: "Lifecycle API server failure: \(message)",
            table: "Todos"
        )
    }
}

// MARK: - Pending custom Todo

extension ErrorText {
    static var customTodoStillSaving: String {
        String(
            localized: "store.custom_todo.error.still_saving",
            defaultValue: "This Todo is still saving. Please wait until it has been saved.",
            table: "Family"
        )
    }
}

extension ErrorText {
    static var memberNotRestored: String {
        String(
            localized: "settings.member.restore_failed",
            defaultValue: "Failed to restore member.",
            table: "Settings"
        )
    }
}
