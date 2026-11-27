import SwiftUI
import FirebaseCore
import FirebaseAuth
import FirebaseAppCheck
import FirebaseCrashlytics
import GoogleSignIn

@main
struct ParentodoApp: App {
    @State private var appState: AppState
    @State private var session: Session
    @State private var rescheduleCoordinator: RescheduleCoordinator
    @Environment(\.scenePhase) private var scenePhase
    private let notificationInbox = NotificationResponseInbox.shared
    private let notificationDelegate = NotificationDelegate()
    private let authRepository: AuthRepository
    private let analytics: FirebaseAnalyticsRepository
    private let firestoreRecoveryMonitor = FirestoreNetworkRecoveryMonitor()

    private var familyDataStore: FamilyDataStore { session.graph.store }
    private var todoRepository: TodoRepositoryProtocol { session.graph.todoRepository }

    init() {
        if Self.isTesting {
            if FirebaseApp.app() == nil {
                AppCheck.setAppCheckProviderFactory(DeviceCheckProviderFactory())
                FirebaseApp.configure()
            }
        } else {
            UNUserNotificationCenter.current().delegate = notificationDelegate
            Self.configureFirebase()
        }
        let appState = AppState()
        // One coordinator per process: the background refresh handler and the scene share it.
        let coordinator = RescheduleCoordinator(notificationCenter: LiveNotificationCenter())
        let launch = Self.launchSessionWithObjCGuard(appState: appState, rescheduleCoordinator: coordinator)
        authRepository = launch.auth
        analytics = launch.analytics
        _appState = State(initialValue: appState)
        _rescheduleCoordinator = State(initialValue: coordinator)
        _session = State(initialValue: launch.session)
        if Self.isTesting {
            // The XCTest host shows nothing; each capture test installs its own target.
            FuzzyTodoCaptureRuntime.capture = nil
        } else {
            BackgroundTaskRegistrar.start(coordinator: coordinator)
        }
    }
}

extension ParentodoApp {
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
        _ = UserRepository.firestoreDB
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
    }

    #if DEBUG
    private static func configureDebugFirebase() {
        if CommandLine.arguments.contains("--useEmulators") {
            UserRepository.useEmulators = true
            let host = EmulatorEndpoints.host
            Auth.auth().useEmulator(withHost: host, port: EmulatorEndpoints.authPort)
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

    private struct Launch {
        let auth: AuthRepository
        let analytics: FirebaseAnalyticsRepository
        let session: Session
    }

    /// Wrap post-Firebase setup in ObjC exception catcher.
    /// NSExceptions (e.g. from Firebase/Firestore internals) can't be caught
    /// by Swift do-catch. This records the exception to Crashlytics before crashing.
    private static func launchSessionWithObjCGuard(
        appState: AppState,
        rescheduleCoordinator: RescheduleCoordinator
    ) -> Launch {
        var launch: Launch?
        if let error = ObjCExceptionCatcher.runCatching({
            if !isTesting, let clientID = FirebaseApp.app()?.options.clientID {
                GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
            }
            let auth = AuthRepository()
            let geo = GeoRepository()
            let analytics = FirebaseAnalyticsRepository()
            let eraser = DeviceDataEraser.live(
                authRepository: auth, analytics: analytics, rescheduleCoordinator: rescheduleCoordinator
            )
            let session = Session(appState: appState, authRepository: auth, eraser: eraser) { session in
                SessionGraph.live(authRepository: auth, geoRepository: geo, session: session)
            }
            launch = Launch(auth: auth, analytics: analytics, session: session)
        }) {
            recordStartupException(error)
        }
        guard let launch else {
            fatalError("Session initialization failed silently")
        }
        return launch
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
                    userRepository: session.graph.userRepository,
                    familyRepository: session.graph.familyRepository,
                    loginViewModel: session.graph.loginViewModel,
                    session: session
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
