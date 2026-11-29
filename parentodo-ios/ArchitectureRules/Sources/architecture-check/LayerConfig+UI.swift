// =============================================================================
// LayerConfig+UI.swift — the UI layer holds no business logic
// =============================================================================
//
// The UI layer is Views/, ViewModels/, App/RootView.swift, the App Intents and any
// folder added later. These rules are not tied to a folder: each one names the paths
// that may hold the engine names and forbids them everywhere else, so a new UI folder
// is covered the day it appears. Ratcheted rules keep today's sites in
// scripts/verify/arch-ratchet-baseline.json until the step named there empties them.
// =============================================================================

extension LayerConfig {
    static let uiBoundaryRules: [LayerRule] = guideStateRules + domainCalcRules + repositoryRules + reviewFollowUpRules + [
        .forbidUITypeOutsideUI(
            enginePaths: enginePaths,
            nameSuffixes: ["ViewModel", "View"],
            appFolder: "App/",
            appUIFiles: ["App/RootView.swift"],
            uiConformances: ["View", "App", "AppIntent", "AppEntity", "AppShortcutsProvider"],
            assemblyFiles: ["App/ParentodoApp.swift"],
            text: RuleText(
                ruleID: "UI_TYPE_STAYS_IN_UI",
                message: "declares a UI type, names one in an extension header, or adds members to a protocol that a UI type adopts, in an engine path, so the logic of a UI type sits in a file the UI rules do not cover.",
                fix: "Move the logic out of the UI type: calculations and decisions go into a Store service, a FamilyDataStore intent method or a Models type, and the UI type reads a display model. Moving the extension to another folder, or into a protocol extension, does not move the logic. Every path outside the engine paths is a UI path, except App/ files other than App/RootView.swift: a type there is a UI type only by its name or by what it adopts. This is a hard ban with no baseline."
            )
        ),
        .forbidMemberOnCallResult(
            callee: "DateComponents", member: "date", allowedPathPrefixes: domainCalcAllowed, text: domainCalcText
        ),
        .forbidTypeAlias(
            targetNames: engineTypeNames,
            text: RuleText(
                ruleID: "NO_ENGINE_TYPEALIAS",
                message: "renames an engine type or View, so a rule that names the type cannot see the alias.",
                fix: "Use the type's own name. If a shorter name is wanted, rename the type itself. This is a hard ban with no baseline."
            )
        ),
        .forbidExtension(
            of: "FamilyDataStore",
            allowedPathPrefixes: ["Store/", "Models/TodoMutationReadiness.swift"],
            text: RuleText(
                ruleID: "UI_NO_STORE_EXTENSION",
                message: "adds methods to FamilyDataStore from the UI layer, which moves business logic into a file that is not part of the engine.",
                fix: "Move the extension into Store/ and have the UI call the method. A baseline entry must never be added to get past this check."
            )
        ),
        .forbidViewRefiningProtocol(
            text: RuleText(
                ruleID: "NO_VIEW_REFINING_PROTOCOL",
                message: "declares a protocol that refines View, so a type that conforms to it is a View that a rule keyed on the name View cannot see.",
                fix: "Conform each type to View itself and put the shared members in a protocol that does not inherit View. This is a hard ban with no baseline."
            )
        ),
        .forbidViewDeclaration(
            inPathPrefixes: appStatePrefixes,
            text: RuleText(
                ruleID: "STATE_FILE_NO_VIEW",
                message: "declares a View, or a function, property or subscript that returns one, in a file that the UI boundary rules allow to hold state.",
                fix: "Move the View into Views/ or into an App/ file that no UI rule allows. These files may use Guide, date and repository names only because they hold state and have no View; a View here would hide logic in them."
            )
        ),
    ]

    /// Where no UI type may be declared or extended: the engine folders and the App/ files that a UI rule lets keep engine
    /// names. Every other path, a folder added later included, is a UI path, except the App/ files that are not
    /// App/RootView.swift: they hold no UI type by their folder.
    static let enginePaths = ["Models/", "Store/", "Repositories/"] + appStatePrefixes

    /// Every App/ path that a UI rule lets keep engine names; none of them may hold a View.
    private static let appStatePrefixes = (guideStateAllowed + domainCalcAllowed + repositoryAllowed)
        .filter { $0.hasPrefix("App/") }
        .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }

    /// The type names the UI rules ban outside the engine, plus the store and View: an alias of one is as banned as the name.
    private static let engineTypeNames: [String] = {
        let banned = (guideStateRules + domainCalcRules + repositoryRules).flatMap { rule -> [String] in
            guard case let .forbidTypeReference(typeNames, _, _) = rule else { return [] }
            return typeNames
        }
        return banned + ["FamilyDataStore", "View"]
    }()

    private static let guideStateAllowed = ["Models/", "Store/", "Repositories/", "App/AppState.swift"]

    private static let guideStateText = RuleText(
        ruleID: "UI_NO_GUIDE_STATE",
        message: "reads or decides Guide state in the UI layer, so the UI holds a business rule.",
        fix: "Move the logic into a Store service or FamilyDataStore intent method, or into a Models type, and let the UI read a display model (strings and flags). A baseline entry must never be added to get past this check."
    )

    private static let guideStateRules: [LayerRule] = [
        .forbidTypeReference(
            typeNames: ["GuideLoader", "GuideItem", "GuideCreationItems", "GuideCreatePlan", "GuideAnchor*", "GuideRecord"],
            allowedPathPrefixes: guideStateAllowed,
            text: guideStateText
        ),
        .forbidIdentifier(
            names: [
                "activeGuides", "availableGuides", "guideSubscriptions", "guideId", "subscriptionId", "isApplicable",
                "selectedGuides", "guideUpgradeNotice", "guideEndedNotice", "updateMemberBirthDate",
                "selectedFilterGuideIds", "guideEndedNotices",
            ],
            allowedPathPrefixes: guideStateAllowed,
            text: guideStateText
        ),
    ]

    private static let domainCalcAllowed = [
        "Models/", "Store/", "Repositories/", "App/RescheduleCoordinator.swift", "App/RescheduleCoordinator+",
        "App/AppState.swift",
    ]

    private static let domainCalcText = RuleText(
        ruleID: "UI_NO_DOMAIN_CALC",
        message: "calculates a schedule or a date in the UI layer, so the UI holds a business rule.",
        fix: "Move the calculation into a Store service or FamilyDataStore intent method, or into a Models type, and let the UI read a display model (strings and flags). The UI must not read a window at all. A baseline entry must never be added to get past this check."
    )

    private static let domainCalcRules: [LayerRule] = [
        .forbidTypeReference(
            typeNames: ["ScheduleResolver", "ScheduleShiftService", "ScheduleShiftReplay", "TrackClassifier", "PromotionEngine"],
            allowedPathPrefixes: domainCalcAllowed,
            text: domainCalcText
        ),
    ] + [
        ("date", "byAdding"), ("date", "from"), ("dateComponents", nil), ("component", "from"),
        ("startOfDay", "for"), ("daysBetween", nil), ("applyingAsSingleTodoOffset", nil),
        ("addingTimeInterval", nil), ("nextDate", "after"), ("dateInterval", "of"), ("isDate", "inSameDayAs"),
        ("date", "bySettingHour"), ("isDateInToday", nil), ("ordinality", "of"), ("timeIntervalSince", nil),
        ("Date", "timeInterval"), ("advanced", "by"), ("Date", "timeIntervalSinceNow"), ("isDateInYesterday", nil),
        ("isDateInWeekend", nil), ("isDateInTomorrow", nil), ("distance", "to"), ("nextWeekend", "startingAfter"),
        ("enumerateDates", "startingAfter"), ("date", "matchesComponents"), ("dateIntervalOfWeekend", "containing"),
        ("addingCivilMonths", nil), ("civilDate", "byAdding"), ("isDate", "equalTo"), ("date", "bySetting"),
        ("addTimeInterval", nil),
    ].map { name, label in
        LayerRule.forbidLabeledCall(
            name: name, argumentLabel: label, allowedPathPrefixes: domainCalcAllowed, text: domainCalcText
        )
    } + [
        .forbidIdentifier(names: ["windowStart", "windowEnd", "timeIntervalSinceNow"], allowedPathPrefixes: domainCalcAllowed, text: domainCalcText),
    ]

    static let repositoryAllowed = [
        "Store/", "Repositories/", "App/Session.swift", "App/ParentodoApp.swift", "App/DeviceDataEraser.swift",
        "App/RescheduleCoordinator.swift", "App/FirestoreSyncRecoveryPolicy.swift",
    ]

    private static let repositoryText = RuleText(
        ruleID: "UI_NO_REPOSITORY",
        message: "reaches a repository from the UI layer, so the UI decides how data is read and written.",
        fix: "Call a Store service or a FamilyDataStore intent method instead; the UI receives the service or the store, never a repository. A baseline entry must never be added to get past this check."
    )

    private static let repositoryRules: [LayerRule] = [
        .forbidTypeReference(
            typeNames: [
                "AuthRepositoryProtocol", "UserRepositoryProtocol", "FamilyRepositoryProtocol", "TodoRepositoryProtocol",
                "GeoRepositoryProtocol", "AccountReauthenticating", "TodoServerMutationAPI", "TodoLifecycleAPIClient",
                "TodoSyncStorage", "UserRepository", "TodoRepository", "FamilyRepository", "AuthRepository",
                "GeoRepository", "FirebaseAnalyticsRepository", "TodoLifecycleAPIClientRepository",
                "FirestoreTodoSyncStorage", "TodoMutationTimestampRepository",
            ],
            allowedPathPrefixes: repositoryAllowed,
            text: repositoryText
        ),
        .forbidIdentifier(
            names: [
                "authRepository", "userRepository", "familyRepository", "todoRepository", "geoRepository",
                "familyRepo", "todoRepo", "userRepo",
            ],
            allowedPathPrefixes: repositoryAllowed,
            text: repositoryText
        ),
    ]
}
