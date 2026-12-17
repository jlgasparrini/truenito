import Foundation
import Testing
@testable import SMNCore

@Suite("Satellite pictures")
struct SatelliteTests {
    @Test func readsFramesFromTheListing() {
        func row(_ stamp: String, _ size: String) -> String { "<a href=\"\(stamp)_GOES19-GLM-ssa-EXTENT3-\(size).jpg\">x</a>\n" }
        let minutes = (0..<15).map { 13 * 60 + 36 + $0 * 5 }                                  // 13:36 to 14:46
        let stamps = minutes.map { String(format: "2026351%02d%02d", $0 / 60, $0 % 60) }
        let html = stamps.map { row($0, "1800x1080") + row($0, "3600x2160") }.joined() + row("20263511451", "900x540") + "latest.jpg"
        let frames = Satellite.frames(inListing: html)
        #expect(frames.count == 15)                                  // 14:51 has no large picture yet
        #expect(frames.last?.date == ISO8601DateFormatter().date(from: "2026-12-17T14:46:00Z"))
        #expect(frames.last?.url(.small).lastPathComponent == "20263511446_GOES19-GLM-ssa-EXTENT3-1800x1080.jpg")
        let hour = Satellite.lastHour(frames)
        #expect(hour.count == 7 && hour.last == frames.last)
        #expect(hour.first?.date == frames.last?.date.addingTimeInterval(-3600))
        #expect(Satellite.lastHour([]).isEmpty)
    }

    /// Straight down from the satellite the fixed grid is at its origin.
    @Test func projectsPlaces() {
        let below = Satellite.pixel(Coordinate(lat: 0, lon: -75))
        #expect(abs(below.x - 947) < 0.01 && abs(below.y + 658.5) < 0.01)
        let ba = Satellite.pixel(Coordinate(lat: -34.6, lon: -58.4)), cba = Satellite.pixel(Coordinate(lat: -31.4, lon: -64.2))
        #expect(ba.x > cba.x && ba.y > cba.y)                        // south-east of Córdoba
    }

    @Test func cropCentersTheCityAndStaysInside() {
        let c = Satellite.Crop(around: riocuarto).position(of: riocuarto)
        #expect(abs(c.x - 0.5) < 0.001 && abs(c.y - 0.5) < 0.001)
        for place in [Coordinate(lat: -54.8, lon: -68.3), Coordinate(lat: -22.1, lon: -65.6), Coordinate(lat: -25.6, lon: -54.6)] {
            let crop = Satellite.Crop(around: place), p = crop.position(of: place)
            #expect(crop.y + crop.height <= Satellite.usableHeight / Satellite.height + 1e-9)
            #expect((0...1).contains(p.x) && (0...1).contains(p.y))
        }
    }
}
