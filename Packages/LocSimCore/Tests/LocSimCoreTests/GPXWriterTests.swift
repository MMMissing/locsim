import XCTest
@testable import LocSimCore
#if canImport(FoundationXML)
import FoundationXML
#endif

final class GPXWriterTests: XCTestCase {
    func testDocument() {
        let gpx = GPXWriter.document(title: "LocSim Favorites", places: [
            .init(name: "Munich", latitude: 48.1351253, longitude: 11.5819806),
            .init(name: "Sydney", latitude: -33.8688, longitude: 151.2093),
        ])
        XCTAssertEqual(gpx, """
            <?xml version="1.0" encoding="UTF-8"?>
            <gpx version="1.1" creator="LocSim" xmlns="http://www.topografix.com/GPX/1/1">
              <metadata>
                <name>LocSim Favorites</name>
              </metadata>
              <wpt lat="48.1351253" lon="11.5819806">
                <name>Munich</name>
              </wpt>
              <wpt lat="-33.8688000" lon="151.2093000">
                <name>Sydney</name>
              </wpt>
            </gpx>

            """)
    }

    func testNumbers() {
        XCTAssertEqual(GPXWriter.number(0), "0.0000000")
        XCTAssertEqual(GPXWriter.number(-0.00000001), "0.0000000")
        XCTAssertEqual(GPXWriter.number(-0.0000001), "-0.0000001")
        XCTAssertEqual(GPXWriter.number(90), "90.0000000")
        XCTAssertEqual(GPXWriter.number(-179.99999999), "-180.0000000")
        XCTAssertEqual(GPXWriter.number(12.345678949), "12.3456789")
    }

    func testNamesAreEscaped() {
        XCTAssertEqual(GPXWriter.text(#"Café <"A" & 'B'>"#), "Café &lt;&quot;A&quot; &amp; &apos;B&apos;&gt;")
        XCTAssertEqual(GPXWriter.text("Line\nbreak\tand\u{0}null\u{1B}"), "Line break andnull")
        XCTAssertEqual(GPXWriter.text("  東京 🗼  "), "東京 🗼")
        XCTAssertEqual(GPXWriter.text("\u{FFFE}\u{FFFF}"), "")
    }

    func testInvalidPlacesAndEmptyNamesAreLeftOut() {
        let gpx = GPXWriter.document(title: " ", places: [
            .init(name: "Bad", latitude: .nan, longitude: 0),
            .init(name: "Bad", latitude: 91, longitude: 0),
            .init(name: "Bad", latitude: 0, longitude: .infinity),
            .init(name: "\n", latitude: 1, longitude: 2),
        ])
        XCTAssertFalse(gpx.contains("Bad"))
        XCTAssertFalse(gpx.contains("<metadata>"))
        XCTAssertTrue(gpx.contains("""
              <wpt lat="1.0000000" lon="2.0000000">
              </wpt>
            """))
    }

    func testDocumentIsWellFormedXML() throws {
        #if canImport(FoundationXML)
        let names = ["A & B", "<script>", "Ünïcödé", "x\u{0}y", "Quote \" and '"]
        let gpx = GPXWriter.document(title: "T & <T>", places: names.enumerated().map {
            .init(name: $0.element, latitude: Double($0.offset), longitude: 1)
        })
        XCTAssertNoThrow(try XMLDocument(data: Data(gpx.utf8)))
        #endif
    }

    func testFileNames() {
        XCTAssertEqual(ExportFileName.make("Home", fallback: "F"), "Home")
        XCTAssertEqual(ExportFileName.make("a/b\\c:d*e?f\"g<h>i|j", fallback: "F"), "a b c d e f g h i j")
        XCTAssertEqual(ExportFileName.make("../../etc", fallback: "F"), "etc")
        XCTAssertEqual(ExportFileName.make("...", fallback: "F"), "F")
        XCTAssertEqual(ExportFileName.make("  Tab\tand\nline  ", fallback: "F"), "Tab and line")
        XCTAssertEqual(ExportFileName.make("Name.", fallback: "F"), "Name")
        XCTAssertEqual(ExportFileName.make(String(repeating: "x", count: 200), fallback: "F").count, 80)
        XCTAssertEqual(ExportFileName.make("Karlova 186/25", fallback: "F"), "Karlova 186 25")
    }
}
