import Foundation

/// The same days according to other weather models, to tell how far to trust the main forecast.
public struct ModelRuns: Decodable, Sendable {
    static let names = ["gfs_seamless", "ecmwf_ifs025", "icon_seamless"]
    public let runs: [[HourPoint]]

    public init(runs: [[HourPoint]]) { self.runs = runs }

    public static func url(for c: Coordinate) -> URL {
        URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(c.lat)&longitude=\(c.lon)"
            + "&hourly=precipitation,wind_gusts_10m,weather_code,snowfall&models=" + names.joined(separator: ",")
            + "&timezone=auto&forecast_days=7")!
    }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Key.self)
        let hourly = try root.nestedContainer(keyedBy: Key.self, forKey: Key(stringValue: "hourly"))
        let dates = openMeteoDates(try hourly.decode([String].self, forKey: Key(stringValue: "time")), format: "yyyy-MM-dd'T'HH:mm",
                                   offset: try root.decode(Int.self, forKey: Key(stringValue: "utc_offset_seconds")))
        runs = Self.names.map { model in
            func values(_ name: String) -> [Double?] {
                (try? hourly.decode([Double?].self, forKey: Key(stringValue: "\(name)_\(model)"))) ?? []
            }
            let rain = values("precipitation"), gust = values("wind_gusts_10m"), code = values("weather_code"), snow = values("snowfall")
            return dates.indices.compactMap { i in
                // Without rain data the model says nothing about this hour; it must not count as "no risk".
                guard let date = dates[i], let mm = rain[safe: i] ?? nil else { return nil }
                return HourPoint(date: date, precipitation: mm, gust: (gust[safe: i] ?? nil) ?? 0,
                                 weatherCode: (code[safe: i] ?? nil).map { Int($0) }, snowfall: (snow[safe: i] ?? nil) ?? 0)
            }
        }
    }

    /// How many models also see some risk between `from` and `to`. Nil without data.
    public func agreement(from: Date, to: Date) -> Agreement? {
        let covering = runs.map { $0.filter { $0.date >= from && $0.date < to } }.filter { !$0.isEmpty }
        guard !covering.isEmpty else { return nil }
        return Agreement(yes: covering.filter { $0.contains { $0.risk > .none } }.count, total: covering.count)
    }

    /// Models rarely agree on the exact hour of a storm: three hours either side still counts.
    public func agreement(with o: Outlook) -> Agreement? {
        agreement(from: o.start.addingTimeInterval(-3 * 3600), to: o.end.addingTimeInterval(3 * 3600))
    }
}

public struct Agreement: Equatable, Sendable {
    public let yes: Int
    public let total: Int

    public var text: String {
        switch yes {
        case 0: "Otros \(total) modelos no lo marcan"
        case total: "Otros \(total) modelos coinciden"
        case 1: "Coincide 1 de otros \(total) modelos"
        default: "Coinciden \(yes) de otros \(total) modelos"
        }
    }
}

/// One day of the main forecast.
public struct DayForecast: Identifiable, Equatable, Sendable {
    public let date: Date                // its midnight
    public let weatherCode: Int?
    public let max: Double?
    public let min: Double?
    public var id: Date { date }

    public init(date: Date, weatherCode: Int?, max: Double?, min: Double?) {
        self.date = date
        self.weatherCode = weatherCode
        self.max = max
        self.min = min
    }
}

extension HourlyForecast {
    public func points(of day: DayForecast) -> [HourPoint] {
        hours.filter { $0.date >= day.date && $0.date < day.date.addingTimeInterval(24 * 3600) }
    }
}

func openMeteoDates(_ texts: [String], format: String, offset: Int) -> [Date?] {
    let f = DateFormatter()
    f.dateFormat = format
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(secondsFromGMT: offset)
    return texts.map(f.date(from:))
}
