import Foundation

/// What kind of road a part of a route is on. Apple gives no road class or speed limit, so it comes
/// from the turn instruction: the road number, read by the rules of the country ("A 9" is a motorway
/// in Germany, "A40" a main road in Britain), or a word like "Autobahn".
public enum RoadClass: Sendable {
    case motorway, major, other

    /// The road number that decides the class, as written, e.g. "A 9", "I-95" or the Cyrillic "М‑11".
    /// A number after "toward" only counts at exits, ramps and forks, where it names the road ahead.
    public static func roadNumber(in instruction: String, countryCode: String? = nil) -> String? {
        RoadRules.number(in: RoadRules.Parts(instruction), country: countryCode?.uppercased())?.text
    }

    /// A step without a road number by its length as well, see `byLength`.
    public static func classify(_ instruction: String, countryCode: String?, length: Double) -> RoadClass {
        let road = classify(instruction, countryCode: countryCode)
        return road == .other ? byLength(length) : road
    }

    /// Only motorways run 10 km and more without a turn, main roads several kilometers. Apple's exit
    /// and interchange steps on a motorway ("Take the exit toward Kassel") often carry no number.
    public static func byLength(_ meters: Double) -> RoadClass {
        if meters >= 10_000 { return .motorway }
        if meters >= 4_000 { return .major }
        return .other
    }

    /// A motorway number wins, then a motorway word ("US-101 S/Bayshore Fwy"), then any other number,
    /// then a main road word.
    public static func classify(_ instruction: String, countryCode: String?) -> RoadClass {
        let parts = RoadRules.Parts(instruction)
        let numbered = RoadRules.number(in: parts, country: countryCode?.uppercased())?.road
        if numbered == .motorway { return .motorway }
        if RoadRules.hasMotorwayWord(in: parts.exitLike ? parts.text : parts.onto) { return .motorway }
        if let numbered { return numbered }
        if RoadRules.hasWord(RoadRules.majorWord, in: parts.onto) { return .major }
        return .other
    }
}

/// How countries number their roads and how instructions name them.
enum RoadRules {
    /// One way a country writes a road number: folded letters ("*" for any), digit count, optional
    /// number range, and the class. A rule without a class marks something that is no road (GB "J15",
    /// a junction).
    struct NumberRule {
        var prefix: String
        var digits: ClosedRange<Int>
        var numbers: ClosedRange<Int>?
        var road: RoadClass?

        func matches(_ candidate: Candidate) -> Bool {
            (prefix == "*" || prefix == candidate.prefix) && digits.contains(candidate.digits)
                && (numbers?.contains(candidate.number) ?? true)
        }
    }

    struct CountryRoads {
        /// The first that matches decides.
        var rules: [NumberRule] = []
        /// Whole folded numbers, e.g. "A1" in Lithuania.
        var motorwayRefs: Set<String> = []
        /// Any other number.
        var otherwise: RoadClass = .major
    }

    // Rules for a motorway (m), a main road (j), another road (o), and no road at all.
    static func m(_ prefix: String, digits: ClosedRange<Int> = 1...4, _ numbers: ClosedRange<Int>? = nil) -> NumberRule {
        NumberRule(prefix: prefix, digits: digits, numbers: numbers, road: .motorway)
    }

    static func j(_ prefix: String, digits: ClosedRange<Int> = 1...4, _ numbers: ClosedRange<Int>? = nil) -> NumberRule {
        NumberRule(prefix: prefix, digits: digits, numbers: numbers, road: .major)
    }

    static func o(_ prefix: String, digits: ClosedRange<Int> = 1...4, _ numbers: ClosedRange<Int>? = nil) -> NumberRule {
        NumberRule(prefix: prefix, digits: digits, numbers: numbers, road: .other)
    }

    static func skip(_ prefix: String) -> NumberRule {
        NumberRule(prefix: prefix, digits: 1...4, numbers: nil, road: nil)
    }

    /// Unknown country: the prefixes that are motorways in most of Europe and the US.
    static let fallback = CountryRoads(rules: [m("A"), m("AP"), m("BAB"), m("E"), m("I"), m("M"), m("RA")])

    static let countries: [String: CountryRoads] = {
        var t: [String: CountryRoads] = [:]
        func set(_ codes: [String], _ roads: CountryRoads) { for code in codes { t[code] = roads } }
        // Western and central Europe: A motorway, E motorway (E numbers there run on motorways).
        set(["DE"], .init(rules: [m("A"), m("BAB"), m("E")]))
        set(["AT"], .init(rules: [m("A"), m("S"), m("E")]))
        set(["CH", "LI"], .init(rules: [m("A"), m("N"), m("E")]))
        set(["FR", "MC"], .init(rules: [m("A"), m("E"), o("C"), o("VC")]))           // N, D, M (Lyon), RN, RD major
        set(["BE"], .init(rules: [m("A"), m("E")], motorwayRefs: ["R0", "R1", "R2", "R3"]))
        set(["NL"], .init(rules: [m("A"), m("E"), o("S")]))                           // N major, s100 city ring
        set(["LU"], .init(rules: [m("A"), m("E")]))
        set(["IT", "SM", "VA"], .init(rules: [m("A"), m("RA"), m("T"), m("E"), o("SC")]))
        set(["ES", "AD"], .init(rules: [m("A", digits: 1...2), j("A"), m("AP"), m("R", digits: 1...1), m("E"),
                                        j("N"), m("*", digits: 2...2)]))             // M-30, SE-30, CV-35; M-501 major
        set(["PT"], .init(rules: [m("A"), m("E")]))                                   // IP, IC, N, EN, ER major
        set(["GB", "GI"], .init(rules: [m("M"), skip("J")]))                          // A, B major; A1(M) by suffix
        set(["IM", "JE", "GG"], .init())                                              // no motorways
        set(["IE"], .init(rules: [m("M"), o("L")]))
        // Nordics and Baltics: E roads are trunk roads, often two lanes outside DK and SE.
        set(["DK", "SE"], .init(rules: [m("E")]))
        set(["NO", "FI", "IS", "EE", "AX"], .init())
        set(["LV"], .init(rules: [o("V")]))                                           // A, P major
        set(["LT"], .init(motorwayRefs: ["A1", "A2", "A5"]))
        set(["PL"], .init(rules: [m("A"), m("S"), m("E")]))                           // DK, DW major
        set(["CZ", "SK"], .init(rules: [m("D"), m("R"), m("E"), j("I"), j("II"), o("III")]))
        set(["HU"], .init(rules: [m("M"), m("E")]))
        set(["RO"], .init(rules: [m("A"), m("DEX"), o("DC")]))                        // DN, DJ, E major
        set(["MD"], .init())                                                          // M, R major
        set(["BG"], .init(rules: [m("A"), j("I"), j("II"), j("III")]))               // E major
        set(["GR"], .init(rules: [m("A"), m("E")]))                                   // EO major
        set(["CY"], .init(rules: [m("A")]))                                           // B, E, F major
        set(["HR", "SI"], .init(rules: [m("A"), m("H"), m("E")]))                     // D, Z, G, R major
        set(["RS"], .init(rules: [m("A"), m("E")]))                                   // M (2024 class or old) major
        set(["BA", "ME", "MK", "AL"], .init(rules: [m("A")]))                         // M, R, SH, E major
        set(["XK"], .init(rules: [m("R", digits: 1...1)]))                            // R6, R7; R102 major
        set(["TR"], .init(rules: [m("O")]))                                           // D, E major
        set(["UA"], .init(rules: [m("M"), m("E"), o("O")]))                           // Н (folded H), Р (P), Т major
        set(["RU", "BY", "KZ"], .init(rules: [m("M")]))                               // Р (P), А (A), E major
        // Americas
        set(["US", "PR"], .init(rules: [m("I"), m("H"), m("E")]))                     // US, state, M, K, FM, CR major
        set(["CA"], .init(rules: [m("A"), m("ON", 400...499), m("ROUTE", 400...499)]))
        set(["MX"], .init())                                                          // D suffix by parser
        set(["BR", "AR", "UY", "PY", "BO", "PE", "CO", "EC", "VE"], .init())
        set(["CL"], .init(rules: [m("ROUTE", 5...5), m("ROUTE", 68...68), m("ROUTE", 78...78)]))
        // Asia, Oceania, Africa, Middle East
        set(["AU"], .init(rules: [m("M")]))                                           // A, B, C, D major
        set(["NZ"], .init())                                                          // SH major, names decide
        set(["JP"], .init(rules: [m("E"), m("C", digits: 1...1)]))
        set(["KR"], .init())
        set(["CN"], .init(rules: [m("G", digits: 1...2), m("G", digits: 4...4), m("S", digits: 1...2),
                                  m("S", digits: 4...4), o("X"), o("Y"), o("Z")]))
        set(["TW"], .init(rules: [m("TAI", 61...88)]))
        set(["IN"], .init(rules: [m("NE"), m("EC"), m("ME")]))                        // NH, SH major
        set(["ID", "MY"], .init(rules: [m("E")]))
        set(["TH"], .init(rules: [m("M")]))
        set(["ZA"], .init(rules: [m("N")]))                                           // R, M major
        set(["AE"], .init(rules: [m("E")]))                                           // D major
        set(["IL", "PS"], .init(rules: [m("ROUTE", 1...9), m("ROUTE", 20...20), m("ROUTE", 22...22)]))
        return t
    }()

    /// Cyrillic and Greek capitals that look like Latin ones, so "М-11", "Α1" and "ΕΟ8" read as M, A, EO.
    static let lookalikes: [Character: Character] = [
        "\u{0410}": "A", "\u{0412}": "B", "\u{0415}": "E", "\u{041A}": "K", "\u{041C}": "M", "\u{041D}": "H",
        "\u{041E}": "O", "\u{0420}": "P", "\u{0421}": "C", "\u{0422}": "T", "\u{0425}": "X", "\u{0423}": "Y",
        "\u{0406}": "I",
        "\u{0391}": "A", "\u{0392}": "B", "\u{0395}": "E", "\u{0396}": "Z", "\u{0397}": "H", "\u{0399}": "I",
        "\u{039A}": "K", "\u{039C}": "M", "\u{039D}": "N", "\u{039F}": "O", "\u{03A1}": "P", "\u{03A4}": "T",
        "\u{03A5}": "Y", "\u{03A7}": "X",
    ]

    static func fold(_ letters: String) -> String {
        String(letters.uppercased().map { lookalikes[$0] ?? $0 })
    }

    /// A road number found in an instruction.
    struct Candidate {
        var start: String.Index
        /// As written, for the log.
        var text: String
        /// Folded letters; ROUTE for "Route 6", "Hwy 401", "国道1号" and the like, TAI for "台61線".
        var prefix: String
        var number: Int
        var digits: Int
        /// What follows in the same part: "(M)", " Toll", " Frontage Rd", Mexico's "D".
        var rest: String
        /// A US street like "E 42nd St" or "S 700 E".
        var street: Bool
    }

    // Letters, an optional space or dash, 1–4 digits. Before the letters no Latin, Cyrillic or Greek
    // letter, so a number right after Chinese or Japanese text ("沿G4京港澳高速") still counts.
    static let numberPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{Latin}\p{Cyrillic}\p{Greek}\p{N}])(DEx|\p{Lu}{1,3})[\s\-\u2010-\u2015]?(\d{1,4})(?!\p{N})"#)
    // Czech and Slovak "I/38".
    static let slashPattern = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])(III|II|I)/(\d{1,4})(?!\p{N})"#)
    // Spain's old radials "N-VI".
    static let romanPattern = try! NSRegularExpression(pattern: #"(?<![\p{L}])N-(VI|IV|V|III|II|I)(?![\p{L}])"#)
    static let wordNumberPattern = words([
        "state route", "state highway", "state hwy", "national route", "national highway", "provincial highway",
        "ruta nacional", "ruta provincial", "carretera federal", "county road", "county rd", "route", #"rte\.?"#,
        "highway", "hwy", "ruta", "rodovia", "carretera", "m[ée]xico", #"fed\."#, "road", "rute", "riksväg",
        "riksvei", "fylkesvei", #"rv\.?"#, #"fv\.?"#, #"lv\.?"#, "väg", "valtatie", "kantatie", "maantee",
    ], end: #"\s?-?(\d{1,4})(?!\p{N})"#)
    // Scripts without spaces between words, where no word boundary helps.
    static let scriptNumberPatterns: [(NSRegularExpression, String)] = [
        (#"国道(\d{1,4})"#, "ROUTE"),                                    // JP, CN national road
        (#"(?:県道|都道|府道|道道|省道|县道|縣道)(\d{1,4})"#, "ROUTE"),
        (#"台(\d{1,2})[線线]"#, "TAI"),                                   // TW provincial highway
        (#"국도\s?(?:제)?(\d{1,2})호선"#, "ROUTE"),
        (#"כביש\s?(\d{1,4})"#, "ROUTE"),
        (#"ทางหลวง(?:แผ่นดิน)?(?:หมายเลข)?\s?(\d{1,4})"#, "ROUTE"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static let directions: Set<String> = ["N", "S", "E", "W", "NE", "NW", "SE", "SW"]
    static let streetEnding = try! NSRegularExpression(pattern: #"^(?:st|nd|rd|th)\b"#, options: .caseInsensitive)
    static let gridEnding = try! NSRegularExpression(pattern: #"^\s[NSEW]\b"#)

    /// The road numbers in `part`, in order.
    static func candidates(in part: String) -> [Candidate] {
        var found: [Candidate] = []
        func add(_ match: NSTextCheckingResult, _ prefix: String, digitGroup: Int?, street: Bool = false) {
            guard let whole = Range(match.range, in: part) else { return }
            var number = 0, digits = 1
            if let digitGroup, let range = Range(match.range(at: digitGroup), in: part) {
                number = Int(part[range]) ?? 0
                digits = part[range].count
            }
            found.append(Candidate(start: whole.lowerBound, text: String(part[whole]), prefix: prefix, number: number,
                                   digits: digits, rest: String(part[whole.upperBound...]), street: street))
        }
        for match in numberPattern.allMatches(in: part) {
            guard let letters = Range(match.range(at: 1), in: part), let whole = Range(match.range, in: part)
            else { continue }
            let prefix = String(part[letters])
            let rest = String(part[whole.upperBound...])
            let street = directions.contains(prefix)
                && (streetEnding.found(in: rest) || gridEnding.found(in: rest))
            add(match, fold(prefix), digitGroup: 2, street: street)
        }
        for match in slashPattern.allMatches(in: part) {
            guard let roman = Range(match.range(at: 1), in: part) else { continue }
            add(match, String(part[roman]), digitGroup: 2)
        }
        for match in romanPattern.allMatches(in: part) {
            add(match, "N", digitGroup: nil)
        }
        for match in wordNumberPattern.allMatches(in: part) {
            add(match, "ROUTE", digitGroup: 1)
        }
        for (pattern, prefix) in scriptNumberPatterns {
            for match in pattern.allMatches(in: part) {
                add(match, prefix, digitGroup: 1)
            }
        }
        return found.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
    }

    // A road along a motorway or through a town: "I-35 Frontage Rd", "US-1 Bus".
    static let sideRoad = try! NSRegularExpression(
        pattern: #"^\s*(?:[NSEW]\s+)?(?:frontage|service|svc|access|bus|business)\b"#, options: .caseInsensitive)
    static let tollSuffix = try! NSRegularExpression(pattern: #"^\s?toll\b"#, options: .caseInsensitive)
    // Mexico's "57D": D for a motorway (autopista de cuota).
    static let mexicoSuffix = try! NSRegularExpression(pattern: #"^D(?!\p{L})"#)

    /// The class of a number by the country's rules; nil for something that is no road.
    static func road(of candidate: Candidate, country: String?) -> RoadClass? {
        if candidate.street { return nil }
        let table = country.flatMap { countries[$0] } ?? fallback
        let road: RoadClass
        if table.motorwayRefs.contains(candidate.prefix + String(candidate.number)) {
            road = .motorway
        } else if let rule = table.rules.first(where: { $0.matches(candidate) }) {
            guard let ruled = rule.road else { return nil }
            road = ruled
        } else {
            // A Roman numeral before a house number ("Via Pio XII 3") is no road.
            if candidate.prefix.count >= 2, candidate.prefix.allSatisfy({ "IVXLC".contains($0) }) { return nil }
            road = table.otherwise
        }
        let rest = candidate.rest
        if road == .motorway, sideRoad.found(in: rest) { return .major }
        if road != .motorway {
            if rest.hasPrefix("(M)") || tollSuffix.found(in: rest) { return .motorway }
            if country == "MX", mexicoSuffix.found(in: rest) { return .motorway }
        }
        return road
    }

    /// The first number in `part` that names a road.
    static func firstNumber(in part: String, country: String?) -> (text: String, road: RoadClass)? {
        for candidate in candidates(in: part) {
            if let road = road(of: candidate, country: country) { return (candidate.text, road) }
        }
        return nil
    }

    /// In the part turned onto; at exits, ramps and forks also in the direction.
    static func number(in parts: Parts, country: String?) -> (text: String, road: RoadClass)? {
        if let found = firstNumber(in: parts.onto, country: country) { return found }
        guard parts.exitLike, let toward = parts.toward else { return nil }
        return firstNumber(in: toward, country: country)
    }

    /// An instruction split where the signposted direction starts: "Turn right onto Main St" and
    /// "toward I-95".
    struct Parts {
        let text: String
        let onto: String
        let toward: String?
        /// An exit, ramp, fork or merge: there the direction names the road the step leads onto.
        let exitLike: Bool

        init(_ instruction: String) {
            text = instruction.replacingOccurrences(of: "\n", with: " ")
            if let match = RoadRules.towardWord.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let cut = Range(match.range, in: text)?.lowerBound {
                onto = String(text[..<cut])
                toward = String(text[cut...])
            } else {
                onto = text
                toward = nil
            }
            exitLike = RoadRules.exitWord.found(in: text)
        }
    }

    /// Any of `words` after no letter and before `end` (no letter), ignoring case; `inWords` also inside
    /// words, for scripts without spaces.
    static func words(_ words: [String], end: String = #"(?![\p{L}])"#, inWords: [String] = []) -> NSRegularExpression {
        let whole = #"(?<![\p{L}])(?:"# + words.joined(separator: "|") + ")" + end
        return try! NSRegularExpression(pattern: ([whole] + inWords).joined(separator: "|"), options: .caseInsensitive)
    }

    // The words "hacia", "vers", "verso" and "naar" are missing on purpose: there they name the road
    // turned onto ("Gira a la derecha hacia Calle Mayor").
    static let towardWord = words([
        "toward", "towards", "richtung", "en direction d[eu]", "en direction", "direction", "en dirección a",
        "en dirección", "dirección", "in direzione d[ie]", "in direzione", "direzione", "richting",
        "em direção [àaao]", "em direção", "em direcção", "sentido", "mot", "i retning", "retning", "suuntaan",
        "směrem", "směr", "w kierunku", "kierunek", "irányába", "către", "prema", "в направлении", "в сторону",
        "напрямку", "yönünde",
    ], inWords: ["方面", "方向"])

    static let exitWord = words([
        "exit", "ramp", "keep", "merge", "ausfahrt", "abfahrt", "rampe", "halten", "auffahren", "sortie", "bretelle",
        "serrez", "restez", "rejoindre", "rejoignez", "salida", "rampa", "mantente", "incorp[oó]rate", "uscita",
        "mantieni", "immettiti", "afrit", "oprit", "houd", "voeg", "sa[ií]da", "mantenha", "avfart", "p[åa]fart",
        "h[åa]ll", "frak[øo]rsel", "tilk[øo]rsel", #"liittym\p{L}*"#, "pidä", "výjezd", "sjezd", "zjazd", "zjedź",
        "wjedź", "trzymaj", "kijárat", "ieșire", "izlaz", "съезд", "выезд", "держитесь", #"çıkış\p{L}*"#,
    ], inWords: ["出口", "入口", "匝道", "ランプ", "출구", "나들목"])

    // Inflected forms count by their stem: motorvejen, moottoritietä, dálnici, autópályára, otoyolu.
    static let motorwayWord = words([
        "(?:stadt)?autobahn(?:kreuz|dreieck|auffahrt|ausfahrt|anschlussstelle|en)?", "schnellstra(?:ß|ss)e",
        "autoroutes?", "voie express", "voie rapide", #"autostr[aă][dz]\p{L}{0,4}"#, "autopistas?", "autov[ií]as?",
        "auto-?estradas?", "autobidea", "(?:auto)?snelweg(?:en)?", "motorways?", "freeways?", "fwy", "mwy",
        "expressways?", "expwy", "expy", "interstate", "turnpike", "tpke", "thruway", "tollway", "toll road", "qew",
        "motorvej(?:en|e)?", "motorv[äe]g(?:en)?", "motorvei(?:en)?", "motorring", #"moottorit\p{L}{0,5}"#,
        #"d[áa]lnic\p{L}{0,2}"#, #"dia[ľl]nic\p{L}{0,2}"#, #"aut[óo]p[áa]ly\p{L}{0,4}"#, #"aut[óo][úu]t\p{L}{0,4}"#,
        #"autocest\p{L}{0,2}"#, #"avtocest\p{L}{0,2}"#, #"autoput\p{L}{0,2}"#, #"аутопут\p{L}{0,2}"#,
        #"автопат\p{L}{0,2}"#, #"автомагистрал\p{L}{0,3}"#, #"автомагістрал\p{L}{0,3}"#, "[мц]?кад", "mkad",
        #"αυτοκινητ[οό]δρ[οό]μ\p{L}{0,3}"#, #"otoyol\p{L}{0,5}"#, #"otoban\p{L}{0,3}"#, #"kiirtee\p{L}{0,3}"#,
        #"automagistral\p{L}{0,3}"#, #"greitkel\p{L}{0,3}"#, #"hra[ðd]braut\p{L}{0,3}"#, "tangenziale",
        "superstrada", "grande raccordo anulare", "raccordo autostradale", "rodoanel", #"(?:jalan|jln?\.)\s+tol"#,
        "lebuhraya", "jalan bebas hambatan",
    ])

    static let motorwayScriptWord = try! NSRegularExpression(pattern: [
        "高速", "自動車道", "首都高", "快速路", "快速公路", "快速道路", "國道", "고속도로", "고속화도로", "มอเตอร์เวย์",
        "ทางหลวงพิเศษ", "ทางพิเศษ", "ทางด่วน", "כביש מהיר", "נתיבי איילון", "طريق سريع", "एक्सप्रेसवे",
    ].joined(separator: "|"))

    static let majorWord = words([
        "(?:autobahn)?zubringer", "highway", "hwy", "pkwy", "parkway", "carretera", "rodovia", #"rod\."#,
        "estrada nacional", "route nationale", "strada statale", "bundesstra(?:ß|ss)e", "шоссе", "шосе",
        "trunk road",
    ])

    // A street named after the motorway: "Rue de l'Autoroute", "Via Autostrada", "An der Autobahn",
    // "Freeway Dr", "Autópálya utca".
    static let streetBefore = try! NSRegularExpression(pattern: #"(?:^|[^\p{L}])(?:"# + [
        "rue", "chemin", "avenue", #"av\."#, "allée", "impasse", "route", "via", "viale", "vicolo", "largo", "calle",
        "c/", "avenida", #"avda\.?"#, "camino", "paseo", "travesía", "rua", "travessa", "ulica", #"ul\."#, "an der",
        "servicio", "serviço",
    ].joined(separator: "|") + #")[\s\p{L}'’.]{0,8}$"#, options: .caseInsensitive)

    static let streetAfter = try! NSRegularExpression(pattern: #"^\s+(?:"# + [
        "dr", "drive", "rd", "road", "st", "street", "ave", "avenue", "blvd", "boulevard", "ln", "lane", "ct",
        "court", "pl", "place", "way", "cir", "circle", "plaza", "pkwy", "parkway", "frontage", "service", "svc",
        "access", "ctr", "center", "centre", "park", "mall", "trail", "ter", "terrace", "loop", "sq", "square",
        "row", "utca", "út", "caddesi", #"cad\."#, "sokak", #"sk\."#, "bulvarı", "улица", #"ул\."#, "straat", "laan",
        "gatan", "vej",
    ].joined(separator: "|") + #")(?![\p{L}])"#, options: .caseInsensitive)

    // Polish "ul. Autostradowa": an adjective, not the motorway.
    static let adjective = try! NSRegularExpression(pattern: #"^(?:autostradow)"#, options: .caseInsensitive)

    /// A word of `pattern` that is not part of a street name.
    static func hasWord(_ pattern: NSRegularExpression, in text: String) -> Bool {
        for match in pattern.allMatches(in: text) {
            guard let range = Range(match.range, in: text) else { continue }
            if streetBefore.found(in: String(text[..<range.lowerBound]))
                || streetAfter.found(in: String(text[range.upperBound...]))
                || adjective.found(in: String(text[range])) {
                continue
            }
            return true
        }
        return false
    }

    static func hasMotorwayWord(in text: String) -> Bool {
        hasWord(motorwayWord, in: text) || motorwayScriptWord.found(in: text)
    }
}

extension NSRegularExpression {
    func allMatches(in text: String) -> [NSTextCheckingResult] {
        matches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    func found(in text: String) -> Bool {
        firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
