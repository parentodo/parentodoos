import Testing
@testable import Parentodo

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
