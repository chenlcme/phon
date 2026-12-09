import PhonCore
import Testing

@Suite("Equalizer APO imports")
struct AutoEQParserTests {
    @Test("Parses the Bose QC45 design sample")
    func boseQC45() throws {
        let profile = try AutoEQParser.parse("""
            Preamp: -6.2 dB
            Filter 1: ON LSC Fc 105 Hz Gain 1.8 dB Q 0.70
            Filter 2: ON PK Fc 210 Hz Gain -2.1 dB Q 1.15
            Filter 3: ON PK Fc 3200 Hz Gain 3.4 dB Q 1.80
            Filter 4: ON PK Fc 6100 Hz Gain -4.8 dB Q 3.20
            Filter 5: ON HSC Fc 10000 Hz Gain -1.9 dB Q 0.70
            """)
        #expect(profile.preampDB == -6.2)
        #expect(profile.filters.count == 5)
        #expect(profile.filters.first == ParametricFilter(type: .lowShelf, frequency: 105, gain: 1.8, q: 0.7))
        #expect(profile.filters.last?.type == .highShelf)
        #expect(profile.filters[3].gain == -4.8)
    }

    @Test("Recognizes APO filter types and shelf aliases", arguments: [
        ("PK", ParametricFilterType.peaking),
        ("LSC", .lowShelf), ("LS", .lowShelf), ("LSQ", .lowShelf),
        ("HSC", .highShelf), ("HS", .highShelf), ("HSQ", .highShelf),
    ])
    func filterTypes(alias: String, type: ParametricFilterType) throws {
        let profile = try AutoEQParser.parse("filter: on \(alias) Fc 125.5 Hz Gain +2.0 dB Q .7")
        #expect(profile.filters == [ParametricFilter(type: type, frequency: 125.5, gain: 2, q: 0.7)])
    }

    @Test("Ignores BOM, comments, blank lines and disabled filters")
    func ignoredLines() throws {
        let profile = try AutoEQParser.parse("\u{FEFF}Preamp: -3 dB\r\n" + """
            # Filter 1: ON PK Fc 1000 Hz Gain 10 dB Q 1
            Filter 2: OFF PK Fc 1000 Hz Gain 10 dB Q 1

            Filter 3: ON PK Fc 2000 Hz Gain 2 dB Q 1 # inline comment
            """)
        #expect(profile.preampDB == -3)
        #expect(profile.filters.map(\.frequency) == [2000])
    }

    @Test("Rejects invalid filter ranges and keeps valid boundaries")
    func invalidRanges() throws {
        let profile = try AutoEQParser.parse("""
            Filter 1: ON PK Fc 19.9 Hz Gain 2 dB Q 1
            Filter 2: ON PK Fc 20001 Hz Gain 2 dB Q 1
            Filter 3: ON PK Fc 105 Hz Gain -24.1 dB Q 1
            Filter 4: ON PK Fc 105 Hz Gain 24.1 dB Q 1
            Filter 5: ON PK Fc 105 Hz Gain 2 dB Q .09
            Filter 6: ON PK Fc 105 Hz Gain 2 dB Q 20.1
            Filter 7: ON PK Fc 20 Hz Gain -24 dB Q .1
            Filter 8: ON PK Fc 20000 Hz Gain 24 dB Q 20
            """)
        #expect(profile.filters.count == 2)
        #expect(profile.filters.map(\.frequency) == [20, 20000])
    }

    @Test("Derives a 0.5 dB margin from the combined boost")
    func automaticPreamp() throws {
        let profile = try AutoEQParser.parse("""
            Filter 1: ON PK Fc 980 Hz Gain 4 dB Q 1
            Filter 2: ON PK Fc 980 Hz Gain 3 dB Q 2
            """)
        #expect(abs(profile.preampDB + 7.5) < 0.001)
        let cut = try AutoEQParser.parse("Filter: ON PK Fc 5000 Hz Gain -12 dB Q .1")
        #expect(cut.preampDB <= 0)
    }

    @Test("Produces a typed error with no usable filters", arguments: [
        "", "# no filters", "Preamp: -4 dB", "Filter: OFF PK Fc 200 Hz Gain 2 dB Q 1",
        "Filter: ON PK Fc 200 Hz Gain 2 dB Q 0",
    ])
    func missingFilters(source: String) {
        #expect(throws: AutoEQParseError.noValidFilters) { try AutoEQParser.parse(source) }
    }
}
