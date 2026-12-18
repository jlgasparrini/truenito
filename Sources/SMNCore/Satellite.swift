import Foundation

/// GOES-19 over a map, free and without a key, every 10 minutes and some 20 minutes late:
/// clouds from NASA GIBS (web map tiles) and lightning from CIRA's SLIDER (transparent tiles of the GLM sensor).
/// No public radar mosaic covers Argentina.
public enum Satellite {
    // MARK: - Clouds (NASA GIBS)

    static let gibs = "https://gibs.earthdata.nasa.gov/wmts/epsg3857/best"
    /// GIBS has this layer up to zoom 7 (~1 km a pixel); closer, its tiles are enlarged.
    public static let cloudMaxZoom = 7

    public static func cloudTileURL(time: Date, z: Int, x: Int, y: Int) -> URL {
        URL(string: "\(gibs)/GOES-East_ABI_GeoColor/default/\(stamp(time))/GoogleMapsCompatible_Level7/\(z)/\(y)/\(x).png")!
    }

    /// The times GIBS has from the last two hours.
    public static func cloudTimesURL(now: Date) -> URL {
        URL(string: "\(gibs)/1.0.0/GOES-East_ABI_GeoColor/default/GoogleMapsCompatible_Level7/all/\(stamp(now - 7200))--\(stamp(now)).xml")!
    }

    /// "2026-12-18T03:00:00Z/2026-12-18T03:40:00Z/PT10M,2026-12-18T04:00:00Z" inside `<Domain>`, oldest first.
    public static func cloudTimes(inDomains xml: String) -> [Date] {
        guard let domain = xml.firstMatch(of: /<Domain>([^<]*)<\/Domain>/)?.1 else { return [] }
        let iso = ISO8601DateFormatter()
        return domain.split(separator: ",").flatMap { item -> [Date] in
            let parts = item.split(separator: "/").map(String.init)
            guard let start = iso.date(from: parts[0]) else { return [] }
            guard parts.count == 3, let end = iso.date(from: parts[1]) else { return [start] }
            return Array(stride(from: start, through: end, by: 600))      // PT10M, the only step this layer has
        }.sorted()
    }

    static func stamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60))
    }

    // MARK: - Lightning (CIRA SLIDER, GLM group energy)

    public static let lightningTimesURL =
        URL(string: "https://slider.cira.colostate.edu/data/json/goes-19/full_disk/cira_glm_l2_group_energy/latest_times.json")!

    /// `{"timestamps_int": [20261218043021, …]}`, newest first in the file; returned oldest first.
    public static func lightningTimes(inJSON data: Data) -> [Date] {
        struct Times: Decodable { let timestamps_int: [Int64] }
        guard let times = try? JSONDecoder().decode(Times.self, from: data) else { return [] }
        let f = utcFormatter("yyyyMMddHHmmss")
        return times.timestamps_int.compactMap { f.date(from: String($0)) }.sorted()
    }

    /// One 678-pixel tile of the full disk at SLIDER's zoom 2 (4×4 tiles, ~4 km a pixel; GLM itself is 8 km).
    public struct Tile: Hashable, Sendable {
        public let row, col: Int
        public init(row: Int, col: Int) { (self.row, self.col) = (row, col) }
    }
    public static let tileSize = 678
    static let diskSize = 4.0 * 678

    public static func lightningTileURL(time: Date, _ tile: Tile) -> URL {
        let day = utcFormatter("yyyy/MM/dd").string(from: time), stamp = utcFormatter("yyyyMMddHHmmss").string(from: time)
        return URL(string: "https://slider.cira.colostate.edu/data/imagery/\(day)/goes-19---full_disk/cira_glm_l2_group_energy/"
                   + "\(stamp)/02/\(String(format: "%03d_%03d", tile.row, tile.col)).png")!
    }

    private static func utcFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = format
        return f
    }

    /// Pixel of a place in that zoom-2 disk: the satellite's fixed grid (GOES-R Product User's Guide, 5.1.2.8),
    /// centered under GOES-19 at 75.2° W.
    public static func diskPixel(_ c: Coordinate) -> (x: Double, y: Double) {
        let orbit = 42_164_160.0, a = 6_378_137.0, b = 6_356_752.31414
        let flat = b * b / (a * a), e2 = 1 - flat
        let lat = atan(flat * tan(c.lat * .pi / 180)), lon = (c.lon + 75.2) * .pi / 180
        let r = b / sqrt(1 - e2 * cos(lat) * cos(lat))
        let sx = orbit - r * cos(lat) * cos(lon), sy = r * cos(lat) * sin(lon), sz = r * sin(lat)
        let step = 56e-6 * 5424 / diskSize, edge = 0.151844
        return ((asin(sy / sqrt(sx * sx + sy * sy + sz * sz)) + edge) / step, (edge - atan(sz / sx)) / step)
    }

    /// The part of the map with lightning: Argentina, the Malvinas and some margin.
    public struct Area: Sendable {
        public let south, north, west, east: Double
        public static let argentina = Area(south: -57, north: -20, west: -75, east: -52)
    }

    /// Tiles that cover an area.
    public static func tiles(for area: Area) -> Set<Tile> {
        var tiles = Set<Tile>()
        for lat in stride(from: area.south, through: area.north, by: 0.5) {
            for lon in stride(from: area.west, through: area.east, by: 0.5) {
                let p = diskPixel(Coordinate(lat: lat, lon: lon))
                tiles.insert(Tile(row: Int(p.y) / tileSize, col: Int(p.x) / tileSize))
            }
        }
        return tiles
    }

    /// The area as a web-mercator picture, `width` pixels wide and premultiplied RGBA, colored from green to red.
    /// `energy` gives SLIDER's opacity (0…255) at a disk pixel; it grows with the lightning.
    public static func lightningImage(_ area: Area, width: Int, energy: (Double, Double) -> UInt8) -> (pixels: [UInt8], height: Int) {
        func mercator(_ lat: Double) -> Double { log(tan(.pi / 4 + lat * .pi / 360)) }
        let top = mercator(area.north), bottom = mercator(area.south)
        let height = Int((Double(width) * (top - bottom) / ((area.east - area.west) * .pi / 180)).rounded())
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            let lat = (2 * atan(exp(top - (Double(row) + 0.5) / Double(height) * (top - bottom))) - .pi / 2) * 180 / .pi
            for col in 0..<width {
                let lon = area.west + (Double(col) + 0.5) / Double(width) * (area.east - area.west)
                let p = diskPixel(Coordinate(lat: lat, lon: lon))
                let (r, g, b, a) = color(energy(p.x, p.y))
                let i = (row * width + col) * 4
                (pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]) = (r, g, b, a)
            }
        }
        return (pixels, height)
    }

    /// Green (little) → yellow → red (a lot), like the legend; SLIDER's faint glow fades out.
    static func color(_ energy: UInt8) -> (UInt8, UInt8, UInt8, UInt8) {
        guard energy >= 12 else { return (0, 0, 0, 0) }
        let t = min(Double(energy - 12) / 180, 1)
        let (r, g, b): (Double, Double, Double) = t < 0.5
            ? (t * 2, 0.8 + t * 0.1, 0.15 * (1 - t * 2))                  // green to yellow
            : (1, 0.85 * (1 - (t - 0.5) * 2) + 0.1, 0.05)                // yellow to red
        let alpha = min(Double(energy) / 60, 1) * 0.9
        func byte(_ v: Double) -> UInt8 { UInt8((v * alpha * 255).rounded()) }
        return (byte(r), byte(g), byte(b), UInt8((alpha * 255).rounded()))
    }

    /// Whether SLIDER shows lightning within `km` of a place: the panel shows its map only then.
    public static func lightning(near c: Coordinate, km: Double, energy: (Double, Double) -> UInt8) -> Bool {
        let step = 8.0                                            // km; GLM's own grid
        let lat = c.lat * .pi / 180
        for dy in stride(from: -km, through: km, by: step) {
            for dx in stride(from: -km, through: km, by: step) where dx * dx + dy * dy <= km * km {
                let p = diskPixel(Coordinate(lat: c.lat + dy / 111.2, lon: c.lon + dx / (111.2 * cos(lat))))
                if energy(p.x, p.y) >= 40 { return true }
            }
        }
        return false
    }

    // MARK: - The last hour

    public struct Moment: Equatable, Sendable {
        public let clouds: Date, lightning: Date
    }

    /// The newest of each, and one moment every 10 minutes for the last hour with the lightning closest to the clouds.
    public static func moments(clouds: [Date], lightning: [Date]) -> (latest: Moment?, hour: [Moment]) {
        guard let lastCloud = clouds.last, let lastLightning = lightning.last else { return (nil, []) }
        let hour = clouds.filter { lastCloud.timeIntervalSince($0) <= 3600 }.compactMap { cloud -> Moment? in
            let gap = { (d: Date) in abs(d.timeIntervalSince(cloud)) }
            return lightning.filter { gap($0) < 600 }.min { gap($0) < gap($1) }.map { Moment(clouds: cloud, lightning: $0) }
        }
        return (Moment(clouds: lastCloud, lightning: lastLightning), hour)
    }
}
