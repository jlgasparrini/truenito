import AppKit
import ServiceManagement
import SMNCore
import SwiftUI

/// One tab of the Settings window. Tabs keep every page short enough for a laptop screen.
struct SettingsView: View {
    enum Tab: CaseIterable {
        case cities, alerts, general, about

        var title: String {
            switch self {
            case .cities: "Ciudades"
            case .alerts: "Avisos"
            case .general: "General"
            case .about: "Acerca de"
            }
        }

        var symbol: String {
            switch self {
            case .cities: "mappin.and.ellipse"
            case .alerts: "bell.badge"
            case .general: "gearshape"
            case .about: "info.circle"
            }
        }
    }

    let tab: Tab
    @EnvironmentObject private var model: AppModel
    @AppStorage(Preferences.Key.soundEnabled) private var soundEnabled = true
    @AppStorage(Preferences.Key.repeatUntilSeen) private var repeatUntilSeen = true
    @AppStorage(Preferences.Key.quietYellowAtNight) private var quietYellowAtNight = false
    @AppStorage(Preferences.Key.nightStart) private var nightStart = 23
    @AppStorage(Preferences.Key.nightEnd) private var nightEnd = 7
    @AppStorage(Preferences.Key.appearance) private var appearance = "system"
    @AppStorage(Preferences.Key.animateIcon) private var animateIcon = true
    @AppStorage(Preferences.Key.minimumLevel) private var minimumLevel = AlertLevel.yellow.rawValue
    @AppStorage(Preferences.Key.briefing) private var briefing = BriefingTime.morning.rawValue

    @State private var query = ""
    @State private var results: [City] = []
    @State private var searchFailed = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginNote: String?
    @State private var autoUpdate = true

    var body: some View {
        Form {
            switch tab {
            case .cities: cities
            case .alerts: alerts
            case .general: general
            case .about: about
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 100)          // a form measured at zero height has no rows and would stay there
        .environment(\.locale, Locale(identifier: "es_AR"))
    }

    @ViewBuilder private var cities: some View {
        Section {
            ForEach(model.cities) { city in
                HStack {
                    Label(city.name, systemImage: "mappin")
                    Spacer()
                    let muted = model.mutedCities.contains(city.id)
                    Button { model.setMuted(!muted, city) } label: { Image(systemName: muted ? "bell.slash" : "bell.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(muted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                        .help(muted ? "No te avisa por \(city.name). Tocá para activar" : "Te avisa por \(city.name). Tocá para silenciar")
                        .accessibilityLabel("Avisos de \(city.name)")
                        .accessibilityValue(muted ? "apagados" : "activados")
                    Button { model.removeCity(city) } label: { Image(systemName: "minus.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Quitar \(city.name)")
                        .accessibilityLabel("Quitar \(city.name)")
                }
            }
            TextField(model.cities.isEmpty ? "Ciudad" : "Agregar", text: $query,
                      prompt: Text("Buscá una ciudad, por ejemplo Río Cuarto"))
            ForEach(results) { city in
                let added = model.cities.contains { $0.name == city.name }
                Button { choose(city) } label: {
                    HStack {
                        Text(city.name)
                        Spacer()
                        Image(systemName: added ? "checkmark" : "plus.circle").foregroundStyle(.tint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(added)
            }
            if searchFailed {
                Text("No encontré esa ciudad en Argentina.").foregroundStyle(.secondary)
            }

        } footer: {
            if model.cities.count > 1 {
                Text("Te avisa por las que tienen la campana activada y te dice cuál.")
            }
        }
        .task(id: query) { await search() }
    }

    @ViewBuilder private var alerts: some View {
        Section {
            Picker(selection: $minimumLevel) {
                ForEach(AlertLevel.allCases, id: \.rawValue) { level in
                    Text(level == .yellow ? "Todas las alertas" : "Desde \(level.name())").tag(level.rawValue)
                }
            } label: {
                Text("Avisarme")
                Text("Las de menor nivel se ven en el panel, pero no notifican ni suenan.")
            }
            Toggle("Sonido al llegar una alerta", isOn: $soundEnabled)
                .onChange(of: soundEnabled) { on in if on { model.notifier.playSound(for: .yellow) } }
            Toggle("Repetir el sonido hasta que abras el panel", isOn: $repeatUntilSeen)
                .disabled(!soundEnabled)
            Toggle(isOn: $quietYellowAtNight) {
                Text("Silenciar alertas amarillas de noche")
                Text("En ese horario solo parpadean. Las naranjas y rojas suenan siempre.")
            }
            .disabled(!soundEnabled)
            // Always there: a row that comes and goes resizes the window, which once left it collapsed.
            LabeledContent("Horario") {
                HStack {
                    hourPicker("Desde", $nightStart)
                    Text("a")
                    hourPicker("Hasta", $nightEnd)
                }
            }
            .disabled(!soundEnabled || !quietYellowAtNight)
        }
        Section {
            Picker(selection: $briefing) {
                Text("No").tag(BriefingTime.off.rawValue)
                Text("Ese día, a las 8 h").tag(BriefingTime.morning.rawValue)
                Text("La noche anterior, a las 20 h").tag(BriefingTime.evening.rawValue)
            } label: {
                Text("Anticiparme un día con riesgo")
                Text("Según el pronóstico, aunque el SMN no haya emitido una alerta. No suena.")
            }
        }
    }

    private func hourPicker(_ title: String, _ hour: Binding<Int>) -> some View {
        Picker(title, selection: hour) {
            ForEach(0..<24, id: \.self) { Text("\($0) h").tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }

    @ViewBuilder private var general: some View {
        Section {
            MenuBarPreview(alert: mostSevere(model.alerts), animated: animateIcon,
                           temperature: model.showTemperature ? model.places.first?.current?.temperatureText ?? "20°" : nil)
            Toggle("Mostrar la temperatura en la barra de menú", isOn: $model.showTemperature)
            Toggle(isOn: $animateIcon) {
                Text("Animar el ícono durante una alerta")
                Text("Las gotas caen, el rayo titila, el copo gira y el viento se mueve. Empieza apagado si en Accesibilidad activaste Reducir movimiento.")
            }
            Picker("Apariencia", selection: $appearance) {
                Text("Sistema").tag("system")
                Text("Clara").tag("light")
                Text("Oscura").tag("dark")
            }
            .pickerStyle(.segmented)
            .onChange(of: appearance) { _ in Preferences.applyAppearance() }
            Toggle("Abrir al iniciar sesión", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { setLaunchAtLogin($0) }
            if let loginNote {
                Text(loginNote).font(.callout).foregroundStyle(.secondary)
            }
            LabeledContent("Notificaciones de macOS") {
                if model.notificationsAllowed {
                    Label("Activadas", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Activar…") { model.openNotificationSettings() }
                }
            }
        }

        if let updater = model.updater {
            Section("Actualizaciones") {
                Toggle(isOn: Binding(get: { autoUpdate }, set: { autoUpdate = $0; updater.automaticallyChecksForUpdates = $0 })) {
                    Text("Buscar actualizaciones automáticamente")
                    Text("Una vez por día. Antes de instalar te pregunta.")
                }
                LabeledContent("Versión \(Self.version)") {
                    Button("Buscar ahora") { model.checkForUpdates() }
                }
            }
            .onAppear { autoUpdate = updater.automaticallyChecksForUpdates }
        }
    }

    @ViewBuilder private var about: some View {
        Section {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Truenito").font(.headline)
                    Text("Versión \(Self.version)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Link("Novedades", destination: URL(string: "https://github.com/jlgasparrini/truenito/releases")!)
                    .buttonStyle(.bordered)
            }
        }

        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Apoyá Truenito").font(.headline)
                Text("Es gratis y de código abierto. Si te sirve, podés invitarme un cafecito para mantenerlo andando.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Link(destination: URL(string: "https://cafecito.app/jlgasparrini")!) {
                    Label("Invitar un cafecito", systemImage: "cup.and.saucer")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 2)
            }
            .padding(.vertical, 4)
        }

        Section {
            Link(destination: URL(string: "https://github.com/jlgasparrini/truenito#preguntas-frecuentes")!) {
                AboutRow(symbol: "questionmark.circle", title: "Preguntas frecuentes",
                         detail: "Zonas pendientes, el riesgo estimado, de dónde salen los datos.")
            }
            .buttonStyle(.plain)
            Link(destination: Self.reportURL) {
                AboutRow(symbol: "exclamationmark.bubble", title: "Reportar un problema",
                         detail: "Abre GitHub con las versiones de Truenito y de macOS ya cargadas. Tus ciudades no se incluyen.")
            }
            .buttonStyle(.plain)
        }

        // Open-Meteo's data license (CC BY 4.0) asks for attribution.
        Section {
            LabeledContent("Alertas") { Link("Servicio Meteorológico Nacional", destination: URL(string: "https://www.smn.gob.ar")!) }
            LabeledContent("Clima y búsqueda") { Link("Open-Meteo (CC BY 4.0)", destination: URL(string: "https://open-meteo.com")!) }
            LabeledContent("Satélite y rayos") { Link("NOAA/NESDIS/STAR", destination: URL(string: "https://www.star.nesdis.noaa.gov/goes/")!) }
            LabeledContent("Código abierto") { Link("GitHub (MIT)", destination: URL(string: "https://github.com/jlgasparrini/truenito")!) }
        } header: {
            Text("Datos y código")
        } footer: {
            Text("App no oficial, hecha por un particular. No está asociada al SMN.")
        }
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private static var reportURL: URL {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var url = URLComponents(string: "https://github.com/jlgasparrini/truenito/issues/new")!
        url.queryItems = [URLQueryItem(name: "body", value: """
            **Qué pasó**


            **Qué esperabas**


            Truenito \(version) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)
            """)]
        return url.url!
    }

    /// Debounced: `.task(id:)` cancels the previous search when the query changes.
    private func search() async {
        searchFailed = false
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { results = []; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let found = (try? await Geocoder().search(q, limit: 5)) ?? []
        guard !Task.isCancelled else { return }
        results = found
        searchFailed = found.isEmpty
    }

    private func choose(_ city: City) {
        query = ""
        results = []
        Task { await model.addCity(city) }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginNote = SMAppService.mainApp.status == .requiresApproval
                ? "Aprobalo en Configuración del Sistema → General → Ítems de inicio." : nil
        } catch {
            loginNote = "No se pudo cambiar: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

/// A strip of menu bar with Truenito's icon as it looks now, next to a few system items for scale.
private struct MenuBarPreview: View {
    let alert: CAPAlert?
    let animated: Bool
    let temperature: String?

    var body: some View {
        let frames = animated ? alert.map(menuBarFrames) ?? [] : []
        HStack(spacing: 14) {
            Spacer()
            HStack(spacing: 4) {
                if frames.isEmpty {
                    Image(nsImage: menuBarImage(for: alert))
                } else {
                    TimelineView(.periodic(from: .now, by: 0.2)) { context in
                        Image(nsImage: frames[Int(context.date.timeIntervalSinceReferenceDate / 0.2) % frames.count])
                    }
                }
                if let temperature { Text(temperature).monospacedDigit() }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            Group {
                Image(systemName: "wifi")
                Image(systemName: "battery.75")
                Text("jue 21:30")
            }
            .foregroundStyle(.tertiary)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
        .animation(.default, value: temperature)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vista previa de la barra de menú")
    }
}

/// A whole-row link in Acerca de: icon, title, one line of detail and an outward arrow.
private struct AboutRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

/// Settings in a regular window with toolbar tabs, like the system apps (there's no SwiftUI App scene).
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let model: AppModel

    init(model: AppModel) { self.model = model }

    func show() {
        if window == nil {
            let tabs = SettingsTabs()
            tabs.tabStyle = .toolbar
            for tab in SettingsView.Tab.allCases {
                let host = NSHostingController(rootView: SettingsView(tab: tab).environmentObject(model))
                host.sizingOptions = .preferredContentSize
                host.title = tab.title
                let item = NSTabViewItem(viewController: host)
                item.label = tab.title
                item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
                tabs.addTabViewItem(item)
            }
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable]
            w.toolbarStyle = .preference
            w.isReleasedWhenClosed = false
            window = w
            tabs.fitWindow(animate: false)
            w.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Resizes the window to the selected tab, keeping its top edge in place, as System Settings-style panes do.
private final class SettingsTabs: NSTabViewController {
    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        fitWindow(animate: true)
    }

    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        super.preferredContentSizeDidChange(for: viewController)
        if viewController == selectedController { fitWindow(animate: true) }
    }

    private var selectedController: NSViewController? {
        tabViewItems.indices.contains(selectedTabViewItemIndex) ? tabViewItems[selectedTabViewItemIndex].viewController : nil
    }

    func fitWindow(animate: Bool) {
        guard let window = view.window, let selected = selectedController else { return }
        let size = selected.view.fittingSize
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true, animate: animate && window.isVisible)
    }
}
