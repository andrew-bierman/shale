import Foundation
import Testing
@testable import ShaleCore

@Test func readingInsetKeepsCompactAndUnconstrainedWidthsUnchanged() {
    // Compact iPhone portrait and landscape never get extra inset.
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 393, contentPadding: 24, maxContentWidth: 680) == 24)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 852, contentPadding: 24, maxContentWidth: 980) == 24)
    // Full width keeps the configured padding at any size.
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1200, contentPadding: 24, maxContentWidth: nil) == 24)
    // Exactly fitting the measure plus padding adds nothing.
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 728, contentPadding: 24, maxContentWidth: 680) == 24)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1028, contentPadding: 24, maxContentWidth: 980) == 24)
}

@Test func readingInsetCentersWideViewportsOnTheMeasure() {
    // iPhone Duo inner display / iPad landscape / resizable Mac window widths.
    // 1024 - 48 padding = 976, already under the 980 measure, so keep padding.
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1024, contentPadding: 24, maxContentWidth: 980) == 24)
    // 1080 - 48 = 1032 > 980, so center with 50 pt on each side to land on 980.
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1080, contentPadding: 24, maxContentWidth: 980) == 50)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1200, contentPadding: 24, maxContentWidth: 680) == 260)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1366, contentPadding: 24, maxContentWidth: 820) == 273)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 2000, contentPadding: 16, maxContentWidth: 680) == 660)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1000, contentPadding: 0, maxContentWidth: 700) == 150)
    // Fractional widths floor to whole points instead of rounding off the measure.
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1200.5, contentPadding: 24, maxContentWidth: 680) == 260)
}

@Test func readingInsetFallsBackSafelyAtExtremeSizes() {
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 0, contentPadding: 12, maxContentWidth: 680) == 12)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: -100, contentPadding: 12, maxContentWidth: 680) == 12)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: .infinity, contentPadding: 12, maxContentWidth: 680) == 12)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: .nan, contentPadding: 12, maxContentWidth: 680) == 12)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1200, contentPadding: 12, maxContentWidth: 0) == 12)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 1200, contentPadding: 12, maxContentWidth: -680) == 12)
    // Shortest roughly-square proposals still reserve only the padding.
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 500, contentPadding: 24, maxContentWidth: 680) == 24)
    #expect(EditorReadingLayout.horizontalInset(viewportWidth: 500, contentPadding: 24, maxContentWidth: 680) >= 0)
}
