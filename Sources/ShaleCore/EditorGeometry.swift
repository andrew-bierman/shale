import Foundation

public enum EditorGeometry {
    /// UTF-16 paragraph ranges for a caret or selection. Selection ends are exclusive.
    public static func paragraphs(in text: String, selection: NSRange) -> [NSRange] {
        let source = text as NSString
        let start = min(max(0, selection.location), source.length)
        let length = min(max(0, selection.length), source.length - start)
        if start == source.length {
            if text.last?.isNewline == true || source.length == 0 {
                return [NSRange(location: start, length: 0)]
            }
            return [source.paragraphRange(for: NSRange(location: start - 1, length: 1))]
        }

        let last = start + max(0, length - 1)
        var position = start
        var ranges: [NSRange] = []
        while position <= last {
            let range = source.paragraphRange(for: NSRange(location: position, length: 1))
            ranges.append(range)
            position = NSMaxRange(range)
        }
        return ranges
    }

    public static func centeredOffset(
        lineMidpoint: CGFloat, viewportHeight: CGFloat, topInset: CGFloat,
        bottomInset: CGFloat, contentHeight: CGFloat
    ) -> CGFloat {
        guard lineMidpoint.isFinite,
              viewportHeight.isFinite,
              topInset.isFinite,
              bottomInset.isFinite,
              contentHeight.isFinite else {
            return 0
        }
        let usableHeight = max(0, viewportHeight - topInset - bottomInset)
        let desired = lineMidpoint - topInset - usableHeight / 2
        return min(max(desired, -topInset), max(-topInset, contentHeight - viewportHeight + bottomInset))
    }
}
