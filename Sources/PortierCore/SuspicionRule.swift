import Foundation

/// A port is only suspected when every condition holds, because a wrong guess invites the user to stop real work.
public struct SuspicionRule: Sendable {
    public var idleThreshold: TimeInterval

    public init(idleThreshold: TimeInterval) { self.idleThreshold = idleThreshold }

    public func isSuspected(_ entry: PortEntry, isDismissed: Bool) -> Bool {
        guard entry.category == .user, !entry.isContainer, entry.origin != nil else { return false }
        guard case .ended = entry.session else { return false }
        return entry.idleSeconds >= idleThreshold && !entry.isKept && !isDismissed
    }
}
