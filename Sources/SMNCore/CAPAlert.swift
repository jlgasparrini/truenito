import Foundation

public struct Coordinate: Hashable, Codable, Sendable {
    public var lat: Double
    public var lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
}

/// One SMN alert or short-term notice, parsed from a CAP 1.2 XML file.
public struct CAPAlert: Identifiable, Hashable, Sendable {
    public var identifier = ""
    public var event = ""
    public var headline = ""
    public var description = ""
    public var instruction = ""
    public var severity = ""
    public var areaDesc = ""
    public var onset: Date?
    public var expires: Date?
    public var polygons: [[Coordinate]] = []
    public var url: URL?

    public init() {}

    public var id: String { identifier }
    /// One phenomenon across SMN's re-issues and time slots; short-term notices kept apart.
    public var eventKey: String { (isShortTerm ? "ACP:" : "") + event.uppercased() }
    public var level: AlertLevel { AlertLevel(severity: severity, headline: headline) }
    /// "Aviso a muy corto plazo": the storm is already happening.
    public var isShortTerm: Bool { url?.path.contains("avisocortoplazo") == true }
    public var mentionsHail: Bool { (headline + " " + description).uppercased().contains("GRANIZO") }
    public var title: String { headline.isEmpty ? event : headline }
    /// "Alerta naranja" or, for short-term notices, "Aviso naranja".
    public var levelLabel: String { isShortTerm ? "Aviso \(level.name(feminine: false))" : "Alerta \(level.name())" }

    public func isActive(at now: Date) -> Bool { (expires ?? .distantFuture) > now }
    public func contains(_ point: Coordinate) -> Bool { polygons.contains { pointInPolygon(point, $0) } }

    /// SF Symbol for the phenomenon. Short-term notices get a filled warning triangle so they stand
    /// out from the outlined weather glyphs.
    public var symbolName: String {
        if isShortTerm { return "exclamationmark.triangle.fill" }
        let text = (event + " " + headline).uppercased()
        if text.contains("TORMENTA") { return "cloud.bolt.rain" }
        if text.contains("NEV") || text.contains("NIEVE") { return "snowflake" }
        if text.contains("VIENTO") || text.contains("ZONDA") { return "wind" }
        if text.contains("LLUVIA") { return "cloud.heavyrain" }
        return "cloud"
    }
}

/// The alert that should drive the icon: highest level; on a tie, the short-term notice.
public func mostSevere(_ alerts: [CAPAlert]) -> CAPAlert? {
    alerts.max { ($0.level, $0.isShortTerm ? 1 : 0) < ($1.level, $1.isShortTerm ? 1 : 0) }
}

/// Ray-casting test; polygons are small enough that lat/lon can be treated as planar.
func pointInPolygon(_ p: Coordinate, _ polygon: [Coordinate]) -> Bool {
    guard polygon.count >= 3 else { return false }
    var inside = false
    var j = polygon.count - 1
    for i in polygon.indices {
        let a = polygon[i], b = polygon[j]
        if (a.lat > p.lat) != (b.lat > p.lat),
           p.lon < (b.lon - a.lon) * (p.lat - a.lat) / (b.lat - a.lat) + a.lon {
            inside.toggle()
        }
        j = i
    }
    return inside
}

/// SMN re-issues each alert with a new identifier on every update, so notify per event instead:
/// only when an event appears or its level rises. `previous` maps event key -> level last notified.
public func alertsToNotify(active: [CAPAlert], previous: [String: AlertLevel])
    -> (notify: [CAPAlert], state: [String: AlertLevel]) {
    var worst: [String: CAPAlert] = [:]
    for a in active {
        if let w = worst[a.eventKey], w.level >= a.level { continue }
        worst[a.eventKey] = a
    }
    let state = worst.mapValues(\.level)
    let notify = worst.values.filter { a in previous[a.eventKey].map { a.level > $0 } ?? true }
    return (notify.sorted { $0.level > $1.level }, state)
}

extension CAPAlert {
    /// Event name for display: SMN short-term notices come in ALL CAPS ("TORMENTAS FUERTES" -> "Tormentas fuertes").
    public var displayEvent: String { sentenceCased(event) }
    public var displayDescription: String { sentenceCased(description) }

    /// "30 a 70 mm" (or cm of snow). SMN descriptions are templates: the figures are what changes between alerts.
    public var accumulation: String? {
        description.firstMatch(of: /(?i)entre (\d+) y (\d+) (mm|cm)/).map { "\($0.1) a \($0.2) \($0.3)" }
    }

    /// "más de 90 km/h" or "hasta 90 km/h"; nil when the text gives no figure for gusts.
    public var gusts: String? {
        description.firstMatch(of: /(?i)r[áa]fagas[^.]*?(superar los|hasta) (\d+) km\/h/)
            .map { "\($0.1.lowercased() == "hasta" ? "hasta" : "más de") \($0.2) km/h" }
    }

    /// SMN recommendations as separate steps. Alerts number them ("1- Evitá salir. 2- No saques…");
    /// short-term notices write plain sentences.
    public var instructionSteps: [String] {
        let numbered = instruction.replacingOccurrences(of: #"(^|\s)\d+\s*-\s*"#, with: "\n", options: .regularExpression)
        let parts = numbered.contains("\n") ? numbered.components(separatedBy: "\n")
                                            : instruction.components(separatedBy: ". ")
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))) }
            .filter { !$0.isEmpty }
    }
}

/// "TORMENTAS FUERTES CON GRANIZO" -> "Tormentas fuertes con granizo"; mixed-case text is left alone.
public func sentenceCased(_ s: String) -> String {
    guard s == s.uppercased(), s.contains(where: \.isLetter) else { return s }
    let lower = s.lowercased(with: Locale(identifier: "es_AR"))
    return lower.prefix(1).uppercased() + lower.dropFirst()
}

extension City: Identifiable {
    public var id: String { "\(name)|\(coordinate.lat)|\(coordinate.lon)" }
}
