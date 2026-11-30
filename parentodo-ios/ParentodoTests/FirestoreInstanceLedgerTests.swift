import Foundation
import Testing
@testable import Parentodo

/// Review acct-del-ios r5 F1: the real ledger FirestoreFactory uses. A cache clear that fails is reported, and its
/// instance is kept, so the next clear (the next sign-in of a different uid) tries that cache again.
@Suite("FirestoreInstanceLedger")
@MainActor
struct FirestoreInstanceLedgerTests {
    private final class Store {}
    private struct ClearFailure: Error {}

    @Test("a failed cache clear is reported, its instance kept and cleared by the next call")
    func failedClearIsReportedAndRetried() async {
        var clearFails = true
        var cleared: [ObjectIdentifier] = []
        let ledger = FirestoreInstanceLedger<Store>(end: { _ in }, clear: { store in
            if clearFails { throw ClearFailure() }
            cleared.append(ObjectIdentifier(store))
        })
        let store = ledger.instance(for: "parentodo-prod") { Store() }

        #expect(await ledger.endAndClearAll() == false, "a cache left on disk is not a success")
        #expect(ledger.live.isEmpty, "the ended instance is not handed out again")
        #expect(ledger.uncleared["parentodo-prod"] === store, "the cache that failed stays for the retry")

        clearFails = false
        #expect(await ledger.endAndClearAll() == true)
        #expect(cleared == [ObjectIdentifier(store)], "the retry clears the old instance's cache")
        #expect(ledger.uncleared.isEmpty)
    }

    @Test("a clear that succeeds forgets the instance; the next one is new")
    func successfulClearForgets() async {
        let ledger = FirestoreInstanceLedger<Store>(end: { _ in }, clear: { _ in })
        let first = ledger.instance(for: "db") { Store() }

        #expect(await ledger.endAndClearAll() == true)
        #expect(ledger.instance(for: "db") { Store() } !== first)
    }
}
