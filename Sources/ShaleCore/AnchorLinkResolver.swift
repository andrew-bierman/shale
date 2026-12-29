import Foundation

/// Finds the heading that a link such as `[Install](#install)` points to in the same document.
public enum AnchorLinkResolver: Sendable {
    /// Whether the URL is only a fragment, so that it can point nowhere but into the document it is in.
    public static func isSameDocumentAnchor(_ url: URL) -> Bool {
        url.scheme == nil
            && url.host(percentEncoded: true) == nil
            && url.path(percentEncoded: true).isEmpty
            && url.query(percentEncoded: true) == nil
            && fragment(of: url) != nil
    }

    /// The heading the link names, or `nil` for any other URL and for an anchor that no heading has.
    ///
    /// An exact slug wins. After that the match ignores case, and last the fragment is read as a title,
    /// which also accepts GitHub's leading hyphen for a title that starts with an emoji.
    public static func heading(for url: URL, in headings: [OutlineHeading]) -> OutlineHeading? {
        guard isSameDocumentAnchor(url), let fragment = fragment(of: url) else { return nil }
        if let exact = headings.first(where: { $0.slug == fragment }) {
            return exact
        }
        let lowercased = fragment.lowercased()
        if let caseInsensitive = headings.first(where: { $0.slug.lowercased() == lowercased }) {
            return caseInsensitive
        }
        // A title with no letters or digits has an empty slug, which must not match every such fragment.
        let slug = OutlineParser.slugify(fragment)
        guard !slug.isEmpty else { return nil }
        return headings.first { $0.slug == slug }
    }

    /// The percent-decoded fragment, or `nil` when there is none or it is empty.
    private static func fragment(of url: URL) -> String? {
        guard let encoded = url.fragment(percentEncoded: true), !encoded.isEmpty else { return nil }
        return encoded.removingPercentEncoding ?? encoded
    }
}
