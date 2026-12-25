import Foundation
import Testing
@testable import ShaleCore

@Suite("Source search audit fixes")
struct SourceSearchAuditFixTests {
    @Test func pathologicalRegexTimesOutQuickly() {
        // `(a+)+$` backtracks exponentially when the run of a's is not at the end of the line.
        // The run is kept short on purpose: 20 a's cost ICU tens of milliseconds per failed
        // attempt, far past the 1 ms budget, yet the whole scan still ends in well under a
        // second even if Foundation only reports progress between match attempts (a longer
        // run would then hang the suite instead of failing it).
        let source = String(repeating: "a", count: 20) + "!"
        let clock = ContinuousClock()
        let started = clock.now
        let result = SourceSearch.search(
            source, for: .init("(a+)+$", regularExpression: true), timeout: .milliseconds(1)
        )
        let elapsed = clock.now - started

        #expect(result.status == .timedOut)
        #expect(result.ranges.isEmpty)
        #expect(!result.canReplace)
        #expect(result.replaceAll(with: "x") == nil)
        #expect(elapsed < .seconds(5))
    }

    @Test func expiredDeadlineDiscardsPartialMatches() {
        let result = SourceSearch.search("aaa", for: .init("a"), timeout: .zero)
        #expect(result.status == .timedOut)
        #expect(result.ranges.isEmpty)
        #expect(result.replaceMatch(at: 0, with: "b") == nil)
    }

    @Test func caseInsensitiveLiteralSearchIsUnchanged() {
        let result = SourceSearch.search("Alpha alpha ALPHA a.pha", for: .init("alpha"))
        #expect(result.status == .valid)
        #expect(result.ranges.map(\.location) == [0, 6, 12])
        #expect(result.canReplace)
    }

    @Test func regexSearchIsUnchanged() throws {
        let source = "id=12\nid=3"
        let result = SourceSearch.search(source, for: .init(#"id=(\d+)"#, regularExpression: true))
        #expect(result.status == .valid)
        #expect(result.ranges == [NSRange(location: 0, length: 5), NSRange(location: 6, length: 4)])
        let edit = try #require(result.replaceAll(with: "[$1]"))
        #expect(edit.replacement == "[12]\n[3]")
    }

    @Test func invalidRegexIsUnchanged() {
        let result = SourceSearch.search("abc", for: .init("(", regularExpression: true))
        guard case .invalidPattern = result.status else {
            Issue.record("Expected a regex pattern error")
            return
        }
        #expect(result.ranges.isEmpty)
    }

    @Test func explicitDefaultTimeoutMatchesImplicitCall() {
        let query = SourceSearch.Query("a.b", regularExpression: true)
        let implicit = SourceSearch.search("axb a.b", for: query)
        let explicit = SourceSearch.search("axb a.b", for: query, timeout: SourceSearch.defaultTimeout)
        #expect(implicit.status == .valid)
        #expect(implicit.ranges == explicit.ranges)
        #expect(SourceSearch.defaultTimeout == .seconds(2))
    }
}
