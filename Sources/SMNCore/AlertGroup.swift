import Foundation

/// All active alerts for one phenomenon. SMN splits a storm into several files by time slot and
/// zone ("amarilla hasta 20:59", "naranja hasta 02:59"), so the panel shows one row per group.
public struct AlertGroup: Identifiable, Sendable {
    public struct Step: Equatable, Sendable {
        public let level: AlertLevel
        public let start: Date?         // nil: already in force, start unknown
        public let until: Date?

        public func hasStarted(at now: Date) -> Bool { (start ?? .distantPast) <= now }
    }

    public let alerts: [CAPAlert]         // sorted by expiry

    public var id: String { worst.eventKey }
    public var worst: CAPAlert { mostSevere(alerts)! }
    public var isShortTerm: Bool { worst.isShortTerm }
    public var mentionsHail: Bool { alerts.contains(where: \.mentionsHail) }

    /// Levels in time order, the highest one wherever files overlap, equal neighbours merged.
    /// Slots may start later than now and leave hours without any alert between them.
    /// Steps already over are left out (the last one stays until the next check drops its alert).
    public func timeline(at now: Date) -> [Step] {
        // No onset means it is already happening (short-term notices).
        let slots = alerts.map { (start: $0.onset ?? .distantPast, end: $0.expires ?? .distantFuture, level: $0.level) }
        let edges = Set(slots.flatMap { [$0.start, $0.end] }).sorted()
        var steps: [Step] = []
        for (start, end) in zip(edges, edges.dropFirst()) {
            guard let level = slots.filter({ $0.start <= start && $0.end >= end }).map(\.level).max() else { continue }
            let until = end == .distantFuture ? nil : end
            // SMN slots end at 20:59:59 and the next starts at 21:00:00: that second is not a gap.
            if let last = steps.last, last.level == level, let lastEnd = last.until, start.timeIntervalSince(lastEnd) <= 60 {
                steps[steps.count - 1] = Step(level: level, start: last.start, until: until)
            } else {
                steps.append(Step(level: level, start: start == .distantPast ? nil : start, until: until))
            }
        }
        let left = steps.filter { ($0.until ?? .distantFuture) > now }
        return left.isEmpty ? steps.suffix(1) : left
    }
}

/// Groups alerts by phenomenon (short-term notices apart), most urgent first:
/// notices happening now, then the highest level, then the one ending soonest.
public func groupAlerts(_ alerts: [CAPAlert]) -> [AlertGroup] {
    let byKey = Dictionary(grouping: alerts, by: \.eventKey)
    return byKey.values
        .map { AlertGroup(alerts: $0.sorted { ($0.expires ?? .distantFuture) < ($1.expires ?? .distantFuture) }) }
        .sorted { a, b in
            let ka = (a.isShortTerm ? 1 : 0, a.worst.level), kb = (b.isShortTerm ? 1 : 0, b.worst.level)
            if ka != kb { return ka > kb }
            return (a.alerts.first?.expires ?? .distantFuture) < (b.alerts.first?.expires ?? .distantFuture)
        }
}
