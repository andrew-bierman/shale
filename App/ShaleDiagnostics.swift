import Foundation

/// Temporary switches for narrowing down issue #82 in CI. Set `SHALE_PROBE` to a comma-separated
/// list of flags. Removed once the cause is fixed.
enum ShaleDiagnostics {
    static let flags: Set<String> = Set(
        (ProcessInfo.processInfo.environment["SHALE_PROBE"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
    )

    static func has(_ flag: String) -> Bool { flags.contains(flag) }
}
