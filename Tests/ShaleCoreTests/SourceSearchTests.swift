import Foundation
import Testing
@testable import ShaleCore

@Suite("Source search")
struct SourceSearchTests {
    @Test func literalMetacharactersAndIndependentOptions() {
        let source = "A.B a.b axb AXB"
        #expect(SourceSearch.search(source, for: .init("a.b")).ranges.map(\.location) == [0, 4])
        #expect(SourceSearch.search(source, for: .init("a.b", caseSensitive: true)).ranges.map(\.location) == [4])
        #expect(SourceSearch.search(source, for: .init("a.b", regularExpression: true)).ranges.map(\.location)
            == [0, 4, 8, 12])
        #expect(SourceSearch.search(source, for: .init("a.b", caseSensitive: true, regularExpression: true))
            .ranges.map(\.location) == [4, 8])
    }

    @Test func emptyMissingAndInvalidQueries() {
        let empty = SourceSearch.search("abc", for: .init("", regularExpression: true))
        #expect(empty.status == .emptyQuery)
        #expect(empty.error == .emptyQuery)
        #expect(empty.ranges.isEmpty)
        #expect(empty.replaceAll(with: "x") == nil)

        let missing = SourceSearch.search("abc", for: .init("z"))
        #expect(missing.status == .valid)
        #expect(missing.error == nil)
        #expect(missing.ranges.isEmpty)
        #expect(missing.replaceAll(with: "x") == nil)

        let invalid = SourceSearch.search("abc", for: .init("(", regularExpression: true))
        guard case let .invalidPattern(message) = invalid.status else {
            Issue.record("Expected a regex pattern error")
            return
        }
        #expect(!message.isEmpty)
        #expect(invalid.ranges.isEmpty)
        #expect(invalid.replaceMatch(at: 0, with: "x") == nil)
    }

    @Test func zeroWidthEOFMixedWithRegularMatches() {
        let result = SourceSearch.search("a😀", for: .init(#"a|\z"#, regularExpression: true))
        #expect(result.ranges == [NSRange(location: 0, length: 1), NSRange(location: 3, length: 0)])
        #expect(result.hasZeroWidthMatches)
        #expect(!result.canReplace)
        #expect(result.replaceMatch(at: 0, with: "x") == nil)
        #expect(result.replaceAll(with: "x") == nil)

        let emptySource = SourceSearch.search("", for: .init(#"\z"#, regularExpression: true))
        #expect(emptySource.ranges == [NSRange(location: 0, length: 0)])
        #expect(!emptySource.canReplace)
    }

    @Test func unicodeBoundariesAndExactSnapshot() throws {
        let source = "😀e\u{301}\n😀é"
        let stamp = SourceSearch.search(source, for: .init("😀"))
        #expect(stamp.ranges == [NSRange(location: 0, length: 2), NSRange(location: 5, length: 2)])
        #expect(stamp.matchesSource(source))
        #expect(!stamp.matchesSource(source.precomposedStringWithCanonicalMapping))
        #expect(!stamp.matchesSource("😀e\u{301}\n😀x"))
        #expect(SourceSearch.Query("é") != SourceSearch.Query("e\u{301}"))

        let mark = SourceSearch.search(source, for: .init("\u{301}"))
        #expect(mark.ranges == [NSRange(location: 3, length: 1)])
        let edit = try #require(mark.replaceMatch(at: 0, with: "\u{300}"))
        let updated = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        #expect(updated.utf16.elementsEqual("😀e\u{300}\n😀é".utf16))
    }

    @Test func regexCapturesUseOriginalMultilineSnapshot() throws {
        let source = "before\nid=12\nid=3\nend"
        let result = SourceSearch.search(source, for: .init(#"(?m)^id=(\d+)$"#, regularExpression: true))
        #expect(result.canReplace)
        #expect(result.replaceMatch(at: -1, with: "none") == nil)
        #expect(result.replaceMatch(at: 2, with: "none") == nil)

        let single = try #require(result.replaceMatch(at: 1, with: "[$1]"))
        #expect(single.range == NSRange(location: 13, length: 4))
        #expect(single.replacement == "[3]")

        let all = try #require(result.replaceAll(with: "[$1]"))
        #expect(all.range == NSRange(location: 7, length: 10))
        #expect(all.replacement == "[12]\n[3]")
        #expect((source as NSString).replacingCharacters(in: all.range, with: all.replacement)
            == "before\n[12]\n[3]\nend")

        let lookahead = SourceSearch.search("ab", for: .init("a(?=(b))", regularExpression: true))
        let edit = try #require(lookahead.replaceAll(with: "$1"))
        #expect(edit.range == NSRange(location: 0, length: 1))
        #expect(edit.replacement == "b")
    }

    @Test func replacementEscapingAndNonOverlappingRanges() throws {
        let replacement = #"$1\path"#
        let literal = SourceSearch.search("aaaaa", for: .init("aa"))
        #expect(literal.ranges == [NSRange(location: 0, length: 2), NSRange(location: 2, length: 2)])
        let literalEdit = try #require(literal.replaceAll(with: replacement))
        #expect(literalEdit.range == NSRange(location: 0, length: 4))
        #expect(literalEdit.replacement == replacement + replacement)

        let regex = SourceSearch.search("aa-aa", for: .init("(aa)", regularExpression: true))
        let regexEdit = try #require(regex.replaceAll(with: replacement, mode: .literal))
        #expect(regexEdit.replacement == replacement + "-" + replacement)
        let templateEdit = try #require(regex.replaceMatch(at: 0, with: #"\$1\\$1"#))
        #expect(templateEdit.replacement == #"$1\aa"#)
    }

    @Test func unchangedUTF16EditsAreSkipped() throws {
        let source = "é e\u{301}"
        let result = SourceSearch.search(source, for: .init("(é|e\u{301})", regularExpression: true))
        #expect(result.ranges.count == 2)
        #expect(result.replaceMatch(at: 0, with: "$1") == nil)
        #expect(result.replaceAll(with: "$1") == nil)

        let edit = try #require(result.replaceAll(with: "é"))
        #expect(edit.replacement.utf16.elementsEqual("é é".utf16))
        #expect(!edit.replacement.utf16.elementsEqual(source.utf16))
    }

    @Test func searchOptionsAndQueryHashableSemantics() {
        let defaults = SourceSearchOptions.default
        #expect(!defaults.caseSensitive)
        #expect(!defaults.wholeWord)
        #expect(!defaults.regularExpression)
        #expect(defaults.wrapAround)

        let opts = SourceSearch.Options(
            caseSensitive: true,
            wholeWord: true,
            regularExpression: true,
            wrapAround: false
        )
        let fromOptions = SourceSearch.Query("token", options: opts)
        let fromFlags = SourceSearch.Query(
            "token",
            caseSensitive: true,
            regularExpression: true,
            wholeWord: true,
            wrapAround: false
        )
        #expect(fromOptions == fromFlags)
        #expect(fromOptions.options == opts)
        #expect(fromOptions.wholeWord)
        #expect(!fromOptions.wrapAround)

        let distinctUnicodeQueries: Set<SourceSearch.Query> = [
            SourceSearch.Query("é"),
            SourceSearch.Query("e\u{301}")
        ]
        #expect(distinctUnicodeQueries.count == 2)

        let direct = SourceSearch.search("foo bar foo", for: "foo", options: SourceSearchOptions(wholeWord: true))
        let viaQuery = SourceSearch.search("foo bar foo", for: .init("foo", wholeWord: true))
        #expect(direct.ranges == viaQuery.ranges)
        #expect(direct.count == 2)
        #expect(!direct.isEmpty)
    }

    @Test func wholeWordMatchingForLiteralsRegexAndCombiningMarks() {
        let source = "foo foobar _foo foo_ (foo) foo-bar FOO"
        let insensitive = SourceSearch.search(source, for: .init("foo", wholeWord: true))
        #expect(insensitive.status == .valid)
        #expect(insensitive.ranges == [
            NSRange(location: 0, length: 3),
            NSRange(location: 22, length: 3),
            NSRange(location: 27, length: 3),
            NSRange(location: 35, length: 3)
        ])

        let sensitive = SourceSearch.search(source, for: .init("foo", caseSensitive: true, wholeWord: true))
        #expect(sensitive.ranges == [
            NSRange(location: 0, length: 3),
            NSRange(location: 22, length: 3),
            NSRange(location: 27, length: 3)
        ])

        // Non-word boundary characters such as '+' still match standalone tokens without failing `\b`.
        let cpp = SourceSearch.search("C++ is fast, C++20 and AC++", for: .init("C++", wholeWord: true))
        #expect(cpp.ranges == [NSRange(location: 0, length: 3)])

        // Regex alternation backtracks when the shorter branch hits a word continuation.
        let alternation = SourceSearch.search(
            "foobar foo",
            for: .init("foo|foobar", regularExpression: true, wholeWord: true)
        )
        #expect(alternation.ranges == [
            NSRange(location: 0, length: 6),
            NSRange(location: 7, length: 3)
        ])

        // Patterns with `(?x)` trailing comments fall back to post-match word-boundary filtering.
        let extendedComment = SourceSearch.search(
            "foobar foo",
            for: .init("(?x)foo # trailing comment", regularExpression: true, wholeWord: true)
        )
        #expect(extendedComment.status == .valid)
        #expect(extendedComment.ranges == [NSRange(location: 7, length: 3)])

        // Combining marks extend the preceding letter so "cafe" does not match inside NFD "cafe\u{301}".
        let combining = SourceSearch.search("cafe cafe\u{301} café", for: .init("cafe", wholeWord: true))
        #expect(combining.ranges == [NSRange(location: 0, length: 4)])
    }

    @Test func regexCaptureGroupTemplatesAndEscapes() throws {
        let source = "user=alice:42 user=bob:7"
        let result = SourceSearch.search(
            source,
            for: .init(#"user=([a-z]+):(\d+)"#, regularExpression: true, wholeWord: true)
        )
        #expect(result.status == .valid)
        #expect(result.ranges == [
            NSRange(location: 0, length: 13),
            NSRange(location: 14, length: 10)
        ])
        #expect(result.captureStrings(forMatchAt: 0) == ["user=alice:42", "alice", "42"])
        #expect(result.captureStrings(forMatchAt: 1) == ["user=bob:7", "bob", "7"])
        #expect(result.captureStrings(forMatchAt: 2).isEmpty)
        #expect(result.captureRanges(forMatchAt: 0).count == 3)

        #expect(result.replacementPreview(forMatchAt: 0, with: "$0 -> $1 (#$2)") == "user=alice:42 -> alice (#42)")
        #expect(result.replacementPreview(forMatchAt: 0, with: #"\$0=\$1,\$2=$2\\$1"#) == #"$0=$1,$2=42\alice"#)
        #expect(result.replacementPreview(forMatchAt: 0, with: "$0/$1/$2", mode: .literal) == "$0/$1/$2")
        #expect(result.replacementPreview(forMatchAt: -1, with: "$1") == nil)

        let edit = try #require(result.replaceAll(with: #"$1:\$2=$2 ($0)"#))
        #expect(edit.applying(to: source) == "alice:$2=42 (user=alice:42) bob:$2=7 (user=bob:7)")

        // Unmatched optional capture groups expand safely to empty strings and report nil captures.
        let optionalSource = "foo foo-bar"
        let optional = SourceSearch.search(
            optionalSource,
            for: .init(#"(foo)(?:-(\w+))?"#, regularExpression: true)
        )
        #expect(optional.captureStrings(forMatchAt: 0) == ["foo", "foo", nil])
        #expect(optional.captureStrings(forMatchAt: 1) == ["foo-bar", "foo", "bar"])
        #expect(optional.replacementPreview(forMatchAt: 0, with: "$1[$2]") == "foo[]")
        #expect(optional.replacementPreview(forMatchAt: 1, with: "$1[$2]") == "foo[bar]")
        let optionalEdit = try #require(optional.replaceAll(with: "$1[$2]"))
        #expect(optionalEdit.applying(to: optionalSource) == "foo[] foo[bar]")
    }

    @Test func invalidRegexDiagnosticsAndValidationNeverCrash() throws {
        let unclosedGroup = SourceSearch.search("abc", for: .init("(", regularExpression: true))
        let groupDiag = try #require(unclosedGroup.patternDiagnostic)
        #expect(groupDiag.kind == .unmatchedGroup)
        #expect(groupDiag.pattern == "(")
        #expect(groupDiag.utf16Offset == 0)
        #expect(unclosedGroup.error == .invalidPattern(groupDiag))
        #expect(unclosedGroup.snippets().isEmpty)

        // UTF-16 offset accounts for surrogate-pair emoji before the invalid token.
        let extraClose = SourceSearch.search("abc", for: .init("😀)", regularExpression: true))
        let closeDiag = try #require(extraClose.patternDiagnostic)
        #expect(closeDiag.kind == .unmatchedGroup)
        #expect(closeDiag.utf16Offset == 2)

        let unclosedBracket = SourceSearch.search("abc", for: .init("[^]abc", regularExpression: true))
        let bracketDiag = try #require(unclosedBracket.patternDiagnostic)
        #expect(bracketDiag.kind == .unmatchedBracket)
        #expect(bracketDiag.utf16Offset == 0)

        let leadingQuantifier = SourceSearch.search("abc", for: .init("*abc", regularExpression: true))
        #expect(leadingQuantifier.patternDiagnostic?.kind == .invalidQuantifier)
        #expect(leadingQuantifier.patternDiagnostic?.utf16Offset == 0)

        let repeatedQuantifier = SourceSearch.search("abc", for: .init("a**", regularExpression: true))
        #expect(repeatedQuantifier.patternDiagnostic?.kind == .invalidQuantifier)
        #expect(repeatedQuantifier.patternDiagnostic?.utf16Offset == 2)

        let reversedQuantifier = SourceSearch.search("abc", for: .init("a{5,2}", regularExpression: true))
        #expect(reversedQuantifier.patternDiagnostic?.kind == .invalidQuantifier)
        #expect(reversedQuantifier.patternDiagnostic?.utf16Offset == 1)

        let trailingEscape = SourceSearch.search("abc", for: .init(#"abc\"#, regularExpression: true))
        #expect(trailingEscape.patternDiagnostic?.kind == .invalidEscape)
        #expect(trailingEscape.patternDiagnostic?.utf16Offset == 3)

        let unboundedLookbehind = SourceSearch.search("aaab", for: .init("(?<=a+)b", regularExpression: true))
        #expect(unboundedLookbehind.patternDiagnostic?.kind == .invalidLookbehind)
        #expect(unboundedLookbehind.patternDiagnostic?.utf16Offset == 0)

        // Whole-word mode validates the user's raw pattern before wrapping it.
        let invalidWholeWord = SourceSearch.search(
            "abc",
            for: .init("(", regularExpression: true, wholeWord: true)
        )
        #expect(invalidWholeWord.patternDiagnostic?.pattern == "(")
        #expect(invalidWholeWord.patternDiagnostic?.kind == .unmatchedGroup)

        guard case .failure(.emptyQuery) = SourceSearch.validatePattern("") else {
            Issue.record("Expected emptyQuery validation failure")
            return
        }
        guard case .success = SourceSearch.validatePattern(#"(\w+)=(\d+)"#) else {
            Issue.record("Expected valid regex pattern")
            return
        }
        guard case .success = SourceSearch.validatePattern("(", options: .init(regularExpression: false)) else {
            Issue.record("Expected literal '(' to validate cleanly")
            return
        }
        guard case let .failure(.invalidPattern(validationDiag)) = SourceSearch.validatePattern("[unclosed") else {
            Issue.record("Expected invalidPattern validation failure")
            return
        }
        #expect(validationDiag.kind == .unmatchedBracket)
    }

    @Test func selectionScopedSearchAndReplace() throws {
        let source = "alpha=1\nbeta=2\ngamma=3\ndelta=4"
        let middleNSRange = NSRange(location: 8, length: 14) // "beta=2\ngamma=3"
        let start = source.index(source.startIndex, offsetBy: 8)
        let end = source.index(source.startIndex, offsetBy: 22)
        let middleStringRange = start..<end

        let scoped = SourceSearch.search(
            source,
            for: .init(#"(?m)^([a-z]+)=(\d+)$"#, regularExpression: true),
            in: middleNSRange
        )
        #expect(scoped.status == .valid)
        #expect(scoped.scope == middleNSRange)
        #expect(scoped.ranges == [
            NSRange(location: 8, length: 6),
            NSRange(location: 15, length: 7)
        ])
        let scopedEdit = try #require(scoped.replaceAll(with: "$1:[$2]"))
        #expect(scopedEdit.range == middleNSRange)
        #expect(scopedEdit.applying(to: source) == "alpha=1\nbeta:[2]\ngamma:[3]\ndelta=4")

        let stringScoped = SourceSearch.search(
            source,
            for: #"([a-z]+)=(\d+)"#,
            options: SourceSearchOptions(regularExpression: true),
            in: middleStringRange
        )
        #expect(stringScoped.ranges == scoped.ranges)

        // Full-document result can also replace or inspect snippets within a selection range.
        let full = SourceSearch.search(source, for: .init(#"([a-z]+)=(\d+)"#, regularExpression: true))
        #expect(full.count == 4)
        #expect(full.matchIndices(in: middleNSRange) == 1..<3)
        #expect(full.matchIndices(in: middleStringRange) == 1..<3)
        #expect(full.matchIndices(in: NSRange(location: 10, length: 12)) == 2..<3)
        #expect(full.snippets(in: middleStringRange).map(\.line) == [2, 3])

        let partialEdit = try #require(full.replaceAll(in: middleStringRange, with: "$2->$1"))
        #expect(partialEdit.applying(to: source) == "alpha=1\n2->beta\n3->gamma\ndelta=4")

        // Scoped whole-word searches observe surrounding characters via transparent bounds.
        let midWord = SourceSearch.search(
            "foobar",
            for: .init("foo", wholeWord: true),
            in: NSRange(location: 0, length: 3)
        )
        #expect(midWord.status == .valid)
        #expect(midWord.ranges.isEmpty)

        // Invalid or surrogate-splitting scope ranges return `.unsafeMatchRange` without crashing.
        let emojiSource = "😀foo"
        let outOfBounds = SourceSearch.search(
            emojiSource,
            for: .init("foo"),
            in: NSRange(location: 0, length: 99)
        )
        #expect(outOfBounds.status == .unsafeMatchRange)
        #expect(outOfBounds.error == .invalidScope(requested: NSRange(location: 0, length: 99), sourceUTF16Length: 5))
        #expect(outOfBounds.ranges.isEmpty)

        let splitSurrogate = SourceSearch.search(
            emojiSource,
            for: .init("foo"),
            in: NSRange(location: 1, length: 4)
        )
        #expect(splitSurrogate.status == .unsafeMatchRange)
        #expect(splitSurrogate.error == .invalidScope(requested: NSRange(location: 1, length: 4), sourceUTF16Length: 5))

        let midSurrogateIndex = emojiSource.utf16.index(after: emojiSource.utf16.startIndex)
        let splitStringRange = SourceSearch.search(
            emojiSource,
            for: .init("foo"),
            in: midSurrogateIndex..<emojiSource.endIndex
        )
        #expect(splitStringRange.status == .unsafeMatchRange)

        let fullEmoji = SourceSearch.search(emojiSource, for: .init("foo"))
        #expect(fullEmoji.replaceAll(in: NSRange(location: 1, length: 4), with: "bar") == nil)
    }

    @Test func navigationRespectsWrapAroundOption() {
        let wrapped = SourceSearch.search("a-a-a", for: .init("a", wrapAround: true))
        #expect(wrapped.ranges.map(\.location) == [0, 2, 4])
        #expect(wrapped.adjacentMatchIndex(from: 2, direction: .forward) == 0)
        #expect(wrapped.adjacentMatchIndex(from: 0, direction: .backward) == 2)
        #expect(wrapped.firstMatchIndex(atOrAfter: 2) == 1)
        #expect(wrapped.firstMatchIndex(atOrAfter: 5) == 0)
        #expect(wrapped.nextMatchIndex(after: 2) == 2)
        #expect(wrapped.nextMatchIndex(after: 4) == 0)
        #expect(wrapped.previousMatchIndex(before: 2) == 0)
        #expect(wrapped.previousMatchIndex(before: 0) == 2)

        let clamped = SourceSearch.search("a-a-a", for: "a", options: SourceSearchOptions(wrapAround: false))
        #expect(clamped.adjacentMatchIndex(from: 2, direction: .forward) == nil)
        #expect(clamped.adjacentMatchIndex(from: 0, direction: .backward) == nil)
        #expect(clamped.adjacentMatchIndex(from: 2, direction: .forward, wrapAround: true) == 0)
        #expect(clamped.firstMatchIndex(atOrAfter: 5) == nil)
        #expect(clamped.nextMatchIndex(after: 4) == nil)
        #expect(clamped.previousMatchIndex(before: 0) == nil)
    }

    @Test func matchContextSnippetsLineColumnsTruncationAndMultiline() throws {
        let source = "header line\n0123456789 target abcdefghij\r\nfinal target"
        let result = SourceSearch.search(source, for: .init("target"))
        let snippets = result.snippets(contextCharacters: 5)
        #expect(snippets.count == 2)

        let first = snippets[0]
        #expect(first.matchIndex == 0)
        #expect(first.id == 0)
        #expect(first.range == NSRange(location: 23, length: 6))
        #expect(first.line == 2)
        #expect(first.column == 12)
        #expect(first.utf16Column == 12)
        #expect(first.prefix == "6789 ")
        #expect(first.match == "target")
        #expect(first.suffix == " abcd")
        #expect(first.isPrefixTruncated)
        #expect(first.isSuffixTruncated)
        #expect(first.previewText == "…6789 target abcd…")

        let second = snippets[1]
        #expect(second.matchIndex == 1)
        #expect(second.range == NSRange(location: 48, length: 6))
        #expect(second.line == 3)
        #expect(second.column == 7)
        #expect(second.utf16Column == 7)
        #expect(second.prefix == "inal ")
        #expect(second.match == "target")
        #expect(second.suffix == "")
        #expect(second.isPrefixTruncated)
        #expect(!second.isSuffixTruncated)
        #expect(second.previewText == "…inal target")

        #expect(result.snippet(forMatchAt: 0, contextCharacters: 5) == first)
        #expect(result.snippet(forMatchAt: 1, contextCharacters: 5) == second)
        #expect(result.snippet(forMatchAt: 2) == nil)

        let untruncated = try #require(result.snippet(forMatchAt: 1, contextCharacters: 20))
        #expect(!untruncated.isPrefixTruncated)
        #expect(untruncated.prefix == "final ")
        #expect(untruncated.previewText == "final target")

        let multiline = SourceSearch.search(
            "hello foo\nbar world",
            for: .init(#"foo\nbar"#, regularExpression: true)
        )
        let multilineSnippet = try #require(multiline.snippet(forMatchAt: 0))
        #expect(multilineSnippet.line == 1)
        #expect(multilineSnippet.column == 7)
        #expect(multilineSnippet.utf16Column == 7)
        #expect(multilineSnippet.prefix == "hello ")
        #expect(multilineSnippet.match == "foo\nbar")
        #expect(multilineSnippet.suffix == " world")
    }

    @Test func emojiZWJAndCJKUTF16OffsetsSnippetsAndBoundaries() throws {
        // Family ZWJ emoji (11 UTF-16 units, 1 Character) + US flag (4 UTF-16 units, 1 Character).
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        let flag = "\u{1F1FA}\u{1F1F8}"
        let emojiLine = "\(family) hello \(flag) world"

        let worldResult = SourceSearch.search(emojiLine, for: .init("world", wholeWord: true))
        #expect(worldResult.ranges == [NSRange(location: 23, length: 5)])
        let worldSnippet = try #require(worldResult.snippet(forMatchAt: 0, contextCharacters: 2))
        #expect(worldSnippet.line == 1)
        #expect(worldSnippet.column == 11)
        #expect(worldSnippet.utf16Column == 24)
        #expect(worldSnippet.prefix == "\(flag) ")
        #expect(worldSnippet.isPrefixTruncated)
        #expect(worldSnippet.match == "world")
        #expect(worldSnippet.suffix == "")

        // CJK BMP ideographs combined with CJK Extension B supplementary scalar (U+20000, 2 UTF-16 units).
        let cjk = "「東京」と東京都\n漢字と\u{20000}の検索"
        let allTokyo = SourceSearch.search(cjk, for: .init("東京"))
        #expect(allTokyo.ranges == [
            NSRange(location: 1, length: 2),
            NSRange(location: 5, length: 2)
        ])

        let wholeTokyo = SourceSearch.search(cjk, for: .init("東京", wholeWord: true))
        #expect(wholeTokyo.ranges == [NSRange(location: 1, length: 2)])

        let cjkSearch = SourceSearch.search(cjk, for: .init("検索"))
        #expect(cjkSearch.ranges == [NSRange(location: 15, length: 2)])
        let cjkSnippet = try #require(cjkSearch.snippet(forMatchAt: 0))
        #expect(cjkSnippet.line == 2)
        #expect(cjkSnippet.column == 6)
        #expect(cjkSnippet.utf16Column == 7)
        #expect(cjkSnippet.prefix == "漢字と\u{20000}の")
        #expect(cjkSnippet.match == "検索")
        #expect(cjkSnippet.suffix == "")

        let cjkEdit = try #require(cjkSearch.replaceMatch(at: 0, with: "発見"))
        #expect(cjkEdit.applying(to: cjk) == "「東京」と東京都\n漢字と\u{20000}の発見")

        // Edit.applying refuses to split the U+20000 surrogate pair at UTF-16 offset 13.
        let unsafeEdit = SourceSearch.Edit(range: NSRange(location: 13, length: 1), replacement: "x")
        #expect(unsafeEdit.applying(to: cjk) == nil)
    }

    @Test func boundedRegexCachePreservesUTF16Distinctness() {
        SourceSearch.clearRegexCache()
        let source = "é e\u{301}"

        for _ in 0..<3 {
            let nfc = SourceSearch.search(source, for: .init("é"))
            let nfd = SourceSearch.search(source, for: .init("e\u{301}"))
            #expect(nfc.ranges == [NSRange(location: 0, length: 1)])
            #expect(nfd.ranges == [NSRange(location: 2, length: 2)])
        }

        // Exceed the cache's count limit (64) to exercise bounded eviction cleanly.
        for index in 0..<80 {
            let token = "tok\(index)"
            let found = SourceSearch.search("prefix \(token) suffix", for: .init(token, wholeWord: true))
            #expect(found.ranges == [NSRange(location: 7, length: token.utf16.count)])
        }
    }

    @Test func captureFreeRegexAndDenseSearchFastPaths() throws {
        // Capture-free regex (`numberOfCaptureGroups == 0`) skips per-match capture arrays
        // while preserving `$0` template expansion, literal replacement, and captureRanges.
        let source = "cat and dog and cat"
        let result = SourceSearch.search(source, for: .init(#"cat|dog"#, regularExpression: true))
        #expect(result.ranges.count == 3)
        #expect(result.captureRanges(forMatchAt: 0) == [NSRange(location: 0, length: 3)])
        #expect(result.captureStrings(forMatchAt: 1) == ["dog"])
        #expect(result.replacementPreview(forMatchAt: 1, with: "[$0]", mode: .template) == "[dog]")
        #expect(result.replacementPreview(forMatchAt: 1, with: "[$0]", mode: .literal) == "[$0]")

        let templateEdit = try #require(result.replaceAll(with: "<$0>", mode: .template))
        #expect(templateEdit.applying(to: source) == "<cat> and <dog> and <cat>")

        let literalEdit = try #require(result.replaceAll(with: "$0\\raw", mode: .literal))
        #expect(literalEdit.applying(to: source) == "$0\\raw and $0\\raw and $0\\raw")

        // Dense scan (>256 matches) exercises periodic deadline sampling without losing matches.
        let dense = Array(repeating: "needle", count: 300).joined(separator: " ")
        let denseResult = SourceSearch.search(dense, for: .init("needle"))
        #expect(denseResult.status == .valid)
        #expect(denseResult.count == 300)
    }
}
