import Foundation
import Testing
@testable import ShaleCore

@Suite("Own-write ledger")
struct OwnWriteLedgerTests {
    private let document = UUID()

    @Test("A recorded write is recognised once")
    func vouchesOnce() {
        let ledger = OwnWriteLedger()
        ledger.record(Data("v1".utf8), for: document)

        #expect(ledger.consume(Data("v1".utf8), for: document))
        #expect(!ledger.consume(Data("v1".utf8), for: document))
    }

    @Test("Seeing a write drops the older ones, so putting an old version back is an outside change")
    func olderWritesExpire() {
        let ledger = OwnWriteLedger()
        ledger.record(Data("v1".utf8), for: document)
        ledger.record(Data("v2".utf8), for: document)
        ledger.record(Data("v3".utf8), for: document)

        #expect(ledger.consume(Data("v2".utf8), for: document))
        #expect(!ledger.consume(Data("v1".utf8), for: document))
        #expect(ledger.consume(Data("v3".utf8), for: document))
    }

    @Test("Unknown bytes and other documents are not vouched for")
    func isolation() {
        let ledger = OwnWriteLedger()
        ledger.record(Data("mine".utf8), for: document)

        #expect(!ledger.consume(Data("theirs".utf8), for: document))
        #expect(!ledger.consume(Data("mine".utf8), for: UUID()))
        ledger.forget(document)
        #expect(!ledger.consume(Data("mine".utf8), for: document))
    }

    @Test("Only the newest writes are kept")
    func bounded() {
        let ledger = OwnWriteLedger()
        for number in 0...OwnWriteLedger.limit {
            ledger.record(Data("v\(number)".utf8), for: document)
        }

        #expect(!ledger.consume(Data("v0".utf8), for: document))
        #expect(ledger.consume(Data("v1".utf8), for: document))
    }

    @Test("Consuming the final recorded write cleans up and permits fresh recording")
    func consumesFinalAndReRecords() {
        let ledger = OwnWriteLedger()
        ledger.record(Data("alpha".utf8), for: document)
        #expect(ledger.consume(Data("alpha".utf8), for: document))
        #expect(!ledger.consume(Data("alpha".utf8), for: document))

        ledger.record(Data("beta".utf8), for: document)
        #expect(ledger.consume(Data("beta".utf8), for: document))
    }
}
