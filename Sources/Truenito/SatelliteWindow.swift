import AppKit
import ImageIO
import SMNCore
import SwiftUI

/// Loads NOAA pictures while the window is open. Only the part around the city stays in memory.
@MainActor
final class SatelliteModel: ObservableObject {
    struct Picture { let date: Date; let image: CGImage }

    @Published private(set) var latest: Picture?
    @Published private(set) var hour: [Picture] = []         // oldest first, only after asking for it
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingHour = false
    @Published private(set) var failed = false

    private var frames: [Satellite.Frame] = []
    private let http = URLSessionHTTPClient()

    func load(_ crop: Satellite.Crop) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let html = String(decoding: try await http.data(from: Satellite.listURL), as: UTF8.self)
            let frames = await Task.detached { Satellite.frames(inListing: html) }.value
            guard let last = frames.last else { throw FetchError.emptyFeed }
            let picture = try await picture(last, .large, crop)
            try Task.checkCancellation()
            (self.frames, latest, failed) = (frames, picture, false)
        } catch {
            if !Task.isCancelled { failed = true }           // an earlier picture stays, with its time
        }
    }

    func loadHour(_ crop: Satellite.Crop) async {
        isLoadingHour = true
        defer { isLoadingHour = false }
        var pictures: [Picture] = []
        for frame in Satellite.lastHour(frames) {
            if let p = try? await picture(frame, .small, crop) { pictures.append(p) }
            if Task.isCancelled { return }
        }
        if pictures.count > 1 { hour = pictures } else { failed = true }
    }

    func clearHour() { hour = [] }
    func clear() { (latest, hour, failed) = (nil, [], false) }

    private func picture(_ frame: Satellite.Frame, _ size: Satellite.Size, _ crop: Satellite.Crop) async throws -> Picture {
        let data = try await http.data(from: frame.url(size))
        guard let image = await Task.detached(operation: { Self.cut(data, crop) }).value else { throw FetchError.emptyFeed }
        return Picture(date: frame.date, image: image)
    }

    /// Copies the crop: `cropping(to:)` alone would keep the whole 30 MB picture alive.
    nonisolated private static func cut(_ data: Data, _ crop: Satellite.Crop) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let full = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let (w, h) = (Double(full.width), Double(full.height))
        let rect = CGRect(x: crop.x * w, y: crop.y * h, width: crop.width * w, height: crop.height * h).integral
        guard let part = full.cropping(to: rect),
              let context = CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        return context.makeImage()
    }
}

struct SatelliteView: View {
    let cities: [City]
    @StateObject var model = SatelliteModel()
    @State private var chosen: String?
    @State private var playing = false
    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var city: City { cities.first { $0.id == chosen } ?? cities[0] }
    private var crop: Satellite.Crop { Satellite.Crop(around: city.coordinate) }
    private var shown: SatelliteModel.Picture? {
        model.hour.indices.contains(index) ? model.hour[index] : model.latest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            picture
            controls
            legend
        }
        .padding(14)
        .frame(width: 668)
        .environment(\.locale, Locale(identifier: "es_AR"))
        .task(id: city.id) {
            while !Task.isCancelled {
                await model.load(crop)
                // NOAA adds one every 5 minutes; each is 6 MB, so every 10 is enough.
                try? await Task.sleep(for: .seconds(model.failed ? 60 : 600))
            }
        }
        .task(id: playing) {
            guard playing else { model.clearHour(); return }
            index = 0
            await model.loadHour(crop)
            guard !model.hour.isEmpty else { if !Task.isCancelled { playing = false }; return }
            // With Reduce Motion the slider below steps through the frames by hand.
            while !Task.isCancelled, !reduceMotion {
                try? await Task.sleep(for: .milliseconds(index == model.hour.count - 1 ? 1500 : 450))
                if !Task.isCancelled { index = (index + 1) % model.hour.count }
            }
        }
    }

    private var picture: some View {
        ZStack {
            Color.black
            if let shown {
                Image(decorative: shown.image, scale: 1).resizable().interpolation(.high)
                marks
            } else if model.failed {
                VStack(spacing: 8) {
                    Text("No se pudo bajar la imagen del satélite.")
                    Button("Reintentar") { Task { await model.load(crop) } }
                }
                .foregroundStyle(.white)
            } else {
                ProgressView("Bajando la imagen…").tint(.white).foregroundStyle(.white)
            }
        }
        .frame(width: 640, height: 480)
        .environment(\.colorScheme, .dark)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: model.failed ? .contain : .ignore)
        .accessibilityLabel("Imagen satelital con rayos alrededor de \(city.name)")
    }

    /// The user's cities and a 100 km circle to judge distances.
    private var marks: some View {
        Canvas { [crop, city, cities] context, size in
            func point(_ c: Coordinate) -> CGPoint {
                let p = crop.position(of: c)
                return CGPoint(x: p.x * size.width, y: p.y * size.height)
            }
            var ring = Path()
            ring.addLines(Satellite.ring(around: city.coordinate, km: 100).map(point))
            ring.closeSubpath()
            context.addFilter(.shadow(color: .black.opacity(0.9), radius: 2))
            context.stroke(ring, with: .color(.white), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            context.draw(Text("100 km").font(.caption2).foregroundColor(.white),
                         at: CGPoint(x: ring.boundingRect.midX, y: ring.boundingRect.maxY + 9))
            for c in cities {
                let p = point(c.coordinate)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.white))
                context.draw(Text(shortName(c.name)).font(.callout.weight(.semibold)).foregroundColor(.white),
                             at: CGPoint(x: p.x + 9, y: p.y), anchor: .leading)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if cities.count > 1 {
                Picker("Ciudad", selection: Binding(get: { city.id }, set: { model.clear(); playing = false; chosen = $0 })) {
                    ForEach(cities) { Text(shortName($0.name)).tag($0.id) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Button { playing.toggle() } label: {
                Label(playing ? "Detener" : "Ver la última hora", systemImage: playing ? "stop.fill" : "play.fill")
            }
            .disabled(model.latest == nil)
            if model.isLoadingHour {
                ProgressView().controlSize(.small).accessibilityLabel("Bajando la última hora")
            } else if reduceMotion, model.hour.count > 1 {
                Slider(value: Binding(get: { Double(index) }, set: { index = Int($0) }), in: 0...Double(model.hour.count - 1), step: 1)
                    .frame(width: 140).accessibilityLabel("Momento")
            }
            Spacer()
            if let shown {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let minutes = Int(context.date.timeIntervalSince(shown.date) / 60)
                    Text("Imagen de las \(formatted(shown.date, "HH:mm")) · hace \(minutes) min").monospacedDigit()
                }
            }
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                LinearGradient(colors: [.green, .yellow, .red], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 60, height: 8).clipShape(Capsule()).accessibilityHidden(true)
                Text("Rayos: de verde (pocos) a rojo (muchos). Llega 20 a 30 minutos tarde: si ves o escuchás la tormenta, guiate por eso.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Link("NOAA/NESDIS/STAR · GOES-19", destination: URL(string: "https://www.star.nesdis.noaa.gov/goes/sector.php?sat=G19&sector=ssa")!)
                Spacer()
                Link("Radares del SMN", destination: URL(string: "https://www.smn.gob.ar/radar")!)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// The window exists only while it's open, so closing it stops the downloads and frees the pictures.
@MainActor
final class SatelliteWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    func show(_ cities: [City]) {
        guard !cities.isEmpty else { return }
        if window == nil {
            let host = NSHostingController(rootView: SatelliteView(cities: cities))
            host.sizingOptions = .preferredContentSize
            let w = NSWindow(contentViewController: host)
            w.title = "Satélite y rayos"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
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
