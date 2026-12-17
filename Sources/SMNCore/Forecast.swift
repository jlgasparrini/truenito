import Foundation

/// Hourly forecast from Open-Meteo (free, no key), turned into `HourPoint`s once when decoded.
public struct HourlyForecast: Decodable, Sendable {
    public let hours: [HourPoint]

    public let days: [DayForecast]

    public init(hours: [HourPoint], days: [DayForecast] = []) {
        self.hours = hours
        self.days = days
    }

    public static func url(for c: Coordinate) -> URL {
        URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(c.lat)&longitude=\(c.lon)"
            + "&hourly=precipitation,wind_gusts_10m,weather_code,snowfall"
            + "&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=7")!
    }

    private struct Raw: Decodable {
        struct Hourly: Decodable {
            let time: [String]
            let precipitation: [Double?]
            let wind_gusts_10m: [Double?]
            let weather_code: [Int?]
            let snowfall: [Double?]
        }
        struct Daily: Decodable {
            let time: [String]
            let weather_code: [Int?]
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
        }
        let hourly: Hourly
        let daily: Daily?
        let utc_offset_seconds: Int
    }

    /// Missing values count as zero.
    public init(from decoder: Decoder) throws {
        let raw = try Raw(from: decoder)
        let h = raw.hourly
        let dates = openMeteoDates(h.time, format: "yyyy-MM-dd'T'HH:mm", offset: raw.utc_offset_seconds)
        hours = h.time.indices.compactMap { i in
            guard let t = dates[i] else { return nil }
            return HourPoint(date: t,
                             precipitation: (h.precipitation[safe: i] ?? nil) ?? 0,
                             gust: (h.wind_gusts_10m[safe: i] ?? nil) ?? 0,
                             weatherCode: h.weather_code[safe: i] ?? nil,
                             snowfall: (h.snowfall[safe: i] ?? nil) ?? 0)
        }
        let dayDates = openMeteoDates(raw.daily?.time ?? [], format: "yyyy-MM-dd", offset: raw.utc_offset_seconds)
        days = dayDates.indices.compactMap { i in
            guard let d = raw.daily, let date = dayDates[i] else { return nil }
            return DayForecast(date: date, weatherCode: d.weather_code[safe: i] ?? nil,
                               max: d.temperature_2m_max[safe: i] ?? nil, min: d.temperature_2m_min[safe: i] ?? nil)
        }
    }
}

/// Thresholds for "be careful" hours. Rough, conservative values.
let thunderCodes = 95...99        // WMO weather codes for thunderstorms
let heavyRainMM = 2.0
let strongGustKMH = 50.0

/// One forecast hour, ready for charts and risk checks.
public struct HourPoint: Identifiable, Equatable, Sendable {
    public let date: Date
    public let precipitation: Double      // mm
    public let gust: Double               // km/h
    public let weatherCode: Int?
    public let snowfall: Double           // cm
    public var id: Date { date }

    public init(date: Date, precipitation: Double, gust: Double, weatherCode: Int?, snowfall: Double) {
        self.date = date
        self.precipitation = precipitation
        self.gust = gust
        self.weatherCode = weatherCode
        self.snowfall = snowfall
    }

    /// Why this hour deserves care; empty when it doesn't.
    public var risks: [String] {
        var r: [String] = []
        if let c = weatherCode, thunderCodes.contains(c) { r.append("tormenta") }
        if precipitation >= heavyRainMM { r.append("lluvia fuerte") }
        if gust >= strongGustKMH { r.append("ráfagas") }
        if snowfall > 0 { r.append("nieve") }
        return r
    }
}

extension HourlyForecast {
    /// Hours overlapping `from..<to`.
    public func points(from: Date, to: Date) -> [HourPoint] {
        hours.filter { $0.date.addingTimeInterval(3600) > from && $0.date < to }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
