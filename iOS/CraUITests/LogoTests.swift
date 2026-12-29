import XCTest

/// The logo on the empty home screen, which turns under a finger and spins when flicked, as in Arc Search.
/// `-CraTraceLogo` lists the angles it was drawn at, in radians: clockwise is positive, upright a whole turn.
final class LogoTests: BrowserTestCase {
    private let turn = 2 * Double.pi
    private var logo: XCUIElement { app.images["logo"] }

    // promise: #3015
    /// Nudged and let go while the finger is still, it goes back the way it came. It whirled on for the rest of the turn.
    func testASlowDragSettlesTheShortWayBack() {
        openEmptyHome()
        drag(from: 0.35, to: 0.65, velocity: 60, hold: 0.5)
        let angles = drawnAngles()
        XCTAssertGreaterThan(angles.max() ?? 0, 0.3, "the drag turned it: \(angles)")
        XCTAssertLessThan(angles.max() ?? 0, 1, "and nothing turned it further: \(angles)")
        XCTAssertEqual(angles.last ?? 1, 0, accuracy: 0.02, "upright where it started")
    }

    // promise: #3015
    func testAClockwiseFlickNeverTurnsBackBeforeItIsUpright() {
        openEmptyHome()
        drag(from: 0.2, to: 0.9, velocity: .fast)
        assertTurnsOneWayUntilUpright(drawnAngles(), direction: 1)
    }

    // promise: #3015
    func testACounterclockwiseFlickNeverTurnsBackBeforeItIsUpright() {
        openEmptyHome()
        drag(from: 0.9, to: 0.2, velocity: .fast)
        assertTurnsOneWayUntilUpright(drawnAngles(), direction: -1)
    }

    // promise: #3015
    /// A flick slows down all the way and comes upright with a small bounce. It slowed to a crawl, then whirled through the
    /// rest of the turn and swung far past upright.
    func testAFlickSlowsDownAllTheWayAndBouncesALittle() {
        openEmptyHome()
        for (from, to) in [(0.2, 0.9), (0.9, 0.2)] {
            drag(from: from, to: to, velocity: .fast)
            let angles = drawnAngles(), rest = ((angles.last ?? 0) / turn).rounded() * turn
            let direction = from < to ? 1.0 : -1
            // The last flick began where the one before it came to rest.
            let left = angles.map { (rest - $0) * direction }
            let halfway = left.lastIndex { $0 > .pi } ?? 0
            let arrival = left[halfway...].firstIndex { $0 <= 0 } ?? left.count - 1
            let steps = zip(left[halfway...arrival], left[halfway...].dropFirst()).map { $0 - $1 }
            XCTAssertLessThan(steps.max() ?? 9, 0.3, "slow in the last half turn, radians a frame: \(steps)")
            let bounce = -(left[arrival...].min() ?? 0)
            XCTAssertGreaterThan(bounce, 0.02, "it bounces: \(angles)")
            XCTAssertLessThan(bounce, 0.15, "and only a little: \(angles)")
        }
    }

    // promise: #3015
    /// A finger that lands while the logo settles holds it as it is drawn, and can flick it on from there. It jumped to
    /// where it was going to rest.
    func testGrabbedWhileItSettlesItStaysUnderTheFinger() throws {
        openEmptyHome()
        let x = logo.frame.minX + logo.frame.width * 0.9
        func point(_ y: CGFloat) -> CGPoint { CGPoint(x: x, y: logo.frame.minY + logo.frame.height * y) }
        // Turned slowly and let go while still, then caught 0.05 s later, on its way back, held and flicked.
        let nudge = [(point(0.2), 0.0), (point(0.4), 0.2), (point(0.6), 0.4), (point(0.8), 0.6), (point(0.8), 0.9)]
        let grab = [(point(0.3), 0.95), (point(0.45), 0.97), (point(0.45), 1.2), (point(0.6), 1.23), (point(0.75), 1.26), (point(0.9), 1.29)]
        try TouchEvent.send([nudge, grab])
        let angles = drawnAngles()
        let letGo = try XCTUnwrap(zip(angles, angles.dropFirst()).enumerated().first { $1.1 < $1.0 }?.offset)
        let caught = try XCTUnwrap(zip(angles, angles.dropFirst()).enumerated().first { $0 > letGo && $1.1 > $1.0 }?.offset)
        XCTAssertGreaterThan(angles[letGo], 0.8, "the nudge turned it: \(angles)")
        XCTAssertTrue((0.6...1.2).contains(angles[caught]), "it was caught on its way back, not where it was going: \(angles)")
        XCTAssertGreaterThanOrEqual(angles.last ?? 0, turn - 0.02, "the flick finished its turn: \(angles)")
    }

    // promise: #3015
    /// Half a turn of the finger's angle goes by in a moment at the centre. A slow drag across it flung the logo round.
    func testASlowDragThroughTheCentreDoesNotFlingIt() throws {
        openEmptyHome()
        let centre = CGPoint(x: logo.frame.midX, y: logo.frame.midY)
        // 2 pt under the centre, 100 pt a second, let go as far out on the other side.
        let drag = (0...40).map { (point: CGPoint(x: centre.x + 40 - Double($0) * 2, y: centre.y + 2), time: Double($0) * 0.02) }
        try TouchEvent.send([drag])
        let angles = drawnAngles()
        XCTAssertLessThan(angles.map(abs).max() ?? 9, 1, "it was flung: \(angles)")
    }

    /// Puts the search sheet away with no tabs open: what is left is the empty home, with the logo.
    private func openEmptyHome() {
        launch(["-CraTraceLogo", "YES"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let start = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 200)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(logo.waitForExistence(timeout: 5))
    }

    /// Drags along the logo's right-hand side, between two heights of it (0 is its top): down is clockwise.
    private func drag(from: CGFloat, to: CGFloat, velocity: XCUIGestureVelocity, hold: TimeInterval = 0) {
        logo.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: from)).press(
            forDuration: 0.05, thenDragTo: logo.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: to)),
            withVelocity: velocity, thenHoldForDuration: hold)
    }

    /// The angles the logo was drawn at, once it has stopped.
    private func drawnAngles() -> [Double] {
        var last = ""
        let stopped = XCTNSPredicateExpectation(predicate: NSPredicate { [logo] _, _ in
            defer { last = logo.value as? String ?? "" }
            return logo.value as? String == last && last.contains(" ")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 20), .completed, "the logo stops")
        return last.split(separator: " ").compactMap { Double($0) }
    }

    private func assertTurnsOneWayUntilUpright(_ angles: [Double], direction: Double, line: UInt = #line) {
        let forward = angles.map { $0 * direction }
        let rest = forward.last ?? 0
        XCTAssertGreaterThanOrEqual(rest, turn - 0.02, "a flick finishes its turn: \(angles)", line: line)
        XCTAssertEqual(rest.remainder(dividingBy: turn), 0, accuracy: 0.02, "upright", line: line)
        let arrival = forward.firstIndex { $0 >= rest } ?? forward.count - 1
        for (before, after) in zip(forward[..<arrival], forward[1...]) {
            XCTAssertGreaterThan(after, before, "it turned back: \(angles)", line: line)
        }
    }
}

/// Touches with times of their own. XCUITest waits for the app to be still before each gesture, so a finger can only
/// land on something moving as part of one event, and only XCTest's own, private classes put two touches in one.
private enum TouchEvent {
    /// Each touch is where the finger is and when, in seconds from the start; it lifts at its last point.
    static func send(_ touches: [[(point: CGPoint, time: TimeInterval)]]) throws {
        typealias InitRecord = @convention(c) (NSObject, Selector, NSString, Int) -> Unmanaged<NSObject>
        typealias InitPath = @convention(c) (NSObject, Selector, CGPoint, TimeInterval) -> Unmanaged<NSObject>
        typealias Move = @convention(c) (NSObject, Selector, CGPoint, TimeInterval) -> Void
        typealias Lift = @convention(c) (NSObject, Selector, TimeInterval) -> Void
        typealias Synthesize = @convention(c) (NSObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool

        let (record, initRecord) = try make("XCSynthesizedEventRecord", "initWithName:interfaceOrientation:", as: InitRecord.self)
        let event = initRecord.call(record, initRecord.name, "touches", 1).takeUnretainedValue()
        for touch in touches {
            let (path, initPath) = try make("XCPointerEventPath", "initForTouchAtPoint:offset:", as: InitPath.self)
            let finger = initPath.call(path, initPath.name, touch[0].point, touch[0].time).takeUnretainedValue()
            let move = try method("moveToPoint:atOffset:", of: finger, as: Move.self)
            for (point, time) in touch.dropFirst() { move.call(finger, move.name, point, time) }
            let lift = try method("liftUpAtOffset:", of: finger, as: Lift.self)
            lift.call(finger, lift.name, touch[touch.count - 1].time)
            event.perform(NSSelectorFromString("addPointerEventPath:"), with: finger)
        }
        let synthesize = try method("synthesizeWithError:", of: event, as: Synthesize.self)
        var error: NSError?
        XCTAssertTrue(synthesize.call(event, synthesize.name, &error), "\(String(describing: error))")
    }

    private static func make<Call>(_ name: String, _ initializer: String, as: Call.Type) throws -> (NSObject, (name: Selector, call: Call)) {
        let type = try XCTUnwrap(NSClassFromString(name) as? NSObject.Type, name)
        let object = try XCTUnwrap(type.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject)
        return (object, try method(initializer, of: object, as: Call.self))
    }

    private static func method<Call>(_ name: String, of object: NSObject, as: Call.Type) throws -> (name: Selector, call: Call) {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { throw XCTSkip("XCTest no longer has \(name)") }
        return (selector, unsafeBitCast(object.method(for: selector), to: Call.self))
    }
}
