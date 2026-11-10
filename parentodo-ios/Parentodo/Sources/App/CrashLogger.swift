import Foundation
import FirebaseCrashlytics
import os.log

// MARK: - Centralized Crash & Error Logging

/// Thin wrapper around Firebase Crashlytics.
/// Lives in App/ layer (DI root) — the only layer allowed to import Firebase directly.
/// All other layers call these static methods without importing Crashlytics.
private let logger = Logger(subsystem: "com.parentodo", category: "CrashLogger")

enum CrashLogger {

    // MARK: - Non-Fatal Error Recording

    /// Record a non-fatal error with optional context.
    /// Use in catch blocks across Repositories and ViewModels.
    static func recordError(
        _ error: Error,
        context: [String: String]? = nil,
        file: String = #file,
        function: String = #function
    ) {
        var userInfo: [String: String] = context ?? [:]
        userInfo["source_file"] = (file as NSString).lastPathComponent
        userInfo["source_function"] = function
        let nsError = error as NSError
        // SDK userInfo can carry the account email, so only scalars are forwarded.
        userInfo["error_domain"] = nsError.domain
        userInfo["error_code"] = String(nsError.code)
        userInfo["error_description"] = nsError.localizedDescription
        let enriched = NSError(domain: nsError.domain, code: nsError.code, userInfo: userInfo)
        #if DEBUG
        logger.error("ERROR: \(enriched.domain):\(enriched.code) \(enriched.localizedDescription) \(userInfo)")
        #endif
        Crashlytics.crashlytics().record(error: enriched)
    }

    // MARK: - Breadcrumb Logging

    /// Log a breadcrumb message for crash context.
    /// These appear in the Crashlytics dashboard "Logs" tab.
    static func log(_ message: String) {
        #if DEBUG
        logger.info("\(message)")
        #endif
        Crashlytics.crashlytics().log(message)
    }

    // MARK: - Custom Keys

    /// Set a custom key-value pair on all future crash reports.
    static func setCustomValue(_ value: Any, forKey key: String) {
        Crashlytics.crashlytics().setCustomValue(value, forKey: key)
    }

    // MARK: - User Identification

    /// Set the user ID for crash attribution.
    /// Call on successful authentication; pass nil on sign-out.
    static func setUserID(_ uid: String?) {
        Crashlytics.crashlytics().setUserID(uid ?? "")
    }

    // MARK: - Debug Utilities

    /// Debug-only console log. Stripped entirely from release builds.
    /// Use for transient diagnostics — does NOT write to Crashlytics.
    static func debugLog(_ message: String) {
        #if DEBUG
        logger.debug("\(message)")
        #endif
    }

    /// Force a test crash. Only available in DEBUG builds.
    static func triggerTestCrash() {
        #if DEBUG
        let exception = NSException(
            name: .internalInconsistencyException,
            reason: "CrashLogger: test crash for Crashlytics",
            userInfo: nil
        )
        exception.raise()
        #endif
    }
}
