import Foundation
import PortierCore

enum Wording {
    /// The interface is in English, so durations and sizes must not follow the system language.
    private static let locale = Locale(identifier: "en_US")

    /// Who opened the port, such as "Paseo › Claude Code" or "You · Ghostty".
    static func origin(_ entry: PortEntry) -> String {
        if entry.isContainer { return "container" }
        if entry.category == .system { return "app" }
        guard let origin = entry.origin else { return "Unknown origin" }
        return origin.openedByAgent ? origin.label : "You · \(origin.label)"
    }

    /// "agent closed 10 days ago", or nil while the session is open or its state is unknown.
    static func session(_ entry: PortEntry) -> String? {
        guard case .ended(let date) = entry.session, let origin = entry.origin else { return nil }
        let opener = origin.openedByAgent ? "agent" : "terminal"
        guard let date, Date().timeIntervalSince(date) >= 60 else {
            return "\(opener) just closed"
        }
        return "\(opener) closed \(duration(since: date)) ago"
    }

    static func detail(_ entry: PortEntry) -> String {
        var parts: [String] = []
        if case .container(_, let name) = entry.owner { parts.append(name) } else { parts.append(origin(entry)) }
        if let session = session(entry) {
            parts.append(session)
        } else if let start = entry.startedAt {
            parts.append("running for \(duration(since: start))")
        }
        if let bytes = entry.memoryBytes {
            parts.append(Int64(clamping: bytes).formatted(.byteCount(style: .memory).locale(locale)))
        }
        return parts.joined(separator: " · ")
    }

    private static func duration(since date: Date) -> String {
        Duration.seconds(max(Date().timeIntervalSince(date), 60)).formatted(
            .units(
                allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 1,
                fractionalPart: .hide(rounded: .down)
            ).locale(locale))
    }
}
