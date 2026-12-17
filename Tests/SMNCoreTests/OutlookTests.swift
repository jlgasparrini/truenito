import Foundation
import Testing
@testable import SMNCore

@Suite("Outlook and advance notice")
struct OutlookTests {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: -10800)!
        return c
    }
    /// Day 17 at `hour`; 24 and up is the next day.
    func at(_ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 17))!.addingTimeInterval(Double(hour) * 3600)
    }
    func point(_ hour: Int, rain: Double = 0, gust: Double = 0, code: Int? = nil, snow: Double = 0) -> HourPoint {
        HourPoint(date: at(hour), precipitation: rain, gust: gust, weatherCode: code, snowfall: snow)
    }
    /// Calm hours except the given ones.
    func day(_ from: Int, _ to: Int, _ risky: [HourPoint]) -> [HourPoint] {
        (from..<to).map { h in risky.first { $0.date == at(h) } ?? point(h) }
    }

    @Test func riskStepsMatchTheReasons() {
        #expect(point(0).risk == .none)
        #expect(point(0, rain: 2).risk == .low)
        #expect(point(0, gust: 65).risk == .moderate)
        #expect(point(0, rain: 0.3, code: 95).risk == .moderate)
        #expect(point(0, rain: 8, code: 95).risk == .high)
        #expect(point(0, snow: 0.1).risk == .low)
        for p in [point(0), point(0, rain: 1.9, gust: 49), point(0, rain: 2), point(0, code: 96), point(0, snow: 0.1)] {
            #expect((p.risk == .none) == p.risks.isEmpty)
        }
    }

    /// The real forecast for Río Cuarto on 2026-12-17: storm at 14 and 15 h, another one the next day at 11.
    @Test func namesTheFirstWorstStretchAndTheNextOne() throws {
        let o = try #require(Outlook(day(10, 36, [point(14, code: 95), point(15, rain: 1.7, code: 95),
                                                  point(35, rain: 6.6, code: 96)])))
        #expect(o.title(now: at(10), calendar: calendar) == "Riesgo moderado de tormenta desde las 14 h")
        #expect(o.detail(now: at(10), calendar: calendar) == "Hasta las 16 h. Puede volver mañana desde las 11 h.")
        #expect(o.hours(now: at(10), calendar: calendar) == "de 14 a 16 h")
        #expect(o.title(now: at(14), calendar: calendar) == "Riesgo moderado de tormenta ahora")
        #expect(Outlook(day(0, 24, [])) == nil)
    }

    @Test func aStormFadingOutIsNotASecondOne() throws {
        let o = try #require(Outlook(day(0, 24, [point(5, rain: 9, code: 95), point(6, code: 95), point(7, rain: 3)])))
        #expect(o.risk == .high && o.end == at(6) && o.next == nil)
    }

    @Test func noticeBodySaysWhenWhatAndWhatToDo() {
        var a = alert("1", "Tormentas", "Severe")
        a.description = "Tormentas con ocasional granizo."
        (a.onset, a.expires) = (at(12), at(18))
        // The 8 h storm is outside the alert's hours.
        let hours = day(0, 24, [point(8, rain: 9, code: 95), point(14, code: 95), point(15, code: 95)])
        #expect(noticeBody(a, hours: hours, now: at(6), calendar: calendar)
                == "Lo más probable: de 14 a 16 h. Puede caer granizo. Guardá el auto y quedate bajo techo mientras pase.")
        #expect(noticeBody(alert("2", "Viento", "Moderate"), hours: [], now: at(6), calendar: calendar)
                == "Asegurá lo que pueda volarse y no estaciones bajo árboles.")
    }

    func place(_ name: String, _ hours: [HourPoint]) -> Place {
        Place(city: City(name: name, coordinate: riocuarto), alerts: [], forecast: HourlyForecast(hours: hours))
    }

    @Test func morningNoticeOncePerDay() {
        let places = [place("Ciudad de Río Cuarto, Provincia de Córdoba", day(0, 48, [point(14, code: 95)]))]
        func at8(_ last: Date?) -> Briefing? { briefing(places, time: .morning, now: at(8), lastSent: last, calendar: calendar) }
        #expect(at8(nil)?.title == "Hoy hay riesgo moderado de tormenta")
        #expect(at8(nil)?.body.hasPrefix("De 14 a 15 h.") == true)
        #expect(at8(at(-16)) != nil)                // sent yesterday
        #expect(at8(at(7)) == nil)                  // already sent today
        #expect(briefing(places, time: .morning, now: at(7), lastSent: nil, calendar: calendar) == nil)
        #expect(briefing(places, time: .off, now: at(8), lastSent: nil, calendar: calendar) == nil)
        #expect(briefing(places, time: .evening, now: at(21), lastSent: nil, calendar: calendar) == nil)   // tomorrow is calm
    }

    @Test func eveningNoticeLooksAtTomorrowAndNamesTheRiskyCities() {
        let places = [place("Ciudad de Río Cuarto, Provincia de Córdoba", day(0, 48, [point(35, code: 95)])),
                      place("Mendoza, Mendoza", day(0, 48, [point(40, rain: 2)]))]       // low: not worth a notice
        let b = briefing(places, time: .evening, now: at(20), lastSent: nil, calendar: calendar)
        #expect(b?.title == "Mañana hay riesgo moderado de tormenta")
        #expect(b?.body.hasPrefix("Río Cuarto: de 11 a 12 h.") == true)
    }
}
