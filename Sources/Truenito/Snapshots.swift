#if DEV_TOOLS
import AppKit
import SMNCore
import SwiftUI

/// `Truenito --snapshots <dir>` (development builds): renders the panel for every demo state and
/// the Settings window, in light and dark, to PNGs. Lets you review the UI without screen-capture access.
@MainActor
enum Snapshots {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshots"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let model = AppModel()
        for (n, state) in DemoState.all.enumerated() {
            model.runDemo(state, announce: false)
            render(PanelView().environmentObject(model), to: dir, name: "panel-\(n)")
        }
        // Menu bar animation frames, enlarged: one row per kind of glyph that moves.
        var rows: [[NSImage]] = []
        for state in DemoState.all {
            model.runDemo(state, announce: false)
            if let alert = mostSevere(model.alerts), case let frames = menuBarFrames(for: alert), !frames.isEmpty,
               !rows.contains(where: { $0.count == frames.count && $0.first?.accessibilityDescription == frames.first?.accessibilityDescription }) {
                rows.append(frames)
            }
        }
        render(VStack(alignment: .leading, spacing: 12) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 10) {
                    ForEach(rows[r].indices, id: \.self) { i in
                        Image(nsImage: rows[r][i]).resizable().interpolation(.high)
                            .frame(width: rows[r][i].size.width * 3, height: rows[r][i].size.height * 3)
                    }
                }
            }
        }.padding(14), to: dir, name: "menubar-frames")
        render(ForecastSection(places: model.places, span: .days).frame(width: 312).padding(14)
            .environment(\.locale, Locale(identifier: "es_AR")), to: dir, name: "days")
        // The only snapshot that needs the network: a real picture with the marks on top.
        let cities = [City(name: "Ciudad de Río Cuarto, Provincia de Córdoba", coordinate: Coordinate(lat: -33.13, lon: -64.35)),
                      City(name: "Córdoba, Provincia de Córdoba", coordinate: Coordinate(lat: -31.42, lon: -64.18))]
        let satellite = SatelliteModel()
        Task { await satellite.load(Satellite.Crop(around: cities[0].coordinate)) }
        let limit = Date().addingTimeInterval(40)
        while satellite.latest == nil, !satellite.failed, limit > .now { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        render(SatelliteView(cities: cities, model: satellite), to: dir, name: "satellite")
        for tab in SettingsView.Tab.allCases {
            render(SettingsView(tab: tab).environmentObject(model), to: dir, name: "settings-\(tab)")
        }
        exit(0)
    }

    private static func render(_ view: some View, to dir: URL, name: String) {
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            // cacheDisplay skips the window background, so paint it into the view.
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            host.appearance = NSAppearance(named: appearance)
            host.frame.size = host.fittingSize
            // An offscreen window gives the view a real backing and appearance, like the popover does.
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = host.appearance
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))      // let Charts and fonts settle
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(name)-\(suffix).png"))
        }
    }
}
#endif
