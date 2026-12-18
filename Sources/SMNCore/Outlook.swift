import Foundation

/// How much care an hour deserves according to the forecast. Our own estimate, never an SMN level.
public enum Risk: Int, Comparable, CaseIterable, Sendable {
    case none, low, moderate, high
    public static func < (a: Risk, b: Risk) -> Bool { a.rawValue < b.rawValue }

    public var name: String {
        switch self {
        case .none: "sin riesgo"
        case .low: "bajo"
        case .moderate: "moderado"
        case .high: "alto"
        }
    }
}

extension HourPoint {
    /// `.none` exactly when `risks` is empty. Rough steps; a storm with another strong factor is high.
    public var risk: Risk {
        func step(_ value: Double, _ low: Double, _ moderate: Double, _ high: Double) -> Risk {
            value >= high ? .high : value >= moderate ? .moderate : value >= low ? .low : .none
        }
        let others = max(step(precipitation, heavyRainMM, 7, 15), step(gust, strongGustKMH, 65, 90),
                         snowfall > 0 ? max(.low, step(snowfall, 0, 1, 3)) : .none)
        guard risks.contains("tormenta") else { return others }
        return others >= .moderate ? .high : .moderate
    }
}

/// The stretch of hours that matters most: the first one at the highest risk.
public struct Outlook: Equatable, Sendable {
    public let risk: Risk
    public let reason: String
    public let start: Date
    public let end: Date                 // exclusive
    /// When a later, separate stretch of moderate or high risk starts.
    public let next: Date?

    /// Nil when no hour is risky.
    public init?(_ points: [HourPoint]) {
        guard let worst = points.map(\.risk).max(), worst > .none,
              let i = points.firstIndex(where: { $0.risk == worst }) else { return nil }
        let stretch = points[i...].prefix { $0.risk == worst }
        risk = worst
        reason = points[i].risks[0]
        start = points[i].date
        end = stretch.last!.date.addingTimeInterval(3600)
        // The same storm tapering off is not a second one: there must be a calmer hour in between.
        next = points[stretch.endIndex...].drop { $0.risk >= .moderate }.first { $0.risk >= .moderate }?.date
    }

    /// "Riesgo moderado de tormenta desde las 14 h".
    public func title(now: Date, calendar: Calendar = .current) -> String {
        let name = "Riesgo \(risk.name) de \(reason)"
        if start <= now { return name + " ahora" }
        return name + (isTomorrow(start, now, calendar) ? " mañana" : "") + " desde \(clock(start, calendar))"
    }

    /// "De 14 a 16 h", for a row that already names the day.
    public func hoursOfDay(calendar: Calendar = .current) -> String {
        let text = hoursText(from: start, to: end, now: start, calendar: calendar)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// "de 14 a 16 h", "mañana de 11 a 13 h".
    public func hours(now: Date, calendar: Calendar = .current) -> String {
        hoursText(from: max(start, now), to: end, now: now, calendar: calendar)
    }

    /// "Hasta las 16 h. Puede volver mañana desde las 11 h."
    public func detail(now: Date, calendar: Calendar = .current) -> String {
        var text = "Hasta \(clock(end, calendar))."
        if let next { text += " Puede volver\(isTomorrow(next, now, calendar) ? " mañana" : "") desde \(clock(next, calendar))." }
        return text
    }
}

/// "en 40 min", "en 3 h"; nil when it's past or more than two days away, where the date alone reads better.
public func timeLeft(until date: Date, now: Date) -> String? {
    let minutes = Int((date.timeIntervalSince(now) / 60).rounded())
    switch minutes {
    case ..<1: return nil
    case ..<60: return "en \(minutes) min"
    case ...(48 * 60): return "en \(Int((Double(minutes) / 60).rounded())) h"
    default: return nil
    }
}

private func isTomorrow(_ date: Date, _ now: Date, _ calendar: Calendar) -> Bool { !calendar.isDate(date, inSameDayAs: now) }

/// "las 14 h", "la 1 h".
private func clock(_ date: Date, _ calendar: Calendar) -> String {
    let h = calendar.component(.hour, from: date)
    return (h == 1 ? "la" : "las") + " \(h) h"
}

private func hoursText(from: Date, to: Date, now: Date, calendar: Calendar) -> String {
    let (a, b) = (calendar.component(.hour, from: from), calendar.component(.hour, from: to))
    return (isTomorrow(from, now, calendar) ? "mañana " : "") + "de \(a) a \(b) h"
}

// MARK: - Words for notifications

/// One thing to do, short enough for a banner. Condensed from the SMN's own recommendations.
public func advice(event: String, hail: Bool = false, shortTerm: Bool = false) -> String {
    let e = event.uppercased()
    if e.contains("TORMENTA") {
        if shortTerm { return hail ? "Buscá techo ya y, si podés, guardá el auto." : "Buscá techo y alejate de árboles y postes." }
        return hail ? "Guardá el auto y quedate bajo techo mientras pase." : "Quedate bajo techo mientras pase."
    }
    if e.contains("ZONDA") { return "Cerrá puertas y ventanas y no enciendas fuego." }
    if e.contains("VIENTO") { return "Asegurá lo que pueda volarse y no estaciones bajo árboles." }
    if e.contains("LLUVIA") { return "Si salís, ojo con las calles que se inundan." }
    if e.contains("NEV") || e.contains("NIEVE") { return "Evitá viajar; si salís, llevá abrigo." }
    return "Mirá las recomendaciones en el panel."
}

/// Body of an alert notification: when it's most likely, what it may bring and what to do.
public func noticeBody(_ alert: CAPAlert, hours: [HourPoint], now: Date, calendar: Calendar = .current) -> String {
    let (from, to) = (alert.onset ?? now, alert.expires ?? .distantFuture)
    let covered = hours.filter { $0.date.addingTimeInterval(3600) > from && $0.date < to }
    var parts: [String] = []
    if !alert.isShortTerm, let o = Outlook(covered) { parts.append("Lo más probable: \(o.hours(now: now, calendar: calendar)).") }
    if alert.mentionsHail { parts.append("Puede caer granizo.") }
    parts.append(advice(event: alert.event, hail: alert.mentionsHail, shortTerm: alert.isShortTerm))
    return parts.joined(separator: " ")
}

// MARK: - Advance notice

/// When to tell the user about a risky day, alert or not.
public enum BriefingTime: String, CaseIterable, Sendable {
    case off, morning, evening
}

public struct Briefing: Equatable, Sendable {
    public let title: String
    public let body: String
}

/// At most one per day: from 8 h for today, or from 20 h for tomorrow. Nil while there's nothing worth
/// saying (below moderate risk); it keeps looking during the window, since the Mac may have been asleep.
public func briefing(_ places: [Place], time: BriefingTime, now: Date, lastSent: Date?,
                     calendar: Calendar = .current) -> Briefing? {
    let hour = calendar.component(.hour, from: now)
    let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
    let range: (from: Date, to: Date)
    switch time {
    case .morning where (8..<12).contains(hour): range = (now, midnight)
    case .evening where hour >= 20: range = (midnight, calendar.date(byAdding: .day, value: 1, to: midnight)!)
    default: return nil
    }
    if let lastSent, calendar.isDate(lastSent, inSameDayAs: now) { return nil }
    let risky = places.compactMap { place -> (name: String, outlook: Outlook, models: Agreement?)? in
        guard let o = place.forecast.flatMap({ Outlook($0.points(from: range.from, to: range.to)) }), o.risk >= .moderate
        else { return nil }
        return (place.city.name, o, place.models?.agreement(with: o))
    }
    guard let worst = risky.max(by: { $0.outlook.risk < $1.outlook.risk })?.outlook else { return nil }
    let day = time == .morning ? "Hoy" : "Mañana"
    let lines = risky.map { item in
        let h = hoursText(from: max(item.outlook.start, range.from), to: item.outlook.end, now: range.from, calendar: calendar)
        let reason = item.outlook.reason == worst.reason ? "" : "\(item.outlook.reason), "
        return places.count > 1 ? "\(shortName(item.name)): \(reason)\(h)" : h.prefix(1).uppercased() + h.dropFirst()
    }
    let models = risky.count == 1 ? risky[0].models.map { " \($0.text)." } ?? "" : ""
    return Briefing(title: "\(day) hay riesgo \(worst.risk.name) de \(worst.reason)",
                    body: lines.joined(separator: " · ") + "." + models + " Puede adelantarse; si el SMN emite una alerta, te aviso.")
}

/// "Ciudad de Río Cuarto, Provincia de Córdoba" -> "Río Cuarto".
public func shortName(_ name: String) -> String {
    cleanCityName(name.split(separator: ",").first.map(String.init) ?? name)
}

/// "Ciudad de Río Cuarto" -> "Río Cuarto": GeoNames' formal name for some cities, which nobody uses.
/// "Ciudad del Libertador…" and "Ciudad Evita" are names in their own right and stay.
public func cleanCityName(_ name: String) -> String {
    name.hasPrefix("Ciudad de ") ? String(name.dropFirst(10)) : name
}
