import Foundation

/// Horizontal content insets for long-form text views.
///
/// Editors apply the returned value as symmetric left/right inset inside the
/// view's own bounds so text stays on a comfortable measure on iPad, iPhone Duo,
/// and resizable desktop windows while compact widths keep the configured padding.
public enum EditorReadingLayout {
    /// The symmetric horizontal inset for a text view of `viewportWidth`.
    ///
    /// Returns `contentPadding` when no reading width is configured, when the
    /// viewport is compact enough that the padded measure already fits, or when
    /// handed a non-positive/non-finite size.
    public static func horizontalInset(
        viewportWidth: CGFloat,
        contentPadding: CGFloat,
        maxContentWidth: CGFloat?
    ) -> CGFloat {
        guard let maxContentWidth,
              maxContentWidth > 0,
              maxContentWidth.isFinite,
              viewportWidth.isFinite else {
            return contentPadding
        }
        let available = viewportWidth - maxContentWidth
        guard available > contentPadding * 2 else { return contentPadding }
        return floor(available / 2)
    }
}
