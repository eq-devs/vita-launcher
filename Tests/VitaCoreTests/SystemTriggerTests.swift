import XCTest
@testable import VitaCore

final class SystemTriggerTests: XCTestCase {
    func testLaunchPanelKeyDecodes() {
        let down = LaunchKey.decode(data1: LaunchKey.encode(code: LaunchKey.launchPanelAuxCode, down: true))
        XCTAssertEqual(down, .init(code: 13, isDown: true, isRepeat: false))
        let up = LaunchKey.decode(data1: LaunchKey.encode(code: 13, down: false))
        XCTAssertFalse(up.isDown)
        // Volume up (0) held: a repeat.
        XCTAssertEqual(LaunchKey.decode(data1: 0x0000_0A01), .init(code: 0, isDown: true, isRepeat: true))
    }

    func testChosenKeyRoundTrips() throws {
        let k = ChosenKey(kind: .aux, code: 13)
        XCTAssertEqual(try JSONDecoder().decode(ChosenKey.self, from: JSONEncoder().encode(k)), k)
    }

    private func ring(_ n: Int, r: Double, cx: Double = 0.5, cy: Double = 0.5) -> [(x: Double, y: Double)] {
        (0..<n).map { i in let a = Double(i) / Double(n) * 2 * .pi; return (cx + r * cos(a), cy + r * sin(a)) }
    }

    func testFourFingerPinchFiresOnce() {
        var d = PinchDetector()
        var events: [PinchDetector.Event] = []
        for k in 0...20 { if let e = d.frame(ring(4, r: 0.25 - Double(k) * 0.01)) { events.append(e) } }
        XCTAssertEqual(events, [.pinchIn])
        // Lifting the fingers ends the gesture; a spread then closes.
        _ = d.frame([])
        for k in 0...20 { if let e = d.frame(ring(5, r: 0.08 + Double(k) * 0.01)) { events.append(e) } }
        XCTAssertEqual(events, [.pinchIn, .spreadOut])
    }

    func testSwipesAndThreeFingersDoNothing() {
        var d = PinchDetector()
        // Four fingers moving together (a swipe between Spaces): the spread stays the same.
        for k in 0...30 { XCTAssertNil(d.frame(ring(4, r: 0.15, cx: 0.2 + Double(k) * 0.02))) }
        _ = d.frame([])
        for k in 0...20 { XCTAssertNil(d.frame(ring(3, r: 0.25 - Double(k) * 0.01))) }
    }

    func testHotCorner() {
        let f = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertTrue(HotCorner.topLeft.contains(CGPoint(x: 0, y: 981), in: f))
        XCTAssertTrue(HotCorner.bottomRight.contains(CGPoint(x: 1511, y: 0), in: f))
        XCTAssertFalse(HotCorner.topLeft.contains(CGPoint(x: 40, y: 981), in: f))
        XCTAssertFalse(HotCorner.off.contains(.zero, in: f))
    }
}
