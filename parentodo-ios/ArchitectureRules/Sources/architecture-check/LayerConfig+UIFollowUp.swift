// =============================================================================
// LayerConfig+UIFollowUp.swift — the rules the S3b-2a review asked for
// =============================================================================
//
// Four gaps the review probed in the first UI rules: a Service built in the UI, error text printed in forms the older
// rule does not match, a View declared outside Views/, and an error that nobody sees. Three ids keep today's sites in
// scripts/verify/arch-ratchet-baseline.json; UI_VIEW_OUTSIDE_VIEWS is a hard ban.
// =============================================================================

/// A file that may declare a View outside Views/ and DesignSystem/, with the reason it may.
struct AllowedViewFile {
    let file: String
    let reason: String
}

extension LayerConfig {
    static let reviewFollowUpRules: [LayerRule] = [
        .forbidConstructionBySuffix(
            suffix: "Service",
            allowedPathPrefixes: repositoryAllowed,
            text: RuleText(
                ruleID: "UI_NO_SERVICE_CONSTRUCTION",
                message: "builds a Service in the UI layer, so the UI decides which repository the Service reads and writes.",
                fix: "Build the Service in App/ParentodoApp.swift (the assembly) or in Store/, and pass it into the screen. A View or ViewModel receives a Service and never builds one. A baseline entry must never be added to get past this check."
            )
        ),
        .forbidRawErrorForms(
            enginePaths: enginePaths,
            text: RuleText(
                ruleID: "UI_NO_RAW_ERROR_FORMS",
                message: "prints an error as system text (an interpolated error, String(describing:), or a reason or suggestion member), so a parent can read English or technical wording.",
                fix: "Move the mapping from error to message into the error type or a Store service (a switch over the error that returns String(localized:)), and let the UI show that message. Log the raw error with CrashLogger.record, never on screen. A baseline entry must never be added to get past this check."
            )
        ),
        .forbidErrorExtensionLaundering(
            allowedPathPrefixes: ["Repositories/", "App/CrashLogger.swift"],
            text: RuleText(
                ruleID: "UI_NO_RAW_ERROR_FORMS",
                message: "reads localizedDescription in an extension of Error, LocalizedError, NSError or CustomNSError, so system error text reaches the UI through a helper that the UI rules cannot see.",
                fix: "Move the mapping from error to message into the error type itself (its errorDescription, built with String(localized:)) or into a Store service. Only Repositories/ and App/CrashLogger.swift may read localizedDescription in such an extension. A baseline entry must never be added to get past this check."
            )
        ),
        .forbidErrorParameterLaundering(
            enginePaths: enginePaths,
            allowedPathPrefixes: ["Repositories/", "App/CrashLogger.swift"],
            text: RuleText(
                ruleID: "NO_ERROR_TEXT_LAUNDERING",
                message: "takes an error and reads its localizedDescription on an engine path, so system error text reaches the UI through a helper that the UI rules cannot see.",
                fix: "Map the error to a message in the error type itself (its errorDescription, built with String(localized:)) or in a switch that returns String(localized:). Only Repositories/ and App/CrashLogger.swift may read localizedDescription from an error parameter. A baseline entry must never be added to get past this check."
            )
        ),
        .forbidViewOutsideViews(
            allowedPathPrefixes: ["Views/", "DesignSystem/"],
            exceptions: viewOutsideViewsExceptions,
            text: RuleText(
                ruleID: "UI_VIEW_OUTSIDE_VIEWS",
                message: "declares a View outside Views/ and DesignSystem/, so the View rules of Views/ do not cover it.",
                fix: "Move the View into Views/ (a shared building block into DesignSystem/), where every View rule applies. Only the files named in LayerConfig+UIFollowUp.swift may keep one. This is a hard ban, and a baseline entry must never be added to get past it."
            )
        ),
        .forbidSwallowedError(
            enginePaths: enginePaths,
            emptyCatch: RuleText(
                ruleID: "UI_NO_SWALLOWED_ERROR",
                message: "has an empty catch block, so the error vanishes and the parent sees nothing happen.",
                fix: "Catch the error and set a message the screen shows, or log it with CrashLogger.record and show a localized message. Put the work in a ViewModel or Store method that reports the failure. A baseline entry must never be added to get past this check."
            ),
            uncaughtTry: RuleText(
                ruleID: "UI_NO_SWALLOWED_ERROR",
                message: "starts a Task whose body has a try outside every do/catch, so the Task drops a thrown error and nobody sees it.",
                fix: "Put the work in a ViewModel or FamilyDataStore method that catches the error and sets a message the screen shows, and have the Task call that method. Inside the Task, wrap the try in do/catch. A baseline entry must never be added to get past this check."
            )
        ),
    ]

    /// The files that declare a View outside Views/ and DesignSystem/ today. A new View goes into Views/.
    static let viewOutsideViewsExceptions = [
        AllowedViewFile(
            file: "App/RootView.swift",
            reason: "the root View that switches between the app flows from App state; it is the app's entry screen and sits beside ParentodoApp.swift"
        ),
    ]
}
