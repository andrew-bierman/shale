import Foundation
import Testing
@testable import VellumCore

@Test func paragraphRangesUseExclusiveUTF16Boundaries() {
    let source = "👋🏽 e\u{301}\r\n\nlast\n"
    let first = ("👋🏽 e\u{301}\r\n" as NSString).length
    let end = (source as NSString).length

    #expect(EditorGeometry.paragraphs(in: source, selection: NSRange(location: 0, length: first))
        == [NSRange(location: 0, length: first)])
    #expect(EditorGeometry.paragraphs(in: source, selection: NSRange(location: 2, length: first - 1))
        == [NSRange(location: 0, length: first), NSRange(location: first, length: 1)])
    #expect(EditorGeometry.paragraphs(in: source, selection: NSRange(location: first, length: 0))
        == [NSRange(location: first, length: 1)])
    #expect(EditorGeometry.paragraphs(in: source, selection: NSRange(location: end, length: 0))
        == [NSRange(location: end, length: 0)])
    #expect(EditorGeometry.paragraphs(in: "end", selection: NSRange(location: 3, length: 0))
        == [NSRange(location: 0, length: 3)])
}

@Test func caretCenteringAccountsForInsetsAndKeepsDocumentEdgesReachable() {
    func offset(_ line: CGFloat) -> CGFloat {
        EditorGeometry.centeredOffset(
            lineMidpoint: line, viewportHeight: 500, topInset: 20, bottomInset: 180, contentHeight: 1_000
        )
    }
    #expect(offset(0) == -20)
    #expect(offset(400) == 230)
    #expect(offset(995) == 680)
}
