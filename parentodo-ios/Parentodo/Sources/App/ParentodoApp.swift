import SwiftUI
import FirebaseCore
import FirebaseAuth
import FirebaseCrashlytics
import FirebaseFirestore
import GoogleSignIn

@main
struct ParentodoApp: App {
    @State private var appState = AppState()
    @State private var familyDataStore = FamilyDataStore()
    @State private var rescheduleCoordinator = RescheduleCoordinator(
        notificationCenter: LiveNotificationCenter()
    )
    @Environment(\.scenePhase) private var scenePhase
    private let notificationDelegate = NotificationDelegate()
    private let authRepository: AuthRepository
    private let userRepository: UserRepository
    private let familyRepository: FamilyRepositoryProtocol
    private let todoRepository: TodoRepository
    private let mutationStore: SQLiteTodoMutationStoreRepository
    private let geoRepository: GeoRepository
    private let firestoreRecoveryMonitor = FirestoreNetworkRecoveryMonitor()

    init() {
        // Skip ALL Firebase in test host — the worktree build may not have
        // GoogleService-Info.plist bundled, and tests use mocks anyway.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            authRepository = AuthRepository()
            userRepository = UserRepository()
            familyRepository = FamilyRepository()
            let store = Self.makeMutationStore()
            mutationStore = store
            todoRepository = TodoRepository(mutationStore: store)
            geoRepository = GeoRepository()
            return
        }

        UNUserNotificationCenter.current().delegate = notificationDelegate

        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }

        #if DEBUG
        if CommandLine.arguments.contains("--useEmulators") {
            UserRepository.useEmulators = true
            let host = "127.0.0.1"
            Auth.auth().useEmulator(withHost: host, port: 9099)
            for db in [Firestore.firestore(), Firestore.firestore(database: "(default)")] {
                let settings = db.settings
                settings.host = "\(host):8080"
                settings.cacheSettings = FirestoreCachePolicy.emulatorCacheSettings()
                settings.isSSLEnabled = false
                db.settings = settings
            }
            CrashLogger.debugLog(
                "Connected to Firebase Emulators (Auth:\(host):9099, Firestore:\(host):8080, DB:default)"
            )
        }
        // --resetAuth: sign out any persisted Firebase Auth session before the app
        // takes the first screen decision. UI tests that expect the Start screen
        // (unauthenticated flow) pass this so simulator Keychain state from prior
        // sessions doesn't short-circuit the login path.
        if CommandLine.arguments.contains("--resetAuth") {
            try? Auth.auth().signOut()
            CrashLogger.debugLog("--resetAuth: Firebase Auth session cleared")
        }
        // Parse --childBirthDate=yyyy/MM/dd for AXe UI automation (skips DatePicker interaction)
        if let dateArg = CommandLine.arguments.first(where: { $0.hasPrefix("--childBirthDate=") }) {
            let value = String(dateArg.dropFirst("--childBirthDate=".count))
            UserDefaults.standard.set(value, forKey: "debug_childBirthDate")
        } else {
            UserDefaults.standard.removeObject(forKey: "debug_childBirthDate")
        }
        #endif

        if !UserRepository.useEmulators {
            for db in [Firestore.firestore(), Firestore.firestore(database: UserRepository.databaseName)] {
                FirestoreCachePolicy.applyProductionCache(to: db)
            }
        }

        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)

        let repos = Self.initRepositoriesWithObjCGuard()
        mutationStore = repos.mutationStore
        authRepository = repos.auth
        userRepository = repos.user
        familyRepository = repos.family
        todoRepository = repos.todo
        geoRepository = repos.geo
    }

    private struct Repositories {
        let auth: AuthRepository
        let user: UserRepository
        let family: FamilyRepository
        let todo: TodoRepository
        let geo: GeoRepository
        let mutationStore: SQLiteTodoMutationStoreRepository
    }

    /// Wrap post-Firebase setup in ObjC exception catcher.
    /// NSExceptions (e.g. from Firebase/Firestore internals) can't be caught
    /// by Swift do-catch. This records the exception to Crashlytics before crashing.
    private static func initRepositoriesWithObjCGuard() -> Repositories {
        var auth: AuthRepository?
        var user: UserRepository?
        var family: FamilyRepository?
        var todo: TodoRepository?
        var geo: GeoRepository?
        var mutationStore: SQLiteTodoMutationStoreRepository?

        if let error = ObjCExceptionCatcher.runCatching({
            if let clientID = FirebaseApp.app()?.options.clientID {
                GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
            }
            auth = AuthRepository()
            user = UserRepository()
            family = FamilyRepository()
            let store = Self.makeMutationStore()
            mutationStore = store
            let api = TodoLifecycleAPIClientRepository()
            todo = TodoRepository(mutationStore: store, serverMutationAPI: api, lifecycleAPI: api)
            geo = GeoRepository()
        }) {
            recordStartupException(error)
        }

        guard let authValue = auth, let userValue = user,
              let familyValue = family, let todoValue = todo, let geoValue = geo,
              let storeValue = mutationStore else {
            fatalError("Repository initialization failed silently")
        }
        return Repositories(auth: authValue, user: userValue, family: familyValue, todo: todoValue, geo: geoValue, mutationStore: storeValue)
    }

    private static func recordStartupException(_ error: Error) -> Never {
        let name = (error as NSError).userInfo["ExceptionName"] ?? "unknown"
        let reason = (error as NSError).userInfo["ExceptionReason"] ?? "unknown"
        CrashLogger.recordError(error, context: [
            "phase": "startup",
            "exceptionName": "\(name)",
            "exceptionReason": "\(reason)"
        ])
        CrashLogger.log("FATAL NSException during startup: \(name) — \(reason)")
        fatalError("Startup NSException recorded to Crashlytics: \(name) — \(reason)")
    }

    private static func makeMutationStore() -> SQLiteTodoMutationStoreRepository {
        do {
            return try SQLiteTodoMutationStoreRepository()
        } catch {
            CrashLogger.recordError(error, context: ["phase": "mutation-store-migration"])
            fatalError("Durable mutation store initialization failed: \(error)")
        }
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
                .environment(familyDataStore)
                .environment(rescheduleCoordinator)
                .onChange(of: familyDataStore.todosRevision) { _, _ in
                    rescheduleCoordinator.todos = familyDataStore.todos
                    rescheduleCoordinator.members = familyDataStore.members
                    rescheduleCoordinator.schedulePendingReschedule()
                }
                .onChange(of: familyDataStore.isLoaded) { _, loaded in
                    guard loaded, let familyId = familyDataStore.familyId else { return }
                    Task {
                        await rescheduleCoordinator.requestPermissionIfNeeded()
                        await rescheduleCoordinator.loadBriefingConfig(
                            familyId: familyId,
                            repository: todoRepository
                        )
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    FirestoreSyncRecoveryPolicy.scheduleRecoverySync()
                }
                .task {
                    firestoreRecoveryMonitor.start()
                }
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
