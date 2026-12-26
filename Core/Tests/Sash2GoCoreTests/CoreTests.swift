import XCTest
@testable import Sash2GoCore

final class CoreTests: XCTestCase {
    private func near(_ a: Spot?, _ b: Spot, _ within: Double = 0.2, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("nothing", file: file, line: line) }
        XCTAssertLessThan((a - b).length, within, "\(a) is not \(b)", file: file, line: line)
    }

    /// A room of 6 × 4 metres that was scanned while standing askew.
    private func room(turned angle: Double) -> [Side] {
        let c = [Spot(0, 0), Spot(6, 0), Spot(6, 4), Spot(0, 4)].map { ($0 - Spot(2, 1)).turned(by: angle) }
        return (0..<4).map { Side(.wall, c[$0], c[($0 + 1) % 4]) }
    }

    func testAScanBecomesStraight() throws {
        for angle in [0.0, 0.3, -0.7] {
            let drawing = try XCTUnwrap(Drawing(room(turned: angle)))
            XCTAssertEqual(drawing.walls.count, 4)
            XCTAssertEqual(drawing.size.x, 6, accuracy: 0.05)
            XCTAssertEqual(drawing.size.y, 4, accuracy: 0.05)
            XCTAssertEqual(drawing.scale, 250, accuracy: 0.01)
            for wall in drawing.walls { XCTAssertTrue(abs(wall.x1 - wall.x2) < 0.3 || abs(wall.y1 - wall.y2) < 0.3) }
        }
    }

    func testTheScanIsNotMirrored() throws {
        // On the plan, going right and then down has to stay going right and then down.
        let drawing = try XCTUnwrap(Drawing(room(turned: 0.3)))
        let a = drawing.place(Spot(0, 0)), right = drawing.place(Spot(1, 0)) - a, down = drawing.place(Spot(0, 1)) - a
        XCTAssertGreaterThan(right.x * down.y - right.y * down.x, 0)
    }

    func testDoorsAndOpeningsAreCutOut() throws {
        var sides = room(turned: 0)
        sides.append(Side(.door, Spot(0, -1), Spot(0.9, -1.05)))
        sides.append(Side(.opening, middle: Spot(4, 1), along: Spot(0, 1), width: 2))
        let walls = try XCTUnwrap(Drawing(sides)).walls
        XCTAssertEqual(walls.filter { $0.material == "door" }.count, 1)
        XCTAssertEqual(walls.filter { $0.material == "drywall" }.count, 6)
        XCTAssertFalse(walls.contains { $0.material == "opening" })
    }

    func testNoWallsNoDrawing() {
        XCTAssertNil(Drawing([]))
        XCTAssertNil(Drawing([Side(.door, Spot(0, 0), Spot(1, 0))]))
        XCTAssertNil(Drawing([Side(.wall, Spot(0, 0), Spot(.nan, 0))]))
    }

    func testWalkingAfterAScanNeedsNoTaps() throws {
        let drawing = try XCTUnwrap(Drawing(room(turned: 0.3)))
        var walk = Placement(drawing)
        XCTAssertTrue(walk.isReady)
        near(walk.toPlan(Spot(1.5, -0.5)), drawing.place(Spot(1.5, -0.5)))
        // The camera drifted by half a metre, and a tap says so.
        XCTAssertEqual(walk.here(walked: Spot(3, 0), plan: drawing.place(Spot(3, 0.5))), .ready)
        near(walk.toPlan(Spot(3, 0)), drawing.place(Spot(3, 0.5)))
    }

    func testTwoTapsOnAPlan() {
        let truth = { (w: Spot) in Spot(300, 200) + w.turned(by: 1.1) * 40 }
        var walk = Placement(scale: nil)
        XCTAssertNil(walk.toPlan(Spot(0, 0)))
        XCTAssertEqual(walk.here(walked: Spot(1, 1), plan: truth(Spot(1, 1))), .first)
        XCTAssertEqual(walk.here(walked: Spot(2, 1), plan: truth(Spot(2, 1))), .tooClose)
        XCTAssertEqual(walk.here(walked: Spot(5, 2), plan: truth(Spot(5, 2))), .ready)
        XCTAssertEqual(walk.pixelsPerMetre ?? 0, 40, accuracy: 0.001)
        near(walk.toPlan(Spot(-3, 7)), truth(Spot(-3, 7)))
        walk.restart()
        XCTAssertNil(walk.toPlan(Spot(0, 0)))
        XCTAssertEqual(walk.pixelsPerMetre ?? 0, 40, accuracy: 0.001)
    }

    func testATapThatDoesNotFit() {
        var walk = Placement(scale: 40)
        XCTAssertEqual(walk.here(walked: Spot(0, 0), plan: Spot(0, 0)), .first)
        XCTAssertEqual(walk.here(walked: Spot(4, 0), plan: Spot(400, 0)), .doesNotFit)
        XCTAssertEqual(walk.here(walked: Spot(4, 0), plan: Spot(160, 0)), .ready)
    }

    func testTrail() {
        var trail = Trail()
        trail.add(at: 10, Spot(0, 0))
        trail.add(at: 11, Spot(2, 0))
        near(trail.at(10.5), Spot(1, 0), 0.001)
        near(trail.at(11.3), Spot(2, 0), 0.001)
        XCTAssertNil(trail.at(12))
        XCTAssertNil(trail.at(9))
        trail.add(at: 20, Spot(9, 0))
        XCTAssertNil(trail.at(15))
        near(trail.at(19.8), Spot(9, 0), 0.001)
    }

    func testInvitations() {
        XCTAssertEqual(Invitation("wifi.example.com:411")?.api.absoluteString, "https://wifi.example.com:411/api/v1")
        XCTAssertEqual(Invitation(" https://example.com/tools/scan ")?.api.absoluteString, "https://example.com/tools/api/v1")
        XCTAssertNil(Invitation("https://example.com/scan")?.code)
        let page = Invitation("https://example.com/tools/scan#/pair/abc-123")
        XCTAssertEqual(page?.api.absoluteString, "https://example.com/tools/api/v1")
        XCTAssertEqual(page?.code, "abc-123")
        let link = Invitation("sash2go://pair?server=https%3A%2F%2Fexample.com%2Fapi%2Fv1&code=abc")
        XCTAssertEqual(link?.api.absoluteString, "https://example.com/api/v1")
        XCTAssertEqual(link?.code, "abc")
        for bad in ["", "http://example.com", "sash2go://pair?server=http%3A%2F%2Fexample.com&code=a", "sash2go://pair?code=a", "https://me:pw@example.com"] {
            XCTAssertNil(Invitation(bad), bad)
        }
    }

    func testWhatTheServerGets() throws {
        let point = Point(Spot(1.5, 2), latency: 4, download: 200, at: Date(timeIntervalSince1970: 0))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Server.encoder.encode(point)) as? [String: Any])
        XCTAssertEqual(Set(sent.keys), ["client_id", "x", "y", "latency_ms", "download_mbps", "measured_at"])
        XCTAssertEqual(sent["measured_at"] as? String, "1970-01-01T00:00:00Z")
        let floor = try Server.decoder.decode(PlanDetail.self, from: Data(#"{"has_plan":true,"scale":null,"walls":[{"x1":1,"y1":2,"x2":3,"y2":4,"material":"glass"}],"surveys":[],"scans":[{"id":"a","name":"Scan","created_at":"2026-12-26T10:00:00Z"}]}"#.utf8))
        XCTAssertTrue(floor.hasPlan)
        XCTAssertEqual(floor.walls.first?.material, "glass")
        XCTAssertEqual(floor.scans?.first?.name, "Scan")
        XCTAssertNil(try Server.decoder.decode(PlanDetail.self, from: Data(#"{"has_plan":false,"scale":2,"walls":[]}"#.utf8)).scans)
    }
}
