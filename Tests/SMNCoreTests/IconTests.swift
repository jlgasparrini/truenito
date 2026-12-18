import AppKit
import Testing
@testable import SMNCore

@Suite("Menu bar icon")
struct IconTests {
    @Test func animatedPhenomenaHaveFramesOfTheStillIconsSize() {
        for (event, count) in [("Tormentas", 10), ("Lluvias", 4), ("Nevadas", 6), ("Viento Zonda", 4)] {
            let a = alert(event, event, "Severe")
            let frames = menuBarFrames(for: a)
            #expect(frames.count == count, "\(event)")
            #expect(frames.allSatisfy { $0.size == menuBarImage(for: a).size }, "\(event)")
        }
    }

    @Test func shortTermWarningsStayStill() {
        #expect(menuBarFrames(for: alert("x", "Tormentas fuertes", "Severe", shortTerm: true)).isEmpty)
    }
}
