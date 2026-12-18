import Combine
import Foundation
import os

private let log = Logger(subsystem: "io.github.jlgasparrini.truenito", category: "monitor")

/// Polls the SMN CAP feed and tracks which alerts cover each of the user's cities.
/// Network, disk and clock are injected so the whole flow can be tested without the real SMN.
@MainActor
public final class AlertMonitor: ObservableObject {
    public static let feedURL = URL(string: "https://ssl.smn.gob.ar/CAP/AR.php")!

    @Published public private(set) var places: [Place] = []
    @Published public private(set) var pendingZones = 0
    @Published public private(set) var lastCheck: Date?
    @Published public private(set) var lastError: String?

    private let http: HTTPClient
    private let store: CAPStore
    private let defaults: UserDefaults
    private let maxDownloads: Int
    private let now: @Sendable () -> Date
    private var cache: [URL: CAPAlert?] = [:]      // .some(nil): downloaded, but not a usable alert
    private var weatherFetchedAt: Date?
    /// Open-Meteo refreshes current conditions every 15 min; asking more often only costs requests.
    static let weatherInterval: TimeInterval = 15 * 60
    /// Without an alert the hourly forecast only feeds the risk line and the advance notice.
    static let calmForecastInterval: TimeInterval = 3 * 3600
    private var forecastFetchedAt: [City: Date] = [:]
    /// Global models run every 6 h or so; they only add confidence, so 3 h is always enough.
    private var modelsFetchedAt: [City: Date] = [:]
    /// True while a check runs; the panel shows a spinner instead of the refresh button.
    @Published public private(set) var isChecking = false

    private enum Key {
        static let notified = "notifiedLevels"     // [city|event key: AlertLevel.rawValue]
        static let escalations = "escalationsSent"
        static let region = "region"
    }

    /// `maxDownloadsPerCheck`: SMN allows 180 XML requests per 10 min; 80 per 5-min check plus the feed stays under it.
    /// Moves what was already notified for a city to its new name, so renaming it doesn't repeat notices.
    public nonisolated static func renameCity(_ old: String, to new: String, in defaults: UserDefaults = .standard) {
        func moved(_ key: String) -> String { key.hasPrefix(old + "|") ? new + key.dropFirst(old.count) : key }
        if let levels = defaults.dictionary(forKey: Key.notified) {
            defaults.set(Dictionary(levels.map { (moved($0.key), $0.value) }) { a, _ in a }, forKey: Key.notified)
        }
        if let sent = defaults.stringArray(forKey: Key.escalations) {
            defaults.set(sent.map(moved), forKey: Key.escalations)
        }
    }

    public init(http: HTTPClient = URLSessionHTTPClient(), store: CAPStore = DiskCAPStore.standard,
                defaults: UserDefaults = .standard, maxDownloadsPerCheck: Int = 80,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.http = http
        self.store = store
        self.defaults = defaults
        self.maxDownloads = maxDownloadsPerCheck
        self.now = now
    }

    /// Every alert in force for any of the cities.
    public var alerts: [CAPAlert] { places.flatMap(\.alerts) }

    /// Refreshes `places` for `cities` and returns what deserves a notification.
    @discardableResult
    public func check(_ cities: [City]) async -> [Notice] {
        guard !isChecking else { return [] }       // wake, timer and manual refresh can overlap
        isChecking = true
        defer { isChecking = false; lastCheck = now() }
        do {
            let links = capLinks(in: String(decoding: try await http.data(from: Self.feedURL), as: UTF8.self))
            guard !links.isEmpty else { throw FetchError.emptyFeed }
            await loadAlerts(links)

            let current = now()
            var seen = Set<String>()
            let inForce = links.compactMap { cache[$0] ?? nil }
                .filter { $0.isActive(at: current) && seen.insert($0.identifier).inserted }
                .sorted { ($0.expires ?? .distantFuture) < ($1.expires ?? .distantFuture) }
            var found = cities.map { city in Place(city: city, alerts: inForce.filter { $0.contains(city.coordinate) }) }
            if let region = found.lazy.flatMap(\.alerts).compactMap({ $0.url.flatMap(capRegion) }).first {
                defaults.set(region, forKey: Key.region)
            }
            // Weather only enriches the panel: a failure must never hold back an SMN alert, and neither should
            // a slow server, so everything is asked at once (one timeout at most, not one per request).
            let weatherDue = weatherFetchedAt.map { current.timeIntervalSince($0) >= Self.weatherInterval } ?? true
            let http = self.http
            await withTaskGroup(of: (Int, CurrentWeather?, HourlyForecast?, ModelRuns?).self) { group in
                for i in found.indices {
                    let city = found[i].city, c = city.coordinate
                    let before = places.first { $0.city == city }
                    (found[i].current, found[i].forecast, found[i].models) = (before?.current, before?.forecast, before?.models)
                    func age(_ date: Date?) -> TimeInterval { date.map { current.timeIntervalSince($0) } ?? .infinity }
                    let currentDue = weatherDue || before?.current == nil
                    let forecastDue = age(forecastFetchedAt[city])
                        >= (found[i].alerts.isEmpty ? Self.calmForecastInterval : Self.weatherInterval)
                    let modelsDue = age(modelsFetchedAt[city]) >= Self.calmForecastInterval
                    group.addTask {
                        async let weather: CurrentWeather? = currentDue ? fetch(CurrentWeather.url(for: c), http) : nil
                        async let forecast: HourlyForecast? = forecastDue ? fetch(HourlyForecast.url(for: c), http) : nil
                        async let models: ModelRuns? = modelsDue ? fetch(ModelRuns.url(for: c), http) : nil
                        return await (i, weather, forecast, models)
                    }
                }
                for await (i, weather, forecast, models) in group {       // on a failure the last reading stays
                    if let weather { found[i].current = weather }
                    if let forecast { (found[i].forecast, forecastFetchedAt[found[i].city]) = (forecast, current) }
                    if let models { (found[i].models, modelsFetchedAt[found[i].city]) = (models, current) }
                }
            }
            if weatherDue { weatherFetchedAt = current }
            places = found
            lastError = nil
            let notices = updateNotificationState(cities: cities, at: current)
            log.notice("check: \(links.count) zones, \(self.pendingZones) pending, \(self.alerts.count) active, \(notices.count) new")
            return notices
        } catch {
            lastError = error.localizedDescription
            log.error("check failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// Loads CAP files from disk, then downloads a limited batch: short-term notices first,
    /// then the region the user's alerts usually come from.
    private func loadAlerts(_ links: [URL]) async {
        for url in links where cache[url] == nil {
            if let data = store.load(url) { cache[url] = .some(CAPParser.parse(data, url: url)) }
        }
        let region = defaults.string(forKey: Key.region)
        func priority(_ u: URL) -> Int { u.path.contains("avisocortoplazo") ? 0 : capRegion(u) == region ? 1 : 2 }
        let missing = links.filter { cache[$0] == nil }.sorted { priority($0) < priority($1) }.prefix(maxDownloads)

        let http = self.http
        await withTaskGroup(of: (URL, Data?).self) { group in
            for url in missing {
                group.addTask { (url, try? await http.data(from: url)) }
            }
            for await (url, data) in group {
                guard let data else { continue }       // failed (e.g. 429): retried on the next check
                store.save(data, for: url)
                cache[url] = .some(CAPParser.parse(data, url: url))
            }
        }
        let current = Set(links)
        cache = cache.filter { current.contains($0.key) }
        store.prune(keeping: links)
        pendingZones = links.filter { cache[$0] == nil }.count
    }

    private func updateNotificationState(cities: [City], at date: Date) -> [Notice] {
        let saved = defaults.dictionary(forKey: Key.notified) as? [String: Int] ?? [:]
        var levels: [String: AlertLevel] = [:]
        for (key, raw) in saved {
            guard let level = AlertLevel(rawValue: raw) else { continue }
            // 1.x keys had no city: they belong to the only city there was.
            let full = key.contains("|") ? key : cities.first.map { "\($0.name)|\(key)" }
            if let full { levels[full] = level }
        }
        let previous = NoticeState(levels: levels, escalations: Set(defaults.stringArray(forKey: Key.escalations) ?? []))
        let (notices, state) = planNotices(places: places, previous: previous, now: date, partial: pendingZones > 0)
        defaults.set(state.levels.mapValues(\.rawValue), forKey: Key.notified)
        defaults.set(Array(state.escalations), forKey: Key.escalations)
        return notices
    }
}

private func fetch<T: Decodable & Sendable>(_ url: URL, _ http: any HTTPClient) async -> T? {
    guard let data = try? await http.data(from: url) else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
}
