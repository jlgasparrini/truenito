import Foundation

/// NOAA's GOES-19 pictures of southern South America with the lightning its GLM sensor detected, every
/// 5 minutes and some 20 minutes late. No public radar mosaic covers Argentina; this does, without a key.
public enum Satellite {
    static let directory = URL(string: "https://cdn.star.nesdis.noaa.gov/GOES19/GLM/SECTOR/ssa/EXTENT3/")!
    public static let listURL = directory

    public enum Size: String, Sendable {
        case small = "1800x1080"         // ~1.6 MB
        case large = "3600x2160"         // ~6 MB
    }

    public struct Frame: Equatable, Sendable {
        public let date: Date
        let stamp: String
        public func url(_ size: Size) -> URL {
            Satellite.directory.appending(path: "\(stamp)_GOES19-GLM-ssa-EXTENT3-\(size.rawValue).jpg")
        }
    }

    /// Frames named in NOAA's directory listing, oldest first: "20263511446_…" is day 351 of 2026, 14:46 UTC.
    public static func frames(inListing html: String) -> [Frame] {
        // The listing has 10 days in 2 MB, oldest first; its end is plenty.
        let tail = String(html.suffix(100_000))
        let stamps = Set(tail.matches(of: /(\d{11})_GOES19-GLM-ssa-EXTENT3-3600x2160\.jpg/).map { String($0.1) })
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyyDDDHHmm"
        return stamps.sorted().compactMap { s in f.date(from: s).map { Frame(date: $0, stamp: s) } }
    }

    /// The last hour, one frame every ~10 minutes, ending in the newest.
    public static func lastHour(_ frames: [Frame]) -> [Frame] {
        guard let last = frames.last else { return [] }
        var picked = [last]
        for f in frames.reversed() where last.date.timeIntervalSince(f.date) <= 3660
            && picked[0].date.timeIntervalSince(f.date) >= 9 * 60 { picked.insert(f, at: 0) }
        return picked
    }

    // MARK: - Where things are in the picture

    /// Pixels of the large size. The strip below `usableHeight` is NOAA's caption.
    static let width = 3600.0, height = 2160.0, usableHeight = 2100.0

    /// Pixel of a place. The picture is a crop of the satellite's fixed grid (GOES-R Product User's Guide,
    /// 5.1.2.8). Scale and offsets were fitted to the borders NOAA draws, to within a pixel (2 km).
    static func pixel(_ c: Coordinate) -> (x: Double, y: Double) {
        let orbit = 42_164_160.0, a = 6_378_137.0, b = 6_356_752.31414
        let flat = b * b / (a * a), e2 = 1 - flat
        let lat = atan(flat * tan(c.lat * .pi / 180)), lon = (c.lon + 75) * .pi / 180
        let r = b / sqrt(1 - e2 * cos(lat) * cos(lat))
        let sx = orbit - r * cos(lat) * cos(lon), sy = r * cos(lat) * sin(lon), sz = r * sin(lat)
        let scale = 56.04e-6
        return (947 + asin(sy / sqrt(sx * sx + sy * sy + sz * sz)) / scale, -658.5 - atan(sz / sx) / scale)
    }

    /// The part of the picture around a city, as fractions of it so it fits any size.
    public struct Crop: Equatable, Sendable {
        public let x, y, width, height: Double

        /// About 1000 km wide, kept inside the picture.
        public init(around c: Coordinate, width w: Double = 480, height h: Double = 360) {
            let p = Satellite.pixel(c)
            x = min(max(p.x - w / 2, 0), Satellite.width - w) / Satellite.width
            y = min(max(p.y - h / 2, 0), Satellite.usableHeight - h) / Satellite.height
            width = w / Satellite.width
            height = h / Satellite.height
        }

        /// Position of a place inside the crop, 0…1 in each direction when it's visible.
        public func position(of c: Coordinate) -> (x: Double, y: Double) {
            let p = Satellite.pixel(c)
            return ((p.x / Satellite.width - x) / width, (p.y / Satellite.height - y) / height)
        }
    }

    /// Points `km` away from a place: a circle on the ground, an oval in the picture.
    public static func ring(around c: Coordinate, km: Double) -> [Coordinate] {
        stride(from: 0.0, to: 360, by: 10).map { deg in
            let t = deg * .pi / 180, d = km / 111.2
            return Coordinate(lat: c.lat + d * cos(t), lon: c.lon + d * sin(t) / cos(c.lat * .pi / 180))
        }
    }
}
