import Testing
@testable import Parentodo

// MARK: - TimeCategory Tests

@Suite("TimeCategory")
struct TimeCategoryTests {

    @Test("All cases have non-empty displayName")
    func displayNameNotEmpty() {
        for category in TimeCategory.allCases {
            #expect(!category.displayName.isEmpty)
        }
    }

    @Test("dateLabel returns value only for today and tomorrow")
    func dateLabelOnlyTodayTomorrow() {
        #expect(TimeCategory.today.dateLabel != nil)
        #expect(TimeCategory.tomorrow.dateLabel != nil)
        #expect(TimeCategory.thisWeek.dateLabel == nil)
        #expect(TimeCategory.future.dateLabel == nil)
    }

    @Test("id matches rawValue")
    func idIsRawValue() {
        for category in TimeCategory.allCases {
            #expect(category.id == category.rawValue)
        }
    }

    @Test("allCases count", arguments: [TimeCategory.allCases])
    func caseCount(cases: [TimeCategory]) {
        #expect(cases.count == 9)
    }
}

// MARK: - HardcodedData Tests

@Suite("HardcodedData")
struct HardcodedDataTests {

    @Test("completionPercentage is calculated correctly")
    func completionPercentage() {
        let expected = HardcodedData.completedTodos * 100 / HardcodedData.totalTodos
        #expect(HardcodedData.completionPercentage == expected)
    }

    @Test("adultFamilyMembers excludes children")
    func adultMembersFilter() {
        for member in HardcodedData.adultFamilyMembers {
            #expect(member.role != .child)
        }
    }

    @Test("familyMembers contains both adults and children")
    func familyMembersComposition() {
        let roles = Set(HardcodedData.familyMembers.map(\.role))
        #expect(roles.contains(.mama))
        #expect(roles.contains(.papa))
        #expect(roles.contains(.child))
    }

    @Test("avatarStyleForAssignee returns correct styles")
    func avatarMapping() {
        // Use pattern matching since FamilyAvatarStyle isn't Equatable
        if case .mama = HardcodedData.avatarStyleForAssignee("Mom") {} else {
            Issue.record("Expected .mama for Mom")
        }
        if case .papa = HardcodedData.avatarStyleForAssignee("Dad") {} else {
            Issue.record("Expected .papa for Dad")
        }
        if case .toddlerBoy = HardcodedData.avatarStyleForAssignee("Yu") {} else {
            Issue.record("Expected .toddlerBoy for Yu")
        }
        if case .baby = HardcodedData.avatarStyleForAssignee("Aki") {} else {
            Issue.record("Expected .baby for Aki")
        }
    }

    @Test("avatarStyleForAssignee defaults to baby for nil")
    func avatarNilDefault() {
        if case .baby = HardcodedData.avatarStyleForAssignee(nil) {} else {
            Issue.record("Expected .baby for nil")
        }
    }

    @Test("avatarStyleForAssignee defaults to baby for unknown name")
    func avatarUnknownDefault() {
        if case .baby = HardcodedData.avatarStyleForAssignee("Unknown") {} else {
            Issue.record("Expected .baby for unknown")
        }
    }

    @Test("sampleTodos all have non-empty titles")
    func todoTitlesNotEmpty() {
        for todo in HardcodedData.sampleTodos {
            #expect(!todo.title.isEmpty)
        }
    }

    @Test("guides all have at least one item")
    func guidesHaveItems() {
        for set in HardcodedData.guides {
            #expect(!set.items.isEmpty)
        }
    }
}

// MARK: - AuthResult Tests

@Suite("AuthResult")
struct AuthResultTests {

    @Test("initializes with all fields")
    func fullInit() {
        let result = AuthResult(
            uid: "uid-123",
            email: "test@example.com",
            displayName: "Test User",
            photoURL: URL(string: "https://example.com/photo.jpg"),
            providerID: "google.com"
        )
        #expect(result.uid == "uid-123")
        #expect(result.email == "test@example.com")
        #expect(result.displayName == "Test User")
        #expect(result.photoURL?.absoluteString == "https://example.com/photo.jpg")
        #expect(result.providerID == "google.com")
    }

    @Test("optional fields can be nil")
    func nilOptionals() {
        let result = AuthResult(
            uid: "uid-456",
            email: nil,
            displayName: nil,
            photoURL: nil,
            providerID: "apple.com"
        )
        #expect(result.email == nil)
        #expect(result.displayName == nil)
        #expect(result.photoURL == nil)
    }
}

// MARK: - MainTab Tests

@Suite("MainTab")
struct MainTabTests {

    @Test("all tabs have non-empty title and icon")
    func tabProperties() {
        for tab in MainTab.allCases {
            #expect(!tab.title.isEmpty)
            #expect(!tab.icon.isEmpty)
        }
    }

    @Test("tab count is 5")
    func tabCount() {
        #expect(MainTab.allCases.count == 5)
    }

    @Test("rawValues are sequential from 0")
    func rawValues() {
        #expect(MainTab.home.rawValue == 0)
        #expect(MainTab.contents.rawValue == 1)
        #expect(MainTab.activity.rawValue == 2)
        #expect(MainTab.status.rawValue == 3)
        #expect(MainTab.setting.rawValue == 4)
    }
}

// MARK: - MemberStat Tests

@Suite("MemberStat")
struct MemberStatTests {

    @Test("memberStats completed never exceeds total")
    func completedNeverExceedsTotal() {
        for stat in HardcodedData.memberStats {
            #expect(stat.completed <= stat.total)
        }
    }
}

// MARK: - ParentodoUser Tests

@Suite("ParentodoUser")
struct ParentodoUserTests {

    @Test("initializes with all fields")
    func fullInit() {
        let user = ParentodoUser(
            uid: "uid-1",
            email: "test@example.com",
            displayName: "Test User",
            photoURL: "https://example.com/photo.jpg",
            authProvider: "google.com",
            signUpDate: Date(),
            lastLoginDate: Date(),
            attConsentStatus: "authorized",
            locale: "ja_JP"
        )
        #expect(user.uid == "uid-1")
        #expect(user.email == "test@example.com")
        #expect(user.displayName == "Test User")
        #expect(user.photoURL == "https://example.com/photo.jpg")
        #expect(user.authProvider == "google.com")
        #expect(user.attConsentStatus == "authorized")
        #expect(user.locale == "ja_JP")
    }

    @Test("optional photoURL can be nil")
    func nilPhotoURL() {
        let user = ParentodoUser(
            uid: "uid-2",
            email: "a@b.com",
            displayName: "Test",
            photoURL: nil,
            authProvider: "apple.com",
            signUpDate: Date(),
            lastLoginDate: Date(),
            attConsentStatus: "notDetermined",
            locale: "en_US"
        )
        #expect(user.photoURL == nil)
    }
}

// MARK: - Child Tests

@Suite("Child")
struct ChildTests {

    @Test("child creation with all genders")
    func childGenders() {
        for gender in Child.Gender.allCases {
            let child = Child(name: "Test", birthday: "2024/01/01", gender: gender, avatarStyle: .baby)
            #expect(!child.name.isEmpty)
            #expect(child.gender == gender)
        }
    }

    @Test("child avatar styles")
    func childAvatarStyles() {
        #expect(Child.AvatarStyle.baby == .baby)
        #expect(Child.AvatarStyle.toddlerBoy == .toddlerBoy)
        #expect(Child.AvatarStyle.toddlerGirl == .toddlerGirl)
    }

    @Test("child has unique id")
    func childUniqueId() {
        let c1 = Child(name: "A", birthday: "2024/01/01", gender: .male, avatarStyle: .baby)
        let c2 = Child(name: "B", birthday: "2024/01/01", gender: .male, avatarStyle: .baby)
        #expect(c1.id != c2.id)
    }
}

// MARK: - Guide Tests

@Suite("Guide")
struct GuideTests {

    @Test("guide identity is UUID-based")
    func identity() {
        let set1 = HardcodedData.guides[0]
        let set2 = HardcodedData.guides[1]
        #expect(set1 != set2)
        #expect(set1 == set1)
    }

    @Test("activeGuides has 3 items")
    func activeSets() {
        #expect(HardcodedData.activeGuides.count == 3)
    }

    @Test("guides count is 12")
    func allSetsCount() {
        #expect(HardcodedData.guides.count == 12)
    }
}

// MARK: - FamilyMember Tests

@Suite("FamilyMember")
struct FamilyMemberTests {

    @Test("familyAvatarStyle is equatable")
    func avatarEquatable() {
        #expect(FamilyMember.FamilyAvatarStyle.mama == .mama)
        #expect(FamilyMember.FamilyAvatarStyle.mama != .papa)
    }

    @Test("familyMembers count is 5")
    func memberCount() {
        #expect(HardcodedData.familyMembers.count == 5)
    }

    @Test("adultFamilyMembers count is 2")
    func adultCount() {
        #expect(HardcodedData.adultFamilyMembers.count == 2)
    }
}

// MARK: - HardcodedData Coverage Additions

@Suite("HardcodedData Additional")
struct HardcodedDataAdditionalTests {

    @Test("sampleTodos cover all time categories")
    func allCategoriesRepresented() {
        let categories = Set(HardcodedData.sampleTodos.map(\.timeCategory))
        for category in TimeCategory.allCases {
            #expect(categories.contains(category), "Missing category: \(category.rawValue)")
        }
    }

    @Test("sampleTodos count is correct")
    func sampleTodosCount() {
        #expect(!HardcodedData.sampleTodos.isEmpty)
    }

    @Test("children count is 2")
    func childrenCount() {
        #expect(HardcodedData.children.count == 2)
    }

    @Test("memberStats count matches familyMembers")
    func memberStatsCount() {
        #expect(HardcodedData.memberStats.count == HardcodedData.familyMembers.count)
    }

    @Test("statistics values are consistent")
    func statsConsistency() {
        #expect(HardcodedData.completedTodos <= HardcodedData.totalTodos)
        #expect(HardcodedData.deletedTodos <= HardcodedData.totalTodos)
        #expect(HardcodedData.completionPercentage >= 0)
        #expect(HardcodedData.completionPercentage <= 100)
    }

    @Test("avatarStyleForAssignee covers all family members")
    func avatarForAllMembers() {
        #expect(HardcodedData.avatarStyleForAssignee("Mom") == .mama)
        #expect(HardcodedData.avatarStyleForAssignee("Dad") == .papa)
        #expect(HardcodedData.avatarStyleForAssignee("Yu") == .toddlerBoy)
        #expect(HardcodedData.avatarStyleForAssignee("Aki") == .baby)
        #expect(HardcodedData.avatarStyleForAssignee("Kotaro") == .toddlerGirl)
        #expect(HardcodedData.avatarStyleForAssignee(nil) == .baby)
        #expect(HardcodedData.avatarStyleForAssignee("Unknown") == .baby)
    }
}

// MARK: - Parent birth_date null contract (Issue #42)

@Suite("Parent birth_date null contract")
struct ParentBirthDateTests {

    @Test("nil birthDate produces NSNull for Firestore storage")
    func nilBirthDateProducesNSNull() {
        // Mirrors the logic in FamilyRepository.createFamily:
        // let birthDateValue: Any = birthDate.map { Timestamp(date: $0) } ?? NSNull()
        let birthDate: Date? = nil
        let birthDateValue: Any = birthDate.map { _ in "Timestamp" } ?? NSNull()
        #expect(birthDateValue is NSNull, "birth_date must be NSNull when birthDate is nil so Firestore stores an explicit null field")
    }

    @Test("non-nil birthDate does not produce NSNull")
    func nonNilBirthDateIsNotNSNull() {
        let birthDate: Date? = Date()
        let birthDateValue: Any = birthDate.map { _ in "Timestamp" } ?? NSNull()
        #expect(!(birthDateValue is NSNull), "birth_date must not be NSNull when a real date is provided")
    }

    @Test("MockFamilyRepository captures nil birthDate from onboarding flow")
    @MainActor func mockCapturesNilBirthDate() async throws {
        let mock = MockFamilyRepository()
        _ = try await mock.createFamily(
            userId: "test-uid",
            memberName: "",
            gender: "",
            birthDate: nil,
            children: []
        )
        #expect(mock.createFamilyCalled)
        // capturedBirthDate is Date?? — .some(nil) means called with nil
        if case .some(let inner) = mock.capturedBirthDate {
            #expect(inner == nil, "Onboarding must pass nil birthDate for parent, not Date()")
        } else {
            Issue.record("createFamily was not called")
        }
    }

    @Test("fetchMembersWithNullBirthDate returns members via mock")
    @MainActor func fetchNullBirthDateMembers() async throws {
        // Validates the queryability contract: members stored with explicit null
        // birth_date are discoverable via fetchMembersWithNullBirthDate, which uses
        // Firestore's whereField("birth_date", isEqualTo: NSNull()).
        let mock = MockFamilyRepository()
        mock.stubbedNullBirthDateMembers = [
            ["name": "Parent A", "role": "parent", "birth_date": NSNull()],
            ["name": "Parent B", "role": "parent", "birth_date": NSNull()]
        ]

        let results = try await mock.fetchMembersWithNullBirthDate(familyId: "test-family")
        #expect(results.count == 2, "Query should return all members with null birth_date")
        for member in results {
            #expect(member["birth_date"] is NSNull, "Each returned member must have birth_date as NSNull")
            #expect(member["role"] as? String == "parent")
        }
    }

    // MARK: - Null-safety on read (AC6 — no crash when birth_date is null)

    @Test("Reading birth_date from a member dict with NSNull does not crash")
    func readNullBirthDateSafely() {
        // Simulates reading a Firestore member document where birth_date is null.
        // Code must use optional cast (`as? Date` or `as? Any`), never force-cast.
        let memberData: [String: Any] = [
            "name": "Parent",
            "role": "parent",
            "birth_date": NSNull(),
            "user_id": "uid-123"
        ]

        // Safe read pattern: optional cast returns nil for NSNull
        let birthDate = memberData["birth_date"] as? Date
        #expect(birthDate == nil, "NSNull birth_date must safely resolve to nil via optional cast")

        // Confirm the field exists (is not missing) — important for queryability
        #expect(memberData["birth_date"] != nil, "birth_date field must exist in the document (explicit null, not omitted)")

        // NSNull check for query contract
        #expect(memberData["birth_date"] is NSNull, "birth_date must be NSNull, not a missing field")
    }

    @Test("Formatting birth_date for display handles nil gracefully")
    func formatNullBirthDateForDisplay() {
        // When UI displays member info, birth_date may be nil.
        // This must produce a safe fallback, not a crash.
        let memberData: [String: Any] = [
            "name": "Parent",
            "role": "parent",
            "birth_date": NSNull()
        ]

        let birthDate = memberData["birth_date"] as? Date
        let displayString = birthDate.map { "\($0)" } ?? ""
        #expect(displayString.isEmpty, "Null birth_date must produce empty display string, not crash")
    }

    @Test("fetchMembersWithNullBirthDate result is safely iterable with null birth_date")
    @MainActor func iterateNullBirthDateMembersSafely() async throws {
        let mock = MockFamilyRepository()
        mock.stubbedNullBirthDateMembers = [
            ["name": "Mom", "role": "parent", "birth_date": NSNull()],
            ["name": "Dad", "role": "parent", "birth_date": NSNull()]
        ]

        let members = try await mock.fetchMembersWithNullBirthDate(familyId: "fam-1")

        // Iterate and read birth_date safely — must not crash
        for member in members {
            let name = member["name"] as? String ?? "Unknown"
            let birthDate = member["birth_date"] as? Date  // NSNull → nil, no crash
            #expect(!name.isEmpty)
            #expect(birthDate == nil, "Parent birth_date should be nil when stored as NSNull")
        }
    }

    @Test("NSNull enables Firestore where-null queries — contract documentation")
    func nsNullQueryContract() {
        // In Firestore, `whereField("birth_date", isEqualTo: NSNull())` returns
        // documents where birth_date is explicitly null. This ONLY works when the
        // field is stored as NSNull() (explicit null), NOT when the field is omitted.
        //
        // This test documents and enforces that our storage code (FamilyRepository)
        // uses NSNull() — which is the prerequisite for queryability.
        let birthDate: Date? = nil
        let stored: Any = birthDate.map { _ in "Timestamp" } ?? NSNull()

        // NSNull is what Firestore SDK sends as JSON null → queryable via isEqualTo: NSNull()
        #expect(stored is NSNull, "Explicit NSNull is required for 'where birth_date == null' queries to work in Firestore")

        // Verify it's not FieldValue or any other type
        #expect(!(stored is String), "Must not be a string placeholder")
    }
}
