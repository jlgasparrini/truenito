#if DEV_TOOLS
import Foundation
import SMNCore

/// Simulated situations for "Probar estados" (development builds only):
/// icon, blinking, sound, notification and panel without a real alert.
struct DemoState {
    let title: String
    let event: String
    let severity: String
    var headline = ""
    var shortTerm = false
    var description = ""
    /// Hours until it starts: the SMN often publishes alerts for the next day.
    var startsIn = 0.0
    /// One storm as the SMN sends it: two identical yellow files about to end, orange, and yellow again after a gap.
    var splitLikeSMN = false
    /// No alert, but the forecast has risky hours.
    var riskOnly = false
    /// Adds a second, calm city to show the panel with several cities.
    var otherCity = false
    var instruction = "1- Evitá salir. 2- Retirá objetos que puedan volarse. 3- Desconectá los electrodomésticos si ingresa agua."

    static let all: [DemoState] = [
        DemoState(title: "Sin alertas", event: "", severity: ""),
        DemoState(title: "🌦️ Sin alertas, con riesgo en el pronóstico", event: "", severity: "", riskOnly: true),
        DemoState(title: "🟡 Alerta amarilla por tormentas", event: "Tormentas", severity: "Moderate",
                  description: "Tormentas aisladas, algunas fuertes, con ocasional caída de granizo."),
        DemoState(title: "🟡 Alerta amarilla por nevadas", event: "Nevadas", severity: "Moderate",
                  description: "Nevadas de variada intensidad."),
        DemoState(title: "🟠 Alerta naranja por lluvias", event: "Lluvias", severity: "Severe",
                  description: "Lluvias intensas, acumulados de 70 a 100 mm."),
        DemoState(title: "🟠 Alerta naranja por viento zonda", event: "Viento Zonda", severity: "Severe",
                  description: "Ráfagas de hasta 90 km/h."),
        DemoState(title: "🔴 Alerta roja por tormentas", event: "Tormentas", severity: "Extreme",
                  description: "El área será afectada por tormentas fuertes, algunas severas. Las mismas podrán estar acompañadas por abundantes precipitaciones, granizo de diversos tamaños, ráfagas intensas que pueden superar los 90 km/h y frecuente actividad eléctrica. Se esperan valores de precipitación acumulada entre 70 y 120 mm en todo el periodo de alerta."),
        DemoState(title: "🟡→🟠 Tormenta en varios tramos (caso real)", event: "Tormentas", severity: "Moderate",
                  description: "El área será afectada por tormentas, algunas fuertes o puntualmente severas. Las mismas podrán estar acompañadas por fuertes precipitaciones en cortos períodos, frecuente actividad eléctrica, ocasional granizo y ráfagas intensas. Se esperan valores de precipitación acumulada entre 30 y 70 mm, que pueden ser superados en forma puntual.",
                  splitLikeSMN: true),
        DemoState(title: "🕒 Alerta amarilla que todavía no empezó", event: "Tormentas", severity: "Moderate",
                  description: "Tormentas aisladas, algunas fuertes.", startsIn: 12),
        DemoState(title: "🏙️ Dos ciudades, alerta en una", event: "Viento Zonda", severity: "Severe",
                  description: "Ráfagas de hasta 90 km/h.", otherCity: true),
        DemoState(title: "⚠️ Aviso naranja a corto plazo (granizo)", event: "TORMENTAS FUERTES", severity: "Severe",
                  headline: "AVISO NARANJA POR TORMENTAS FUERTES CON CAIDA DE GRANIZO", shortTerm: true,
                  description: "TORMENTAS FUERTES CON CAIDA DE GRANIZO",
                  instruction: "Retirá objetos sueltos. Cerrá y alejate de ventanas. Permanecé en lugares cerrados."),
    ]

    func alerts(now: Date) -> [CAPAlert] {
        guard var first = alert(now: now) else { return [] }
        guard splitLikeSMN else { return [first] }
        let hour = Calendar.current.dateInterval(of: .hour, for: now)!.start
        let at = { (hours: Double) in hour.addingTimeInterval(hours * 3600) }
        first.onset = at(-5)
        first.expires = at(1) - 1
        var twin = first
        twin.identifier = "demo-\(UUID().uuidString)"
        var later = first
        later.identifier = "demo-\(UUID().uuidString)"
        later.severity = "Severe"
        later.onset = at(1)
        later.expires = at(19) - 1
        var last = first
        last.identifier = "demo-\(UUID().uuidString)"
        last.onset = at(25)
        last.expires = at(31) - 1
        return [later, first, twin, last]
    }

    private func alert(now: Date) -> CAPAlert? {
        guard !event.isEmpty else { return nil }
        var a = CAPAlert()
        a.identifier = "demo-\(UUID().uuidString)"
        a.event = event
        a.headline = headline.isEmpty ? event : headline
        a.severity = severity
        a.description = description
        a.instruction = instruction
        if startsIn > 0 { a.onset = now.addingTimeInterval(startsIn * 3600) }
        a.expires = now.addingTimeInterval(shortTerm ? 3600 : (startsIn + 9) * 3600)
        a.url = URL(string: "https://ssl.smn.gob.ar/feeds/CAP/" + (shortTerm ? "avisocortoplazo/demo.xml" : "xml_generados/demo.xml"))
        return a
    }

    /// A plausible next 24 h: rain building up 2–5 h from now with storms and gusts.
    func hours(now: Date) -> [HourPoint] {
        let start = Calendar.current.dateInterval(of: .hour, for: now)!.start
        let rain: [Double] = [0, 0.4, 2.5, 7, 12, 6, 1.5, 0.3] + Array(repeating: 0, count: 10) + [0.5, 1.2, 0.4, 0, 0, 0]
        return rain.enumerated().map { i, mm in
            HourPoint(date: start.addingTimeInterval(Double(i) * 3600), precipitation: mm,
                      gust: (3...5).contains(i) ? 70 : 25, weatherCode: (3...5).contains(i) ? 95 : mm >= 1 ? 61 : i < 6 || i > 19 ? 3 : 1,
                      snowfall: event.uppercased().contains("NEV") && mm > 0 ? 1 : 0)
        }
    }

    /// Seven days with a calm one, a wet one and storms at different distances.
    static func week(now: Date) -> HourlyForecast {
        let midnight = Calendar.current.startOfDay(for: now)
        let codes = [95, 95, 3, 61, 95, 99, 0]
        let hours = (0..<7 * 24).map { i in
            let (day, hour) = (i / 24, i % 24), stormy = codes[day] >= 95 && (16..<19).contains(hour)
            return HourPoint(date: midnight.addingTimeInterval(Double(i) * 3600),
                             precipitation: stormy ? (day == 5 ? 9 : 2) : codes[day] == 61 && hour < 8 ? 0.6 : 0,
                             gust: 20, weatherCode: stormy ? codes[day] : 1, snowfall: 0)
        }
        let days = codes.enumerated().map { i, code in
            DayForecast(date: midnight.addingTimeInterval(Double(i) * 24 * 3600), weatherCode: code, max: Double(29 + i % 3), min: Double(18 + i % 4))
        }
        return HourlyForecast(hours: hours, days: days)
    }

    static func models(now: Date) -> ModelRuns {
        let hours = week(now: now).hours
        let calm = hours.map { HourPoint(date: $0.date, precipitation: 0, gust: 10, weatherCode: 1, snowfall: 0) }
        return ModelRuns(runs: [hours, calm, hours])
    }
}
#endif
