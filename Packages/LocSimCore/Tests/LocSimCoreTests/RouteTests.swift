import XCTest
@testable import LocSimCore

final class RouteTests: XCTestCase {
    private func p(_ latitude: Double, _ longitude: Double) -> GeoPoint {
        GeoPoint(latitude: latitude, longitude: longitude)
    }

    func testDistance() {
        // One degree on the equator.
        XCTAssertEqual(RouteMath.distance(p(0, 0), p(0, 1)), 111_195.08, accuracy: 0.01)
        XCTAssertEqual(RouteMath.distance(p(48.1372, 11.5756), p(52.5200, 13.4050)), 504_400, accuracy: 1_000)
        XCTAssertEqual(RouteMath.distance(p(10, 20), p(10, 20)), 0)
    }

    func testInterpolate() {
        let middle = RouteMath.interpolate(p(0, 0), p(0, 10), fraction: 0.5)
        XCTAssertEqual(middle.latitude, 0, accuracy: 1e-9)
        XCTAssertEqual(middle.longitude, 5, accuracy: 1e-9)
        let start = RouteMath.interpolate(p(1, 2), p(3, 4), fraction: 0)
        XCTAssertEqual(start.latitude, 1, accuracy: 1e-9)
        XCTAssertEqual(start.longitude, 2, accuracy: 1e-9)
        let end = RouteMath.interpolate(p(1, 2), p(3, 4), fraction: 1)
        XCTAssertEqual(end.latitude, 3, accuracy: 1e-9)
        XCTAssertEqual(end.longitude, 4, accuracy: 1e-9)
    }

    func testAcrossTheAntimeridian() {
        XCTAssertEqual(RouteMath.distance(p(0, 179), p(0, -179)), 222_390.16, accuracy: 0.01)
        let middle = RouteMath.interpolate(p(0, 179), p(0, -179), fraction: 0.5)
        XCTAssertEqual(abs(middle.longitude), 180, accuracy: 1e-9)
        let quarter = RouteMath.interpolate(p(0, 179), p(0, -179), fraction: 0.25)
        XCTAssertEqual(quarter.longitude, 179.5, accuracy: 1e-9)
    }

    func testPath() throws {
        let path = RoutePath([p(0, 0), p(0, 1), p(0, 1), p(1, 1)])
        XCTAssertEqual(path.points.count, 3)
        XCTAssertEqual(path.length, 2 * 111_195.08, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(path.point(at: -5)), p(0, 0))
        XCTAssertEqual(try XCTUnwrap(path.point(at: 1e9)), p(1, 1))
        let middle = try XCTUnwrap(path.point(at: path.length / 2))
        XCTAssertEqual(middle.latitude, 0, accuracy: 1e-6)
        XCTAssertEqual(middle.longitude, 1, accuracy: 1e-6)
        let onSecond = try XCTUnwrap(path.point(at: path.length * 0.75))
        XCTAssertEqual(onSecond.latitude, 0.5, accuracy: 1e-6)
        XCTAssertEqual(onSecond.longitude, 1, accuracy: 1e-6)
    }

    func testEmptyAndSinglePointPaths() {
        XCTAssertNil(RoutePath([]).point(at: 0))
        let single = RoutePath([p(5, 5), p(5, 5)])
        XCTAssertEqual(single.length, 0)
        XCTAssertEqual(single.point(at: 10), p(5, 5))
        XCTAssertEqual(RoutePath([p(.nan, 0), p(1, 1)]).points, [p(1, 1)])
    }

    func testProgress() {
        var progress = RouteProgress(length: 100, speed: 10)
        XCTAssertEqual(progress.distance(at: 3), 0)
        progress.resume(at: 0)
        XCTAssertEqual(progress.distance(at: 5), 50)
        progress.pause(at: 5)
        XCTAssertEqual(progress.distance(at: 10), 50)
        XCTAssertFalse(progress.isRunning)
        progress.resume(at: 10)
        progress.resume(at: 11)
        XCTAssertEqual(progress.distance(at: 12), 70)
        progress.setSpeed(20, at: 12)
        XCTAssertEqual(progress.distance(at: 13), 90)
        XCTAssertEqual(progress.remaining(at: 13), 0.5)
        XCTAssertFalse(progress.isFinished(at: 13))
        XCTAssertEqual(progress.distance(at: 100), 100)
        XCTAssertTrue(progress.isFinished(at: 100))
        XCTAssertEqual(progress.remaining(at: 100), 0)
    }

    func testSpeedWhilePausedAndClockGoingBack() {
        var progress = RouteProgress(length: 100, speed: 10)
        progress.setSpeed(5, at: 0)
        XCTAssertFalse(progress.isRunning)
        progress.resume(at: 10)
        XCTAssertEqual(progress.distance(at: 9), 0)
        XCTAssertEqual(progress.distance(at: 12), 10)
        XCTAssertEqual(RouteProgress(length: 10, speed: 0).remaining(at: 0), .infinity)
    }

    func testHold() {
        var progress = RouteProgress(length: 100, speed: 10)
        progress.resume(at: 0)
        progress.hold(at: 42)
        XCTAssertFalse(progress.isRunning)
        XCTAssertEqual(progress.distance(at: 50), 42)
        progress.resume(at: 50)
        XCTAssertEqual(progress.distance(at: 51), 52)
        progress.hold(at: 500)
        XCTAssertEqual(progress.distance(at: 60), 100)
        progress.hold(at: -1)
        XCTAssertEqual(progress.distance(at: 60), 0)
    }

    func testBearing() {
        XCTAssertEqual(RouteMath.bearing(p(0, 0), p(1, 0)), 0, accuracy: 1e-9)
        XCTAssertEqual(RouteMath.bearing(p(0, 0), p(0, 1)), 90, accuracy: 1e-9)
        XCTAssertEqual(RouteMath.bearing(p(1, 0), p(0, 0)), 180, accuracy: 1e-9)
        XCTAssertEqual(RouteMath.bearing(p(0, 1), p(0, 0)), 270, accuracy: 1e-9)
        XCTAssertEqual(RouteMath.bearing(p(0, 179), p(0, -179)), 90, accuracy: 1e-9)
        let path = RoutePath([p(0, 0), p(0, 1), p(1, 1)])
        XCTAssertEqual(try XCTUnwrap(path.bearing(at: 0)), 90, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(path.bearing(at: path.length * 0.75)), 0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(path.bearing(at: path.length)), 0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(path.bearing(at: path.length / 2)), 0, accuracy: 1e-6)
        XCTAssertNil(RoutePath([p(1, 1)]).bearing(at: 0))
    }

    func testSpeeds() {
        XCTAssertEqual(RouteSpeed.metersPerSecond(36, .kilometersPerHour), 10, accuracy: 1e-9)
        XCTAssertEqual(RouteSpeed.metersPerSecond(60, .milesPerHour), 26.8224, accuracy: 1e-9)
        XCTAssertEqual(RouteSpeed.presets(.kilometersPerHour), [5, 10, 20, 50, 100])
        XCTAssertTrue(RouteSpeed.range(.milesPerHour).contains(186))
    }
}
