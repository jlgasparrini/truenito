import MapKit
import SMNCore
import SwiftUI

/// Content of the popover that opens from the menu bar icon: a glance, in modules that all look alike.
/// With several cities, a list says how each one is and the rest of the panel follows the one picked.
struct PanelView: View {
    @EnvironmentObject private var model: AppModel
    @State private var contentHeight: CGFloat = 0
    @State private var chosen: String?

    private var places: [PlaceStatus] { model.places }
    private var several: Bool { places.count > 1 }
    private var alertCount: Int { places.map { groupAlerts($0.alerts).count }.reduce(0, +) }

    /// The one picked, or else the one with the worst alert, or else the first.
    private var place: PlaceStatus? {
        places.first { $0.id == chosen }
            ?? places.filter { !$0.alerts.isEmpty }.max { (mostSevere($0.alerts)?.level ?? .yellow) < (mostSevere($1.alerts)?.level ?? .yellow) }
            ?? places.first
    }

    private static let gutter: CGFloat = 14       // same as the panel padding

    /// The popover must never run off the screen: the middle section scrolls past this height.
    private var maxContentHeight: CGFloat {
        min(560, (NSScreen.main?.visibleFrame.height ?? 800) - 180)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            // The scroll area reaches into the panel's right margin, so the scrollbar sits there
            // instead of over the modules.
            ScrollView {
                content
                    .padding(.trailing, Self.gutter)
                    .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
            }
            .frame(height: min(contentHeight, maxContentHeight))
            .padding(.trailing, -Self.gutter)
            .onPreferenceChange(HeightKey.self) { contentHeight = $0 }
            footer
        }
        .padding(14)
        .frame(width: 340)
        .environment(\.locale, Locale(identifier: "es_AR"))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.notificationsAllowed { notificationsOff }
            if model.cities.isEmpty {
                noCity
            } else if let place {
                if several { CityList(places: places, selected: place.id) { chosen = $0 } }
                ForEach(groupAlerts(place.alerts)) { AlertRow(group: $0) }
                if model.panelVisible { MapModule(satellite: model.satellite, place: place, open: model.onOpenSatellite) }
                ForecastModule(place: place)
            }
        }
        .animation(.snappy(duration: 0.2), value: place?.id)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                Text(several ? "Truenito" : model.cities.first.map { shortName($0.name) } ?? "Truenito")
                    .font(.headline)
                    .help(model.cities.first?.name ?? "")
                Spacer()
                headerButtons
            }
            if !model.cities.isEmpty { status }
            if !several, let current = places.first?.current { WeatherNow(current: current).padding(.top, 4) }
        }
    }

    @ViewBuilder private var headerButtons: some View {
        HStack(spacing: 10) {
            Button { Task { await model.refresh() } } label: {
                if model.monitor.isChecking {
                    ProgressView().controlSize(.small).accessibilityLabel("Consultando al SMN")
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .frame(width: 20, height: 20)
            .keyboardShortcut("r")
            .disabled(model.monitor.isChecking)
            .help("Actualizar (⌘R)")
            .accessibilityLabel("Actualizar")
            if !model.cities.isEmpty {
                Button { model.onOpenSatellite() } label: { Image(systemName: "map") }
                    .frame(width: 20, height: 20)
                    .keyboardShortcut("m")
                    .help("Satélite y rayos (⌘M)")
                    .accessibilityLabel("Satélite y rayos")
            }
            #if DEV_TOOLS
            Menu {
                ForEach(DemoState.all, id: \.title) { state in Button(state.title) { model.runDemo(state) } }
                if model.isDemo {
                    Divider()
                    Button("Volver a los datos reales") { model.endDemo() }
                }
            } label: {
                Image(systemName: "testtube.2")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Probar estados")
            #endif
            Button { model.onOpenSettings() } label: { Image(systemName: "gearshape") }
                .frame(width: 20, height: 20)
                .keyboardShortcut(",")
                .help("Ajustes (⌘,)")
                .accessibilityLabel("Ajustes")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
    }

    /// "● Sin alertas · actualizado hace 2 min": what Truenito knows and how fresh it is, in one line.
    private var status: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                Text(statusLine).lineLimit(1).truncationMode(.tail)
                    .contentTransition(.numericText())
                    .animation(.default, value: statusLine)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .help(model.monitor.pendingZones > 0
                  ? "El SMN limita las descargas: faltan \(model.monitor.pendingZones) archivos de alertas, que bajan de a poco cada 5 minutos. Primero van los avisos a corto plazo y tu región."
                  : "")
        }
    }

    private var statusColor: Color {
        if model.monitor.lastError != nil { return .secondary }
        return mostSevere(places.flatMap(\.alerts))?.level.tint ?? .green
    }

    private static let relative = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "es_AR")
        return f
    }()

    private var statusLine: String {
        if let error = model.monitor.lastError { return error }
        let summary = switch alertCount {
        case 0: "Sin alertas"
        case 1: "1 alerta"
        default: "\(alertCount) alertas"
        }
        var parts = [summary]
        if model.isDemo { parts.append("estado de prueba") }
        if let last = model.monitor.lastCheck {
            parts.append("actualizado " + Self.relative.localizedString(for: last, relativeTo: .now))
        } else if !model.isDemo {
            parts = ["Consultando al SMN…"]
        }
        if model.monitor.pendingZones > 0 { parts.append("bajando más alertas…") }
        return parts.joined(separator: " · ")
    }

    private var notificationsOff: some View {
        HStack(spacing: 8) {
            Image(systemName: "bell.slash.fill").foregroundStyle(.orange)
            Text("Las notificaciones de macOS están desactivadas.").font(.callout)
            Spacer(minLength: 0)
            Button("Activar") { model.openNotificationSettings() }.controlSize(.small)
        }
        .module()
    }

    private var noCity: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Elegí tu ciudad para saber si una alerta del SMN te afecta.").font(.callout)
            Button("Elegir ciudad…") { model.onOpenSettings() }
        }
        .module()
    }

    private var footer: some View {
        HStack {
            Link("Alertas en smn.gob.ar", destination: URL(string: "https://www.smn.gob.ar/alertas")!)
            Spacer()
            Button("Salir") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
                .help("Salir de Truenito (⌘Q)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .tint(.secondary)
    }
}

/// One row per city: how it is right now. Picking one moves the alerts, map and forecast below to it.
private struct CityList: View {
    let places: [PlaceStatus]
    let selected: String
    let pick: (String) -> Void

    var body: some View {
        VStack(spacing: 2) {
            ForEach(places) { place in
                let worst = groupAlerts(place.alerts).map(\.worst).max { $0.level < $1.level }
                Button { pick(place.id) } label: {
                    HStack(spacing: 8) {
                        Circle().fill(worst?.level.tint ?? .clear).frame(width: 8, height: 8)
                            .overlay(Circle().strokeBorder(worst == nil ? Color.secondary.opacity(0.5) : .clear, lineWidth: 1))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(shortName(place.city.name)).font(.body.weight(place.id == selected ? .semibold : .regular))
                            Text(worst.map { "\($0.displayEvent) · \($0.level.name())" } ?? "Sin alertas")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        if let current = place.current {
                            Image(systemName: current.symbolName).symbolRenderingMode(.multicolor)
                            Text(current.temperatureText).monospacedDigit().frame(minWidth: 32, alignment: .trailing)
                                .contentTransition(.numericText())
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(place.id == selected ? Color.primary.opacity(0.08) : .clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(place.id == selected ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity)
        .background(Module.fill, in: Module.shape)
    }
}

/// Satellite and lightning around the city, only when there's a storm alert or lightning within 150 km.
/// Clicking it opens the window, where the map moves and the last hour plays.
private struct MapModule: View {
    @ObservedObject var satellite: SatelliteModel
    let place: PlaceStatus
    let open: () -> Void

    private var stormAlert: Bool { place.alerts.contains { $0.symbolName.contains("bolt") } }

    var body: some View {
        if let frame = satellite.latest, stormAlert || satellite.lightningNear(place.city.coordinate) {
            Button(action: open) {
                SatelliteMap(cities: [place.city], city: place.city, frame: frame, newestClouds: frame.moment.clouds,
                             cloudTimes: [frame.moment.clouds], interactive: false)
                    .allowsHitTesting(false)
                    .frame(height: 170)
                    .overlay(alignment: .topLeading) { caption(frame) }   // Apple's logo and legal link stay visible below
                    .clipShape(Module.shape)
                    .contentShape(Module.shape)
            }
            .buttonStyle(.plain)
            .help("Abrir el mapa de satélite y rayos (⌘M)")
            .accessibilityLabel("Mapa de rayos alrededor de \(shortName(place.city.name)). Abre el mapa grande.")
        }
    }

    private func caption(_ frame: SatelliteModel.Frame) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let minutes = Int(context.date.timeIntervalSince(frame.moment.lightning) / 60)
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill").foregroundStyle(.yellow)
                Text("Rayos · hace \(minutes) min").monospacedDigit()
                Image(systemName: "arrow.up.forward").font(.caption2.weight(.semibold))
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(8)
        }
    }
}

/// "☁️ 24°  Parcialmente nublado · Máx 29° Mín 16°" under the city name. Clicking it opens Apple's
/// Weather app: this app covers alerts, Weather covers everything else.
private struct WeatherNow: View {
    let current: CurrentWeather
    @State private var hovering = false

    var body: some View {
        Button(action: openWeather) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: current.symbolName).symbolRenderingMode(.multicolor).font(.system(size: 28))
                Text(current.temperatureText).font(.system(size: 34, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.default, value: current.temperatureText)
                VStack(alignment: .leading, spacing: 1) {
                    Text(current.summary).lineLimit(1)
                    if let range { Text(range).foregroundStyle(.secondary) }
                }
                .font(.subheadline)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    .opacity(hovering ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Abrir en Tiempo")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Abre la app Tiempo")
    }

    private var range: String? {
        guard let max = current.todayMax, let min = current.todayMin else { return nil }
        return "Máx \(Int(max.rounded()))° · Mín \(Int(min.rounded()))°"
    }
}

@MainActor private func openWeather() {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.weather") else { return }
    NSWorkspace.shared.openApplication(at: app, configuration: .init())
}

/// One phenomenon: the level's colour only on its icon and its time bar, the rest like every module.
private struct AlertRow: View {
    let group: AlertGroup

    private var worst: CAPAlert { group.worst }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { row(now: $0.date) }
    }

    private func row(now: Date) -> some View {
        let timeline = group.timeline(at: now)
        let level = timeline.first?.level ?? worst.level
        let segments = SlotBar.segments(timeline)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: worst.symbolName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(level.onTint)
                .frame(width: 28, height: 28)
                .background(level.tint, in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(worst.displayEvent).font(.headline)
                        Text("Alerta \(level.name())").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if group.isShortTerm {
                        LevelBadge(text: "Ahora", level: level)
                    } else if let start = timeline.first?.start, start > now {
                        Text(startsIn(start, now: now)).font(.caption).foregroundStyle(Color.secondary)
                    } else if let end = timeline.last?.until, let left = timeLeft(until: end, now: now) {
                        Text("Termina \(left)").font(.caption).foregroundStyle(Color.secondary)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(.default, value: left)
                    }
                }
                if group.isShortTerm {
                    Text("Está ocurriendo · " + until(group.alerts.last?.expires, now: now)).font(.subheadline).foregroundStyle(Color.secondary)
                } else if segments.count <= SlotBar.maxSegments {
                    SlotBar(segments: segments, now: now)
                        .padding(.top, 2)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(spoken(timeline, now: now))
                } else {
                    steps(timeline, now: now)
                }
                facts
            }
        }
        .module()
    }

    /// What sets this alert apart from others of its kind; the SMN's full text is the same template every time.
    @ViewBuilder private var facts: some View {
        if group.isShortTerm || (worst.accumulation == nil && worst.gusts == nil && !group.mentionsHail) {
            if worst.displayDescription != worst.displayEvent {
                Text(worst.displayDescription).font(.caption).foregroundStyle(Color.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(spacing: 10) {
                if let rain = worst.accumulation {
                    fact(rain, rain.hasSuffix("cm") ? "snowflake" : "drop").accessibilityLabel("Acumulado de \(rain)")
                }
                if let gusts = worst.gusts { fact(gusts, "wind").accessibilityLabel("Ráfagas de \(gusts)") }
                if group.mentionsHail { fact("Granizo", "cloud.hail").accessibilityLabel("Posible granizo") }
            }
            .font(.caption)
            .foregroundStyle(Color.secondary)
        }
    }

    private func fact(_ text: String, _ symbol: String) -> some View {
        HStack(spacing: 4) { Image(systemName: symbol); Text(text) }.fixedSize()
    }

    /// "Empieza en 5 h", for alerts published ahead of time.
    private func startsIn(_ start: Date, now: Date) -> String {
        let minutes = max(1, Int((start.timeIntervalSince(now) / 60).rounded()))
        return "Empieza en " + (minutes < 60 ? "\(minutes) min" : "\(Int((Double(minutes) / 60).rounded())) h")
    }

    private func spoken(_ steps: [AlertGroup.Step], now: Date) -> String {
        steps.map { "\($0.level.name().capitalized) " + ($0.hasStarted(at: now) ? until($0.until, now: now) : span($0, now: now)) }
            .joined(separator: ", luego ")
    }

    private func steps(_ steps: [AlertGroup.Step], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(steps.indices, id: \.self) { i in
                let step = steps[i], inForce = step.hasStarted(at: now)
                HStack(spacing: 7) {
                    Circle().fill(step.level.tint).frame(width: 8, height: 8)
                    Text(step.level.name().capitalized + (inForce ? " ahora" : "")).fontWeight(inForce ? .semibold : .regular)
                    Spacer(minLength: 8)
                    Text(inForce ? until(step.until, now: now) : span(step, now: now))
                        .monospacedDigit().foregroundStyle(inForce ? .primary : Color.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.subheadline)
    }

    /// "hasta las 21 h · en 3 h", "hasta el vie 9 h · en 14 h".
    private func until(_ date: Date?, now: Date) -> String {
        guard let date else { return "vigente" }
        let sameDay = Calendar.current.isDate(onMinute(date), inSameDayAs: now)
        let text = sameDay ? "hasta las \(clock(date))" : "hasta el \(day(date, now: now)) \(clock(date))"
        return timeLeft(until: date, now: now).map { "\(text) · \($0)" } ?? text
    }

    /// "hoy 3 a 21 h", "hoy 21 h a vie 9 h".
    private func span(_ step: AlertGroup.Step, now: Date) -> String {
        guard let start = step.start else { return until(step.until, now: now) }
        let from = "\(day(start, now: now)) \(clock(start))"
        guard let end = step.until else { return "desde \(from)" }
        if day(start, now: now) != day(end, now: now) { return "\(from) a \(day(end, now: now)) \(clock(end))" }
        return from.replacingOccurrences(of: " h", with: "") + " a " + clock(end)
    }
}

@MainActor private func day(_ date: Date, now: Date) -> String {
    Calendar.current.isDate(onMinute(date), inSameDayAs: now) ? "hoy" : formatted(onMinute(date), "EEE")
}

/// "21 h" on the hour, "21:30" otherwise.
@MainActor private func clock(_ date: Date) -> String {
    let date = onMinute(date)
    return Calendar.current.component(.minute, from: date) == 0 ? formatted(date, "H") + " h" : formatted(date, "H:mm")
}

/// Time slots as thin coloured segments, hours without alert in grey. Each one gets the room its labels need
/// and shares the rest by duration, so labels never collide however short the slot is.
private struct SlotBar: View {
    struct Segment { let level: AlertLevel?; let start: Date?; let end: Date? }

    static let maxSegments = 4          // what fits in the card; longer timelines are listed instead
    private static let gap: CGFloat = 2, minWidth: CGFloat = 48, lastMinWidth: CGFloat = 86

    let segments: [Segment]
    let now: Date

    static func segments(_ steps: [AlertGroup.Step]) -> [Segment] {
        var result: [Segment] = []
        for step in steps {
            if let end = result.last?.end, let start = step.start, start.timeIntervalSince(end) > 60 {
                result.append(Segment(level: nil, start: end, end: start))
            }
            result.append(Segment(level: step.level, start: step.start, end: step.until))
        }
        return result
    }

    var body: some View {
        GeometryReader { geo in
            let widths = widths(in: geo.size.width)
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(segments.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 3) {
                        bar(segments[i].level)
                        HStack(spacing: 0) {
                            Text(startLabel(i))
                            Spacer(minLength: 0)
                            if i == segments.count - 1, let end = segments[i].end {
                                Text(label(end, after: segments[i].start.map { max($0, now) } ?? now))
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(1)
                    }
                    .frame(width: widths[i])
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Color.secondary)
        }
        .frame(height: 22)
    }

    private func bar(_ level: AlertLevel?) -> some View {
        Capsule().fill(level?.tint ?? Color.primary.opacity(0.1)).frame(height: 5)
    }

    private func widths(in total: CGFloat) -> [CGFloat] {
        let minimums = segments.indices.map { $0 == segments.count - 1 ? Self.lastMinWidth : Self.minWidth }
        let hours = segments.map { s in
            max(0, (s.end ?? now.addingTimeInterval(3600)).timeIntervalSince(max(s.start ?? now, now)))
        }
        let spare = max(0, total - minimums.reduce(0, +) - Self.gap * CGFloat(segments.count - 1))
        let all = max(hours.reduce(0, +), 1)
        return zip(minimums, hours).map { $0 + spare * $1 / all }
    }

    private func startLabel(_ i: Int) -> String {
        guard let start = segments[i].start, start > now else { return "Ahora" }
        return label(start, after: i == 0 ? nil : max(segments[i - 1].start ?? now, now))
    }

    /// Names the day only when it changes: "21 h", "vie 3 h".
    private func label(_ date: Date, after previous: Date?) -> String {
        if let previous, Calendar.current.isDate(onMinute(date), inSameDayAs: onMinute(previous)) { return clock(date) }
        return "\(day(date, now: now)) \(clock(date))"
    }
}

private struct LevelBadge: View {
    let text: String
    let level: AlertLevel

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(level.onTint)
            .background(level.tint, in: Capsule())
    }
}

extension AlertLevel {
    var tint: Color { Color(nsColor: color) }
    /// Text and glyphs on a level-coloured fill: dark on yellow, white otherwise.
    var onTint: Color { self == .yellow ? .black : .white }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Our reading of the forecast for the city picked: a strip of the next hours and the coming days.
/// It's an estimate, so it stays quiet next to an SMN alert and uses its own blue, never the alert colours.
struct ForecastModule: View {
    let place: PlaceStatus

    var body: some View {
        let now = Date()
        let days = place.forecast.map { f in f.days.filter { $0.date > now }.prefix(4).map { ($0, f.points(of: $0)) } } ?? []
        VStack(alignment: .leading, spacing: 10) {
            // No estimate next to an alert: "the model sees less" must not talk anyone out of it.
            if place.alerts.isEmpty, let outlook = Outlook(place.hours) {
                VStack(alignment: .leading, spacing: 2) {
                    Label { Text(outlook.title(now: now)) } icon: { Circle().fill(Risk.high.tint).frame(width: 7, height: 7) }
                        .font(.subheadline.weight(.semibold))
                    Text(outlook.detail(now: now)).font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if place.hours.isEmpty && days.isEmpty {
                Text("Todavía no llegó el pronóstico.").font(.callout).foregroundStyle(.secondary)
            }
            if !place.hours.isEmpty { HourStrip(hours: place.hours) }
            if !days.isEmpty {
                if !place.hours.isEmpty { Divider() }
                VStack(spacing: 6) {
                    ForEach(days, id: \.0.id) { day, hours in
                        DayRow(day: day, hours: hours, models: place.alerts.isEmpty ? place.models : nil,
                               // Past the third day the hour is a guess; only the trend is worth saying.
                               precise: day.date < now.addingTimeInterval(3 * 24 * 3600))
                    }
                }
                .font(.callout)
            }
        }
        .module()
        .help("Pronóstico de Open-Meteo leído por Truenito. No es una alerta oficial.")
    }
}

/// Every 3 hours for the next day: the sky and how much rain, in blue when it's a risk.
private struct HourStrip: View {
    let hours: [HourPoint]

    var body: some View {
        let picked = Array(hours.enumerated().filter { $0.offset % 3 == 0 }.map(\.element).prefix(8))
        HStack(spacing: 0) {
            ForEach(picked.indices, id: \.self) { i in
                let h = picked[i]
                VStack(spacing: 5) {
                    Text(i == 0 ? "Ahora" : formatted(h.date, "H") + " h").font(.caption2).foregroundStyle(.secondary)
                    Image(systemName: symbol(h)).symbolRenderingMode(.multicolor).font(.system(size: 15)).frame(height: 18)
                    Text(rain(h)).font(.caption2.weight(h.risk >= .moderate ? .semibold : .regular))
                        .foregroundStyle(h.risk >= .moderate ? Risk.high.tint : .secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .monospacedDigit()
    }

    /// Rain over the 3 hours that column stands for.
    private func rain(_ h: HourPoint) -> String {
        let i = hours.firstIndex(of: h) ?? 0
        let mm = hours[i..<min(i + 3, hours.count)].map(\.precipitation).reduce(0, +)
        return mm >= 1 ? "\(Int(mm.rounded())) mm" : " "
    }

    private func symbol(_ h: HourPoint) -> String {
        guard let code = h.weatherCode else { return "cloud" }
        let hour = Calendar.current.component(.hour, from: h.date)
        return CurrentWeather(temperature: 0, weatherCode: code, isDay: (7..<20).contains(hour),
                              todayMax: nil, todayMin: nil).symbolName
    }
}

private struct DayRow: View {
    let day: DayForecast
    let hours: [HourPoint]
    let models: ModelRuns?
    let precise: Bool

    var body: some View {
        let outlook = Outlook(hours)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(name).frame(width: 76, alignment: .leading)
                Image(systemName: symbol).symbolRenderingMode(.multicolor).frame(width: 22)
                if rain >= 1 { Text("\(Int(rain.rounded())) mm").foregroundStyle(.secondary) }
                Spacer(minLength: 4)
                if let min = day.min { Text("\(Int(min.rounded()))°").foregroundStyle(.secondary) }
                if let max = day.max { Text("\(Int(max.rounded()))°").fontWeight(.semibold).frame(width: 30, alignment: .trailing) }
            }
            .monospacedDigit()
            if let outlook, outlook.risk >= .moderate {
                Label { Text(detail(outlook)) } icon: { Circle().fill(outlook.risk.tint).frame(width: 6, height: 6) }
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .help(agreement(outlook)?.text ?? "")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var rain: Double { hours.map(\.precipitation).reduce(0, +) }

    private var name: String {
        let name = Calendar.current.isDateInTomorrow(day.date) ? "mañana" : formatted(day.date, "EEEE")
        return name.capitalizedFirst
    }

    private var symbol: String {
        CurrentWeather(temperature: 0, weatherCode: day.weatherCode ?? -1, isDay: true, todayMax: nil, todayMin: nil).symbolName
    }

    /// "Riesgo moderado de tormenta, de 16 a 19 h".
    private func detail(_ o: Outlook) -> String {
        "Riesgo \(o.risk.name) de \(o.reason)" + (precise ? ", \(o.hoursOfDay().lowercased())" : ", horario a confirmar")
    }

    private func agreement(_ o: Outlook) -> Agreement? {
        precise ? models?.agreement(with: o) : models?.agreement(from: day.date, to: day.date.addingTimeInterval(24 * 3600))
    }
}

extension Risk {
    var tint: Color {
        switch self {
        case .none: .primary.opacity(0.12)
        case .low: .blue.opacity(0.35)
        case .moderate: .blue.opacity(0.7)
        case .high: .indigo
        }
    }
}

/// The one look every block of the panel shares, like the modules of Control Center.
enum Module {
    static let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    static let fill = Color.primary.opacity(0.055)
}

extension View {
    func module() -> some View {
        padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Module.fill, in: Module.shape)
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
