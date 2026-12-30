import Foundation
import Testing
@testable import ShaleCore

@Suite("DocumentStats")
struct DocumentStatsTests {
    @Test("Returns zero counts for empty string")
    func emptyDocument() {
        let stats = DocumentStats.compute("")
        #expect(stats == DocumentStats(words: 0, characters: 0, lines: 0))

        let snapshot = DocumentStats.snapshot("")
        #expect(snapshot == DocumentStats.Snapshot())
        #expect(snapshot.basic == stats)
        #expect(snapshot.taskCompletionRatio == nil)
        #expect(snapshot.readingTimeMinutes == 0)
        #expect(snapshot.speakingTimeMinutes == 0)
        #expect(snapshot.readingDuration == .zero)
        #expect(snapshot.speakingDuration == .zero)
    }

    @Test("Counts words, characters, and lines across multiline Unicode text")
    func multilineUnicodeCounts() {
        let text = "# 🚀 Plan\nShip **Shale** today\nDone."
        let stats = DocumentStats.compute(text)
        #expect(stats.words == 7)
        #expect(stats.characters == text.count)
        #expect(stats.lines == 3)
    }

    @Test("Counts CJK ideographs and Kana individually alongside space-delimited Latin words")
    func cjkAwareCounts() {
        let chinese = DocumentStats.snapshot("你好，世界！")
        #expect(chinese.words == 4)
        #expect(chinese.proseWords == 4)
        #expect(chinese.whitespaceWords == 1)
        #expect(chinese.cjkCharacters == 4)
        #expect(chinese.characters == 6)
        #expect(chinese.charactersWithoutWhitespace == 6)

        let mixed = DocumentStats.snapshot("使用Swift编写Markdown编辑器")
        #expect(mixed.words == 9)
        #expect(mixed.proseWords == 9)
        #expect(mixed.cjkCharacters == 7)
        #expect(mixed.whitespaceWords == 1)

        let japanese = DocumentStats.snapshot("日本語のテキスト コーヒー 人々")
        #expect(japanese.words == 14)
        #expect(japanese.cjkCharacters == 14)

        let korean = DocumentStats.snapshot("안녕하세요 세계")
        #expect(korean.words == 2)
        #expect(korean.cjkCharacters == 7)

        #expect(DocumentStats.cjkAwareWordCount("**中文**") == 2)
        #expect(DocumentStats.cjkAwareWordCount("Hello 世界!") == 3)
        #expect(DocumentStats.cjkAwareWordCount("𠀀𠀁") == 2)
        #expect(DocumentStats.cjkAwareWordCount("葛\u{E0100}") == 1)
    }

    @Test("Excludes fenced code blocks and HTML comments from prose word counts and timing")
    func fencedCodeExcludedProseAndTiming() {
        let markdown = """
        # Guide

        Read this short prose paragraph carefully.

        ```swift
        let answer = 42
        print("ignored from prose")
        ```

        ~~~~markdown
        ```
        nested fence stays one block
        ```
        ~~~~

        <!--
        Hidden comment words should not count as prose
        ```swift
        not a real code block
        ```
        -->

        Final sentence here.
        """

        let snapshot = DocumentStats.snapshot(markdown)
        // Prose words: Guide (1) + Read this short prose paragraph carefully (6) + Final sentence here (3) = 10
        #expect(snapshot.proseWords == 10)
        // Code words: let answer 42 (3) + print("ignored from prose") (3) + nested fence stays one block (5) = 11
        #expect(snapshot.codeWords == 11)
        #expect(snapshot.words == 21)
        #expect(snapshot.codeBlocks == 2)
        #expect(snapshot.headings == 1)
        // 10 words at 200 WPM => ceil(10 * 60 / 200) = 3s; at 130 WPM => ceil(600 / 130) = 5s
        #expect(snapshot.readingTimeSeconds == 3)
        #expect(snapshot.speakingTimeSeconds == 5)
        #expect(snapshot.readingTimeMinutes == 1)
        #expect(snapshot.speakingTimeMinutes == 1)
        #expect(snapshot.readingDuration == .seconds(3))
        #expect(snapshot.speakingDuration == .seconds(5))
        #expect(snapshot.basic == DocumentStats.compute(markdown))
    }

    @Test("Code-only documents report zero prose words and zero reading/speaking time")
    func codeOnlyDocumentTiming() {
        let codeOnly = """
        ```swift
        func greet() {
            print("Hello world")
        }
        ```
        """

        let snapshot = DocumentStats.Snapshot.compute(codeOnly)
        #expect(snapshot.proseWords == 0)
        #expect(snapshot.codeWords == 4)
        #expect(snapshot.words == 4)
        #expect(snapshot.codeBlocks == 1)
        #expect(snapshot.readingTimeSeconds == 0)
        #expect(snapshot.speakingTimeSeconds == 0)
        #expect(snapshot.readingTimeMinutes == 0)
        #expect(snapshot.speakingTimeMinutes == 0)
    }

    @Test("Reading and speaking time estimation rounds up cleanly and supports custom WPM")
    func readingAndSpeakingTimeMath() {
        #expect(DocumentStats.estimatedSeconds(forWords: 0, wordsPerMinute: 200) == 0)
        #expect(DocumentStats.estimatedSeconds(forWords: -5, wordsPerMinute: 200) == 0)
        #expect(DocumentStats.estimatedSeconds(forWords: 1, wordsPerMinute: 200) == 1)
        #expect(DocumentStats.estimatedSeconds(forWords: 100, wordsPerMinute: 200) == 30)
        #expect(DocumentStats.estimatedSeconds(forWords: 200, wordsPerMinute: 200) == 60)
        #expect(DocumentStats.estimatedSeconds(forWords: 201, wordsPerMinute: 200) == 61)
        #expect(DocumentStats.estimatedSeconds(forWords: 65, wordsPerMinute: 130) == 30)
        #expect(DocumentStats.estimatedSeconds(forWords: 130, wordsPerMinute: 130) == 60)
        // Non-positive WPM safely clamps to 1 WPM.
        #expect(DocumentStats.estimatedSeconds(forWords: 2, wordsPerMinute: 0) == 120)

        let prose200 = Array(repeating: "word", count: 200).joined(separator: " ")
        let defaultSnap = DocumentStats.snapshot(prose200)
        #expect(defaultSnap.readingTimeSeconds == 60)
        #expect(defaultSnap.readingTimeMinutes == 1)
        #expect(defaultSnap.speakingTimeSeconds == 93)
        #expect(defaultSnap.speakingTimeMinutes == 2)

        let fastSnap = DocumentStats.snapshot(prose200, readingWordsPerMinute: 400, speakingWordsPerMinute: 200)
        #expect(fastSnap.readingTimeSeconds == 30)
        #expect(fastSnap.speakingTimeSeconds == 60)
    }

    @Test("Tracks task list completion counts, ratio, and stable prose word count across toggles")
    func taskListCompletionStats() {
        let unchecked = """
        # Checklist
        - [ ] Design API
        - [x] Implement parser
        * [X] Write tests
        + [ ] Ship PR
        ```md
        - [x] Ignored inside fence
        ```
        <!--
        - [ ] Ignored inside comment
        -->
        """

        let snapshot = DocumentStats.snapshot(unchecked)
        #expect(snapshot.completedTasks == 2)
        #expect(snapshot.totalTasks == 4)
        #expect(snapshot.remainingTasks == 2)
        #expect(snapshot.taskCompletionRatio == 0.5)

        let toggled = TaskListEditor.toggleTask(in: unchecked, at: 0)
        let toggledSnapshot = DocumentStats.snapshot(toggled)
        #expect(toggledSnapshot.completedTasks == 3)
        #expect(toggledSnapshot.totalTasks == 4)
        #expect(toggledSnapshot.remainingTasks == 1)
        #expect(toggledSnapshot.taskCompletionRatio == 0.75)
        // Toggling a checkbox should not change prose word count.
        #expect(toggledSnapshot.proseWords == snapshot.proseWords)

        let allDone = DocumentStats.snapshot("- [x] Only task")
        #expect(allDone.completedTasks == 1)
        #expect(allDone.totalTasks == 1)
        #expect(allDone.taskCompletionRatio == 1.0)

        let noneDone = DocumentStats.snapshot("- [ ] Pending task")
        #expect(noneDone.completedTasks == 0)
        #expect(noneDone.totalTasks == 1)
        #expect(noneDone.taskCompletionRatio == 0.0)
    }

    @Test("Counts inline, reference, autolink, wiki links and images while ignoring code and escapes")
    func structuralMarkdownElementCounts() {
        let markdown = """
        # Overview

        Visit [Shale](https://example.com/shale_(app)) and [Docs](<https://example.com/a b> "Docs").
        See ![Logo](logo.png) and linked badge [![CI](badge.svg)](https://ci.example.com).
        Escaped image becomes link: \\![Alt](https://example.com/alt) while \\[nope](https://example.com) is literal.
        Reference [Guide][g], collapsed [Spec][], shortcut [Ref], and image ![Diagram][d].
        Autolinks: <https://swift.org> and <dev@example.com>, but not <div> or <br>.
        Wiki [[Architecture]] and embed ![[diagram.png]].
        Inline code `[ignored](https://example.com) ![ignored](a.png) [[Ignored]] <https://ignored.dev>`.

        [g]: https://example.com/guide
        [spec]: https://example.com/spec
        [ref]: https://example.com/ref
        [d]: https://example.com/diagram.png

        ## Code

        ```markdown
        [fenced](https://example.com) ![fenced](f.png) [[Fenced]]
        ```
        """

        let snapshot = DocumentStats.snapshot(markdown)
        // Links: Shale, Docs, CI badge link, escaped-bang link, Guide, Spec, Ref, swift.org, dev@example.com, [[Architecture]] = 10
        #expect(snapshot.links == 10)
        // Images: Logo, CI badge img, Diagram ref img, ![[diagram.png]] = 4
        #expect(snapshot.images == 4)
        #expect(snapshot.headings == 2)
        #expect(snapshot.codeBlocks == 1)
    }

    @Test("Snapshot conforms to Equatable, Hashable, and Sendable")
    func snapshotValueSemantics() async {
        let a = DocumentStats.snapshot("# Title\nHello 世界")
        let b = DocumentStats.Snapshot.compute("# Title\nHello 世界")
        let c = DocumentStats.snapshot("# Different")

        #expect(a == b)
        #expect(a != c)
        #expect(Set([a, b, c]).count == 2)

        let transferred = await Task.detached { a }.value
        #expect(transferred == a)
    }

    @Test("Cached snapshot returns distinct timing per WPM and distinguishes canonically decomposed strings")
    func snapshotCacheConsistency() {
        let prose = "# Heading\n\n" + Array(repeating: "alpha beta", count: 120).joined(separator: " ")
        let defaultSnap = DocumentStats.snapshot(prose, readingWordsPerMinute: 200, speakingWordsPerMinute: 130)
        let cachedRepeat = DocumentStats.snapshot(prose, readingWordsPerMinute: 200, speakingWordsPerMinute: 130)
        let fasterSnap = DocumentStats.snapshot(prose, readingWordsPerMinute: 400, speakingWordsPerMinute: 260)

        #expect(defaultSnap == cachedRepeat)
        #expect(fasterSnap.readingTimeSeconds < defaultSnap.readingTimeSeconds)
        #expect(fasterSnap.speakingTimeSeconds < defaultSnap.speakingTimeSeconds)
        #expect(fasterSnap.words == defaultSnap.words)

        let composed = "Cafe\u{0301} notes"
        let precomposed = "Caf\u{00E9} notes"
        #expect(DocumentStats.snapshot(composed).words == DocumentStats.snapshot(precomposed).words)
    }
}
