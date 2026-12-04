import XCTest
@testable import architecture_check

final class RatchetBaselineTests: XCTestCase {
    private let sources = "/repo/Sources"
    private let baselinePath = "/repo/scripts/verify/arch-ratchet-baseline.json"

    private func site(_ file: String, _ ruleID: String = "NO_RAW_NOW", line: Int = 1) -> Violation {
        Violation(file: "\(sources)/\(file)", line: line, column: 1, ruleID: ruleID, message: "m", fix: "f")
    }

    private func apply(
        _ json: String, _ found: [Violation], missing: Set<String> = [],
        ratchetable: Set<String> = ["NO_RAW_NOW"]
    ) throws -> [Violation] {
        let baseline = try RatchetBaseline.parse(Data(json.utf8))
        let checker = ArchitectureChecker(sourcesDir: sources)
        return baseline.apply(
            to: found,
            relativePath: checker.relativePath(of:),
            ratchetable: ratchetable,
            baselinePath: baselinePath,
            fileExists: { !missing.contains($0) }
        )
    }

    private let oneEntry = #"{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 2, "reason": "old"}}}}"#

    func testRecordedSitesPass() throws {
        let result = try apply(oneEntry, [site("Models/A.swift", line: 1), site("Models/A.swift", line: 2)])
        XCTAssertTrue(result.isEmpty)
    }

    func testOneMoreSiteFailsAndListsEverySite() throws {
        let found = [1, 2, 3].map { site("Models/A.swift", line: $0) }
        let result = try apply(oneEntry, found)
        XCTAssertEqual(count("NO_RAW_NOW", in: result), 3)
        XCTAssertEqual(count("ARCH_RATCHET_GREW", in: result), 1)
    }

    func testFewerSitesFailUntilTheCountIsLowered() throws {
        let result = try apply(oneEntry, [site("Models/A.swift")])
        let stale = result.filter { $0.ruleID == "ARCH_RATCHET_STALE" }
        XCTAssertEqual(stale.count, 1)
        XCTAssertTrue(stale[0].fix.contains("count to 1"), stale[0].fix)
    }

    func testNoSitesLeftAsksToDeleteTheEntry() throws {
        let result = try apply(oneEntry, [])
        XCTAssertTrue(result.first?.fix.contains("delete the entry") == true)
    }

    // Renaming a baselined file used to print "Good: you removed some" for the old path.
    func testRenamedFileAsksToMoveTheEntry() throws {
        let renamed = [site("Models/Renamed.swift"), site("Models/Renamed.swift", line: 2)]
        let result = try apply(oneEntry, renamed, missing: ["Models/A.swift"])
        let stale = result.filter { $0.ruleID == "ARCH_RATCHET_STALE" }
        XCTAssertEqual(stale.count, 1)
        XCTAssertTrue(stale[0].message.contains("Models/A.swift is gone"), stale[0].message)
        XCTAssertTrue(stale[0].fix.contains("move this entry to the new path"), stale[0].fix)
        XCTAssertEqual(count("NO_RAW_NOW", in: result), 2)
    }

    func testFileWithoutEntryFails() throws {
        let result = try apply(oneEntry, [site("Models/A.swift"), site("Models/A.swift"), site("Models/B.swift")])
        XCTAssertEqual(result.map(\.file), ["\(sources)/Models/B.swift"])
    }

    func testEntryNeedsAReason() throws {
        let json = #"{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 1, "reason": " "}}}}"#
        let result = try apply(json, [site("Models/A.swift")])
        XCTAssertEqual(result.map(\.ruleID), ["ARCH_RATCHET_NO_REASON"])
    }

    func testHardRuleCannotBeBaselined() throws {
        let json = #"{"rules": {"VIEW_NO_FIREBASE": {"Views/A.swift": {"count": 1, "reason": "x"}}}}"#
        let result = try apply(json, [site("Views/A.swift", "VIEW_NO_FIREBASE")])
        XCTAssertEqual(Set(result.map(\.ruleID)), ["VIEW_NO_FIREBASE", "ARCH_RATCHET_RULE_NOT_RATCHETED"])
    }

    // S3d: UI_NO_REPOSITORY has no baseline left, so it is a hard ban and cannot be ratcheted again.
    func testUIRepositoryRuleIsAHardBan() throws {
        let json = #"{"rules": {"UI_NO_REPOSITORY": {"Views/A.swift": {"count": 1, "reason": "x"}}}}"#
        let result = try apply(
            json, [site("Views/A.swift", "UI_NO_REPOSITORY")], ratchetable: LayerConfig.ratchetedRuleIDs
        )
        XCTAssertEqual(Set(result.map(\.ruleID)), ["UI_NO_REPOSITORY", "ARCH_RATCHET_RULE_NOT_RATCHETED"])
    }

    // S5: UI_NO_GUIDE_STATE has no baseline left, so it is a hard ban and cannot be ratcheted again.
    func testGuideStateRuleIsAHardBan() throws {
        let json = #"{"rules": {"UI_NO_GUIDE_STATE": {"Views/A.swift": {"count": 1, "reason": "x"}}}}"#
        let result = try apply(
            json, [site("Views/A.swift", "UI_NO_GUIDE_STATE")], ratchetable: LayerConfig.ratchetedRuleIDs
        )
        XCTAssertEqual(Set(result.map(\.ruleID)), ["UI_NO_GUIDE_STATE", "ARCH_RATCHET_RULE_NOT_RATCHETED"])
    }

    // S5: UI_NO_DOMAIN_CALC has no baseline left, so it is a hard ban and cannot be ratcheted again.
    func testDomainCalcRuleIsAHardBan() throws {
        let json = #"{"rules": {"UI_NO_DOMAIN_CALC": {"Views/A.swift": {"count": 1, "reason": "x"}}}}"#
        let result = try apply(
            json, [site("Views/A.swift", "UI_NO_DOMAIN_CALC")], ratchetable: LayerConfig.ratchetedRuleIDs
        )
        XCTAssertEqual(Set(result.map(\.ruleID)), ["UI_NO_DOMAIN_CALC", "ARCH_RATCHET_RULE_NOT_RATCHETED"])
    }

    func testCheckedInBaselineOnlyNamesRatchetedRules() throws {
        let url = URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../../../scripts/verify/arch-ratchet-baseline.json")
            .standardizedFileURL
        let baseline = try RatchetBaseline.load(path: url.path)
        XCTAssertTrue(Set(baseline.rules.keys).isSubset(of: LayerConfig.ratchetedRuleIDs))
    }

    // Review r5 probe: the head lists Models/A.swift twice, count 2 then 1. JSONDecoder kept the
    // first entry and the raise check the last one, so a raised count passed both.
    private let duplicateEntry = #"{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 2, "reason": "old"}, "Models/A.swift": {"count": 1, "reason": "old"}}}}"#

    private func load(_ json: String) throws -> RatchetBaseline {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try Data(json.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try RatchetBaseline.load(path: url.path)
    }

    func testFileListedTwiceInOneRuleIsRefused() {
        XCTAssertThrowsError(try load(duplicateEntry)) { error in
            let text = "\(error)"
            XCTAssertTrue(text.contains(#"rules.NO_RAW_NOW lists "Models/A.swift" twice"#), text)
        }
    }

    func testDuplicateSpelledWithAnEscapeIsRefused() {
        let json = #"{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 1, "reason": "a"}, "Models/\u0041.swift": {"count": 1, "reason": "b"}}}}"#
        XCTAssertThrowsError(try load(json))
    }

    func testDuplicateCountInsideAnEntryIsRefused() {
        let json = #"{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 2, "count": 1, "reason": "a"}}}}"#
        XCTAssertThrowsError(try load(json))
    }

    func testSameFileUnderTwoRulesIsAccepted() throws {
        let json = #"{"rules": {"NO_RAW_NOW": {"Models/A.swift": {"count": 1, "reason": "a"}}, "NO_AMBIENT_CALENDAR": {"Models/A.swift": {"count": 1, "reason": "b"}}}}"#
        XCTAssertEqual(try load(json).rules.count, 2)
    }
}
