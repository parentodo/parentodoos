/// Terminal failure wording for one Guide operation, so a rejected remove or upgrade never reads as a failed add.
struct GuideFailureCopy {
    let keyPrefix: String
    let stale: String
    let invalidRequest: String
    let permissionDenied: String
    let notFound: String
    let unauthenticated: String

    func entry(for code: TodoMutationErrorCode?) -> (key: String, defaultValue: String) {
        switch code {
        case .stale: ("\(keyPrefix).stale", stale)
        case .permissionDenied: ("\(keyPrefix).permission_denied", permissionDenied)
        case .notFound: ("\(keyPrefix).not_found", notFound)
        case .unauthenticated: ("\(keyPrefix).unauthenticated", unauthenticated)
        case .invalidRequest, .schema, .scheduleInPast, .network, .server, .none:
            ("\(keyPrefix).invalid_request", invalidRequest)
        }
    }

    static let create = Self(
        keyPrefix: "store.guide.error",
        stale: "The Guide was not added because the family data changed.",
        invalidRequest: "The Guide could not be added.",
        permissionDenied: "The Guide was not added because permission was denied.",
        notFound: "The Guide could not be added because its data is no longer available.",
        unauthenticated: "The Guide was not added because you are signed out."
    )

    static let remove = Self(
        keyPrefix: "store.guide_unsubscribe.error",
        stale: "The Guide was not removed because the family data changed.",
        invalidRequest: "The Guide could not be removed.",
        permissionDenied: "The Guide was not removed because permission was denied.",
        notFound: "The Guide could not be removed because its data is no longer available.",
        unauthenticated: "The Guide was not removed because you are signed out."
    )

    static let upgrade = Self(
        keyPrefix: "store.guide_upgrade.error",
        stale: "The Guide was not upgraded because the family data changed.",
        invalidRequest: "The Guide could not be upgraded.",
        permissionDenied: "The Guide was not upgraded because permission was denied.",
        notFound: "The Guide could not be upgraded because its data is no longer available.",
        unauthenticated: "The Guide was not upgraded because you are signed out."
    )
}
