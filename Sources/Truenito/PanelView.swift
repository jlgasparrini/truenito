import Charts
import SMNCore
import SwiftUI

/// Content of the popover that opens from the menu bar icon.
struct PanelView: View {
    @EnvironmentObject private var model: AppModel
    @State private var contentHeight: CGFloat = 0

    private var places: [PlaceStatus] { model.places }
    private var several: Bool { places.count > 1 }
    private var alertCount: Int { places.map { groupAlerts($0.alerts).count }.reduce(0, +) }

    private static let gutter: CGFloat = 14       // same as the panel padding

    /// The popover must never run off the screen: the middle section scrolls past this height.
    private var maxContentHeight: CGFloat {
        min(520, (NSScreen.main?.visibleFrame.height ?? 800) - 180)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            // The scroll area reaches into the panel's right margin, so the scrollbar sits there
            // instead of over the cards.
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
        VStack(alignment: .leading, spacing: 8) {
            if !model.notificationsAllowed { notificationsOff }
            if model.cities.isEmpty {
                noCity
            } else {
                ForEach(places.filter { !$0.alerts.isEmpty }) { place in
                    if several {
                        HStack {
                            Text(place.city.name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            if let current = place.current { CompactWeather(current: current) }
                        }
                        .padding(.top, 4)
                    }
                    ForEach(groupAlerts(place.alerts)) { AlertRow(group: $0) }
                }
                // With one city the status line already says there are no alerts.
                let calmPlaces = places.filter(\.alerts.isEmpty)
                if several, !calmPlaces.isEmpty { calm(calmPlaces) }
                let withForecast = places.filter { !$0.hours.isEmpty || ($0.forecast?.days.count ?? 0) > 1 }
                if !withForecast.isEmpty { ForecastSection(places: withForecast, namesCity: several) }
                VStack(alignment: .leading, spacing: 0) {
                    if !advice.isEmpty {
                        Advice(alerts: advice).padding(.vertical, 8)
                        Divider()
                    }
                    Button { model.onOpenSatellite() } label: {
                        HStack {
                            Label("Satélite y rayos", systemImage: "bolt.fill")
                            Spacer()
                            Image(systemName: "arrow.up.forward.app").foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Abre la última imagen del satélite alrededor de tu ciudad")
                }
                .padding(.horizontal, 2)
            }
        }
    }

    /// The worst alert of each phenomenon across all cities.
    private var advice: [CAPAlert] {
        groupAlerts(places.flatMap(\.alerts)).map(\.worst).filter { !$0.instructionSteps.isEmpty }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                // A pin, not the GPS arrow: the cities are chosen by hand.
                Label(several ? "Truenito" : model.cities.first?.name ?? "Truenito",
                      systemImage: several ? "mappin.and.ellipse" : "mappin")
                    .font(.headline)
                    .labelStyle(.titleAndIcon)
                Spacer()
                headerButtons
            }
            if !model.cities.isEmpty { status }
            if !several, let current = places.first?.current { WeatherNow(current: current).padding(.top, 4) }
        }
    }

    @ViewBuilder private var headerButtons: some View {
        Button { Task { await model.refresh() } } label: {
            if model.monitor.isChecking {
                ProgressView().controlSize(.small).accessibilityLabel("Consultando al SMN")
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .frame(width: 20, height: 20)
        .buttonStyle(.borderless)
        .keyboardShortcut("r")
        .disabled(model.monitor.isChecking)
        .help("Actualizar (⌘R)")
        .accessibilityLabel("Actualizar")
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
            .buttonStyle(.borderless)
            .keyboardShortcut(",")
            .help("Ajustes (⌘,)")
            .accessibilityLabel("Ajustes")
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
        .card()
    }

    private var noCity: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Elegí tu ciudad para saber si una alerta del SMN te afecta.").font(.callout)
            Button("Elegir ciudad…") { model.onOpenSettings() }
        }
        .card()
    }

    /// Several cities: each calm one with its temperature and, if any, the forecast risk.
    private func calm(_ calmPlaces: [PlaceStatus]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(calmPlaces) { place in
                HStack {
                    Text(place.city.name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if let current = place.current { CompactWeather(current: current) }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var footer: some View {
        HStack {
            Link(destination: URL(string: "https://www.smn.gob.ar/alertas")!) {
                Label("smn.gob.ar", systemImage: "arrow.up.right.square")
            }
            Spacer()
            Button("Salir") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Salir de Truenito (⌘Q)")
        }
        .font(.caption)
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

/// "☀️ 31°" next to a city name when there are several; also opens Weather.
private struct CompactWeather: View {
    let current: CurrentWeather

    var body: some View {
        Button(action: openWeather) {
            HStack(spacing: 4) {
                Image(systemName: current.symbolName).symbolRenderingMode(.multicolor)
                Text(current.temperatureText).monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.default, value: current.temperatureText)
            }
        }
        .buttonStyle(.plain)
        .font(.subheadline)
        .help("\(current.summary) · Abrir en Tiempo")
        .accessibilityLabel("\(current.temperatureText), \(current.summary)")
    }
}

/// One phenomenon: tinted with the level in force (or the next one), with a bar of its
/// time slots and the figures the SMN gives.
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
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(level.onTint)
                .frame(width: 30, height: 30)
                .background(level.tint, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(worst.displayEvent).font(.headline)
                    Spacer()
                    if group.isShortTerm {
                        LevelBadge(text: "Ahora", level: level)
                    } else if let start = timeline.first?.start, start > now {
                        Text(startsIn(start, now: now)).font(.caption).foregroundStyle(Self.onCard)
                    } else if let end = timeline.last?.until, let left = timeLeft(until: end, now: now) {
                        Text("Termina \(left)").font(.caption).foregroundStyle(Self.onCard)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(.default, value: left)
                    }
                }
                if group.isShortTerm {
                    Text("Está ocurriendo · " + until(group.alerts.last?.expires, now: now)).font(.subheadline).foregroundStyle(Self.onCard)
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
        .card(tint: level.tint)
    }

    /// What sets this alert apart from others of its kind; the SMN's full text is the same template every time.
    @ViewBuilder private var facts: some View {
        if group.isShortTerm || (worst.accumulation == nil && worst.gusts == nil && !group.mentionsHail) {
            if worst.displayDescription != worst.displayEvent {
                Text(worst.displayDescription).font(.caption).foregroundStyle(Self.onCard).fixedSize(horizontal: false, vertical: true)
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
            .foregroundStyle(Self.onCard)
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

    /// Secondary text on the tinted card: grey would lose contrast against the level colour.
    static let onCard = Color.primary.opacity(0.75)

    private func steps(_ steps: [AlertGroup.Step], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(steps.indices, id: \.self) { i in
                let step = steps[i], inForce = step.hasStarted(at: now)
                HStack(spacing: 7) {
                    Circle().fill(step.level.tint).frame(width: 8, height: 8)
                    Text(step.level.name().capitalized + (inForce ? " ahora" : "")).fontWeight(inForce ? .semibold : .regular)
                    Spacer(minLength: 8)
                    Text(inForce ? until(step.until, now: now) : span(step, now: now))
                        .monospacedDigit().foregroundStyle(inForce ? .primary : Self.onCard)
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

/// Time slots as coloured segments, hours without alert in grey. Each one gets the room its labels need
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
            .foregroundStyle(AlertRow.onCard)
        }
        .frame(height: 35)
    }

    private func bar(_ level: AlertLevel?) -> some View {
        Text(level?.name().capitalized ?? "—")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(level?.onTint ?? .secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 18)
            .background(level?.tint ?? Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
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

/// The SMN's advice, once per phenomenon for the whole panel: it is the same text in every city.
private struct Advice: View {
    let alerts: [CAPAlert]
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("Qué hacer", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(alerts) { alert in
                    if alerts.count > 1 { Text(alert.displayEvent).font(.callout.weight(.semibold)) }
                    ForEach(alert.instructionSteps, id: \.self) { step in
                        Label(step, systemImage: "checkmark").font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 4)
        }
        .disclosureGroupStyle(RowDisclosure())
        .font(.callout)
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

/// Our reading of the forecast, in one card: the next 24 hours or the coming days, for one city at a time.
/// Its blue scale keeps the estimate apart from the SMN's yellow, orange and red.
struct ForecastSection: View {
    enum Span { case hours, days }

    let places: [PlaceStatus]
    /// With several cities in the panel, say whose forecast this is even when there's only one to pick.
    var namesCity = false
    @State var span = Span.hours
    @State private var chosen: String?

    /// The first city with an alert, since that's the one being looked at.
    private var place: PlaceStatus {
        places.first { $0.id == chosen } ?? places.first { !$0.alerts.isEmpty } ?? places[0]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(namesCity && places.count == 1 ? "Pronóstico · \(shortName(place.city.name))" : "Pronóstico estimado")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Picker("Período", selection: $span) {
                    Text("24 h").tag(Span.hours)
                    Text("Próximos días").tag(Span.days)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            if places.count > 1 {
                Picker("Ciudad", selection: Binding(get: { place.id }, set: { chosen = $0 })) {
                    ForEach(places) { Text($0.city.name).tag($0.id) }
                }
                .labelsHidden()
                .controlSize(.small)
            }
            switch span {
            // No model count next to an alert: "other models don't see it" must not talk anyone out of it.
            case .hours: NextHours(hours: place.hours, models: place.alerts.isEmpty ? place.models : nil)
            case .days: days
            }
        }
        .card()
        .help("Lo calcula Truenito con el pronóstico de Open-Meteo. No es una alerta oficial.")
    }

    @ViewBuilder private var days: some View {
        let forecast = place.forecast
        let days = forecast?.days.filter { $0.date > .now } ?? []
        if let forecast, !days.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(days) { day in
                    DayRow(day: day, hours: forecast.points(of: day), models: place.models,
                           // Past the third day the hour is a guess; only the trend is worth saying.
                           precise: day.date < Date().addingTimeInterval(3 * 24 * 3600))
                    if day != days.last { Divider() }
                }
            }
            .font(.callout)
        } else {
            Text("Todavía no llegó el pronóstico.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// The risk of the next 24 hours in one sentence and a bar per hour.
private struct NextHours: View {
    let hours: [HourPoint]
    let models: ModelRuns?

    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 6) {
            if let outlook = Outlook(hours) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(outlook.title(now: now)).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(outlook.detail(now: now)).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let agreement = models?.agreement(with: outlook) {
                    Text(agreement.text + ".").font(.subheadline).foregroundStyle(.secondary)
                        .help("Compara el pronóstico principal con los modelos GFS, ECMWF e ICON.")
                }
                chart.help("Celeste: riesgo bajo · azul: moderado · índigo: alto")
            } else if hours.isEmpty {
                Text("Todavía no llegó el pronóstico.").font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Sin riesgo en las próximas 24 h").font(.headline)
            }
            if !totals.isEmpty { Text(totals).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var chart: some View {
        Chart(hours) { h in
            BarMark(x: .value("Hora", h.date, unit: .hour), y: .value("Riesgo", h.risk == .none ? 0.2 : Double(h.risk.rawValue)),
                    width: .ratio(0.8))
                .foregroundStyle(h.risk.tint)
                .cornerRadius(2)
        }
        .chartYScale(domain: 0...3)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                // A label on the last two hours would be cut off by the card's edge.
                if let date = value.as(Date.self), let last = hours.last?.date, date <= last.addingTimeInterval(-2 * 3600) {
                    AxisValueLabel(formatted(date, "H") + " h")
                }
            }
        }
        .frame(height: 56)
        .accessibilityHidden(true)          // the sentence above says it
    }

    /// "Lluvia: 4 mm en total · Ráfagas de hasta 43 km/h", only what's worth mentioning.
    private var totals: String {
        let rain = hours.map(\.precipitation).reduce(0, +), gust = hours.map(\.gust).max() ?? 0
        return [rain >= 1 ? "Lluvia: \(Int(rain.rounded())) mm en total" : nil,
                gust >= 40 ? "Ráfagas de hasta \(Int(gust.rounded())) km/h" : nil]
            .compactMap { $0 }.joined(separator: " · ")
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
                if let outlook {
                    RoundedRectangle(cornerRadius: 2).fill(outlook.risk.tint).frame(width: 8, height: 8)
                    Text(outlook.risk.name.capitalized)
                } else if rain >= 1 {
                    Text("\(Int(rain.rounded())) mm").foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let min = day.min { Text("\(Int(min.rounded()))°").foregroundStyle(.secondary) }
                if let max = day.max { Text("\(Int(max.rounded()))°").fontWeight(.semibold).frame(width: 30, alignment: .trailing) }
            }
            .monospacedDigit()
            if let outlook, outlook.risk >= .moderate {
                Text(detail(outlook)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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

    private func detail(_ o: Outlook) -> String {
        let what = "\(o.reason.capitalizedFirst)" + (precise ? ", \(o.hoursOfDay().lowercased())" : ", horario a confirmar")
        let agreement = precise ? models?.agreement(with: o)
                                : models?.agreement(from: day.date, to: day.date.addingTimeInterval(24 * 3600))
        return [what, agreement?.text].compactMap { $0 }.joined(separator: " · ")
    }
}

private extension Risk {
    var tint: Color {
        switch self {
        case .none: .primary.opacity(0.12)
        case .low: .blue.opacity(0.35)
        case .moderate: .blue.opacity(0.7)
        case .high: .indigo
        }
    }
}

/// Opens by clicking anywhere on the row; the system style only reacts to its small arrow.
private struct RowDisclosure: DisclosureGroupStyle {
    private static let margin: CGFloat = 10          // same as the card padding, so its edges count too

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .frame(width: 10)
                        .accessibilityHidden(true)
                    configuration.label
                    Spacer(minLength: 0)
                }
                .padding(Self.margin)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(-Self.margin)
            .accessibilityValue(configuration.isExpanded ? "abierto" : "cerrado")
            if configuration.isExpanded { configuration.content }
        }
    }
}

extension View {
    /// Rounded, subtly filled container used for every block in the panel; alerts pass their level colour.
    func card(tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.map { $0.opacity(0.13) } ?? Color.primary.opacity(0.055), in: shape)
            .overlay(shape.strokeBorder(tint?.opacity(0.35) ?? .clear, lineWidth: 1))
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
