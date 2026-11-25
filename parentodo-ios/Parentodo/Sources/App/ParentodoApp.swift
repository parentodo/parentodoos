import SwiftUI
import FirebaseCore
import FirebaseAuth
import FirebaseAppCheck
import FirebaseCrashlytics
import FirebaseFirestore
import GoogleSignIn

@main
struct ParentodoApp: App {
    @State private var appState = AppState()
    @State private var familyDataStore: FamilyDataStore
    @State private var rescheduleCoordinator: RescheduleCoordinator
    @Environment(\.scenePhase) private var scenePhase
    private let notificationInbox = NotificationResponseInbox.shared
    private let notificationDelegate = NotificationDelegate()
    private let authRepository: AuthRepository
    private let userRepository: UserRepository
    private let familyRepository: FamilyRepositoryProtocol
    private let todoRepository: TodoRepositoryProtocol
    private let geoRepository: GeoRepository
    private let analytics: FirebaseAnalyticsRepository
    private let firestoreRecoveryMonitor = FirestoreNetworkRecoveryMonitor()

    init() {
        // One coordinator per process: the background refresh handler and the scene share it.
        _rescheduleCoordinator = .init(initialValue: .init(notificationCenter: LiveNotificationCenter()))
        if Self.isTesting {
            if FirebaseApp.app() == nil {
                AppCheck.setAppCheckProviderFactory(DeviceCheckProviderFactory())
                FirebaseApp.configure()
            }
            let repos = Self.makeTestRepositories()
            authRepository = repos.auth
            userRepository = repos.user
            familyRepository = repos.family
            todoRepository = repos.todo
            geoRepository = repos.geo
            analytics = repos.analytics
            _familyDataStore = State(initialValue: FamilyDataStore(
                todoRepo: todoRepository, familyRepo: familyRepository, userRepo: userRepository
            ))
            return
        }

        UNUserNotificationCenter.current().delegate = notificationDelegate
        Self.configureFirebase()
        let repos = Self.initRepositoriesWithObjCGuard()
        authRepository = repos.auth
        userRepository = repos.user
        familyRepository = repos.family
        todoRepository = repos.todo
        geoRepository = repos.geo
        analytics = repos.analytics
        _familyDataStore = State(initialValue: FamilyDataStore(
            todoRepo: todoRepository, familyRepo: familyRepository, userRepo: userRepository
        ))
        FuzzyTodoCaptureRuntime.capture = _familyDataStore.wrappedValue
        BackgroundTaskRegistrar.start(coordinator: _rescheduleCoordinator.wrappedValue)
    }
}

extension ParentodoApp {
    private static func makeTestRepositories() -> Repositories {
        let auth = AuthRepository()
        let user = UserRepository()
        let family = FamilyRepository()
        let api = TodoLifecycleAPIClientRepository()
        let todo = TodoRepository(
            lifecycleAPI: api,
            serverMutationAPI: api
        )
        return Repositories(
            auth: auth, user: user, family: family, todo: todo,
            geo: GeoRepository(), analytics: FirebaseAnalyticsRepository()
        )
    }

    private static func configureFirebase() {
        if FirebaseApp.app() == nil {
            AppCheck.setAppCheckProviderFactory(DeviceCheckProviderFactory())
            FirebaseApp.configure()
        }
        #if DEBUG
        configureDebugFirebase()
        #endif
        if UserRepository.useEmulators {
            FirebaseAnalyticsRepository.disableCollection()
        } else {
            FirebaseAnalyticsRepository.enableCollection()
        }
        if !UserRepository.useEmulators {
            for db in [Firestore.firestore(), Firestore.firestore(database: UserRepository.databaseName)] {
                FirestoreCachePolicy.applyProductionCache(to: db)
            }
        }
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
    }

    #if DEBUG
    private static func configureDebugFirebase() {
        if CommandLine.arguments.contains("--useEmulators") {
            UserRepository.useEmulators = true
            let host = EmulatorEndpoints.host
            Auth.auth().useEmulator(withHost: host, port: EmulatorEndpoints.authPort)
            for db in [Firestore.firestore(), Firestore.firestore(database: "(default)")] {
                let settings = db.settings
                settings.host = EmulatorEndpoints.firestoreHost
                settings.cacheSettings = FirestoreCachePolicy.emulatorCacheSettings()
                settings.isSSLEnabled = false
                db.settings = settings
            }
            let endpoints = "Auth:\(host):\(EmulatorEndpoints.authPort), Firestore:\(EmulatorEndpoints.firestoreHost)"
            CrashLogger.debugLog(
                "Connected to Firebase Emulators (\(endpoints), DB:default)"
            )
        }
        if CommandLine.arguments.contains("--resetAuth") {
            try? Auth.auth().signOut()
            CrashLogger.debugLog("--resetAuth: Firebase Auth session cleared")
        }
        configureDebugChildBirthDate()
    }

    private static func configureDebugChildBirthDate() {
        if let dateArg = CommandLine.arguments.first(where: { $0.hasPrefix("--childBirthDate=") }) {
            let value = String(dateArg.dropFirst("--childBirthDate=".count))
            PreferenceStore.saveDebugChildBirthDate(value)
        } else {
            PreferenceStore.clearDebugChildBirthDate()
        }
    }
    #endif

    private struct Repositories {
        let auth: AuthRepository
        let user: UserRepository
        let family: FamilyRepository
        let todo: TodoRepositoryProtocol
        let geo: GeoRepository
        let analytics: FirebaseAnalyticsRepository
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

        if let error = ObjCExceptionCatcher.runCatching({
            if let clientID = FirebaseApp.app()?.options.clientID {
                GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
            }
            auth = AuthRepository()
            user = UserRepository()
            family = FamilyRepository()
            let api = TodoLifecycleAPIClientRepository()
            todo = TodoRepository(lifecycleAPI: api, serverMutationAPI: api)
            geo = GeoRepository()
        }) {
            recordStartupException(error)
        }

        guard let authValue = auth, let userValue = user,
              let familyValue = family, let todoValue = todo, let geoValue = geo else {
            fatalError("Repository initialization failed silently")
        }
        return Repositories(
            auth: authValue, user: userValue, family: familyValue,
            todo: todoValue, geo: geoValue, analytics: FirebaseAnalyticsRepository()
        )
    }

    private static func recordStartupException(_ error: Error) -> Never {
        let name = (error as NSError).userInfo["ExceptionName"] ?? "unknown"
        let reason = (error as NSError).userInfo["ExceptionReason"] ?? "unknown"
        CrashLogger.record(DiagnosticEvent(error: error, context: [
            "phase": "startup",
            "exceptionName": "\(name)",
            "exceptionReason": "\(reason)"
        ]))
        CrashLogger.log("FATAL NSException during startup: \(name) — \(reason)")
        fatalError("Startup NSException recorded to Crashlytics: \(name) — \(reason)")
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
                .environment(notificationInbox)
                .environment(\.analytics, analytics)
                .onChange(of: appState.currentUserUID) { old, _ in
                    if old != nil { notificationInbox.reset() }
                    rescheduleCoordinator.userChanged(from: old)
                    familyDataStore.resetSession()
                }
                .onChange(of: appState.currentFlow) { old, new in
                    if new == .main { prepareNotificationIntent() }
                    rescheduleCoordinator.flowChanged(from: old, to: new)
                    guard old == .main, new == .login || new == .onboarding else { return }
                    notificationInbox.reset()
                    familyDataStore.resetSession()
                }
                .onChange(of: familyDataStore.todosRevision) { _, _ in
                    updateNotificationSnapshot()
                    prepareNotificationIntent()
                }
                .onChange(of: notificationInbox.revision) { _, _ in
                    prepareNotificationIntent()
                }
                .onChange(of: notificationNamesAndGuides) { _, _ in
                    updateNotificationSnapshot()
                }
                .task(id: notificationSession) {
                    await configureNotificationSession()
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    FirestoreSyncRecoveryPolicy.scheduleRecoverySync()
                    if let familyId = familyDataStore.familyId {
                        Task { await todoRepository.drainOperations(familyId: familyId) }
                    }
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

    private var notificationSession: NotificationSession? {
        guard familyDataStore.isLoaded,
              let userId = appState.currentUserUID,
              let familyId = familyDataStore.familyId else { return nil }
        return NotificationSession(
            userId: userId,
            familyId: familyId,
            generation: familyDataStore.familyContextGeneration
        )
    }

    /// Members name notifications and Guides title them, so a change to either reschedules.
    private var notificationNamesAndGuides: [[String]] {
        [familyDataStore.members.flatMap { [$0.id, $0.name] }, familyDataStore.availableGuides.map(\.id)]
    }

    private func updateNotificationSnapshot() {
        guard let session = notificationSession else { return }
        rescheduleCoordinator.updateSnapshot(
            todos: TodoTitleResolver.displayTitled(familyDataStore.todos, guides: familyDataStore.availableGuides),
            members: familyDataStore.members,
            for: session
        )
    }

    private func prepareNotificationIntent() {
        guard appState.currentFlow == .main, let session = notificationSession else { return }
        notificationInbox.prepare(for: session, todos: familyDataStore.todos)
    }

    private func configureNotificationSession() async {
        guard let session = notificationSession else {
            rescheduleCoordinator.resetSession(signedOut: false)
            return
        }
        rescheduleCoordinator.activateSession(session)
        await rescheduleCoordinator.requestPermissionIfNeeded()
        guard !Task.isCancelled, notificationSession == session else { return }
        await rescheduleCoordinator.loadBriefingConfig(familyId: session.familyId, repository: todoRepository)
        guard !Task.isCancelled, notificationSession == session else { return }
        updateNotificationSnapshot()
        prepareNotificationIntent()
        await todoRepository.drainOperations(familyId: session.familyId)
    }

    /// Firebase Hosting origin for invite links. Pinned by `EndpointContractTests`.
    static var inviteBaseURL: String { Endpoint.hostingOrigin }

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
