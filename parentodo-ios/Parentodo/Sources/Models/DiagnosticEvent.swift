import Foundation

// MARK: - Diagnostic event

/// Everything Crashlytics is allowed to learn about a failure.
///
/// Only the four fields below leave the call site: when built from an `Error`,
/// `context` carries the caller's scalars plus `error_domain`, `error_code` and
/// `error_description`. SDK `NSError.userInfo` is never forwarded, because it can
/// carry the signed-in account email.
struct DiagnosticEvent: Sendable {
    let domain: String
    let code: Int
    let message: String
    let context: [String: String]

    init(domain: String, code: Int, message: String, context: [String: String] = [:]) {
        self.domain = domain
        self.code = code
        self.message = message
        self.context = context
    }

    /// Maps an `Error` into the diagnostic shape, keeping only scalars.
    /// If `context` already carries `error_domain`/`error_code`/`error_description`,
    /// the error's own values win.
    init(error: Error, context: [String: String] = [:]) {
        let nsError = error as NSError
        var context = context
        context["error_domain"] = nsError.domain
        context["error_code"] = String(nsError.code)
        context["error_description"] = nsError.localizedDescription
        self.init(
            domain: nsError.domain,
            code: nsError.code,
            message: nsError.localizedDescription,
            context: context
        )
    }
}
