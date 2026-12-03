import Foundation
import Observation

/// Everything that holds a Firestore instance for one signed-in session. Firestore is terminated by a
/// sign-out that erases device data, so none of these may outlive it.
@MainActor
final class SessionGraph {
    let userRepository: UserRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let todoRepository: TodoRepositoryProtocol
    let store: FamilyDataStore
    let onboardingService: FamilyOnboardingService
    let loginViewModel: LoginViewModel
    let accountDeletionServiceFactory: AccountDeletionServiceFactory

    init(
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        todoRepository: TodoRepositoryProtocol,
        authRepository: AuthRepositoryProtocol,
        session: SessionSigningOut
    ) {
        self.userRepository = userRepository
        self.familyRepository = familyRepository
        self.todoRepository = todoRepository
        store = FamilyDataStore(
            todoRepo: todoRepository,
            familyRepo: familyRepository,
            userRepo: userRepository,
            authUid: { authRepository.currentAuthResult()?.uid },
            guideAvailability: .offered
        )
        onboardingService = FamilyOnboardingService(
            familyRepository: familyRepository,
            userRepository: userRepository,
            store: store
        )
        loginViewModel = LoginViewModel(signIn: SignInService(
            authRepository: authRepository,
            userRepository: userRepository,
            session: session
        ))
        accountDeletionServiceFactory = AccountDeletionServiceFactory(
            authRepository: authRepository, userRepository: userRepository, session: session
        )
    }

    static func live(
        authRepository: AuthRepositoryProtocol,
        session: SessionSigningOut
    ) -> SessionGraph {
        let api = TodoLifecycleAPIClientRepository(clock: .device)
        return SessionGraph(
            userRepository: UserRepository(),
            familyRepository: FamilyRepository(),
            todoRepository: TodoRepository(lifecycleAPI: api, serverMutationAPI: api),
            authRepository: authRepository,
            session: session
        )
    }
}

@MainActor @Observable
final class Session: SessionSigningOut {
    private(set) var isSigningOut = false
    private var current: SessionGraph?
    @ObservationIgnored private let appState: AppState
    @ObservationIgnored private let authRepository: AuthRepositoryProtocol
    @ObservationIgnored private let eraser: DeviceDataEraser
    @ObservationIgnored private let makeGraph: @MainActor (SessionSigningOut) -> SessionGraph

    var graph: SessionGraph {
        guard let current else { preconditionFailure("Session has a graph from the end of its initializer on") }
        return current
    }

    init(
        appState: AppState,
        authRepository: AuthRepositoryProtocol,
        eraser: DeviceDataEraser,
        makeGraph: @escaping @MainActor (SessionSigningOut) -> SessionGraph
    ) {
        self.appState = appState
        self.authRepository = authRepository
        self.eraser = eraser
        self.makeGraph = makeGraph
        install(makeGraph(self))
        authRepository.observeSignedOut { [weak self] in
            await self?.signedOutBySDK()
        }
    }

    func signOut(reason: SignOutReason) async throws {
        guard !isSigningOut else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        let erased = try await eraser.erase(reason: reason, store: graph.store)
        // A sign-out that keeps the data keeps its owner too: it was recorded at sign-in (r3 B4), because
        // after a forced sign-out Firebase has no current user left to read. An erase that failed keeps the
        // owner as well (r5 F1), so a different uid signing in next still erases first.
        if reason.erasesDeviceData && erased { PreferenceStore.clearDataOwnerUID() }
        install(makeGraph(self))
        if case .accountDeleted(let notice) = reason {
            appState.accountDeletionNotice = notice
        }
    }

    /// The graph built at sign-out has not used Firestore yet (its repositories open it lazily), so the
    /// erase here ends the old instances before anything of the new uid reads the cache.
    /// No recorded owner never erases on its own (r3 B4): the data then becomes this uid's. When the old
    /// owner's data cannot be erased, the old owner stays recorded and the new uid is refused (r4 N7); the
    /// erase runs again at the next launch or sign-in.
    func prepareForSignIn(uid: String) async throws {
        if let owner = PreferenceStore.dataOwnerUID(), owner != uid {
            guard await eraser.eraseRetainedData(store: graph.store) else {
                // r5 F2: the refusal's sign-out rebuilds the graph, so the login screen shows this notice.
                appState.signInNotice = RetainedDataEraseFailed.message
                throw RetainedDataEraseFailed()
            }
        }
        PreferenceStore.saveDataOwnerUID(uid)
    }

    /// Nobody asked for this sign-out, so nobody else moves the app to the login screen.
    private func signedOutBySDK() async {
        guard !isSigningOut, appState.currentUserUID != nil else { return }
        do {
            try await signOut(reason: .signedOutBySDK)
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "signedOutBySDK"]))
        }
        appState.pendingMagicLinkURL = nil
        appState.currentUserUID = nil
        appState.currentFlow = .login
    }

    private func install(_ graph: SessionGraph) {
        current = graph
        FuzzyTodoCaptureRuntime.capture = graph.store
    }
}
