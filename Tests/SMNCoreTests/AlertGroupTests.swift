import Foundation
import Testing
@testable import SMNCore

@Suite("Alert groups")
struct AlertGroupTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func at(_ hours: Double) -> Date { t0.addingTimeInterval(hours * 3600) }

    func a(_ id: String, _ event: String, _ severity: String, from: Double? = nil, hours: Double, shortTerm: Bool = false) -> CAPAlert {
        var x = alert(id, event, severity, shortTerm: shortTerm)
        x.onset = from.map(at)
        x.expires = at(hours)
        return x
    }

    /// The real case from 2026-11-16: one storm as three files (two identical yellow, one orange later).
    @Test func oneStormSplitByTimeBecomesOneRowWithTimeline() throws {
        let groups = groupAlerts([a("o", "Tormentas", "Severe", from: 1, hours: 6), a("y1", "Tormentas", "Moderate", from: -5, hours: 1),
                                  a("y2", "Tormentas", "Moderate", from: -5, hours: 1)])
        let g = try #require(groups.first)
        #expect(groups.count == 1)
        #expect(g.worst.level == .orange)
        #expect(g.timeline(at: t0) == [.init(level: .yellow, start: at(-5), until: at(1)),
                                       .init(level: .orange, start: at(1), until: at(6))])
        #expect(g.timeline(at: at(2)).map(\.level) == [.orange])       // the yellow slot is over
    }

    /// Real 2026-11-17 shape: orange this afternoon, yellow the next one, nothing in between.
    @Test func hoursWithoutAlertStayAsAGap() throws {
        let g = try #require(groupAlerts([a("o", "Tormentas", "Severe", from: 0, hours: 6),
                                          a("y", "Tormentas", "Moderate", from: 24, hours: 30)]).first)
        #expect(g.timeline(at: t0) == [.init(level: .orange, start: at(0), until: at(6)),
                                       .init(level: .yellow, start: at(24), until: at(30))])
    }

    @Test func anAlertPublishedAheadHasNotStarted() throws {
        let step = try #require(groupAlerts([a("y", "Tormentas", "Moderate", from: 12, hours: 18)]).first?.timeline(at: t0).first)
        #expect(!step.hasStarted(at: t0))
        #expect(step.hasStarted(at: at(12)))
    }

    /// SMN ends a slot one second before the next one starts; same level on both sides is one step.
    @Test func backToBackSlotsOfTheSameLevelMerge() throws {
        let g = try #require(groupAlerts([a("1", "Tormentas", "Moderate", from: 0, hours: 6 - 1.0 / 3600),
                                          a("2", "Tormentas", "Moderate", from: 6, hours: 12)]).first)
        #expect(g.timeline(at: t0) == [.init(level: .yellow, start: at(0), until: at(12))])
    }

    @Test func theHighestLevelWinsWhereZonesOverlap() throws {
        let g = try #require(groupAlerts([a("y", "Tormentas", "Moderate", from: 0, hours: 12),
                                          a("o", "Tormentas", "Severe", from: 3, hours: 6)]).first)
        #expect(g.timeline(at: t0).map(\.level) == [.yellow, .orange, .yellow])
    }

    @Test func shortTermNoticesComeFirstThenByLevel() {
        let groups = groupAlerts([a("1", "Viento", "Moderate", hours: 2), a("2", "Tormentas", "Extreme", hours: 5),
                                  a("3", "TORMENTAS FUERTES", "Severe", hours: 1, shortTerm: true)])
        #expect(groups.map(\.worst.id) == ["3", "2", "1"])
    }

    @Test func noticesAndAlertsOfTheSameEventStayApart() {
        let groups = groupAlerts([a("1", "Tormentas", "Moderate", hours: 2), a("2", "TORMENTAS", "Severe", hours: 1, shortTerm: true)])
        #expect(groups.count == 2)
    }

    @Test func hailAnywhereInTheGroupCounts() {
        var withHail = a("2", "Tormentas", "Moderate", hours: 2)
        withHail.description = "ocasional granizo"
        #expect(groupAlerts([a("1", "Tormentas", "Severe", hours: 1), withHail]).first?.mentionsHail == true)
    }
}
