/// Decides how long to wait before looking at a file that keeps changing.
///
/// Waiting for quiet alone never ends while something writes in small steps, such as an agent
/// streaming into the file, so the wait is also bounded from the first change not yet looked at.
public struct ChangeDebounce: Sendable {
    public let quiet: Duration
    public let maximumWait: Duration
    private var firstChange: ContinuousClock.Instant?

    public init(quiet: Duration, maximumWait: Duration) {
        self.quiet = quiet
        self.maximumWait = max(quiet, maximumWait)
    }

    /// Call for every change. Returns how long to wait, replacing any wait already under way.
    public mutating func delay(forChangeAt now: ContinuousClock.Instant) -> Duration {
        let first = firstChange ?? now
        firstChange = first
        let untilDeadline = now.duration(to: first.advanced(by: maximumWait))
        return max(.zero, min(quiet, untilDeadline))
    }

    /// Call when the wait is over, or when it is abandoned.
    public mutating func reset() {
        firstChange = nil
    }
}
