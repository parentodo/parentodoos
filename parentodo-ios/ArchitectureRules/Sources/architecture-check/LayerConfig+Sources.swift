// =============================================================================
// LayerConfig+Sources.swift — rules for every file below Parentodo/Sources/
// =============================================================================
//
// Rule ids listed in `ratchetedRuleIDs` may keep the sites that existed when the
// rule arrived: scripts/verify/arch-ratchet-baseline.json holds a count and a
// reason per file, and the checker fails when a count grows or shrinks. Every
// other rule has no baseline.
// =============================================================================

extension LayerConfig {
    static let ratchetedRuleIDs: Set<String> = [
        "NO_AMBIENT_CALENDAR", "NO_RAW_NOW", "NO_NOW_FALLBACK", "ONE_GREGORIAN_FACTORY",
        "NO_TRY_OPTIONAL_CODEC", "VIEW_NO_SWALLOWED_ASYNC_ERROR", "NO_RAW_ERROR_TEXT",
        "CONCURRENCY_ESCAPE_HATCH",
    ]

    /// The only file that may read the device clock and calendar.
    static let clockSeamFiles = ["App/AppClock+Device.swift"]

    static let appSources = LayerConfig(
        name: "Sources",
        subdirectory: "",
        rules: [
            .forbidMemberReference(
                baseName: nil,
                memberName: "setData",
                allowedPathPrefixes: [
                    "Repositories/FamilyCreation.swift",                          // the family, its Members, the users link
                    "Repositories/FirestoreTodoSyncStorage.swift",                // the TodoSyncTransaction adapter
                    "Repositories/TodoRepositoryGuidesOperation+Feature.swift",   // Guide add: subscription and Todos
                    "Repositories/TodoRepositoryOperationTransactions.swift",     // custom Todo drain
                    "Repositories/UserRepository.swift"                           // users/{uid}
                ],
                text: RuleText(
                    ruleID: "FIRESTORE_SET_DATA_ONLY_IN_WRITERS",
                    message: "writes a whole Firestore document outside the named writer files. A Todo create here would skip the created_by_member_id builders (account deletion OQ2).",
                    fix: "Write through the owning repository. If this is a new document writer, add the file to this list with what it writes; a new Todo create must use CustomTodoDocumentPlan.values or TodoRepository.guideTodoDocumentData."
                )
            ),
            .requireDictionaryKey(
                whenKeys: ["window_start", "created_at"],
                requiredKey: "created_by_member_id",
                text: RuleText(
                    ruleID: "TODO_CREATE_RECORDS_CREATOR",
                    message: "A new Todo document must record the Member that created it (account deletion OQ2, owner 2026-11-25), so a later step can find the Todos a parent made.",
                    fix: "Add \"created_by_member_id\": the acting parent's Member id (the operation's actorMemberId), or NSNull() with a comment when no parent acts. See CustomTodoDocumentPlan.values and TodoRepository.guideTodoDocumentData."
                )
            ),
            .forbidSwiftLintSuppression(
                ruleID: "SOURCE_NO_SWIFTLINT_SUPPRESSION",
                message: "SwiftLint suppression directives are forbidden in app Sources.",
                fix: "Remove the swiftlint:disable, swiftlint:enable, swiftlint:disable:this, or swiftlint:disable:next comment. Fix the reported code or make the architecture rule more precise instead."
            ),
            .forbidAmbientTime(
                seamFiles: clockSeamFiles,
                calendar: RuleText(
                    ruleID: "NO_AMBIENT_CALENDAR",
                    message: "reads the device calendar or time zone directly, so a test cannot pin it and a time zone change is missed.",
                    fix: "In a View (also a DesignSystem view): add '@Environment(\\.appClock) var clock' and read clock.calendar() where the value is used. Elsewhere: add a 'clock: AppClock' parameter with no default value and read clock.calendar(); the caller passes its own clock, and only App/ creates AppClock.device. For Gregorian date math use Calendar.gregorian(matching: clock.calendar())."
                ),
                now: RuleText(
                    ruleID: "NO_RAW_NOW",
                    message: "reads the current time directly, so a test cannot pin today.",
                    fix: "In a View (also a DesignSystem view): add '@Environment(\\.appClock) var clock' and call clock.now() in body or in the action that needs it. A @State initializer cannot read the environment: start it at nil or a fixed date and set it from clock.now() in the action that shows it (see ChildProfileView.prepareDatePicker). In a #Preview use a fixed Date(timeIntervalSince1970: 1_767_225_600). Elsewhere: add a 'clock: AppClock' parameter with no default value and call clock.now(); only App/ creates AppClock.device, and a test passes AppClock(now: { fixedDate }, calendar: { calendar })."
                ),
                fallback: RuleText(
                    ruleID: "NO_NOW_FALLBACK",
                    message: "turns missing data into today, which hides the missing value and stores a wrong date.",
                    fix: "Handle the nil case: return nil, throw, or show an empty state. If today is really the right value, take it from an injected AppClock (clock.now())."
                )
            ),
            .forbidInitializerLabel(
                typeName: "Calendar",
                label: "identifier",
                allowedFiles: ["Models/Calendar+Gregorian.swift"],
                text: RuleText(
                    ruleID: "ONE_GREGORIAN_FACTORY",
                    message: "builds its own calendar. Calendars built in many places drift apart (time zone, first weekday, locale).",
                    fix: "Use Calendar.gregorian(matching: deviceCalendar). If you need another fixed calendar (for example UTC for stored date strings), add one named factory to Models/Calendar+Gregorian.swift and call it."
                )
            ),
            .forbidMemberReference(
                baseName: "AppClock",
                memberName: "device",
                allowedPathPrefixes: ["App/"],
                text: RuleText(
                    ruleID: "CLOCK_DEVICE_ONLY_IN_APP",
                    message: "is the device clock again, only hidden behind a name.",
                    fix: "Take 'clock: AppClock' as a parameter and let the caller pass it. Only App/ creates AppClock.device."
                )
            ),
            .forbidSilentTry(
                calleeNames: ["encode", "decode", "jsonObject", "data", "write", "setData", "updateData", "commit"],
                text: RuleText(
                    ruleID: "NO_TRY_OPTIONAL_CODEC",
                    message: "drops the error, so a failed encode, decode or write loses data with no trace.",
                    fix: "Use do/catch. In the catch, call CrashLogger.record(DiagnosticEvent(domain:code:message:)) with no field values, then return or throw a typed error the caller handles."
                )
            ),
            .forbidConcurrencyEscapeHatch(
                text: RuleText(
                    ruleID: "CONCURRENCY_ESCAPE_HATCH",
                    message: "hides isolation from the compiler, so a data race still compiles.",
                    fix: "Make the type a struct or a final class with only let properties, mark it @MainActor, or guard its state with OSAllocatedUnfairLock. Do not add a baseline entry to get past this check."
                )
            ),
            .forbidFoundationMonthMath(
                helperFile: "Models/CivilMonthMath.swift",
                helperFunctions: ["civilDate", "addingCivilMonths"],
                allowedExtensions: [
                    AllowedDateExtension(
                        file: "Models/Calendar+Gregorian.swift",
                        type: "Calendar",
                        members: ["gregorian", "gregorianMonthName"],
                        reason: "builds a Gregorian calendar from the device's settings and names a month; moves no date"
                    ),
                    AllowedDateExtension(
                        file: "Models/DataModelSchedulePolicy.swift",
                        type: "DateComponents",
                        members: [
                            "todoSchedulingComponentNames", "unsupportedTodoSchedulingComponents",
                            "unsupportedTodoSchedulingFields", "usesOnlyTodoSchedulingFields", "addingTodoSchedulingFields",
                            "applyingAsSingleTodoOffset", "combined",
                        ],
                        reason: "the Todo offset fields; a date moves only through civilDate. It stays in this file because the F-6 lanes edit it"
                    ),
                    AllowedDateExtension(
                        file: "Models/ScheduleResolver.swift",
                        type: "Calendar",
                        members: ["civilNoon"],
                        reason: "sets the hour to noon; moves no month or year"
                    ),
                ],
                text: RuleText(
                    ruleID: "CIVIL_MONTH_MATH",
                    message: "adds months or years with Foundation, or with a unit or components this check cannot see. Foundation clamps Feb 29 twice and rolls DateComponents over, so the date can differ from the server's (functions/src/lifecycle-dates.js addCalendarComponents).",
                    fix: "Call Calendar.civilDate(byAdding:to:) or Calendar.addingCivilMonths(_:to:) from Models/CivilMonthMath.swift. For days or weeks write the unit itself, as in date(byAdding: .day, value: n, to: date). To build a date from parts, compute the month with addingCivilMonths and read year and month back with dateComponents."
                )
            ),
            .requireKebabCaseAccessibilityIdentifier(
                text: RuleText(
                    ruleID: "ACCESSIBILITY_ID_KEBAB_CASE",
                    message: "UI tests look up ids written in lowercase kebab-case.",
                    fix: "Write the id as lowercase words and digits joined by '-', for example \"setting-member-archive\". Interpolated values such as \"todo-row-\\(id)\" are fine."
                )
            ),
        ]
    )

    /// Shown-to-parent error text; applied to Views/ and ViewModels/.
    static let rawErrorText = LayerRule.forbidMemberReference(
        baseName: nil,
        memberName: "localizedDescription",
        allowedPathPrefixes: [],
        text: RuleText(
            ruleID: "NO_RAW_ERROR_TEXT",
            message: "shows system error text to a parent; it is often English and technical.",
            fix: "Map the error to a localized message (a switch over the error type that returns String(localized:)) and show that. Log the raw error with CrashLogger.record, not on screen."
        )
    )

    static let viewDriftRules: [LayerRule] = [
        rawErrorText,
        .forbidTryOptionalAwait(
            exemptCalleeNames: ["sleep"],
            text: RuleText(
                ruleID: "VIEW_NO_SWALLOWED_ASYNC_ERROR",
                message: "drops the error of async work started from a View, so the parent sees nothing happen.",
                fix: "Move the call into a ViewModel method that catches the error and sets a message the View shows. 'try? await Task.sleep' is allowed."
            )
        ),
        .forbidAssignmentThrough(
            receiverNames: ["store", "familyDataStore", "dataStore"],
            text: RuleText(
                ruleID: "VIEW_NO_STORE_MUTATION",
                message: "a View writes FamilyDataStore directly, so the rule for this change lives in the View.",
                fix: "Add an intent method to the screen ViewModel (or to FamilyDataStore) that makes this change, and call that method from the View."
            )
        ),
    ]

    static let viewModelDriftRules: [LayerRule] = [
        rawErrorText,
        .forbidInstantiationOfSuffix(
            suffix: "ViewModel",
            text: RuleText(
                ruleID: "VIEWMODEL_NO_VIEWMODEL_INSTANTIATION",
                message: "a ViewModel builds another ViewModel, so they share hidden state and cannot be tested apart.",
                fix: "Build the ViewModel in the parent View or in App/ and pass it in. Put shared state in a separate @Observable model or a value type."
            )
        ),
    ]
}
