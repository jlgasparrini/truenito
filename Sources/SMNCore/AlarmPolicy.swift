import Foundation

/// How the app reacts to a new alert, from the user's settings.
public struct AlarmPolicy: Equatable, Sendable {
    public enum Reaction: Equatable, Sendable {
        case blinkOnly
        case sound(repeating: Bool)
    }

    public var soundEnabled = true
    public var repeatUntilSeen = true
    public var quietYellowAtNight = false
    /// Alerts below this level show in the panel but don't notify, blink or sound.
    public var minimumLevel = AlertLevel.yellow
    /// Quiet hours for `quietYellowAtNight`, local; they may cross midnight. Equal hours mean none.
    public var nightStartHour: Int
    public var nightEndHour: Int

    public init(soundEnabled: Bool = true, repeatUntilSeen: Bool = true, quietYellowAtNight: Bool = false,
                minimumLevel: AlertLevel = .yellow, nightStartHour: Int = 23, nightEndHour: Int = 7) {
        self.soundEnabled = soundEnabled
        self.repeatUntilSeen = repeatUntilSeen
        self.quietYellowAtNight = quietYellowAtNight
        self.minimumLevel = minimumLevel
        self.nightStartHour = nightStartHour
        self.nightEndHour = nightEndHour
    }

    public func announces(_ level: AlertLevel) -> Bool { level >= minimumLevel }

    public func isNight(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return nightStartHour <= nightEndHour ? (nightStartHour..<nightEndHour).contains(hour)
                                              : hour >= nightStartHour || hour < nightEndHour
    }

    /// Orange and red always sound (if sound is on); yellow can stay quiet at night.
    public func reaction(to level: AlertLevel, at date: Date, calendar: Calendar = .current) -> Reaction {
        guard soundEnabled else { return .blinkOnly }
        if quietYellowAtNight, level == .yellow, isNight(date, calendar: calendar) { return .blinkOnly }
        return .sound(repeating: repeatUntilSeen)
    }
}
