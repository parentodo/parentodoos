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
    let loginViewModel: LoginViewModel

    init(
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        todoRepository: TodoRepositoryProtocol,
        authRepository: AuthRepositoryProtocol,
        geoRepository: GeoRepositoryProtocol,
        session: SessionSigningOut
    ) {
        self.userRepository = userRepository
        self.familyRepository = familyRepository
        self.todoRepository = todoRepository
        store = FamilyDataStore(todoRepo: todoRepository, familyRepo: familyRepository, userRepo: userRepository)
        loginViewModel = LoginViewModel(
            authRepository: authRepository,
            userRepository: userRepository,
            geoRepository: geoRepository,
            session: session
        )
    }

    static func live(
        authRepository: AuthRepositoryProtocol,
        geoRepository: GeoRepositoryProtocol,
        session: SessionSigningOut
    ) -> SessionGraph {
        let api = TodoLifecycleAPIClientRepository(clock: .device)
        return SessionGraph(
            userRepository: UserRepository(),
            familyRepository: FamilyRepository(),
            todoRepository: TodoRepository(lifecycleAPI: api, serverMutationAPI: api),
            authRepository: authRepository,
            geoRepository: geoRepository,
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
        let owner = authRepository.currentAuthResult()?.uid ?? appState.currentUserUID
        try await eraser.erase(reason: reason, store: graph.store)
        if reason.erasesDeviceData {
            PreferenceStore.clearRetainedDataUID()
        } else {
            // An unknown owner still makes every next sign-in a different uid, which erases first.
            PreferenceStore.saveRetainedDataUID(owner ?? "unknown")
        }
        install(makeGraph(self))
        if case .accountDeleted(let notice) = reason {
            appState.accountDeletionNotice = notice
        }
    }

    /// The graph built at sign-out has not used Firestore yet (its repositories open it lazily), so the
    /// erase here ends the old instances before anything of the new uid reads the cache.
    func prepareForSignIn(uid: String) async {
        guard let retained = PreferenceStore.retainedDataUID() else { return }
        if retained != uid {
            await eraser.eraseRetainedData(store: graph.store)
        }
        PreferenceStore.clearRetainedDataUID()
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
