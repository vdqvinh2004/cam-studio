import CoreFoundation
import Foundation
import StudioCore
import Testing

// T005/T009 (004-audio-production). The corpus is JSON fixtures plus typed-object cases so both
// strict raw decoding (duplicate keys, truncation, input cap) and semantic validation are pinned.

private enum ScoreFixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Audio/Scores", directoryHint: .isDirectory)

    struct Case: Decodable {
        let file: String
        let valid: Bool
        let reason: String?
        let path: String?
        let description: String
    }

    struct Manifest: Decodable {
        let maxInputBytes: Int
        let maxMIDIBytes: Int
        let minMIDIBytes: Int
        let maxEvents: Int
        let maxSimultaneousNotes: Int
        let minTempo: Int
        let maxTempo: Int
        let minTracks: Int
        let maxTracks: Int
        let minNotesPerTrack: Int
        let maxNotesPerTrack: Int
        let cases: [Case]
    }

    static func manifest() throws -> Manifest {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: root.appending(path: "cases.json")))
    }

    static func data(_ file: String) throws -> Data {
        try Data(contentsOf: root.appending(path: file))
    }

    static func object(_ file: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data(file)) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }

    static func jsonFiles() throws -> Set<String> {
        try Set(FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".json") })
            .subtracting(["cases.json"])
    }
}

private func refusal(_ body: () throws -> Void) -> ScoreDecodeError? {
    do {
        try body()
        return nil
    } catch let error as ScoreDecodeError {
        return error
    } catch {
        return nil
    }
}

private func expectRefusal(reason: ScoreRefusalReason, path: String, _ body: () throws -> Void) {
    let error = refusal(body)
    #expect(error?.reason == reason, "expected \(reason.rawValue) at \(path), got \(String(describing: error))")
    #expect(error?.path == path, "expected path \(path), got \(String(describing: error?.path))")
}

private func schemaNumber(_ value: Any) -> NSNumber? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
          number.doubleValue.isFinite else { return nil }
    return number
}

private func schemaAccepts(_ value: Any, schema: [String: Any]) -> Bool {
    if let options = schema["anyOf"] as? [[String: Any]] {
        return options.contains { schemaAccepts(value, schema: $0) }
    }
    if let allowed = schema["enum"] as? [Any] {
        let matched = allowed.contains { candidate in
            if let expected = candidate as? String, let actual = value as? String { return expected == actual }
            if let expected = schemaNumber(candidate), let actual = schemaNumber(value) {
                return expected.doubleValue == actual.doubleValue
            }
            return false
        }
        if !matched { return false }
    }
    guard let type = schema["type"] as? String else { return true }
    switch type {
    case "object":
        guard let object = value as? [String: Any] else { return false }
        let properties = schema["properties"] as? [String: Any] ?? [:]
        for key in schema["required"] as? [String] ?? [] where object[key] == nil { return false }
        for (key, member) in object {
            if let propertySchema = properties[key] as? [String: Any] {
                guard schemaAccepts(member, schema: propertySchema) else { return false }
            } else if let additional = schema["additionalProperties"] {
                if let allowed = additional as? Bool {
                    guard allowed else { return false }
                } else if let additionalSchema = additional as? [String: Any] {
                    guard schemaAccepts(member, schema: additionalSchema) else { return false }
                } else {
                    return false
                }
            }
        }
        return true
    case "array":
        guard let array = value as? [Any], let itemSchema = schema["items"] as? [String: Any] else {
            return value is [Any] && schema["items"] == nil
        }
        return array.allSatisfy { schemaAccepts($0, schema: itemSchema) }
    case "integer":
        guard let number = schemaNumber(value) else { return false }
        return number.doubleValue.rounded() == number.doubleValue
    case "number":
        return schemaNumber(value) != nil
    case "string":
        return value is String
    case "boolean":
        return value is Bool
    default:
        return false
    }
}

@Suite("Score schema and fixtures (T005/T009)")
struct ScoreSchemaTests {
    @Test("score fixture manifest covers the corpus and closed limits")
    func manifestCoversFixtures() throws {
        let manifest = try ScoreFixtures.manifest()
        let listed = manifest.cases.map(\.file)
        #expect(manifest.cases.count >= 27)
        #expect(manifest.cases.filter(\.valid).count >= 4)
        #expect(manifest.cases.filter { !$0.valid }.count >= 20)
        #expect(Set(listed).count == listed.count)
        #expect(Set(listed) == (try ScoreFixtures.jsonFiles()))
        #expect(manifest.maxInputBytes == ScoreLimits.maxInputBytes)
        #expect(manifest.maxMIDIBytes == ScoreLimits.maxMIDIBytes)
        #expect(manifest.minMIDIBytes == ScoreLimits.minMIDIBytes)
        #expect(manifest.maxEvents == ScoreLimits.maxEvents)
        #expect(manifest.maxSimultaneousNotes == ScoreLimits.maxSimultaneousNotes)
        #expect(manifest.minTempo == ScoreLimits.minTempo)
        #expect(manifest.maxTempo == ScoreLimits.maxTempo)
        #expect(manifest.minTracks == ScoreLimits.minTracks)
        #expect(manifest.maxTracks == ScoreLimits.maxTracks)
        #expect(manifest.minNotesPerTrack == ScoreLimits.minNotesPerTrack)
        #expect(manifest.maxNotesPerTrack == ScoreLimits.maxNotesPerTrack)
        #expect(manifest.minMIDIBytes == 14 && manifest.maxMIDIBytes == 8192)

        let reasons = Set(manifest.cases.compactMap(\.reason).compactMap(ScoreRefusalReason.init(rawValue:)))
        let expected: Set<ScoreRefusalReason> = [
            .unsupportedVersion, .missingKey, .unknownKey, .badType, .badTempo, .badTrackCount,
            .badProgram, .badNoteCount, .tickOutOfRange, .badTickOrder, .overThirtySeconds,
            .badPitch, .badVelocity, .tooManyEvents, .tooManySimultaneousNotes, .overlappingNote,
            .invalidJSON, .duplicateKey, .inputTooLarge, .badNumber,
        ]
        #expect(expected.isSubset(of: reasons))
        #expect(manifest.cases.filter { !$0.valid }.allSatisfy { $0.reason != nil && $0.path != nil })
    }

    @Test("valid fixtures decode, validate and produce bounded canonical MIDI")
    func validFixturesDecodeAndEncode() throws {
        let manifest = try ScoreFixtures.manifest()
        for entry in manifest.cases where entry.valid {
            let data = try ScoreFixtures.data(entry.file)
            let score = try ScoreV1.decode(data)
            #expect(score.version == 1, "\(entry.file)")
            try score.validate()
            let midi = try score.canonicalMIDIBytes()
            #expect(midi.count >= ScoreLimits.minMIDIBytes && midi.count <= ScoreLimits.maxMIDIBytes, "\(entry.file)")
            #expect(midi.prefix(4) == Data("MThd".utf8), "\(entry.file)")
            #expect(midi[8] == 0 && midi[9] == 1, "\(entry.file) format 0")
            #expect(Int(midi[10]) * 256 + Int(midi[11]) == score.tracks.count + 1, "\(entry.file)")
            #expect(midi[12] == 1 && midi[13] == 224, "\(entry.file) 480 ticks/beat")
            #expect(try ScoreV1.decode(data) == score, "\(entry.file) deterministic decode")
        }
    }

    @Test("every single-defect fixture is refused with its exact reason and path")
    func defectFixturesRefused() throws {
        let manifest = try ScoreFixtures.manifest()
        for entry in manifest.cases where !entry.valid {
            let reason = try #require(entry.reason.flatMap(ScoreRefusalReason.init(rawValue:)), "\(entry.file)")
            let path = try #require(entry.path, "\(entry.file)")
            let data = try ScoreFixtures.data(entry.file)
            expectRefusal(reason: reason, path: path) { _ = try ScoreV1.decode(data) }
        }
    }

    @Test("typed ScoreV1 objects are validated with the same closed reasons")
    func typedObjectRefusals() throws {
        let base = try ScoreV1.decode(try ScoreFixtures.data("valid-single-note.json"))
        let note = base.tracks[0].notes[0]
        let track = base.tracks[0]

        expectRefusal(reason: .badTempo, path: "tempo") {
            try ScoreV1(tempo: 39, tracks: base.tracks).validate()
        }
        expectRefusal(reason: .badTempo, path: "tempo") {
            try ScoreV1(tempo: 241, tracks: base.tracks).validate()
        }
        expectRefusal(reason: .badTrackCount, path: "tracks") {
            try ScoreV1(tempo: 120, tracks: []).validate()
        }
        expectRefusal(reason: .badTrackCount, path: "tracks") {
            try ScoreV1(tempo: 120, tracks: Array(repeating: track, count: 5)).validate()
        }
        expectRefusal(reason: .badProgram, path: "tracks[0].program") {
            try ScoreV1(tempo: 120, tracks: [.init(program: 128, notes: [note])]).validate()
        }
        expectRefusal(reason: .badNoteCount, path: "tracks[0].notes") {
            try ScoreV1(tempo: 120, tracks: [.init(program: 0, notes: [])]).validate()
        }
        expectRefusal(reason: .badNoteCount, path: "tracks[0].notes") {
            try ScoreV1(tempo: 240, tracks: [.init(program: 0,
                notes: (0..<256).map { .init(startTick: $0 * 100, endTick: $0 * 100 + 50, pitch: 60, velocity: 90) })]).validate()
        }
        expectRefusal(reason: .tooManyEvents, path: "tracks") {
            let first = (0..<129).map { ScoreV1.Note(startTick: $0 * 200, endTick: $0 * 200 + 100, pitch: 60, velocity: 90) }
            let second = (0..<127).map { ScoreV1.Note(startTick: $0 * 200, endTick: $0 * 200 + 100, pitch: 64, velocity: 90) }
            try ScoreV1(tempo: 240, tracks: [.init(program: 0, notes: first), .init(program: 32, notes: second)]).validate()
        }
        expectRefusal(reason: .tooManySimultaneousNotes, path: "tracks") {
            let first = (0..<9).map { ScoreV1.Note(startTick: 0, endTick: 480, pitch: 48 + $0, velocity: 90) }
            let second = (0..<8).map { ScoreV1.Note(startTick: 0, endTick: 480, pitch: 48 + $0, velocity: 90) }
            try ScoreV1(tempo: 120, tracks: [.init(program: 0, notes: first), .init(program: 32, notes: second)]).validate()
        }
        expectRefusal(reason: .tickOutOfRange, path: "tracks[0].notes[0].startTick") {
            try ScoreV1(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: -1, endTick: 480, pitch: 60, velocity: 90)])]).validate()
        }
        expectRefusal(reason: .badTickOrder, path: "tracks[0].notes[0].endTick") {
            try ScoreV1(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: 100, endTick: 100, pitch: 60, velocity: 90)])]).validate()
        }
        expectRefusal(reason: .overThirtySeconds, path: "tracks[0].notes[0].endTick") {
            try ScoreV1(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: 0, endTick: 28_801, pitch: 60, velocity: 90)])]).validate()
        }
        expectRefusal(reason: .badPitch, path: "tracks[0].notes[0].pitch") {
            try ScoreV1(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: 0, endTick: 480, pitch: 128, velocity: 90)])]).validate()
        }
        expectRefusal(reason: .badVelocity, path: "tracks[0].notes[0].velocity") {
            try ScoreV1(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: 0, endTick: 480, pitch: 60, velocity: 0)])]).validate()
        }
        expectRefusal(reason: .overlappingNote, path: "tracks[0].notes[1]") {
            try ScoreV1(tempo: 120, tracks: [.init(program: 0, notes: [
                .init(startTick: 0, endTick: 480, pitch: 60, velocity: 90),
                .init(startTick: 240, endTick: 720, pitch: 60, velocity: 90),
            ])]).validate()
        }
    }

    @Test("canonical MIDI keeps the exact contract example encoding")
    func canonicalMIDIExample() throws {
        let score = try ScoreV1.decode(try ScoreFixtures.data("valid-single-note.json"))
        let midi = try score.canonicalMIDIBytes()
        let expected = Data([
            0x4d, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x01, 0x00, 0x02, 0x01, 0xe0,
            0x4d, 0x54, 0x72, 0x6b, 0x00, 0x00, 0x00, 0x0b,
            0x00, 0xff, 0x51, 0x03, 0x07, 0xa1, 0x20,
            0x00, 0xff, 0x2f, 0x00,
            0x4d, 0x54, 0x72, 0x6b, 0x00, 0x00, 0x00, 0x10,
            0x00, 0xc0, 0x00,
            0x00, 0x90, 0x3c, 0x60,
            0x8f, 0x00, 0x80, 0x3c, 0x00,
            0x00, 0xff, 0x2f, 0x00,
        ])
        #expect(midi == expected)
        #expect(midi.count >= ScoreLimits.minMIDIBytes && midi.count <= ScoreLimits.maxMIDIBytes)
    }

    @Test("JSON schema accepts valid fixtures and refuses outside the closed shape")
    func schemaClosedShape() throws {
        let schema = ScoreSchema.jsonSchema
        #expect(JSONSerialization.isValidJSONObject(schema))
        let bytes = try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
        let transported = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let manifest = try ScoreFixtures.manifest()
        for entry in manifest.cases where entry.valid {
            let object = try ScoreFixtures.object(entry.file)
            #expect(schemaAccepts(object, schema: transported), "\(entry.file) refused by schema")
        }
        var base = try ScoreFixtures.object("valid-single-note.json")
        base["extra"] = true
        #expect(!schemaAccepts(base, schema: transported))
        var tracks = try #require(base["tracks"] as? [[String: Any]])
        var track = tracks[0]
        var notes = try #require(track["notes"] as? [[String: Any]])
        var note = notes[0]
        note["extra"] = 1
        notes[0] = note
        track["notes"] = notes
        tracks[0] = track
        base["tracks"] = tracks
        #expect(!schemaAccepts(base, schema: transported))
        var badVersion = try ScoreFixtures.object("valid-single-note.json")
        badVersion["version"] = 2
        #expect(!schemaAccepts(badVersion, schema: transported))
        var wrongType = try ScoreFixtures.object("valid-single-note.json")
        wrongType["tempo"] = "120"
        #expect(!schemaAccepts(wrongType, schema: transported))
    }

    @Test("stdin schema text states every semantic bound absent from JSON Schema")
    func schemaTextStatesBounds() {
        let text = ScoreSchema.specText
        for phrase in [
            "version=1", "tempo 40..240 BPM", "1..4 tracks", "program 0..127", "1..255 notes",
            "startTick >= 0", "endTick > startTick", "endTick <= maxTick", "pitch 0..127",
            "velocity 1..127", "<=512 events", "<=16 simultaneous", "<=8192 bytes", "30 s",
            "no duplicate keys", "no prose", "no code fence", "no extra keys",
        ] {
            #expect(text.contains(phrase), "schema text missing \(phrase)")
        }
    }
}
