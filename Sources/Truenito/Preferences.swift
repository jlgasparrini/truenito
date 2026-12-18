import AppKit
import SMNCore

/// User settings. The toggles are read with @AppStorage in Settings using these same keys.
@MainActor
enum Preferences {
    enum Key {
        static let soundEnabled = "soundEnabled"
        static let repeatUntilSeen = "repeatUntilSeen"
        static let quietYellowAtNight = "quietYellowAtNight"
        static let minimumLevel = "minimumLevel"
        static let cities = "cities"
        static let mutedCities = "mutedCities"    // [City.id]
        static let nightStart = "nightStartHour"
        static let nightEnd = "nightEndHour"
        static let appearance = "appearance"      // "system", "light" or "dark"
        static let showTemperature = "showTemperature"
        static let animateIcon = "animateIcon"
        static func sound(_ level: AlertLevel) -> String { "sound.\(level.name())" }
        static let briefing = "briefing"          // BriefingTime.rawValue
        static let lastBriefing = "lastBriefing"
    }

    private static var defaults: UserDefaults { .standard }

    static func registerDefaults() {
        // 1.0 stored the inverse ("soundOff"); carry it over once.
        if defaults.object(forKey: "soundOff") != nil {
            defaults.set(!defaults.bool(forKey: "soundOff"), forKey: Key.soundEnabled)
            defaults.removeObject(forKey: "soundOff")
        }
        defaults.register(defaults: [Key.soundEnabled: true, Key.repeatUntilSeen: true, Key.quietYellowAtNight: false,
                                      Key.minimumLevel: AlertLevel.yellow.rawValue, Key.showTemperature: true,
                                      // Off by default with "reduce motion"; turning it on is the user's call.
                                      Key.animateIcon: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                      Key.briefing: BriefingTime.morning.rawValue,
                                      Key.sound(.yellow): "Ping", Key.sound(.orange): "Hero", Key.sound(.red): "Sosumi",
                                      Key.nightStart: 23, Key.nightEnd: 7])
        // Up to 2.3, "Ciudad de Río Cuarto" was saved as the geocoder gave it; keep the bell and what was notified.
        let saved = cities, renamed = saved.map { City(name: cleanCityName($0.name), coordinate: $0.coordinate) }
        if renamed != saved {
            var muted = mutedCities
            for (old, new) in zip(saved, renamed) where old != new {
                if muted.remove(old.id) != nil { muted.insert(new.id) }
                AlertMonitor.renameCity(old.name, to: new.name, in: defaults)
            }
            mutedCities = muted
            cities = renamed
        }
    }

    /// The user's cities, in the order they added them. 1.x stored a single city in separate keys.
    static var cities: [City] {
        get {
            if let data = defaults.data(forKey: Key.cities), let cities = try? JSONDecoder().decode([City].self, from: data) {
                return cities
            }
            guard let name = defaults.string(forKey: "cityName") else { return [] }
            return [City(name: name, coordinate: Coordinate(lat: defaults.double(forKey: "lat"), lon: defaults.double(forKey: "lon")))]
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.cities)
            for key in ["cityName", "lat", "lon"] { defaults.removeObject(forKey: key) }
        }
    }

    /// System sound for each level, from /System/Library/Sounds.
    static func sound(for level: AlertLevel) -> String { defaults.string(forKey: Key.sound(level)) ?? "Ping" }

    static let systemSounds = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse",
                               "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]

    /// Animate the menu bar glyph while an alert is in force.
    static var animatesIcon: Bool { defaults.bool(forKey: Key.animateIcon) }

    static var showTemperature: Bool {
        get { defaults.bool(forKey: Key.showTemperature) }
        set { defaults.set(newValue, forKey: Key.showTemperature) }
    }

    static var mutedCities: Set<String> {
        get { Set(defaults.stringArray(forKey: Key.mutedCities) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Key.mutedCities) }
    }

    static var briefingTime: BriefingTime {
        BriefingTime(rawValue: defaults.string(forKey: Key.briefing) ?? "") ?? .off
    }

    static var lastBriefing: Date? {
        get { defaults.object(forKey: Key.lastBriefing) as? Date }
        set { defaults.set(newValue, forKey: Key.lastBriefing) }
    }

    /// Panel and Settings follow macOS unless the user fixed light or dark.
    static func applyAppearance() {
        NSApp.appearance = switch defaults.string(forKey: Key.appearance) {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }

    static var alarmPolicy: AlarmPolicy {
        AlarmPolicy(soundEnabled: defaults.bool(forKey: Key.soundEnabled),
                    repeatUntilSeen: defaults.bool(forKey: Key.repeatUntilSeen),
                    quietYellowAtNight: defaults.bool(forKey: Key.quietYellowAtNight),
                    minimumLevel: AlertLevel(rawValue: defaults.integer(forKey: Key.minimumLevel)) ?? .yellow,
                    nightStartHour: defaults.integer(forKey: Key.nightStart),
                    nightEndHour: defaults.integer(forKey: Key.nightEnd))
    }
}
