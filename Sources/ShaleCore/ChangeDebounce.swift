/// Decides how long to wait before looking at a file that keeps changing.
///
/// Waiting for quiet alone never ends while something writes in small steps, such as an agent
/// streaming into the file, so the wait is also bounded from the first change not yet looked at.
public struct ChangeDebounce: Equatable, Sendable {
    /// Action recommended for an incoming change event under max-wait coalescing.
    public enum CoalescingAction: Equatable, Sendable {
        /// Defer inspection for the returned duration unless superseded by another event.
        case wait(Duration)
        /// The maximum-wait deadline has been reached; flush immediately and begin a fresh window.
        case flushNow
    }

    public let quiet: Duration
    public let maximumWait: Duration
    public private(set) var firstChange: ContinuousClock.Instant?
    public private(set) var lastChange: ContinuousClock.Instant?
    public private(set) var pendingChangeCount: Int = 0

    /// Whether one or more changes have been coalesced and not yet flushed or reset.
    public var hasPendingChange: Bool {
        firstChange != nil
    }

    public init(quiet: Duration, maximumWait: Duration) {
        let clampedQuiet = max(.zero, quiet)
        self.quiet = clampedQuiet
        self.maximumWait = max(clampedQuiet, maximumWait)
    }

    /// Call for every change. Returns how long to wait, replacing any wait already under way.
    public mutating func delay(forChangeAt now: ContinuousClock.Instant) -> Duration {
        let first = firstChange ?? now
        firstChange = first
        lastChange = now
        pendingChangeCount += 1
        let untilDeadline = now.duration(to: first.advanced(by: maximumWait))
        return max(.zero, min(quiet, untilDeadline))
    }

    /// Evaluates a change event and automatically resets the coalescing window when `maximumWait` elapses.
    public mutating func action(forChangeAt now: ContinuousClock.Instant) -> CoalescingAction {
        let waitDuration = delay(forChangeAt: now)
        if waitDuration == .zero {
            reset()
            return .flushNow
        }
        return .wait(waitDuration)
    }

    /// The absolute deadline by which pending changes must be inspected, or `nil` when idle.
    public func deadline() -> ContinuousClock.Instant? {
        firstChange?.advanced(by: maximumWait)
    }

    /// Elapsed time since the first uninspected change in the current coalescing window.
    public func pendingElapsed(at now: ContinuousClock.Instant) -> Duration {
        guard let firstChange else { return .zero }
        return max(.zero, firstChange.duration(to: now))
    }

    /// Remaining time until the maximum-wait deadline, or `nil` when no changes are pending.
    public func remainingUntilDeadline(at now: ContinuousClock.Instant) -> Duration? {
        guard let target = deadline() else { return nil }
        return max(.zero, now.duration(to: target))
    }

    /// Whether the current coalescing window has reached or passed `maximumWait` at `now`.
    public func isAtDeadline(at now: ContinuousClock.Instant) -> Bool {
        guard let remaining = remainingUntilDeadline(at: now) else { return false }
        return remaining == .zero
    }

    /// Marks the current batch as flushed, resets pending state, and returns how many changes were coalesced.
    @discardableResult
    public mutating func flushNow() -> Int {
        let count = pendingChangeCount
        reset()
        return count
    }

    /// Call when the wait is over, or when it is abandoned.
    public mutating func reset() {
        firstChange = nil
        lastChange = nil
        pendingChangeCount = 0
    }
}
