import XCTest
@testable import LocSimCore

final class GPXReaderTests: XCTestCase {
    private func read(_ text: String) throws -> GPXReader.Document {
        try GPXReader.read(Data(text.utf8))
    }

    func testWaypointsRoutesAndTracks() throws {
        let doc = try read("""
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="Test" xmlns="http://www.topografix.com/GPX/1/1">
              <metadata><name>Trip</name></metadata>
              <wpt lat="48.1351" lon="11.5820"><name>Munich</name></wpt>
              <wpt lat="52.5200" lon="13.4050"/>
              <rte><name>Way</name>
                <rtept lat="48.0" lon="11.0"/><rtept lat="48.1" lon="11.1"/>
              </rte>
              <trk><name>Run</name>
                <trkseg>
                  <trkpt lat="48.0" lon="11.0"><ele>500</ele><time>2026-12-04T10:00:00Z</time></trkpt>
                  <trkpt lat="48.001" lon="11.0"><time>2026-12-04T10:00:30Z</time>
                    <extensions><gpxtpx:TrackPointExtension xmlns:gpxtpx="x"><gpxtpx:hr>140</gpxtpx:hr><name>no</name></gpxtpx:TrackPointExtension></extensions>
                  </trkpt>
                </trkseg>
                <trkseg><trkpt lat="48.002" lon="11.0"><time>2026-12-04T10:01:00.500Z</time></trkpt></trkseg>
              </trk>
            </gpx>
            """)
        XCTAssertEqual(doc.name, "Trip")
        XCTAssertEqual(doc.waypoints, [
            .init(name: "Munich", latitude: 48.1351, longitude: 11.5820),
            .init(name: nil, latitude: 52.52, longitude: 13.405),
        ])
        XCTAssertEqual(doc.tracks.map(\.name), ["Way", "Run"])
        XCTAssertEqual(doc.tracks[0].segments.map(\.count), [2])
        XCTAssertEqual(doc.tracks[1].segments.map(\.count), [2, 1])
        XCTAssertNotNil(doc.tracks[1].points[0].time)
        XCTAssertEqual(doc.tracks[1].points[2].time?.timeIntervalSince(doc.tracks[1].points[0].time!) ?? 0, 60.5, accuracy: 0.01)
    }

    func testGPX10AndPrefixes() throws {
        let doc = try read("""
            <gpx:gpx version="1.0" xmlns:gpx="http://www.topografix.com/GPX/1/0"><gpx:name>Old</gpx:name>
              <gpx:wpt lat=" 1.5 " lon="2.5"><gpx:name>A</gpx:name></gpx:wpt>
            </gpx:gpx>
            """)
        XCTAssertEqual(doc.name, "Old")
        XCTAssertEqual(doc.waypoints, [.init(name: "A", latitude: 1.5, longitude: 2.5)])
    }

    func testInvalidCoordinatesAreSkipped() throws {
        let doc = try read("""
            <gpx><wpt lat="91" lon="0"/><wpt lat="x" lon="0"/><wpt lat="1" lon="2"/>
              <trk><trkseg><trkpt lat="1" lon="200"/></trkseg></trk></gpx>
            """)
        XCTAssertEqual(doc.waypoints.count, 1)
        XCTAssertTrue(doc.tracks.isEmpty)
    }

    func testFailures() {
        XCTAssertThrowsError(try read("<kml><Placemark/></kml>")) { XCTAssertEqual($0 as? GPXReader.Failure, .notGPX) }
        XCTAssertThrowsError(try read("<gpx><wpt lat=\"1\" lon=\"2\">")) { XCTAssertEqual($0 as? GPXReader.Failure, .unreadable) }
        XCTAssertThrowsError(try read("not xml")) { error in
            XCTAssertTrue([.unreadable, .notGPX].contains(error as? GPXReader.Failure))
        }
        XCTAssertThrowsError(try GPXReader.read(Data(count: GPXReader.maxBytes + 1))) {
            XCTAssertEqual($0 as? GPXReader.Failure, .tooLarge)
        }
        let many = "<gpx>" + String(repeating: "<wpt lat=\"1\" lon=\"2\"/>", count: GPXReader.maxPoints + 1) + "</gpx>"
        XCTAssertThrowsError(try read(many)) { XCTAssertEqual($0 as? GPXReader.Failure, .tooManyPoints) }
    }

    func testDates() {
        XCTAssertNotNil(GPXReader.date("2026-12-04T10:00:00Z"))
        XCTAssertNotNil(GPXReader.date(" 2026-12-04T10:00:00.123Z\n"))
        XCTAssertEqual(GPXReader.date("2026-12-04T12:00:00+02:00"), GPXReader.date("2026-12-04T10:00:00Z"))
        XCTAssertNil(GPXReader.date("yesterday"))
    }

    private func track(_ points: [(Double, Double, TimeInterval?)]) -> GPXReader.Track {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        return .init(name: "T", segments: [points.map {
            .init(latitude: $0.0, longitude: $0.1, time: $0.2.map { base.addingTimeInterval($0) })
        }])
    }

    func testRecordedSpeeds() throws {
        // 0.001° of latitude is about 111 m.
        let plan = try XCTUnwrap(TrackPlan(track([(0, 0, 0), (0.001, 0, 10), (0.002, 0, 20), (0.003, 0, 25)])))
        XCTAssertEqual(plan.path.points.count, 4)
        let profile = try XCTUnwrap(plan.recorded())
        XCTAssertEqual(profile.speed(at: 50), 11.12, accuracy: 0.05)
        XCTAssertEqual(profile.speed(at: 250), 22.24, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(plan.recordedDuration()), 25, accuracy: 0.1)
        // Twice as fast, but never over 200 km/h.
        XCTAssertEqual(try XCTUnwrap(plan.recordedDuration(factor: 2)), 12.5, accuracy: 0.1)
        // The last stretch would be 320 km/h at 4x: it stays at 200, 2 s instead of 1.25 s.
        XCTAssertEqual(try XCTUnwrap(plan.recordedDuration(factor: 4)), 7.0, accuracy: 0.05)
        let fast = try XCTUnwrap(TrackPlan(track([(0, 0, 0), (0.01, 0, 1)])))
        XCTAssertEqual(try XCTUnwrap(fast.recorded()).speed(at: 0), 200 / 3.6, accuracy: 0.001)
        // 40 km/h recorded: 2x is 80, 4x would be 160, 8x stops at 200.
        let car = try XCTUnwrap(TrackPlan(track([(0, 0, 0), (0.01, 0, 100)])))
        XCTAssertEqual(try XCTUnwrap(car.recorded(factor: 8)).speed(at: 0), 200 / 3.6, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(car.recorded(factor: 2)).speed(at: 0), 2 * 1111.95 / 100, accuracy: 0.05)
    }

    func testStopsAreLeftOut() throws {
        // A minute at the same place, then on: the minute is not part of the route.
        let plan = try XCTUnwrap(TrackPlan(track([(0, 0, 0), (0.001, 0, 10), (0.001, 0, 70), (0.002, 0, 80)])))
        XCTAssertEqual(plan.path.points.count, 3)
        XCTAssertEqual(try XCTUnwrap(plan.recordedDuration()), 20, accuracy: 0.1)
        // Arrived within the same second as the point before, then a minute at the same place.
        let quick = try XCTUnwrap(TrackPlan(track([(0, 0, 0), (0.001, 0, 0), (0.001, 0, 60), (0.002, 0, 70), (0.003, 0, 80)])))
        XCTAssertEqual(try XCTUnwrap(quick.recordedDuration()), 30, accuracy: 0.1)
    }

    func testEqualTimes() throws {
        // Two points a second, stamped in whole seconds; 0.0001° is about 11.1 m, so 80 km/h.
        let two = try XCTUnwrap(TrackPlan(track([
            (0, 0, 0), (0.0001, 0, 0), (0.0002, 0, 1), (0.0003, 0, 1), (0.0004, 0, 2), (0.0005, 0, 2), (0.0006, 0, 3),
        ])))
        XCTAssertEqual(try XCTUnwrap(two.recordedDuration()), 3, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(two.recorded()).speed(at: 30), 22.24, accuracy: 0.05)
        // Three a second: most stretches have no time of their own.
        let three = try XCTUnwrap(TrackPlan(track([
            (0, 0, 0), (0.0001, 0, 0), (0.0002, 0, 0), (0.0003, 0, 1), (0.0004, 0, 1), (0.0005, 0, 1), (0.0006, 0, 2),
        ])))
        XCTAssertTrue(three.hasTimes)
        XCTAssertEqual(try XCTUnwrap(three.recordedDuration()), 2, accuracy: 0.01)
        // Two points with the same time share the span to the next one.
        let pair = try XCTUnwrap(TrackPlan(track([(0, 0, 0), (0.001, 0, 10), (0.002, 0, 10), (0.003, 0, 20)])))
        XCTAssertEqual(try XCTUnwrap(pair.recordedDuration()), 20, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(pair.recorded()).speed(at: 150), 22.24, accuracy: 0.05)
        // All at the same time: no speeds.
        XCTAssertFalse(try XCTUnwrap(TrackPlan(track([(0, 0, 5), (0.001, 0, 5), (0.002, 0, 5)]))).hasTimes)
    }

    func testTimesOutOfOrder() throws {
        // A point stamped before the one ahead of it: the way from 10 s to 20 s takes those 10 s.
        let plan = try XCTUnwrap(TrackPlan(track([(0, 0, 0), (0.001, 0, 10), (0.002, 0, 5), (0.003, 0, 20)])))
        XCTAssertEqual(try XCTUnwrap(plan.recordedDuration()), 20, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(plan.recorded()).speed(at: 50), 11.12, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(plan.recorded()).speed(at: 250), 22.24, accuracy: 0.05)
        // The first point later than the second.
        let first = try XCTUnwrap(TrackPlan(track([(0, 0, 10), (0.001, 0, 0), (0.002, 0, 20), (0.003, 0, 30)])))
        XCTAssertEqual(try XCTUnwrap(first.recordedDuration()), 20, accuracy: 0.1)
    }

    func testWithoutTimes() throws {
        let plan = try XCTUnwrap(TrackPlan(track([(0, 0, nil), (0.001, 0, nil), (0.002, 0, nil)])))
        XCTAssertFalse(plan.hasTimes)
        XCTAssertNil(plan.recorded())
        XCTAssertNil(plan.recordedDuration())
        XCTAssertEqual(plan.length, 222.4, accuracy: 0.5)
        // Times for only a small part of the way say little about the speed.
        let sparse = try XCTUnwrap(TrackPlan(track([(0, 0, 0), (0.0001, 0, 5), (0.01, 0, nil)])))
        XCTAssertNil(sparse.recorded())
        // A point without a time between two with times shares their span.
        let gap = try XCTUnwrap(TrackPlan(track([(0, 0, 0), (0.001, 0, nil), (0.002, 0, 20)])))
        XCTAssertEqual(try XCTUnwrap(gap.recordedDuration()), 20, accuracy: 0.1)
        XCTAssertNil(TrackPlan(track([(1, 1, 0), (1, 1, 5)])))
        XCTAssertNil(TrackPlan(track([(1, 1, nil)])))
    }
}
