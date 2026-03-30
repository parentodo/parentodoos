import SwiftUI
import FirebaseCore
import FirebaseAuth
import FirebaseCrashlytics
import FirebaseFirestore
import GoogleSignIn

@main
struct ParentodoApp: App {
    @State private var appState = AppState()
    private let authRepository: AuthRepository
    private let userRepository: UserRepository
    private let familyRepository: FamilyRepositoryProtocol
    private let geoRepository: GeoRepository

    init() {
        // Skip ALL Firebase in test host — the worktree build may not have
        // GoogleService-Info.plist bundled, and tests use mocks anyway.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            authRepository = AuthRepository()
            userRepository = UserRepository()
            familyRepository = FamilyRepository()
            geoRepository = GeoRepository()
            return
        }

        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }

        #if DEBUG
        if CommandLine.arguments.contains("--useEmulators") {
            // Emulator only supports the default database — switch before
            // any repository creates its Firestore instance.
            UserRepository.useEmulators = true
            let host = "127.0.0.1"
            Auth.auth().useEmulator(withHost: host, port: 9099)
            // Configure BOTH Firestore singleton paths — .firestore() and
            // .firestore(database: "(default)") may be distinct instances.
            for db in [Firestore.firestore(), Firestore.firestore(database: "(default)")] {
                let settings = db.settings
                settings.host = "\(host):8080"
                settings.cacheSettings = MemoryCacheSettings()
                settings.isSSLEnabled = false
                db.settings = settings
            }
            CrashLogger.debugLog("Connected to Firebase Emulators (Auth:\(host):9099, Firestore:\(host):8080, DB:default)")
        }
        #endif

        // Crashlytics collection — toggle to false for GDPR consent gating
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)

        // Wrap post-Firebase setup in ObjC exception catcher.
        // NSExceptions (e.g. from Firebase/Firestore internals) can't be caught
        // by Swift do-catch. This records the exception to Crashlytics before crashing.
        var auth: AuthRepository?
        var user: UserRepository?
        var family: FamilyRepository?
        var geo: GeoRepository?

        if let error = ObjCExceptionCatcher.runCatching({
            if let clientID = FirebaseApp.app()?.options.clientID {
                GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
            }
            auth = AuthRepository()
            user = UserRepository()
            family = FamilyRepository()
            geo = GeoRepository()
        }) {
            let name = (error as NSError).userInfo["ExceptionName"] ?? "unknown"
            let reason = (error as NSError).userInfo["ExceptionReason"] ?? "unknown"
            CrashLogger.recordError(error, context: [
                "phase": "startup",
                "exceptionName": "\(name)",
                "exceptionReason": "\(reason)"
            ])
            CrashLogger.log("FATAL NSException during startup: \(name) — \(reason)")
            // Re-crash after recording — Crashlytics persists to disk synchronously,
            // so the non-fatal will be uploaded on next launch.
            fatalError("Startup NSException recorded to Crashlytics: \(name) — \(reason)")
        }

        // swiftlint:disable force_unwrapping
        authRepository = auth!
        userRepository = user!
        familyRepository = family!
        geoRepository = geo!
        // swiftlint:enable force_unwrapping
    }

    private static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if Self.isTesting {
                Color.clear
            } else {
                RootView(
                    authRepository: authRepository,
                    userRepository: userRepository,
                    familyRepository: familyRepository,
                    geoRepository: geoRepository
                )
                .environment(appState)
                .onOpenURL { url in
                    // Priority 1: Magic link sign-in
                    if authRepository.isSignInWithEmailLink(url.absoluteString) {
                        appState.pendingMagicLinkURL = url
                        return
                    }
                    // Priority 2: Google OAuth callback
                    GIDSignIn.sharedInstance.handle(url)
                    // Priority 3: Invite deep link
                    if let token = Self.extractInviteToken(from: url) {
                        appState.pendingInviteToken = token
                    }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    guard let url = activity.webpageURL else { return }
                    // Priority 1: Magic link sign-in
                    if authRepository.isSignInWithEmailLink(url.absoluteString) {
                        appState.pendingMagicLinkURL = url
                        return
                    }
                    // Priority 2: Invite deep link
                    if let token = Self.extractInviteToken(from: url) {
                        appState.pendingInviteToken = token
                    }
                }
            }
        }
    }

    static let inviteBaseURL = "https://parentodo-4e4c6.firebaseapp.com"

    static var invitePath: String {
        Bundle.main.bundleIdentifier == "com.2pac.parentodo.dev"
            ? "/dev/invite/" : "/invite/"
    }

    static func extractInviteToken(from url: URL) -> String? {
        let path = url.path
        for prefix in ["/dev/invite/", "/invite/"] where path.hasPrefix(prefix) {
            let token = String(path.dropFirst(prefix.count))
            return token.isEmpty ? nil : token
        }
        return nil
    }
}
