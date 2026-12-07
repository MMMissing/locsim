import XCTest
@testable import LocSimCore

final class ChinaOffsetTests: XCTestCase {
    private func p(_ lat: Double, _ lon: Double) -> GeoPoint { GeoPoint(latitude: lat, longitude: lon) }

    func testMainland() {
        let inside = [
            ("Beijing", 39.9042, 116.4074), ("Shanghai", 31.2304, 121.4737), ("Guangzhou", 23.1291, 113.2644),
            ("Shenzhen", 22.5431, 114.0579), ("Zhuhai", 22.2707, 113.5767), ("Xiamen", 24.4798, 118.0894),
            ("Urumqi", 43.8256, 87.6168), ("Lhasa", 29.6520, 91.1721), ("Haikou", 20.0440, 110.1999),
            ("Harbin", 45.8038, 126.5350), ("Kashgar", 39.4704, 75.9898), ("Sanya", 18.2528, 109.5119),
            // Coastal places the coarse outline may leave in the sea.
            ("Xiamen harbor", 24.4560, 118.0710), ("Zhoushan", 29.9853, 122.2072), ("Qingdao pier", 36.0599, 120.3197),
            ("Dalian", 38.9140, 121.6147), ("Dandong", 40.1245, 124.3830),
        ]
        for (name, lat, lon) in inside {
            XCTAssertTrue(ChinaOffset.isInMainland(p(lat, lon)), name)
        }
        let outside = [
            ("Hong Kong", 22.3193, 114.1694), ("Kowloon", 22.3186, 114.1796), ("Macau", 22.1987, 113.5439),
            ("Taipei", 25.0330, 121.5654), ("Kinmen", 24.4493, 118.3767), ("Seoul", 37.5665, 126.9780),
            ("Pyongyang", 39.0392, 125.7625), ("Ulaanbaatar", 47.8864, 106.9057), ("Hanoi", 21.0278, 105.8342),
            ("Tokyo", 35.6762, 139.6503), ("Almaty", 43.2220, 76.8512), ("Kathmandu", 27.7172, 85.3240),
            ("Vladivostok", 43.1155, 131.8855), ("Berlin", 52.5200, 13.4050), ("Yellow Sea", 35.0, 123.5),
            // Across the border rivers, within a few kilometers of the mainland.
            ("Sinuiju", 40.1006, 124.3981), ("Lao Cai", 22.4856, 103.9707), ("Blagoveshchensk", 50.2907, 127.5272),
            ("Lok Ma Chau", 22.5133, 114.0786), ("Xiamen to Kinmen", 24.4300, 118.3200),
        ]
        for (name, lat, lon) in outside {
            XCTAssertFalse(ChinaOffset.isInMainland(p(lat, lon)), name)
        }
    }

    func testOutlinesRead() {
        // Every line of the generated file is a ring.
        XCTAssertEqual(ChinaOffset.Outline(ChinaOffset.mainlandOutline).rings.count,
                       ChinaOffset.mainlandOutline.split(separator: "\n").count)
        XCTAssertEqual(ChinaOffset.Outline(ChinaOffset.othersOutline).rings.count,
                       ChinaOffset.othersOutline.split(separator: "\n").count)
        let ring = ChinaOffset.Outline("10,20 -30,40 50,-60").rings[0]
        XCTAssertEqual(ring.lats, [0.001, -0.003, 0.005])
        XCTAssertEqual(ring.lons, [0.002, 0.004, -0.006])
    }

    func testSpeed() {
        _ = ChinaOffset.isInMainland(p(39.9, 116.4))
        let start = Date()
        var count = 0
        for i in 0..<200 {
            // Sea, land and border points: the slow paths.
            if ChinaOffset.isInMainland(p(20 + Double(i) * 0.15, 100 + Double(i) * 0.1)) { count += 1 }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start) / 200, 0.005)
        XCTAssertGreaterThan(count, 0)
    }

    func testReportedExample() {
        // From a tester in Beijing: a map position and the GPS position that showed at the right place.
        let gps = ChinaOffset.gps(fromMap: p(39.90832, 116.57537))
        XCTAssertEqual(gps.latitude, 39.90726, accuracy: 0.000_005)
        XCTAssertEqual(gps.longitude, 116.56957, accuracy: 0.000_005)
        XCTAssertEqual(ChinaOffset.offset(atGPS: gps), 508, accuracy: 5)
    }

    func testRoundTrip() {
        for (lat, lon) in [(39.9042, 116.4074), (31.2304, 121.4737), (43.8256, 87.6168), (18.2528, 109.5119)] {
            let gps = p(lat, lon)
            let back = ChinaOffset.gps(fromMap: ChinaOffset.map(fromGPS: gps))
            XCTAssertLessThan(RouteMath.distance(gps, back), 0.01)
            let offset = ChinaOffset.offset(atGPS: gps)
            XCTAssertGreaterThan(offset, 100)
            XCTAssertLessThan(offset, 800)
        }
    }

    func testUnchangedOutside() {
        for point in [p(52.52, 13.405), p(22.3193, 114.1694), p(25.033, 121.5654)] {
            XCTAssertEqual(ChinaOffset.map(fromGPS: point), point)
            XCTAssertEqual(ChinaOffset.gps(fromMap: point), point)
            XCTAssertEqual(ChinaOffset.offset(atGPS: point), 0)
        }
    }

    func testCompare() throws {
        let fix = p(39.9042, 116.4074)
        let shifted = ChinaOffset.map(fromGPS: fix)
        XCTAssertEqual(try XCTUnwrap(MapOffsetCheck.compare(fix: fix, map: shifted)).result, .offset)
        XCTAssertEqual(try XCTUnwrap(MapOffsetCheck.compare(fix: fix, map: fix)).result, .notOffset)
        // A few meters of difference still count.
        let near = p(fix.latitude + 0.000_05, fix.longitude)
        XCTAssertEqual(try XCTUnwrap(MapOffsetCheck.compare(fix: fix, map: near)).result, .notOffset)
        // Halfway between: no answer.
        let half = p((fix.latitude + shifted.latitude) / 2, (fix.longitude + shifted.longitude) / 2)
        XCTAssertEqual(try XCTUnwrap(MapOffsetCheck.compare(fix: fix, map: half)).result, .unclear)
        // Outside mainland China the fix tells nothing.
        XCTAssertNil(MapOffsetCheck.compare(fix: p(52.52, 13.405), map: p(52.52, 13.405)))
        XCTAssertNil(MapOffsetCheck.compare(fix: p(22.3193, 114.1694), map: p(22.3193, 114.1694)))
    }

    func testState() {
        var state = MapOffsetState()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(state.mode, .unknown)
        XCTAssertFalse(state.record(.offset, at: t))
        // The same fix again within a second does not count twice.
        XCTAssertFalse(state.record(.offset, at: t.addingTimeInterval(0.5)))
        XCTAssertEqual(state.mode, .unknown)
        XCTAssertTrue(state.record(.offset, at: t.addingTimeInterval(1.5)))
        XCTAssertEqual(state.mode, .offset)
        // Unclear comparisons change nothing; one contrary one is not enough.
        XCTAssertFalse(state.record(.unclear, at: t.addingTimeInterval(3)))
        XCTAssertFalse(state.record(.notOffset, at: t.addingTimeInterval(4)))
        XCTAssertFalse(state.record(.offset, at: t.addingTimeInterval(5)))
        XCTAssertFalse(state.record(.notOffset, at: t.addingTimeInterval(6)))
        XCTAssertEqual(state.mode, .offset)
        XCTAssertTrue(state.record(.notOffset, at: t.addingTimeInterval(7)))
        XCTAssertEqual(state.mode, .notOffset)
        // Kept across launches.
        let data = try! JSONEncoder().encode(state)
        XCTAssertEqual(try! JSONDecoder().decode(MapOffsetState.self, from: data), state)
    }
}
