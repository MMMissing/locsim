import XCTest
@testable import LocSimCore

final class RoadTests: XCTestCase {
    private func p(_ latitude: Double, _ longitude: Double) -> GeoPoint {
        GeoPoint(latitude: latitude, longitude: longitude)
    }

    /// Instructions in the style of Apple Maps with their country (nil: unknown) and the class they
    /// give without a length. Apple's wording is only known for city streets and German motorways;
    /// the numbers are written as on the signs.
    private static let cases: [(String, String?, RoadClass)] = [
        // Germany
        ("Take the A 9 toward Munich", "DE", .motorway),
        ("Auf die A 9 Richtung München auffahren", "DE", .motorway),
        ("Turn right onto B26", "DE", .major),
        ("Take the exit toward Hannover, Kassel", "DE", .other),
        ("Rechts abbiegen auf Hauptstraße Richtung A 5", "DE", .other),
        ("Links halten Richtung A 5", "DE", .motorway),
        ("Weiter auf der Autobahn", "DE", .motorway),
        ("Rechts abbiegen auf Autobahnstraße", "DE", .other),
        ("Rechts abbiegen auf An der Autobahn", "DE", .other),
        ("Weiter auf Stadtautobahn", "DE", .motorway),
        ("Auf L 3094 weiterfahren", "DE", .major),
        ("Links abbiegen auf K 123", "DE", .major),
        ("Rechts halten auf A648", "DE", .motorway),
        ("Turn right onto Platz der Republik 1", "DE", .other),
        // Austria, Switzerland
        ("Auf S 1 Richtung Wien fahren", "AT", .motorway),
        ("Links abbiegen auf B 17", "AT", .major),
        ("Take the A1 toward Bern", "CH", .motorway),
        ("Continue on N1 toward Zürich", "CH", .motorway),
        // France, Monaco
        ("Prendre la sortie vers A6", "FR", .motorway),
        ("Tournez à droite sur D906", "FR", .major),
        ("Continuez sur N7", "FR", .major),
        ("Prendre M7 en direction de Marseille", "FR", .major),
        ("Tournez à droite sur Rue de l'Autoroute", "FR", .other),
        ("Rejoignez l'autoroute A10 en direction de Bordeaux", "FR", .motorway),
        ("Tournez à droite sur Rue de Paris en direction de A6", "FR", .other),
        // Benelux
        ("Neem de afrit richting E40", "BE", .motorway),
        ("Take the R0 toward Leuven", "BE", .motorway),
        ("Sla rechtsaf naar N9", "BE", .major),
        ("Take the R4 toward Gent", "BE", .major),
        ("Houd links aan om op A10 te blijven", "NL", .motorway),
        ("Neem op de rotonde de tweede afslag naar N201", "NL", .major),
        ("Sla linksaf naar Rijksweg", "NL", .other),
        ("Ga verder op de autosnelweg", "NL", .motorway),
        ("Take the A1 toward Trier", "LU", .motorway),
        // Italy
        ("Prendi l'uscita verso A1", "IT", .motorway),
        ("Continua su SS1", "IT", .major),
        ("Immettiti su RA 3", "IT", .motorway),
        ("Svolta a destra in Via Autostrada", "IT", .other),
        ("Continua sulla Tangenziale Est", "IT", .motorway),
        ("Prendi T1 in direzione di Chamonix", "IT", .motorway),
        ("Svolta a sinistra in SP 11", "IT", .major),
        // Spain
        ("Incorpórate a la A-6", "ES", .motorway),
        ("Toma la salida 12 hacia M-40", "ES", .motorway),
        ("Continúa por M-501", "ES", .major),
        ("En la rotonda, toma la segunda salida hacia N-340", "ES", .major),
        ("Mantente a la izquierda para seguir por AP-7", "ES", .motorway),
        ("Gira a la derecha hacia Calle de la Autovía", "ES", .other),
        ("Continúa por la autovía", "ES", .motorway),
        ("Toma la vía de servicio de la autopista", "ES", .other),
        ("Incorpórate a la A-376", "ES", .major),
        ("Continúa por N-VI", "ES", .major),
        ("Toma la salida hacia R-3", "ES", .motorway),
        ("Continúa por SE-30", "ES", .motorway),
        // Portugal
        ("Entre na A1 em direção a Lisboa", "PT", .motorway),
        ("Na rotunda, saia na 2.ª saída para N125", "PT", .major),
        ("Vire à direita na Rua da Autoestrada", "PT", .other),
        ("Siga pela autoestrada", "PT", .motorway),
        // Britain, Ireland, Crown Dependencies
        ("Merge onto M25", "GB", .motorway),
        ("At the roundabout, take the 2nd exit onto A40", "GB", .major),
        ("Take the A1(M) exit toward Peterborough", "GB", .motorway),
        ("Turn left onto B4009", "GB", .major),
        ("At junction 15, take the exit onto A3", "GB", .major),
        ("Turn left onto A18", "IM", .major),
        ("Take exit 9 onto N7 toward Limerick", "IE", .major),
        ("Merge onto M50", "IE", .motorway),
        ("Turn left onto R445", "IE", .major),
        // Northern Europe
        ("Take the E 45 toward Aalborg", "DK", .motorway),
        ("Fortsæt ad motorvejen", "DK", .motorway),
        ("Take E 4 South", "SE", .motorway),
        ("Fortsätt på motorvägen mot Göteborg", "SE", .motorway),
        ("Continue on E6 toward Trondheim", "NO", .major),
        ("Fortsett på Rv 7", "NO", .major),
        ("Jatka moottoritietä pitkin", "FI", .motorway),
        ("Continue on Route 1", "IS", .major),
        ("Continue on A2 toward Riga", "LV", .major),
        ("Continue on A1 toward Kaunas", "LT", .motorway),
        ("Continue on A6 toward Zarasai", "LT", .major),
        ("Continue on E20 toward Narva", "EE", .major),
        // Central Europe
        ("Wjedź na S8 w kierunku Warszawa", "PL", .motorway),
        ("Continue on DK7", "PL", .major),
        ("Continue on D1 toward Brno", "CZ", .motorway),
        ("Turn right onto I/38", "CZ", .major),
        ("Turn right onto III/1011", "CZ", .other),
        ("Pokračujte po dálnici D1", "CZ", .motorway),
        ("Continue on R1 toward Nitra", "SK", .motorway),
        ("Hajtson fel az M1 autópályára", "HU", .motorway),
        ("Continue on M0", "HU", .motorway),
        // Southeast Europe
        ("Continue on DEx12", "RO", .motorway),
        ("Continue on DN1 toward Brașov", "RO", .major),
        ("Continue on E85", "RO", .major),
        ("Continue on A1 toward Sofia", "BG", .motorway),
        ("Continue on I-1", "BG", .major),
        ("Συνεχίστε στην Α1", "GR", .motorway),
        ("Continue on EO8", "GR", .major),
        ("Nastavite na A1 prema Splitu", "HR", .motorway),
        ("Skrenite desno na D8", "HR", .major),
        ("Nadaljujte po H4", "SI", .motorway),
        ("Continue on G1-2", "SI", .major),
        ("Continue on A1 toward Niš", "RS", .motorway),
        ("Continue on M-17", "BA", .major),
        ("Continue on M-2", "ME", .major),
        ("Continue on A1 toward Gevgelija", "MK", .motorway),
        ("Continue on SH4", "AL", .major),
        ("Continue on R7 toward Pristina", "XK", .motorway),
        ("Continue on R102", "XK", .major),
        // Turkey, Ukraine, Russia
        ("O-4 üzerinden devam edin", "TR", .motorway),
        ("Continue on D100", "TR", .major),
        ("Продовжуйте рух по М-06", "UA", .motorway),
        ("Продовжуйте рух по Н-31", "UA", .major),
        ("Continue on M-11", "RU", .motorway),
        ("Continue on A-105", "RU", .major),
        ("Поверните направо на Магистральную улицу", "RU", .other),
        ("Weiter auf MKAD 12", "RU", .motorway),
        // United States
        ("Take exit 12A onto I-95 N toward New York", "US", .motorway),
        ("Turn right onto E 42nd St", "US", .other),
        ("Merge onto US-101 S/Bayshore Fwy", "US", .motorway),
        ("Turn left onto CA-1 N", "US", .major),
        ("Keep right to stay on SR-99 N", "US", .major),
        ("Turn left onto M-37 N", "US", .major),
        ("Turn right onto Freeway Dr", "US", .other),
        ("Turn right onto I-35 Frontage Rd", "US", .major),
        ("Continue onto TX-130 Toll", "US", .motorway),
        ("Turn left onto Rte 66", "US", .major),
        ("Take exit 4 toward Interstate Blvd", "US", .other),
        ("Turn right onto W 4500 S", "US", .other),
        ("Merge onto H-1 W", "US", .motorway),
        ("Continue onto Interstate 5", "US", .motorway),
        ("Turn right onto Main St toward I-95", "US", .other),
        ("Keep left to stay on I-280 S toward San Francisco", "US", .motorway),
        ("Turn left onto County Road 12", "US", .major),
        // Canada, Mexico
        ("Take exit 359 onto ON-401 E toward Toronto", "CA", .motorway),
        ("Merge onto QEW toward Niagara", "CA", .motorway),
        ("Turn left onto ON-7", "CA", .major),
        ("Prenez la sortie vers A-20 Est", "CA", .motorway),
        ("Continue on Hwy 401", "CA", .motorway),
        ("Toma la salida hacia MEX 57D", "MX", .motorway),
        ("Continúa por MEX 15", "MX", .major),
        ("Continúa por México 57D", "MX", .motorway),
        // South America
        ("Mantenha-se à esquerda para continuar na BR-116", "BR", .major),
        ("Siga pelo Rodoanel Mário Covas", "BR", .motorway),
        ("Continúa por RN 9", "AR", .major),
        ("Incorpórate a Autopista Ricchieri", "AR", .motorway),
        ("Continúa por Ruta 5 Sur", "CL", .motorway),
        ("Gira a la derecha hacia G-60", "CL", .major),
        // Oceania
        ("Take the M1 exit toward Sydney", "AU", .motorway),
        ("Turn left onto A32", "AU", .major),
        ("Merge onto Monash Fwy", "AU", .motorway),
        ("Merge onto SH1/Southern Motorway", "NZ", .motorway),
        ("Turn right onto SH2", "NZ", .major),
        // Asia
        ("東名高速道路に入る", "JP", .motorway),
        ("国道1号線を進む", "JP", .major),
        ("Take the E1 toward Nagoya", "JP", .motorway),
        ("Continue on C2", "JP", .motorway),
        ("경부고속도로로 진입", "KR", .motorway),
        ("沿G4京港澳高速行驶", "CN", .motorway),
        ("沿G107行驶", "CN", .major),
        ("驶入S20外环高速", "CN", .motorway),
        ("沿國道1號行駛", "TW", .motorway),
        ("沿台61線行駛", "TW", .motorway),
        ("沿台1線行駛", "TW", .major),
        ("Continue onto Delhi–Mumbai Expressway", "IN", .motorway),
        ("Turn left onto NH 48", "IN", .major),
        ("Merge onto NE 4", "IN", .motorway),
        ("Masuk Jalan Tol Jagorawi", "ID", .motorway),
        ("Continue on Motorway 7", "TH", .motorway),
        ("ใช้ทางพิเศษศรีรัช", "TH", .motorway),
        ("Turn left onto Route 3", "TH", .major),
        // Africa, Middle East
        ("Take exit 123 onto N1 toward Pretoria", "ZA", .motorway),
        ("Turn right onto R512", "ZA", .major),
        ("Take exit 41 onto E 311 toward Sharjah", "AE", .motorway),
        ("Turn right onto D 89", "AE", .major),
        ("Continue on Route 6", "IL", .motorway),
        ("Continue on Route 444", "IL", .major),
        ("המשיכו בכביש 2", "IL", .motorway),
        // No country
        ("Take the A 9", nil, .motorway),
        ("Turn left onto Elm Street", nil, .other),
    ]

    /// Look-alikes: street names with a number or keyword, side and toll roads, a terminal.
    private static let traps: [(String, String?, RoadClass)] = [
        ("Turn right onto Via Pio XII 3", "IT", .other),
        ("Turn left onto Old US Hwy 1", "US", .major),
        ("Turn right onto Highway Ave", "US", .other),
        ("Gira a la derecha hacia la Avenida de la Autovía", "ES", .other),
        ("Rechts abbiegen auf Autobahnzubringer", "DE", .major),
        ("Rechts halten am Autobahnkreuz Darmstadt Richtung A 67", "DE", .motorway),
        ("Take exit 26 toward US-1 Bus", "US", .major),
        ("Continue on SR-417 Toll", "US", .motorway),
        ("进入京港澳高速", "CN", .motorway),
        ("沿X101行驶", "CN", .other),
        ("Continue on M-30", nil, .motorway),
        ("Turn right onto Calle 10", "CO", .other),
        ("Turn left onto Avenida 9 de Julio", "AR", .other),
        ("Keep right toward Terminal 2", "DE", .other),
        ("Continue on E 18 toward Helsinki", "FI", .major),
    ]

    func testCountryRules() {
        XCTAssertEqual(Self.cases.count, 176)
        for (text, country, expected) in Self.cases + Self.traps {
            XCTAssertEqual(RoadClass.classify(text, countryCode: country), expected, "\(text) (\(country ?? "-"))")
        }
    }

    func testRoadNumbers() {
        XCTAssertEqual(RoadClass.roadNumber(in: "Turn right onto B26", countryCode: "DE"), "B26")
        XCTAssertEqual(RoadClass.roadNumber(in: "Links halten Richtung A 5", countryCode: "DE"), "A 5")
        XCTAssertNil(RoadClass.roadNumber(in: "Turn right onto Main St toward I-95", countryCode: "US"))
        XCTAssertEqual(RoadClass.roadNumber(in: "At junction 15, take the exit onto A3", countryCode: "GB"), "A3")
        XCTAssertEqual(RoadClass.roadNumber(in: "Continúa por N-VI", countryCode: "ES"), "N-VI")
        XCTAssertEqual(RoadClass.roadNumber(in: "Turn right onto I/38", countryCode: "CZ"), "I/38")
        XCTAssertEqual(RoadClass.roadNumber(in: "Continue on Hwy 401", countryCode: "CA"), "Hwy 401")
    }

    /// Darmstadt to Frankfurt, listed the way Apple does: each step's instruction names the road of the next.
    func testShiftedClasses() {
        let list: [(String, Double)] = [
            ("Start on B 26", 0), ("Turn right onto B 45", 15_000), ("Take the ramp onto A 3", 18_000),
            ("Take the exit toward Hannover, Kassel", 20_300), ("Take the exit toward F-Stadtmitte, Messe", 6_800),
            ("Keep right onto Friedrich-Ebert-Anlage", 3_900), ("The destination is on your right", 400),
        ]
        let steps = list.enumerated().map { i, step in
            RouteStepInfo(instruction: step.0, distance: step.1, points: [p(49.9, 8.6 + Double(i) * 0.01)])
        }
        let facts = RouteFacts(hasHighways: true, expectedTravelTime: 2400)
        let legs = RoadClassifier.legs(steps, facts: facts, countryCode: "DE")
        XCTAssertEqual(legs.map(\.road), [.other, .major, .major, .motorway, .major, .other, .other])
        XCTAssertEqual(legs.map(\.points), steps.map(\.points))
        let country = RouteCountry.Decision(code: "DE", source: .geocoded)
        XCTAssertEqual(
            RoadClassifier.summary(steps, legs: legs, country: country, facts: facts, timeRatio: 0.844),
            "motorway 20.3 km, numbered 39.8 km, other 4.3 km, country DE (geocoded), highways true, q 0.84; "
                + "numbers B 26, B 45, A 3; long without number: \"Take the exit toward Hannover, Kassel\" 6.8 km, "
                + "\"Take the exit toward F-Stadtmitte, Messe\" 3.9 km")
        XCTAssertEqual(RoadClassifier.legs([], facts: facts, countryCode: nil).count, 0)
    }

    func testHasHighwaysGate() {
        let steps = [
            RouteStepInfo(instruction: "Start on Landstraße", distance: 0, points: []),
            RouteStepInfo(instruction: "Keep left toward A 9", distance: 12_000, points: []),
            RouteStepInfo(instruction: "The destination is on your right", distance: 2_000, points: []),
        ]
        func roads(_ hasHighways: Bool?, _ steps: [RouteStepInfo]) -> [RoadClass] {
            RoadClassifier.legs(steps, facts: RouteFacts(hasHighways: hasHighways), countryCode: "DE").map(\.road)
        }
        // 12 km without a number count as motorway, and so does the A 9 a fork leads onto.
        XCTAssertEqual(roads(nil, steps), [.other, .motorway, .motorway])
        XCTAssertEqual(roads(true, steps), [.other, .motorway, .motorway])
        // Apple says the route has no highways: at most main roads.
        XCTAssertEqual(roads(false, steps), [.other, .major, .major])
        // A step Apple gives another transport type.
        var onFoot = steps
        onFoot[2].byCar = false
        XCTAssertEqual(roads(true, onFoot), [.other, .motorway, .other])
    }

    func testBritishIsles() {
        let places: [(String, Double, Double, Bool)] = [
            ("London", 51.507, -0.128, true),
            ("Dover", 51.126, 1.313, true),
            ("Deal", 51.223, 1.402, true),
            ("Ramsgate", 51.335, 1.419, true),
            ("Hastings", 50.855, 0.573, true),
            ("Dungeness", 50.913, 0.976, true),
            ("Brighton", 50.822, -0.137, true),
            ("Lizard", 49.960, -5.206, true),
            ("Scilly", 49.914, -6.315, true),
            ("Belfast", 54.597, -5.930, true),
            ("Douglas", 54.150, -4.482, true),
            ("St Helier", 49.186, -2.106, true),
            ("St Peter Port", 49.455, -2.536, true),
            ("Lerwick", 60.155, -1.145, true),
            ("Dublin", 53.350, -6.260, true),
            ("Calais", 50.951, 1.858, false),
            ("Cap Gris-Nez", 50.871, 1.584, false),
            ("Boulogne", 50.726, 1.613, false),
            ("Le Treport", 50.060, 1.373, false),
            ("Dieppe", 49.922, 1.078, false),
            ("St-Valery-en-Caux", 49.870, 0.712, false),
            ("Cherbourg", 49.640, -1.616, false),
            ("Cap de la Hague", 49.725, -1.940, false),
            ("Carteret", 49.373, -1.791, false),
            ("Dunkerque", 51.034, 2.377, false),
            ("Oostende", 51.230, 2.920, false),
            ("Madrid", 40.417, -3.704, false),
            ("Lyon", 45.764, 4.836, false),
            ("Nice", 43.710, 7.262, false),
            ("Detroit", 42.331, -83.046, false),
        ]
        for (name, latitude, longitude, inside) in places {
            XCTAssertEqual(RouteCountry.britishIsles(p(latitude, longitude)), inside, name)
        }
    }

    func testCountryDecision() {
        let london = p(51.507, -0.128), madrid = p(40.417, -3.704)
        XCTAssertEqual(RouteCountry.decide(geocoded: "de", response: "FR", start: london),
                       RouteCountry.Decision(code: "DE", source: .geocoded))
        XCTAssertEqual(RouteCountry.decide(geocoded: nil, response: "fr", start: london),
                       RouteCountry.Decision(code: "FR", source: .response))
        XCTAssertEqual(RouteCountry.decide(geocoded: " ", response: nil, start: london),
                       RouteCountry.Decision(code: "GB", source: .britishIsles))
        // Madrid's M-30 makes no British route: without a country the default rules read it.
        XCTAssertEqual(RouteCountry.decide(geocoded: nil, response: nil, start: madrid),
                       RouteCountry.Decision(code: nil, source: .unknown))
        XCTAssertEqual(RoadClass.classify("Continue on M-30", countryCode: nil), .motorway)
        XCTAssertEqual(RoadClass.classify("Turn left onto A40", countryCode: nil), .motorway)
        XCTAssertEqual(RoadClass.classify("Turn left onto A40", countryCode: "GB"), .major)
    }

    func testTimeRatio() throws {
        // 3 km through Manhattan at 70 mph, where Apple needs 12 minutes: far too fast.
        let profile = SpeedProfile.constant(RouteSpeed.automatic(.motorway, .milesPerHour))
        let ratio = try XCTUnwrap(RouteCheck.timeRatio(profile, length: 3000, apple: 720))
        XCTAssertLessThan(ratio, 0.5)
        XCTAssertEqual(ratio, 3000 / (70 * 1609.344 / 3600) / 720, accuracy: 1e-9)
        XCTAssertNil(RouteCheck.timeRatio(profile, length: 3000, apple: nil))
        XCTAssertNil(RouteCheck.timeRatio(profile, length: 3000, apple: 0))
        XCTAssertNil(RouteCheck.timeRatio(profile, length: 0, apple: 720))
    }

    /// Route "4th St" from the sample response in the documentation of Apple's Maps Server API
    /// (GET /v1/directions): "> instruction", then the step's path.
    private static let appleSample = """
        >
        37.7856,-122.401214
        > Turn right onto Minna St
        37.7856,-122.401214 37.785801,-122.401471 37.785831,-122.401509
        > Turn right onto New Montgomery St
        37.785831,-122.401509 37.786005,-122.401285 37.786275,-122.40093 37.786346,-122.400838
        37.786593,-122.400526 37.786625,-122.400485 37.78699,-122.400029 37.78702,-122.39999
        > Turn right onto Howard St
        37.78702,-122.39999 37.786642,-122.399515 37.786247,-122.399017 37.786214,-122.398975
        > Turn left onto 4th St
        37.786214,-122.398975 37.785894,-122.399378 37.785449,-122.399937 37.785385,-122.400022
        37.785029,-122.40049 37.784492,-122.401168 37.783892,-122.401953 37.78385,-122.401977 37.783381,-122.402571
        37.783279,-122.4027 37.783247,-122.402741
        > Keep right onto 4th St
        37.783247,-122.402741 37.782702,-122.402001 37.78264,-122.401905 37.782475,-122.401684
        37.782045,-122.401162 37.781964,-122.401089 37.781595,-122.400624 37.7814,-122.40038 37.781224,-122.400163
        37.780806,-122.399633 37.780458,-122.399179 37.780424,-122.399139
        > Keep right onto 4th St
        37.780424,-122.399139 37.780349,-122.39914 37.780322,-122.399118 37.779613,-122.398242
        37.779583,-122.398206 37.779525,-122.398136
        > The destination is on your right
        37.779525,-122.398136 37.779381,-122.39798 37.779083,-122.397609 37.778715,-122.397147 37.778292,-122.39661
        37.778146,-122.39641 37.777681,-122.395824 37.777433,-122.395515 37.777077,-122.395067 37.77639,-122.394196
        37.776182,-122.393998 37.775764,-122.393485 37.775721,-122.393403 37.775503,-122.393056
        """

    func testStepOrderAppleSample() {
        var instructions: [String] = []
        var parts: [[GeoPoint]] = []
        for line in Self.appleSample.split(separator: "\n") {
            if line.hasPrefix(">") {
                instructions.append(line.dropFirst().trimmingCharacters(in: .whitespaces))
                parts.append([])
                continue
            }
            for pair in line.split(separator: " ") {
                let values = pair.split(separator: ",").compactMap { Double($0) }
                parts[parts.count - 1].append(p(values[0], values[1]))
            }
        }
        XCTAssertEqual(parts.count, 8)
        XCTAssertEqual(parts.map(\.count).reduce(0, +), 59)
        // Apple's instruction describes the turn at the end of its step.
        XCTAssertEqual(StepOrder.check(instructions: instructions, parts: parts),
                       StepOrder.Result(end: 3, start: 1, total: 3))
        XCTAssertEqual(StepOrder.check(instructions: [], parts: []), StepOrder.Result())
        XCTAssertNil(StepOrder.Side("Continue straight onto Bright St"))
        XCTAssertEqual(StepOrder.Side("Rechts abbiegen auf B26"), .right)
        XCTAssertEqual(StepOrder.Side("Tournez à gauche sur D906"), .left)
    }
}
