import AppKit
import ImageIO
import MapKit
import SMNCore
import SwiftUI

/// Finds the newest clouds and lightning while the panel or the window is open, and paints the lightning
/// for the map. The cloud tiles are loaded by the map itself, only for the part on screen.
@MainActor
final class SatelliteModel: ObservableObject {
    struct Frame { let moment: Satellite.Moment; let lightning: CGImage }

    @Published private(set) var latest: Frame?
    @Published private(set) var hour: [Frame] = []           // oldest first, only after asking for it
    @Published private(set) var isLoadingHour = false
    @Published private(set) var failed = false

    private var hourMoments: [Satellite.Moment] = []
    private var latestTiles: [Satellite.Tile: [UInt8]] = [:]
    private var loaded: Date?
    private let http = URLSessionHTTPClient()

    /// For the panel: a new frame comes every 10 minutes, so opening it more often reuses the last one.
    func loadIfStale() async {
        guard loaded.map({ Date().timeIntervalSince($0) > 300 }) ?? true else { return }
        await load()
    }

    /// Whether there was lightning within 150 km of a place in the newest frame.
    func lightningNear(_ c: Coordinate) -> Bool {
        let tiles = latestTiles
        return Satellite.lightning(near: c, km: 150) { Self.energy(tiles, $0, $1) }
    }

    func load() async {
        do {
            async let cloudXML = http.data(from: Satellite.cloudTimesURL(now: .now))
            async let lightningJSON = http.data(from: Satellite.lightningTimesURL)
            let clouds = Satellite.cloudTimes(inDomains: String(decoding: try await cloudXML, as: UTF8.self))
            let (newest, hour) = Satellite.moments(clouds: clouds, lightning: Satellite.lightningTimes(inJSON: try await lightningJSON))
            guard let newest else { throw FetchError.emptyFeed }
            if latest?.moment != newest {
                let (image, tiles) = try await lightning(at: newest.lightning)
                (latest, latestTiles) = (Frame(moment: newest, lightning: image), tiles)
            }
            (hourMoments, failed, loaded) = (hour, false, .now)
        } catch {
            if !Task.isCancelled { failed = true }           // an earlier frame stays, with its time
        }
    }

    func loadHour() async {
        isLoadingHour = true
        defer { isLoadingHour = false }
        var frames: [Frame] = []
        for moment in hourMoments {
            if let (image, _) = try? await lightning(at: moment.lightning) { frames.append(Frame(moment: moment, lightning: image)) }
            if Task.isCancelled { return }
        }
        if frames.count > 1 { hour = frames } else { failed = true }
    }

    func clearHour() { hour = [] }

    /// Two small tiles of the disk (~25 KB each), redrawn on the map's projection.
    private func lightning(at time: Date) async throws -> (CGImage, [Satellite.Tile: [UInt8]]) {
        var tiles: [Satellite.Tile: [UInt8]] = [:]
        for tile in Satellite.tiles(for: .argentina) {
            let data = try await http.data(from: Satellite.lightningTileURL(time: time, tile))
            tiles[tile] = await Task.detached { Self.opacity(data) }.value
        }
        guard let image = await Task.detached(operation: { [tiles] in Self.paint(tiles) }).value else { throw FetchError.emptyFeed }
        return (image, tiles)
    }

    /// The tile's alpha channel, which grows with the lightning.
    nonisolated private static func opacity(_ data: Data) -> [UInt8]? {
        let size = Satellite.tileSize
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == size, image.height == size else { return nil }
        var alpha = [UInt8](repeating: 0, count: size * size)
        let drawn = alpha.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        return drawn ? alpha : nil
    }

    /// SLIDER's opacity at a disk pixel, bilinear so the 4 km grid doesn't show as squares when zooming in.
    nonisolated private static func energy(_ tiles: [Satellite.Tile: [UInt8]], _ x: Double, _ y: Double) -> UInt8 {
        let size = Satellite.tileSize
        func at(_ x: Int, _ y: Int) -> Double {
            guard x >= 0, y >= 0, let tile = tiles[Satellite.Tile(row: y / size, col: x / size)] else { return 0 }
            return Double(tile[(y % size) * size + x % size])
        }
        let fx = x - 0.5, fy = y - 0.5, x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
        let tx = fx - Double(x0), ty = fy - Double(y0)
        let top = at(x0, y0) * (1 - tx) + at(x0 + 1, y0) * tx, bottom = at(x0, y0 + 1) * (1 - tx) + at(x0 + 1, y0 + 1) * tx
        return UInt8(min(255, top * (1 - ty) + bottom * ty))
    }

    nonisolated private static func paint(_ tiles: [Satellite.Tile: [UInt8]]) -> CGImage? {
        let (pixels, height) = Satellite.lightningImage(.argentina, width: 560) { energy(tiles, $0, $1) }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: 560, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 560 * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// The big map: your cities on the side, the map in the middle and the last hour along the bottom.
struct SatelliteView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var model: SatelliteModel
    @State private var selection: String?
    @State private var playing = false
    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var places: [PlaceStatus] { app.places }
    /// The one picked, or else the one with the worst alert, or else the first.
    private var place: PlaceStatus? {
        places.first { $0.id == selection }
            ?? places.filter { !$0.alerts.isEmpty }.max { (mostSevere($0.alerts)?.level ?? .yellow) < (mostSevere($1.alerts)?.level ?? .yellow) }
            ?? places.first
    }
    private var shown: SatelliteModel.Frame? {
        model.hour.indices.contains(index) ? model.hour[index] : model.latest
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 230)
                .background(SidebarMaterial())
            Divider()
            VStack(spacing: 0) {
                picture
                Divider()
                timeline
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .environment(\.locale, Locale(identifier: "es_AR"))
        .task {
            while !Task.isCancelled {
                await model.load()
                // A new frame comes every 10 minutes.
                try? await Task.sleep(for: .seconds(model.failed ? 60 : 300))
            }
        }
        .task(id: playing) {
            guard playing else { model.clearHour(); return }
            index = 0
            await model.loadHour()
            guard !model.hour.isEmpty else { if !Task.isCancelled { playing = false }; return }
            // With Reduce Motion it stays put: the times along the bottom step through it by hand.
            while !Task.isCancelled, !reduceMotion {
                try? await Task.sleep(for: .milliseconds(index == model.hour.count - 1 ? 1500 : 600))
                if !Task.isCancelled { index = (index + 1) % model.hour.count }
            }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: Binding(get: { place?.id }, set: { selection = $0 })) {
            Section("Tus ciudades") {
                ForEach(places) { place in CityRow(place: place).tag(place.id) }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { legend }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                LinearGradient(colors: [.green, .yellow, .red], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 44, height: 6).clipShape(Capsule()).accessibilityHidden(true)
                Text("Rayos, de poca a mucha actividad")
            }
            Text("Llegan 20 a 30 minutos tarde: si ves o escuchás la tormenta, guiate por eso.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                Link("Nubes: NASA GIBS", destination: URL(string: "https://www.earthdata.nasa.gov/engage/open-data-services-software/earthdata-developer-portal/gibs-api")!)
                Link("Rayos: CIRA/RAMMB · GLM", destination: URL(string: "https://slider.cira.colostate.edu/?sat=goes-19&sec=full_disk")!)
                Link("Radares del SMN", destination: URL(string: "https://www.smn.gob.ar/radar")!)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .tint(.secondary)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Map

    @ViewBuilder private var picture: some View {
        ZStack {
            Color.black
            if let shown, let place {
                SatelliteMap(cities: places.map(\.city), city: place.city, frame: shown, newestClouds: model.latest?.moment.clouds,
                             cloudTimes: model.hour.isEmpty ? [shown.moment.clouds] : model.hour.map(\.moment.clouds))
            } else if model.failed {
                VStack(spacing: 8) {
                    Text("No se pudo bajar la imagen del satélite.")
                    Button("Reintentar") { Task { await model.load() } }
                }
                .foregroundStyle(.white)
            } else {
                ProgressView("Bajando la imagen…").tint(.white).foregroundStyle(.white)
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityLabel("Mapa satelital con rayos alrededor de \(place.map { shortName($0.city.name) } ?? "tu ciudad")")
    }

    // MARK: Timeline

    /// Play, the moments of the last hour as steps you can click, and how old the one shown is.
    private var timeline: some View {
        HStack(spacing: 12) {
            Button { playing.toggle() } label: {
                Image(systemName: playing ? "stop.fill" : "play.fill").frame(width: 14)
            }
            .disabled(model.latest == nil)
            .help(playing ? "Detener" : "Ver la última hora")
            .accessibilityLabel(playing ? "Detener" : "Ver la última hora")
            if model.isLoadingHour {
                ProgressView().controlSize(.small)
                Text("Bajando la última hora…").foregroundStyle(.secondary)
            } else if model.hour.count > 1 {
                HStack(spacing: 2) {
                    ForEach(model.hour.indices, id: \.self) { i in
                        Button { index = i } label: {
                            Text(formatted(model.hour[i].moment.clouds, "HH:mm")).monospacedDigit()
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(i == index ? Color.accentColor.opacity(0.25) : .clear, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(i == index ? .primary : .secondary)
                    }
                }
            } else {
                Text("Última hora").foregroundStyle(.secondary)
            }
            Spacer()
            if let shown {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let minutes = Int(context.date.timeIntervalSince(shown.moment.lightning) / 60)
                    Text("Nubes \(formatted(shown.moment.clouds, "HH:mm")) · rayos \(formatted(shown.moment.lightning, "HH:mm")) · hace \(minutes) min")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// The translucent sidebar background of macOS apps.
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// A city in the sidebar: how it is right now, like in the panel.
private struct CityRow: View {
    let place: PlaceStatus

    var body: some View {
        let worst = groupAlerts(place.alerts).map(\.worst).max { $0.level < $1.level }
        HStack(spacing: 8) {
            Circle().fill(worst?.level.tint ?? .clear).frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(worst == nil ? Color.secondary.opacity(0.5) : .clear, lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                Text(shortName(place.city.name))
                Text(worst.map { "\($0.displayEvent) · \($0.level.name())" } ?? "Sin alertas")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if let current = place.current {
                Text(current.temperatureText).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - The map

/// Apple's map with the clouds and lightning on top: drag to move, pinch or scroll to zoom.
struct SatelliteMap: NSViewRepresentable {
    let cities: [City]
    let city: City
    let frame: SatelliteModel.Frame
    let newestClouds: Date?                                  // stays visible underneath, so a missing tile isn't a hole
    let cloudTimes: [Date]                                   // kept loaded, so the last hour plays smoothly
    /// The panel's small map only shows; the window's can be moved and zoomed.
    var interactive = true

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.appearance = NSAppearance(named: .darkAqua)
        map.pointOfInterestFilter = .excludingAll
        map.showsZoomControls = interactive
        map.showsScale = interactive
        map.isZoomEnabled = interactive
        map.isScrollEnabled = interactive
        map.showsCompass = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.cameraBoundary = MKMapView.CameraBoundary(mapRect: LightningOverlay.area)
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 300_000, maxCenterCoordinateDistance: 6_000_000)
        map.addOverlay(context.coordinator.lightning, level: .aboveRoads)
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) { context.coordinator.update(map, self) }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        let lightning = LightningOverlay()
        private var clouds: [Date: CloudTiles] = [:]
        private var shownClouds: Date?
        private var newestClouds: Date?
        private var lightningRenderer: LightningRenderer?
        private var lightningImage: CGImage?
        private var centered: String?
        private var ring: MKCircle?
        private var pinned: [String] = []

        func update(_ map: MKMapView, _ view: SatelliteMap) {
            if centered != view.city.id {
                let c = CLLocationCoordinate2D(latitude: view.city.coordinate.lat, longitude: view.city.coordinate.lon)
                let size = view.interactive ? (780_000.0, 1_040_000.0) : (240_000.0, 440_000.0)
                map.setRegion(MKCoordinateRegion(center: c, latitudinalMeters: size.0, longitudinalMeters: size.1), animated: centered != nil)
                if let ring { map.removeOverlay(ring) }
                ring = MKCircle(center: c, radius: 100_000)
                map.addOverlay(ring!, level: .aboveRoads)
                centered = view.city.id
            }
            if pinned != view.cities.map(\.id) {
                map.removeAnnotations(map.annotations)
                map.addAnnotations(view.cities.map { city in
                    let pin = MKPointAnnotation()
                    pin.coordinate = CLLocationCoordinate2D(latitude: city.coordinate.lat, longitude: city.coordinate.lon)
                    pin.title = shortName(city.name)
                    return pin
                })
                pinned = view.cities.map(\.id)
            }
            (shownClouds, newestClouds) = (view.frame.moment.clouds, view.newestClouds)   // before adding, so new renderers know
            for (time, tiles) in clouds where !view.cloudTimes.contains(time) {
                map.removeOverlay(tiles)
                clouds[time] = nil
            }
            for time in view.cloudTimes where clouds[time] == nil {
                let tiles = CloudTiles(time: time)
                clouds[time] = tiles
                map.insertOverlay(tiles, below: lightning)
            }
            // Every frame of the hour stays on the map; only the one shown is visible.
            for (time, tiles) in clouds { (map.renderer(for: tiles) as? MKTileOverlayRenderer)?.alpha = visible(time) ? 1 : 0 }
            lightningImage = view.frame.lightning
            lightningRenderer?.image = lightningImage
        }

        private func visible(_ time: Date) -> Bool { time == shownClouds || time == newestClouds }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            switch overlay {
            case let tiles as CloudTiles:
                let renderer = MKTileOverlayRenderer(tileOverlay: tiles)
                renderer.alpha = visible(tiles.time) ? 1 : 0
                return renderer
            case let circle as MKCircle:
                let renderer = MKCircleRenderer(circle: circle)
                renderer.strokeColor = .white
                renderer.lineWidth = 1.5
                renderer.lineDashPattern = [5, 4]
                return renderer
            default:
                let renderer = LightningRenderer(overlay: overlay)
                renderer.image = lightningImage
                lightningRenderer = renderer
                return renderer
            }
        }

        /// Your cities as a white dot; the map already names them.
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let view = MKAnnotationView(annotation: annotation, reuseIdentifier: nil)
            view.image = Self.dot
            return view
        }

        private static let dot = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
            NSColor.black.withAlphaComponent(0.6).setFill()
            NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: 12, height: 12)).fill()
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: 3, y: 3, width: 8, height: 8)).fill()
            return true
        }
    }
}

/// GOES-19 clouds from NASA, up to zoom 7; closer, the zoom-7 tile is enlarged.
final class CloudTiles: MKTileOverlay, @unchecked Sendable {
    let time: Date

    init(time: Date) {
        self.time = time
        super.init(urlTemplate: nil)
        maximumZ = 11
    }

    /// In memory only: the window's tiles go away with it.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = URLCache(memoryCapacity: 48 << 20, diskCapacity: 0)
        config.httpAdditionalHeaders = ["User-Agent": "Truenito (macOS)"]
        return URLSession(configuration: config)
    }()

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, (any Error)?) -> Void) {
        nonisolated(unsafe) let result = result
        let lift = max(0, path.z - Satellite.cloudMaxZoom)
        let url = Satellite.cloudTileURL(time: time, z: path.z - lift, x: path.x >> lift, y: path.y >> lift)
        Self.fetch(url) { data in
            result(lift > 0 ? data.flatMap { Self.part(of: $0, lift: lift, x: path.x, y: path.y) } : data, nil)
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var waiting: [URL: [@Sendable (Data?) -> Void]] = [:]

    /// Closer than zoom 7, four tiles (or more) come from one parent: download it once.
    private static func fetch(_ url: URL, _ done: @escaping @Sendable (Data?) -> Void) {
        let first = lock.withLock { () -> Bool in
            defer { waiting[url, default: []].append(done) }
            return waiting[url] == nil
        }
        guard first else { return }
        session.dataTask(with: url) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            for done in lock.withLock({ waiting.removeValue(forKey: url) ?? [] }) { done(ok ? data : nil) }
        }.resume()
    }

    /// The quarter (or smaller part) of a parent tile, enlarged to a whole tile.
    private static func part(of data: Data, lift: Int, x: Int, y: Int) -> Data? {
        let n = 1 << lift
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let parent = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let side = parent.width / n
        guard side > 0, let piece = parent.cropping(to: CGRect(x: (x % n) * side, y: (y % n) * side, width: side, height: side)),
              let context = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(piece, in: CGRect(x: 0, y: 0, width: 256, height: 256))
        let out = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}

/// Where the lightning picture goes: the whole area it was painted for.
final class LightningOverlay: NSObject, MKOverlay {
    static let area: MKMapRect = {
        let a = Satellite.Area.argentina
        let nw = MKMapPoint(CLLocationCoordinate2D(latitude: a.north, longitude: a.west))
        let se = MKMapPoint(CLLocationCoordinate2D(latitude: a.south, longitude: a.east))
        return MKMapRect(x: nw.x, y: nw.y, width: se.x - nw.x, height: se.y - nw.y)
    }()
    let boundingMapRect = LightningOverlay.area
    var coordinate: CLLocationCoordinate2D { MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate }
}

/// MapKit draws on background threads; the picture is swapped under a lock.
final class LightningRenderer: MKOverlayRenderer, @unchecked Sendable {
    private let lock = NSLock()
    private var current: CGImage?

    var image: CGImage? {
        get { lock.withLock { current } }
        set {
            let changed = lock.withLock { () -> Bool in
                defer { current = newValue }
                return current !== newValue
            }
            if changed { setNeedsDisplay() }
        }
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let image else { return }
        let r = rect(for: overlay.boundingMapRect)
        context.interpolationQuality = .high
        context.translateBy(x: r.minX, y: r.maxY)              // the map's y grows down; the picture's up
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
    }
}

/// The window exists only while it's open, so closing it stops the downloads and frees the pictures.
@MainActor
final class SatelliteWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show(_ app: AppModel) {
        guard !app.cities.isEmpty else { return }
        if window == nil {
            let host = NSHostingController(rootView: SatelliteView(model: app.satellite).environmentObject(app))
            let w = NSWindow(contentViewController: host)
            w.title = "Satélite y rayos"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.setContentSize(NSSize(width: 980, height: 640))
            if !w.setFrameUsingName("Satellite") { w.center() }
            w.setFrameAutosaveName("Satellite")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
    }
}
