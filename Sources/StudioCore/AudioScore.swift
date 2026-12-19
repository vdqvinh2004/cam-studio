import Foundation

/// Closed refusal reasons for provider score decoding and validation (004 FR-007).
public enum ScoreRefusalReason: String, Codable, CaseIterable, Sendable {
    case invalidJSON, duplicateKey, inputTooLarge, unknownKey, missingKey, badType, badNumber
    case unsupportedVersion, badTempo, badTrackCount, badProgram, badNoteCount
    case tooManyEvents, badTickOrder, tickOutOfRange, overThirtySeconds
    case badPitch, badVelocity, overlappingNote, tooManySimultaneousNotes, scoreTooLarge
}

/// A strict score refusal with its JSON field path (for example `tracks[0].notes[1].endTick`).
public struct ScoreDecodeError: Error, Equatable, Sendable, CustomStringConvertible {
    public let reason: ScoreRefusalReason
    public let path: String
    public let detail: String

    public init(reason: ScoreRefusalReason, path: String, detail: String = "") {
        self.reason = reason
        self.path = path
        self.detail = detail
    }

    public var description: String {
        detail.isEmpty ? "\(reason.rawValue) at \(path)" : "\(reason.rawValue) at \(path): \(detail)"
    }
}

public enum ScoreLimits {
    public static let supportedVersion = 1
    public static let ticksPerBeat = 480
    public static let minTempo = 40
    public static let maxTempo = 240
    public static let minTracks = 1
    public static let maxTracks = 4
    public static let minNotesPerTrack = 1
    public static let maxNotesPerTrack = 255
    public static let maxEvents = 512
    public static let maxSimultaneousNotes = 16
    public static let cutSeconds = 30
    public static let minMIDIBytes = 14
    public static let maxMIDIBytes = 8_192
    public static let maxInputBytes = 64 * 1024
    public static let maxJSONDepth = 32
}

/// Bounded provider score data (contracts/score-and-sfx.md, data-model.md).
public struct ScoreV1: Equatable, Sendable {
    public struct Note: Equatable, Sendable {
        public let startTick: Int
        public let endTick: Int
        public let pitch: Int
        public let velocity: Int

        public init(startTick: Int, endTick: Int, pitch: Int, velocity: Int) {
            self.startTick = startTick
            self.endTick = endTick
            self.pitch = pitch
            self.velocity = velocity
        }
    }

    public struct Track: Equatable, Sendable {
        public let program: Int
        public let notes: [Note]

        public init(program: Int, notes: [Note]) {
            self.program = program
            self.notes = notes
        }
    }

    public let version: Int
    public let tempo: Int
    public let tracks: [Track]

    public init(version: Int = ScoreLimits.supportedVersion, tempo: Int, tracks: [Track]) {
        self.version = version
        self.tempo = tempo
        self.tracks = tracks
    }

    /// Largest tick that fits in the 30 s cut at `tempo`, matching ReviewScore's integer arithmetic.
    public static func maximumTick(tempo: Int) -> Int {
        guard tempo > 0 else { return 0 }
        let beatMicroseconds = (60_000_000 + tempo / 2) / tempo
        return 30_000_000 * ScoreLimits.ticksPerBeat / beatMicroseconds
    }

    /// Strict decode of one closed ScoreV1 JSON object; validates all bounds before returning.
    public static func decode(_ data: Data) throws -> ScoreV1 {
        let value = try ScoreJSONParser.parse(data)
        let score = try build(from: value)
        try score.validate()
        return score
    }

    public init(data: Data) throws {
        self = try Self.decode(data)
    }

    /// Validate typed score values (used by adapters after structured decode and by object tests).
    public func validate() throws {
        let checked = try checkedEvents()
        try checkMIDISize(encodeMIDI(checked.events, beatMicroseconds: checked.beatMicroseconds))
    }

    /// One canonical MIDI encoding for this score (MThd format 0, 480 PPQ, tempo + one track per channel).
    public func canonicalMIDIBytes() throws -> Data {
        let checked = try checkedEvents()
        let bytes = encodeMIDI(checked.events, beatMicroseconds: checked.beatMicroseconds)
        try checkMIDISize(bytes)
        return bytes
    }

    private struct MIDIEvent {
        let tick: Int
        let channel: Int
        let pitch: UInt8
        let velocity: UInt8
    }

    private func checkedEvents() throws -> (events: [MIDIEvent], beatMicroseconds: Int) {
        guard version == ScoreLimits.supportedVersion else {
            throw ScoreDecodeError(reason: .unsupportedVersion, path: "version")
        }
        guard (ScoreLimits.minTempo...ScoreLimits.maxTempo).contains(tempo) else {
            throw ScoreDecodeError(reason: .badTempo, path: "tempo")
        }
        guard (ScoreLimits.minTracks...ScoreLimits.maxTracks).contains(tracks.count) else {
            throw ScoreDecodeError(reason: .badTrackCount, path: "tracks")
        }
        let maxTick = Self.maximumTick(tempo: tempo)
        var totalEvents = 0
        for (trackIndex, track) in tracks.enumerated() {
            let trackPath = "tracks[\(trackIndex)]"
            guard (0...127).contains(track.program) else {
                throw ScoreDecodeError(reason: .badProgram, path: "\(trackPath).program")
            }
            guard (ScoreLimits.minNotesPerTrack...ScoreLimits.maxNotesPerTrack).contains(track.notes.count) else {
                throw ScoreDecodeError(reason: .badNoteCount, path: "\(trackPath).notes")
            }
            totalEvents += track.notes.count * 2 + 1
            for (noteIndex, note) in track.notes.enumerated() {
                let path = "\(trackPath).notes[\(noteIndex)]"
                guard note.startTick >= 0 else {
                    throw ScoreDecodeError(reason: .tickOutOfRange, path: "\(path).startTick")
                }
                guard note.endTick > note.startTick else {
                    throw ScoreDecodeError(reason: .badTickOrder, path: "\(path).endTick")
                }
                guard note.endTick <= maxTick else {
                    throw ScoreDecodeError(reason: .overThirtySeconds, path: "\(path).endTick")
                }
                guard (0...127).contains(note.pitch) else {
                    throw ScoreDecodeError(reason: .badPitch, path: "\(path).pitch")
                }
                guard (1...127).contains(note.velocity) else {
                    throw ScoreDecodeError(reason: .badVelocity, path: "\(path).velocity")
                }
            }
            // Same channel+pitch notes may touch end-to-start but must not overlap while active.
            var activeEnd: [Int: Int] = [:]
            let ordered = track.notes.enumerated().sorted { lhs, rhs in
                (lhs.element.startTick, lhs.offset) < (rhs.element.startTick, rhs.offset)
            }
            for (originalIndex, note) in ordered {
                if let end = activeEnd[note.pitch], note.startTick < end {
                    throw ScoreDecodeError(reason: .overlappingNote, path: "\(trackPath).notes[\(originalIndex)]")
                }
                activeEnd[note.pitch] = note.endTick
            }
        }
        guard totalEvents <= ScoreLimits.maxEvents else {
            throw ScoreDecodeError(reason: .tooManyEvents, path: "tracks")
        }

        let beatMicroseconds = (60_000_000 + tempo / 2) / tempo
        var events: [MIDIEvent] = []
        events.reserveCapacity(totalEvents - tracks.count)
        for (channel, track) in tracks.enumerated() {
            for note in track.notes {
                events.append(.init(tick: note.startTick, channel: channel, pitch: UInt8(note.pitch),
                                    velocity: UInt8(note.velocity)))
                events.append(.init(tick: note.endTick, channel: channel, pitch: UInt8(note.pitch), velocity: 0))
            }
        }
        events.sort { a, b in
            (a.tick, a.velocity != 0 ? 1 : 0, a.channel, a.pitch) < (b.tick, b.velocity != 0 ? 1 : 0, b.channel, b.pitch)
        }
        var active: Set<Int> = []
        for event in events {
            let key = event.channel * 128 + Int(event.pitch)
            if event.velocity == 0 {
                guard active.remove(key) != nil else {
                    throw ScoreDecodeError(reason: .overlappingNote, path: "tracks")
                }
            } else {
                guard active.insert(key).inserted else {
                    throw ScoreDecodeError(reason: .overlappingNote, path: "tracks")
                }
                guard active.count <= ScoreLimits.maxSimultaneousNotes else {
                    throw ScoreDecodeError(reason: .tooManySimultaneousNotes, path: "tracks")
                }
            }
        }
        return (events, beatMicroseconds)
    }

    private func encodeMIDI(_ events: [MIDIEvent], beatMicroseconds: Int) -> Data {
        var bytes = Data([0x4d, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 1, 0,
                          UInt8(tracks.count + 1), 1, 224])
        func addTrack(_ contents: [UInt8]) {
            bytes.append(contentsOf: [0x4d, 0x54, 0x72, 0x6b,
                                      0, 0, UInt8((contents.count + 4) >> 8),
                                      UInt8(truncatingIfNeeded: contents.count + 4)])
            bytes.append(contentsOf: contents)
            bytes.append(contentsOf: [0, 0xff, 0x2f, 0])
        }
        addTrack([0, 0xff, 0x51, 3, UInt8(beatMicroseconds >> 16),
                  UInt8(truncatingIfNeeded: beatMicroseconds >> 8),
                  UInt8(truncatingIfNeeded: beatMicroseconds)])
        for (channel, track) in tracks.enumerated() {
            var body: [UInt8] = [0, 0xc0 | UInt8(channel), UInt8(track.program)]
            var previous = 0
            for event in events where event.channel == channel {
                var delta = event.tick - previous
                var variable = [UInt8(delta & 127)]
                delta >>= 7
                while delta > 0 {
                    variable.append(UInt8(delta & 127) | 128)
                    delta >>= 7
                }
                body.append(contentsOf: variable.reversed())
                body.append(contentsOf: [(event.velocity == 0 ? 0x80 : 0x90) | UInt8(channel),
                                         event.pitch, event.velocity])
                previous = event.tick
            }
            addTrack(body)
        }
        return bytes
    }

    private func checkMIDISize(_ bytes: Data) throws {
        guard (ScoreLimits.minMIDIBytes...ScoreLimits.maxMIDIBytes).contains(bytes.count) else {
            throw ScoreDecodeError(reason: .scoreTooLarge, path: "",
                                   detail: "canonical MIDI is \(bytes.count) bytes")
        }
    }

    // MARK: Strict closed-schema builder

    private static let topKeys: Set<String> = ["version", "tempo", "tracks"]
    private static let trackKeys: Set<String> = ["program", "notes"]
    private static let noteKeys: Set<String> = ["startTick", "endTick", "pitch", "velocity"]

    private static func build(from value: ScoreJSONValue) throws -> ScoreV1 {
        guard case let .object(top) = value else {
            throw ScoreDecodeError(reason: .badType, path: "", detail: "expected score object")
        }
        try checkKeys(top, allowed: topKeys, path: "")
        for key in ["version", "tempo", "tracks"] where top[key] == nil {
            throw ScoreDecodeError(reason: .missingKey, path: key)
        }
        let version = try integerField(top, key: "version", path: "")
        guard version == ScoreLimits.supportedVersion else {
            throw ScoreDecodeError(reason: .unsupportedVersion, path: "version")
        }
        let tempo = try integerField(top, key: "tempo", path: "")
        let trackValues = try array(top["tracks"]!, path: "tracks")
        guard (ScoreLimits.minTracks...ScoreLimits.maxTracks).contains(trackValues.count) else {
            throw ScoreDecodeError(reason: .badTrackCount, path: "tracks")
        }
        var tracks: [Track] = []
        for (trackIndex, item) in trackValues.enumerated() {
            let trackPath = "tracks[\(trackIndex)]"
            guard case let .object(fields) = item else {
                throw ScoreDecodeError(reason: .badType, path: trackPath)
            }
            try checkKeys(fields, allowed: trackKeys, path: trackPath)
            for key in ["program", "notes"] where fields[key] == nil {
                throw ScoreDecodeError(reason: .missingKey, path: "\(trackPath).\(key)")
            }
            let program = try integerField(fields, key: "program", path: trackPath)
            let noteValues = try array(fields["notes"]!, path: "\(trackPath).notes")
            guard (ScoreLimits.minNotesPerTrack...ScoreLimits.maxNotesPerTrack).contains(noteValues.count) else {
                throw ScoreDecodeError(reason: .badNoteCount, path: "\(trackPath).notes")
            }
            var notes: [Note] = []
            for (noteIndex, noteValue) in noteValues.enumerated() {
                let notePath = "\(trackPath).notes[\(noteIndex)]"
                guard case let .object(noteFields) = noteValue else {
                    throw ScoreDecodeError(reason: .badType, path: notePath)
                }
                try checkKeys(noteFields, allowed: noteKeys, path: notePath)
                for key in ["startTick", "endTick", "pitch", "velocity"] where noteFields[key] == nil {
                    throw ScoreDecodeError(reason: .missingKey, path: "\(notePath).\(key)")
                }
                notes.append(Note(
                    startTick: try integerField(noteFields, key: "startTick", path: notePath),
                    endTick: try integerField(noteFields, key: "endTick", path: notePath),
                    pitch: try integerField(noteFields, key: "pitch", path: notePath),
                    velocity: try integerField(noteFields, key: "velocity", path: notePath)
                ))
            }
            tracks.append(Track(program: program, notes: notes))
        }
        return ScoreV1(version: version, tempo: tempo, tracks: tracks)
    }

    private static func checkKeys(_ fields: [String: ScoreJSONValue], allowed: Set<String>, path: String) throws {
        for key in fields.keys.sorted() where !allowed.contains(key) {
            let childPath = path.isEmpty ? key : "\(path).\(key)"
            throw ScoreDecodeError(reason: .unknownKey, path: childPath)
        }
    }

    private static func array(_ value: ScoreJSONValue, path: String) throws -> [ScoreJSONValue] {
        guard case let .array(items) = value else {
            throw ScoreDecodeError(reason: .badType, path: path, detail: "expected array")
        }
        return items
    }

    private static func integerField(_ fields: [String: ScoreJSONValue], key: String, path: String) throws -> Int {
        let childPath = path.isEmpty ? key : "\(path).\(key)"
        guard let value = fields[key] else {
            throw ScoreDecodeError(reason: .missingKey, path: childPath)
        }
        guard case let .integer(number) = value else {
            throw ScoreDecodeError(reason: .badType, path: childPath, detail: "expected integer")
        }
        return number
    }
}

// MARK: - Strict JSON parser

private enum ScoreJSONValue: Equatable, Sendable {
    case null, bool(Bool), integer(Int), number(Double), string(String)
    case array([ScoreJSONValue]), object([String: ScoreJSONValue])
}

private struct ScoreJSONParser {
    private let bytes: [UInt8]
    private var index = 0

    static func parse(_ data: Data) throws -> ScoreJSONValue {
        guard data.count <= ScoreLimits.maxInputBytes else {
            throw ScoreDecodeError(reason: .inputTooLarge, path: "", detail: "JSON exceeds \(ScoreLimits.maxInputBytes) bytes")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "JSON is not UTF-8")
        }
        var parser = ScoreJSONParser(bytes: Array(text.utf8))
        parser.skipWhitespace()
        let value = try parser.parseValue(path: "", depth: 0)
        parser.skipWhitespace()
        guard parser.index == parser.bytes.count else {
            throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "trailing JSON content")
        }
        return value
    }

    private mutating func skipWhitespace() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
    }

    private mutating func parseValue(path: String, depth: Int) throws -> ScoreJSONValue {
        guard depth <= ScoreLimits.maxJSONDepth else {
            throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "JSON nesting limit exceeded")
        }
        skipWhitespace()
        guard index < bytes.count else {
            throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "unexpected end of JSON")
        }
        switch bytes[index] {
        case 0x7B: return try parseObject(path: path, depth: depth)
        case 0x5B: return try parseArray(path: path, depth: depth)
        case 0x22: return .string(try parseString())
        case 0x74: try expectLiteral("true"); return .bool(true)
        case 0x66: try expectLiteral("false"); return .bool(false)
        case 0x6E: try expectLiteral("null"); return .null
        default: return try parseNumber(path: path)
        }
    }

    private mutating func expectLiteral(_ literal: String) throws {
        let expected = Array(literal.utf8)
        guard index + expected.count <= bytes.count,
              Array(bytes[index..<(index + expected.count)]) == expected else {
            throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "invalid JSON literal")
        }
        index += expected.count
    }

    private mutating func parseObject(path: String, depth: Int) throws -> ScoreJSONValue {
        index += 1
        var result: [String: ScoreJSONValue] = [:]
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x7D {
            index += 1
            return .object(result)
        }
        while true {
            skipWhitespace()
            guard index < bytes.count, bytes[index] == 0x22 else {
                throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "object key is not a string")
            }
            let key = try parseString()
            skipWhitespace()
            guard index < bytes.count, bytes[index] == 0x3A else {
                throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "missing colon")
            }
            index += 1
            let childPath = path.isEmpty ? key : "\(path).\(key)"
            guard result[key] == nil else {
                throw ScoreDecodeError(reason: .duplicateKey, path: childPath)
            }
            result[key] = try parseValue(path: childPath, depth: depth + 1)
            skipWhitespace()
            guard index < bytes.count else {
                throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "unterminated object")
            }
            if bytes[index] == 0x2C { index += 1; continue }
            if bytes[index] == 0x7D { index += 1; return .object(result) }
            throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "invalid object separator")
        }
    }

    private mutating func parseArray(path: String, depth: Int) throws -> ScoreJSONValue {
        index += 1
        var result: [ScoreJSONValue] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x5D {
            index += 1
            return .array(result)
        }
        while true {
            let childPath = "\(path)[\(result.count)]"
            result.append(try parseValue(path: childPath, depth: depth + 1))
            skipWhitespace()
            guard index < bytes.count else {
                throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "unterminated array")
            }
            if bytes[index] == 0x2C { index += 1; continue }
            if bytes[index] == 0x5D { index += 1; return .array(result) }
            throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "invalid array separator")
        }
    }

    private mutating func parseString() throws -> String {
        guard index < bytes.count, bytes[index] == 0x22 else {
            throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "expected string")
        }
        index += 1
        var output: [UInt8] = []
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x22 {
                index += 1
                guard let text = String(bytes: output, encoding: .utf8) else {
                    throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "invalid UTF-8 string")
                }
                return text
            }
            if byte < 0x20 {
                throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "control character in string")
            }
            if byte != 0x5C {
                output.append(byte)
                index += 1
                continue
            }
            index += 1
            guard index < bytes.count else {
                throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "unterminated escape")
            }
            let escaped = bytes[index]
            index += 1
            switch escaped {
            case 0x22: output.append(0x22)
            case 0x5C: output.append(0x5C)
            case 0x2F: output.append(0x2F)
            case 0x62: output.append(0x08)
            case 0x66: output.append(0x0C)
            case 0x6E: output.append(0x0A)
            case 0x72: output.append(0x0D)
            case 0x74: output.append(0x09)
            case 0x75:
                let first = try parseHex4()
                var scalarValue = first
                if (0xD800...0xDBFF).contains(first) {
                    guard index + 1 < bytes.count, bytes[index] == 0x5C, bytes[index + 1] == 0x75 else {
                        throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "lone high surrogate")
                    }
                    index += 2
                    let second = try parseHex4()
                    guard (0xDC00...0xDFFF).contains(second) else {
                        throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "invalid low surrogate")
                    }
                    scalarValue = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
                } else if (0xDC00...0xDFFF).contains(first) {
                    throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "lone low surrogate")
                }
                guard let scalar = UnicodeScalar(scalarValue) else {
                    throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "invalid unicode scalar")
                }
                output.append(contentsOf: String(scalar).utf8)
            default:
                throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "invalid escape")
            }
        }
        throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "unterminated string")
    }

    private mutating func parseHex4() throws -> UInt32 {
        guard index + 4 <= bytes.count else {
            throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "short unicode escape")
        }
        var value: UInt32 = 0
        for _ in 0..<4 {
            let byte = bytes[index]
            index += 1
            let digit: UInt32
            switch byte {
            case 0x30...0x39: digit = UInt32(byte - 0x30)
            case 0x41...0x46: digit = UInt32(byte - 0x41 + 10)
            case 0x61...0x66: digit = UInt32(byte - 0x61 + 10)
            default:
                throw ScoreDecodeError(reason: .invalidJSON, path: "", detail: "bad unicode escape")
            }
            value = value * 16 + digit
        }
        return value
    }

    private mutating func parseNumber(path: String) throws -> ScoreJSONValue {
        let start = index
        if bytes[index] == 0x2D { index += 1 }
        guard index < bytes.count, (0x30...0x39).contains(bytes[index]) else {
            throw ScoreDecodeError(reason: .badNumber, path: path, detail: "invalid number")
        }
        if bytes[index] == 0x30 {
            index += 1
            if index < bytes.count, (0x30...0x39).contains(bytes[index]) {
                throw ScoreDecodeError(reason: .badNumber, path: path, detail: "leading zero")
            }
        } else {
            while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] == 0x2E {
            index += 1
            guard index < bytes.count, (0x30...0x39).contains(bytes[index]) else {
                throw ScoreDecodeError(reason: .badNumber, path: path, detail: "invalid fraction")
            }
            while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
            index += 1
            if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
            guard index < bytes.count, (0x30...0x39).contains(bytes[index]) else {
                throw ScoreDecodeError(reason: .badNumber, path: path, detail: "invalid exponent")
            }
            while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
        }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        if let integer = Int(text) { return .integer(integer) }
        guard let value = Double(text), value.isFinite else {
            throw ScoreDecodeError(reason: .badNumber, path: path, detail: "non-finite or invalid number")
        }
        return .number(value)
    }
}
