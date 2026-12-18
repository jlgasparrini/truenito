import Foundation
import Testing
@testable import SMNCore

@Suite("Satellite map")
struct SatelliteTests {
    let iso = ISO8601DateFormatter()

    @Test func readsCloudTimesWithGaps() {
        let xml = "<Domains><DimensionDomain><ows:Identifier>time</ows:Identifier><Domain>2026-12-18T03:00:00Z/2026-12-18T03:40:00Z/PT10M,"
            + "2026-12-18T04:00:00Z/2026-12-18T04:20:00Z/PT10M,2026-12-18T04:40:00Z</Domain></DimensionDomain></Domains>"
        let times = Satellite.cloudTimes(inDomains: xml)
        #expect(times.count == 9)                                   // 03:50 and 04:30 are missing
        #expect(times.first == iso.date(from: "2026-12-18T03:00:00Z") && times.last == iso.date(from: "2026-12-18T04:40:00Z"))
        #expect(Satellite.cloudTileURL(time: times[0], z: 6, x: 21, y: 38).absoluteString.hasSuffix(
            "/best/GOES-East_ABI_GeoColor/default/2026-12-18T03:00:00Z/GoogleMapsCompatible_Level7/6/38/21.png"))
        #expect(Satellite.cloudTimes(inDomains: "<html>404</html>").isEmpty)
    }

    @Test func readsLightningTimes() throws {
        let times = Satellite.lightningTimes(inJSON: Data(#"{"timestamps_int": [20261218043021, 20261218042021]}"#.utf8))
        #expect(times == [iso.date(from: "2026-12-18T04:20:21Z")!, iso.date(from: "2026-12-18T04:30:21Z")!])
        #expect(Satellite.lightningTileURL(time: times[1], .init(row: 2, col: 3)).absoluteString ==
            "https://slider.cira.colostate.edu/data/imagery/2026/12/18/goes-19---full_disk/cira_glm_l2_group_energy/20261218043021/02/002_003.png")
    }

    /// Straight down from the satellite is the middle of the disk; Argentina is in its lower right quarter.
    @Test func projectsPlaces() {
        let below = Satellite.diskPixel(Coordinate(lat: 0, lon: -75.2))
        #expect(abs(below.x - 1356) < 1 && abs(below.y - 1356) < 1)
        let ba = Satellite.diskPixel(Coordinate(lat: -34.6, lon: -58.4)), cba = Satellite.diskPixel(Coordinate(lat: -31.4, lon: -64.2))
        #expect(ba.x > cba.x && ba.y > cba.y)                       // south-east of Córdoba
        #expect(Satellite.tiles(for: .argentina) == [.init(row: 2, col: 2), .init(row: 3, col: 2)])
    }

    @Test func paintsLightningOnTheMercatorArea() {
        let area = Satellite.Area(south: -34, north: -32, west: -65, east: -63)
        let target = Satellite.diskPixel(riocuarto)
        // Strong lightning only within a few pixels of Río Cuarto.
        let (pixels, height) = Satellite.lightningImage(area, width: 100) { x, y in
            hypot(x - target.x, y - target.y) < 3 ? 255 : 0
        }
        #expect(height > 100 && height < 125)                        // 2° of latitude are a bit taller than 2° of longitude
        func alpha(_ col: Int, _ row: Int) -> UInt8 { pixels[(row * 100 + col) * 4 + 3] }
        let col = Int((riocuarto.lon + 65) / 2 * 100)
        let lit = (0..<height).filter { alpha(col, $0) > 0 }
        #expect(!lit.isEmpty && alpha(5, 5) == 0)
        #expect(pixels[(lit[0] * 100 + col) * 4] > 200)              // red
    }

    @Test func findsLightningNearAPlace() {
        let storm = Satellite.diskPixel(Coordinate(lat: -33.13, lon: -63.2))         // ~107 km east of Río Cuarto
        let energy: (Double, Double) -> UInt8 = { x, y in hypot(x - storm.x, y - storm.y) < 2 ? 200 : 0 }
        #expect(Satellite.lightning(near: riocuarto, km: 150, energy: energy))
        #expect(!Satellite.lightning(near: riocuarto, km: 60, energy: energy))
    }

    @Test func matchesLightningToCloudsForTheLastHour() {
        let base = iso.date(from: "2026-12-18T03:00:00Z")!
        let clouds = (0...8).map { base + Double($0) * 600 }                       // 03:00 to 04:20
        let lightning = (0...10).map { base + Double($0) * 600 + 21 }               // 03:00:21 to 04:40:21
        let (latest, hour) = Satellite.moments(clouds: clouds, lightning: lightning)
        #expect(latest == .init(clouds: clouds[8], lightning: lightning[10]))       // the newest lightning, even if ahead
        #expect(hour.count == 7 && hour.first?.clouds == clouds[2] && hour.last?.lightning == lightning[8])
        #expect(Satellite.moments(clouds: [], lightning: lightning).latest == nil)
    }
}
