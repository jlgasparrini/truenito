import AppKit
import Combine
import SMNCore
import Sparkle

/// What the panel shows for one city.
struct PlaceStatus: Identifiable {
    let city: City
    let alerts: [CAPAlert]
    /// Next 24 h of the hourly forecast.
    let hours: [HourPoint]
    var forecast: HourlyForecast?
    var models: ModelRuns?
    let current: CurrentWeather?
    var id: String { city.id }
}

/// Single source of truth for the panel, Settings and the menu bar icon.
@MainActor
final class AppModel: ObservableObject {
    /// The SMN feed is cached 1–3 min by Cloudflare; 5 min is plenty and fits the download budget.
    static let pollInterval: Duration = .seconds(5 * 60)

    let monitor = AlertMonitor()
    let notifier = AlertNotifier()
    /// Sparkle checks the GitHub appcast once a day when enabled. Development builds never update themselves.
    #if DEV_TOOLS
    let updater: SPUUpdater? = nil
    #else
    let updater: SPUUpdater? = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                                            userDriverDelegate: nil).updater
    #endif
    @Published private(set) var cities: [City] = Preferences.cities
    /// Cities shown in the panel but left out of notifications, sound and blinking.
    @Published private(set) var mutedCities = Preferences.mutedCities
    @Published private(set) var notificationsAllowed = true
    /// Temperature of the first city next to the menu bar icon.
    @Published var showTemperature = Preferences.showTemperature {
        didSet { Preferences.showTemperature = showTemperature }
    }

    /// Asks the menu bar to blink (and maybe sound) for a new alert.
    var onAlarm: (AlertLevel, AlarmPolicy.Reaction) -> Void = { _, _ in }
    /// Asks the menu bar to open the panel (notification clicked).
    var onOpenPanel: () -> Void = {}
    /// Asks the menu bar to stop blinking and sounding ("Silenciar" on the notification).
    var onSilence: () -> Void = {}
    /// Opens the Settings window.
    var onOpenSettings: () -> Void = {}
    var onOpenSatellite: () -> Void = {}
    /// Shared by the panel's small map and the window, so they download each frame once.
    let satellite = SatelliteModel()
    /// The small map exists only while the panel is open.
    @Published var panelVisible = false

    #if DEV_TOOLS
    @Published private(set) var demo: (alerts: [CAPAlert], hours: [HourPoint], otherCity: Bool)?
    #endif

    private var pollTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    init() {
        monitor.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &cancellables)
        notifier.onAuthorizationChange = { [weak self] allowed in self?.notificationsAllowed = allowed }
        notifier.onOpen = { [weak self] in self?.onOpenPanel() }
        notifier.onSilence = { [weak self] in self?.onSilence() }
    }

    // MARK: - What the UI shows

    var places: [PlaceStatus] {
        #if DEV_TOOLS
        if let demo {
            let city = cities.first ?? City(name: "Río Cuarto, Córdoba", coordinate: Coordinate(lat: -33.13, lon: -64.35))
            let other = City(name: "Mendoza, Mendoza", coordinate: Coordinate(lat: -32.89, lon: -68.83))
            let stormy = CurrentWeather(temperature: 23.4, weatherCode: demo.alerts.isEmpty ? 1 : 95, isDay: true,
                                        todayMax: 29, todayMin: 16)
            return [PlaceStatus(city: city, alerts: demo.alerts, hours: demo.hours, forecast: DemoState.week(now: Date()),
                                models: DemoState.models(now: Date()), current: stormy)]
                + (demo.otherCity ? [PlaceStatus(city: other, alerts: [], hours: [],
                                                 current: CurrentWeather(temperature: 31, weatherCode: 0, isDay: true,
                                                                         todayMax: 34, todayMin: 18))] : [])
        }
        #endif
        let now = Date()
        return monitor.places.map {
            PlaceStatus(city: $0.city, alerts: $0.alerts,
                        hours: $0.forecast?.points(from: now, to: now.addingTimeInterval(24 * 3600)) ?? [],
                        forecast: $0.forecast, models: $0.models, current: $0.current)
        }
    }

    /// Every alert in force, for the menu bar icon.
    var alerts: [CAPAlert] { isDemo ? places.flatMap(\.alerts) : monitor.alerts }

    var isDemo: Bool {
        #if DEV_TOOLS
        return demo != nil
        #else
        return false
        #endif
    }

    // MARK: - Lifecycle

    func start() {
        notifier.requestAuthorization()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
        // Sleep pauses the loop: check on wake, after giving Wi-Fi a moment to reconnect.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(15))
                await self?.refresh()
            }
        }
        if cities.isEmpty { onOpenSettings() }
    }

    func refresh() async {
        notifier.refreshAuthorizationStatus()        // the user may toggle it in System Settings at any time
        guard !isDemo, !cities.isEmpty else { return }
        announce(await monitor.check(cities))
        sendBriefing()
    }

    func addCity(_ city: City) async {
        guard !cities.contains(where: { $0.name == city.name }) else { return }
        cities.append(city)
        Preferences.cities = cities
        await refresh()
    }

    func removeCity(_ city: City) {
        cities.removeAll { $0 == city }
        setMuted(false, city)
        Preferences.cities = cities
        Task { await refresh() }
    }

    func setMuted(_ muted: Bool, _ city: City) {
        if muted { mutedCities.insert(city.id) } else { mutedCities.remove(city.id) }
        Preferences.mutedCities = mutedCities
    }

    func openNotificationSettings() { notifier.openNotificationSettings() }

    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)      // menu bar apps start in the background; bring the dialog forward
        updater?.checkForUpdates()
    }

    // MARK: - Alerting

    private func announce(_ notices: [Notice]) {
        let policy = Preferences.alarmPolicy
        let wanted = notices.filter { policy.announces($0.level) && !mutedCities.contains($0.city.id) }
        let named = cities.count > 1                 // with one city there's no need to say which
        for notice in wanted {
            switch notice {
            case .new(let alert, let city):
                notifier.post(alert, city: named ? city.name : nil, body: noticeBody(alert, hours: hours(for: city), now: Date()))
            case .escalation(let event, let level, let at, let city):
                notifier.postEscalation(event: event, to: level, at: at, city: named ? city.name : nil)
            case .ended(let event, _, let city):
                notifier.postEnded(event: event, city: named ? city.name : nil)
            }
        }
        // An alert ending is good news: no blinking or sound for it.
        guard let worst = wanted.filter({ if case .ended = $0 { false } else { true } }).map(\.level).max() else { return }
        onAlarm(worst, policy.reaction(to: worst, at: Date()))
    }

    private func hours(for city: City) -> [HourPoint] {
        let now = Date()
        return monitor.places.first { $0.city == city }?.forecast?.points(from: now, to: now.addingTimeInterval(24 * 3600)) ?? []
    }

    /// The quiet heads-up about a risky day: a banner, without blinking or sound.
    private func sendBriefing() {
        let now = Date()
        guard let b = briefing(monitor.places.filter { !mutedCities.contains($0.city.id) }, time: Preferences.briefingTime, now: now, lastSent: Preferences.lastBriefing)
        else { return }
        Preferences.lastBriefing = now
        notifier.postBriefing(b)
    }

    // MARK: - Demo states (development builds only)

    #if DEV_TOOLS
    /// `announce: false` only changes what the UI shows (used by --snapshots).
    func runDemo(_ state: DemoState, announce: Bool = true) {
        let now = Date()
        let alerts = state.alerts(now: now)
        demo = (alerts, alerts.isEmpty && !state.riskOnly ? [] : state.hours(now: now), state.otherCity)
        if announce, let alert = mostSevere(alerts) {
            notifier.post(alert, city: nil, body: "(Prueba) " + noticeBody(alert, hours: state.hours(now: now), now: now))
            onAlarm(alert.level, Preferences.alarmPolicy.reaction(to: alert.level, at: now))
        }
    }

    func endDemo() {
        demo = nil
        Task { await refresh() }
    }
    #endif
}
