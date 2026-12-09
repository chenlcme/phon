import Foundation

public enum AutoEQParseError: Error, Equatable, Sendable {
    case noValidFilters
}

public enum AutoEQParser {
    public struct Result: Equatable, Sendable {
        public let preampDB: Double
        public let filters: [ParametricFilter]
    }

    public static func parse(_ text: String) throws -> Result {
        let number = #"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)"#
        let preampPattern = try Regex(#"(?i)^Preamp\s*:\s*("# + number + #")\s*dB$"#)
        let filterPattern = try Regex(#"(?i)^Filter(?:\s+[0-9]+)?\s*:\s*ON\s+(PK|LSC|LS|LSQ|HSC|HS|HSQ)\s+Fc\s+("#
                                      + number + #")\s*Hz\s+Gain\s+("#
                                      + number + #")\s*dB\s+Q\s+("# + number + #")$"#)
        var preamp: Double?
        var filters: [ParametricFilter] = []

        for raw in text.split(whereSeparator: \.isNewline) {
            let uncommented = raw.prefix(while: { $0 != "#" })
            let line = uncommented.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
            if let match = line.wholeMatch(of: preampPattern),
               let value = match[1].substring.flatMap({ Double($0) }), value.isFinite {
                preamp = value
            } else if let match = line.wholeMatch(of: filterPattern),
                      let frequency = match[2].substring.flatMap({ Double($0) }), (20...20000).contains(frequency),
                      let gain = match[3].substring.flatMap({ Double($0) }), (-24...24).contains(gain),
                      let q = match[4].substring.flatMap({ Double($0) }), (0.1...20).contains(q) {
                let type: ParametricFilterType = switch match[1].substring?.uppercased() {
                case "LS", "LSC", "LSQ": .lowShelf
                case "HS", "HSC", "HSQ": .highShelf
                default: .peaking
                }
                filters.append(.init(type: type, frequency: frequency, gain: gain, q: q))
            }
        }
        guard !filters.isEmpty else { throw AutoEQParseError.noValidFilters }
        if let preamp { return Result(preampDB: preamp, filters: filters) }
        let frequencies = BiquadMath.logarithmicFrequencies(count: 4096) + filters.map(\.frequency)
        let peak = BiquadMath.combinedResponseDB(filters: filters, frequencies: frequencies).max() ?? 0
        return Result(preampDB: min(0, -(peak + 0.5)), filters: filters)
    }
}
