import Foundation
import StudioCore
import Testing
@testable import StudioMedia

// T008 (004-audio-production). The corpus under Fixtures/Audio is synthetic, local and offline: tests
// decode/read only committed fixture files and never download, call a provider/helper or use real user media.

private enum AudioFixtureCorpus {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Audio", directoryHint: .isDirectory)

    static func url(_ relative: String) throws -> URL {
        #expect(!relative.contains("..") && !relative.hasPrefix("/"))
        let url = root.appending(path: relative).standardizedFileURL
        #expect(url.path.hasPrefix(root.standardizedFileURL.path + "/"))
        return url
    }

    static func data(_ relative: String) throws -> Data {
        try Data(contentsOf: try url(relative))
    }

    static func decode<T: Decodable>(_ type: T.Type, _ relative: String) throws -> T {
        try JSONDecoder().decode(type, from: data(relative))
    }

    static func allRegularFiles() throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            return []
        }
        var files: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            #expect(values.isSymbolicLink != true, "\(url.lastPathComponent)")
            if values.isRegularFile == true { files.append(url) }
        }
        return files
    }

    struct Line: Decodable {
        let text: String
        let file: String
        let format: String
        let sampleRate: Int
        let channels: Int
        let frames: Int
        let bytes: Int
        let sha256: String
        let range: [Int]
        let toneHz: Double
    }

    struct Edition: Decodable {
        let language: String
        let totalFrames: Int
        let lines: [Line]
        let expectedSRT: String
    }

    struct RecordingsManifest: Decodable {
        let fixture: String
        let rights: String
        let sampleRate: Int
        let maxBytesPerFile: Int
        let maxTotalFrames: Int
        let minLineFrames: Int
        let editions: [Edition]
    }

    struct Narration: Decodable {
        let file: String
        let format: String
        let sampleRate: Int
        let channels: Int
        let frames: Int
        let bytes: Int
        let sha256: String
    }

    struct ScriptFixture: Decodable {
        let id: String
        let text: String
    }

    struct HelperManifest: Decodable {
        let fixture: String
        let narrationFile: String
        let timingFile: String
        let narration: Narration
        let decodedStereoFrames: Int
        let script: [ScriptFixture]
        let expectedRanges: [[Int]]
        let expectedSRT: String
        let provenance: HelperProvenance
        let maxBytes: Int
        let unqualifiedByDefault: Bool

        struct HelperProvenance: Decodable {
            let origin: String
            let engine: String
            let modelRevision: String
            let preset: String
            let source: String
            let rights: String
        }
    }

    struct SFXEntry: Decodable {
        let id: String
        let tag: String
        let file: String
        let bytes: Int
        let sha256: String
        let licence: String
        let source: String
        let provenance: String
    }

    struct SFXManifest: Decodable {
        let version: Int
        let fixtureOnly: Bool
        let entries: [SFXEntry]
    }

    struct ScoreNote: Decodable {
        let startTick: Int
        let endTick: Int
        let pitch: Int
        let velocity: Int
    }

    struct ScoreTrack: Decodable {
        let program: Int
        let notes: [ScoreNote]
    }

    struct ScoreReply: Decodable {
        let version: Int
        let tempo: Int
        let tracks: [ScoreTrack]
    }

    struct PackExpectations: Decodable {
        let packName: String
        let packSource: String
        let packFileName: String
        let packLicence: String
        let packBytes: Int
        let packSha256: String
        let subsetBytes: Int
        let subsetSha256: String
        let subsetPrograms: [Int]
        let unsupportedSubsetProgram: Int
        let fullBankPrograms: [Int]
        let expectedSampleRate: Int
        let expectedChannels: Int
        let expectedMusicFrames: Int
        let expectedMIDIBytes: Int
        let expectedMIDISha256: String
        let storedReplySha256: String
    }
}

@Suite("Audio media fixture corpus (T008)")
struct AudioFixtureTests {
    @Test("fixture corpus is synthetic, local, regular-file only and free of machine paths or download URLs")
    func corpusIsOfflineSynthetic() throws {
        let files = try AudioFixtureCorpus.allRegularFiles()
        #expect(files.count >= 15)
        let allowedURL = MusicPack.source.absoluteString
        for url in files {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            #expect(values.isRegularFile == true && values.isSymbolicLink != true, "\(url.lastPathComponent)")
            if ["json", "md", "txt"].contains(url.pathExtension) {
                let text = try String(contentsOf: url, encoding: .utf8)
                #expect(!text.contains("/Users/") && !text.contains("file://"), "\(url.lastPathComponent)")
                let scrubbed = text.replacingOccurrences(of: allowedURL, with: "<pinned-music-pack-source>")
                #expect(!scrubbed.contains("http://") && !scrubbed.contains("https://"), "\(url.lastPathComponent)")
            }
        }
    }

    @Test("recording fixtures decode as 48 kHz stereo and match expected Vietnamese and English captions")
    func recordingFixtures() throws {
        let manifest = try AudioFixtureCorpus.decode(AudioFixtureCorpus.RecordingsManifest.self, "recordings/manifest.json")
        #expect(manifest.sampleRate == 48_000)
        #expect(manifest.maxBytesPerFile == 32 * 1024 * 1024)
        #expect(manifest.maxTotalFrames == 1_440_000)
        #expect(manifest.minLineFrames == 48)
        #expect(manifest.editions.map(\.language) == ["en", "vi"])
        #expect(Set(manifest.editions.flatMap(\.lines).map(\.sha256)).count == 4)
        let rights = Asset.Provenance(origin: .userImport, source: "Per-line cleared narration recordings",
                                      rights: "User confirmed rights for this review")
        for (editionIndex, edition) in manifest.editions.enumerated() {
            let language: EditionLanguage = edition.language == "en" ? .en : .vi
            var cumulative = 0
            var script: [ScriptLine] = []
            var measured: [UUID: AudioSampleRange] = [:]
            for (lineIndex, line) in edition.lines.enumerated() {
                let url = try AudioFixtureCorpus.url("recordings/\(line.file)")
                let bytes = try Data(contentsOf: url)
                #expect(bytes.count == line.bytes)
                #expect(Asset.sha256(of: bytes) == line.sha256)
                #expect(line.sampleRate == 48_000 && (1...2).contains(line.channels))
                #expect((line.file.hasSuffix(".wav") ? "wav" : "aiff") == line.format)
                let admitted = try MediaAdmission.importFile(url, kind: .narration, provenance: rights,
                                                             exportUse: .cleared, byteLimit: manifest.maxBytesPerFile)
                #expect(admitted.asset.digest == line.sha256)
                #expect(admitted.asset.format.rawValue == line.format)
                let decoded = try ReviewAudio.decode(admitted)
                #expect(decoded.count == line.frames * 2)
                #expect(decoded.allSatisfy { $0.isFinite })
                #expect(line.range == [cumulative, cumulative + line.frames])
                #expect(line.frames >= manifest.minLineFrames)
                let id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", editionIndex * 10 + lineIndex + 1))!
                script.append(ScriptLine(id: id, text: line.text))
                measured[id] = AudioSampleRange(start: line.range[0], end: line.range[1])
                cumulative += line.frames
            }
            #expect(cumulative == edition.totalFrames && cumulative <= manifest.maxTotalFrames)
            let cues = try ReviewAudio.captions(for: script, measuredRanges: measured)
            let srt = try ReviewExport.srt(for: CutEdition(language: language, script: script, captions: cues))
            #expect(srt == Data(edition.expectedSRT.utf8))
            if language == .vi {
                #expect(script.map(\.text) == ["Xin chào, đây là Bình Sao.", "Cảm ơn bạn đã lắng nghe."])
            }
        }
    }

    @Test("stored helper narration/timing fixture decodes and matches its exact Vietnamese SRT")
    func helperFixture() throws {
        let manifest = try AudioFixtureCorpus.decode(AudioFixtureCorpus.HelperManifest.self, "helper/manifest.json")
        #expect(manifest.fixture == "stored qualified-helper narration output")
        #expect(manifest.unqualifiedByDefault && !VoicePack.runtimeQualified)
        #expect(manifest.provenance.origin == "preset" && manifest.provenance.engine == VoicePack.engine)
        let url = try AudioFixtureCorpus.url("helper/\(manifest.narrationFile)")
        let bytes = try Data(contentsOf: url)
        #expect(bytes.count == manifest.narration.bytes)
        #expect(Asset.sha256(of: bytes) == manifest.narration.sha256)
        let provenance = Asset.Provenance(
            origin: .preset(engine: manifest.provenance.engine, modelRevision: manifest.provenance.modelRevision,
                            preset: manifest.provenance.preset),
            source: manifest.provenance.source, rights: manifest.provenance.rights)
        let admitted = try MediaAdmission.importFile(url, kind: .narration, provenance: provenance,
                                                     exportUse: .cleared, byteLimit: manifest.maxBytes)
        let decoded = try ReviewAudio.decode(admitted)
        #expect(decoded.count == manifest.decodedStereoFrames * 2)
        #expect(decoded.allSatisfy { $0.isFinite })
        #expect(manifest.narration.format == "wav" && manifest.narration.sampleRate == 48_000 && manifest.narration.channels == 1)

        let ranges = try AudioFixtureCorpus.decode([AudioSampleRange].self, "helper/\(manifest.timingFile)")
        #expect(ranges.map { [$0.start, $0.end] } == manifest.expectedRanges)
        #expect(ranges.count == manifest.script.count && ranges.first?.start == 0)
        #expect(ranges.last?.end == manifest.decodedStereoFrames)
        var previousEnd = 0
        for range in ranges {
            #expect(range.start == previousEnd && range.end > range.start)
            previousEnd = range.end
        }
        let script = manifest.script.map { ScriptLine(id: UUID(uuidString: $0.id)!, text: $0.text) }
        let measured = Dictionary(uniqueKeysWithValues: zip(script.map(\.id), ranges))
        let cues = try ReviewAudio.captions(for: script, measuredRanges: measured)
        let srt = try ReviewExport.srt(for: CutEdition(language: .vi, script: script, captions: cues))
        #expect(srt == Data(manifest.expectedSRT.utf8))
    }

    @Test("cleared SFX catalog fixture has four closed tags with valid hashes and decodable clips")
    func sfxFixture() throws {
        let manifest = try AudioFixtureCorpus.decode(AudioFixtureCorpus.SFXManifest.self, "sfx/manifest.json")
        #expect(manifest.version == 1 && manifest.fixtureOnly)
        #expect(manifest.entries.count == 4)
        #expect(Set(manifest.entries.map(\.tag)) == ["transition", "productIntro", "claim", "closing"])
        #expect(Set(manifest.entries.map(\.id)).count == 4)
        let files = Set(try FileManager.default.contentsOfDirectory(atPath: AudioFixtureCorpus.root.appending(path: "sfx").path))
        #expect(files == Set(manifest.entries.map(\.file)).union(["manifest.json"]))
        for entry in manifest.entries {
            #expect(!entry.file.contains("/") && !entry.file.contains(".."))
            #expect(!entry.licence.isEmpty && !entry.source.isEmpty && !entry.provenance.isEmpty)
            let url = try AudioFixtureCorpus.url("sfx/\(entry.file)")
            let bytes = try Data(contentsOf: url)
            #expect(bytes.count == entry.bytes)
            #expect(Asset.sha256(of: bytes) == entry.sha256)
            let provenance = Asset.Provenance(origin: .userImport, source: entry.source, rights: entry.licence)
            let admitted = try MediaAdmission.importFile(url, kind: .effect, provenance: provenance, exportUse: .cleared)
            let decoded = try ReviewAudio.decode(admitted)
            #expect(decoded.count > 0 && decoded.count.isMultiple(of: 2) && decoded.allSatisfy(\.isFinite))
            let frames = decoded.count / 2
            #expect(frames == 12_000 && frames <= 144_000)
            #expect(decoded.count <= 1_440_000 * 2)
        }
    }

    @Test("stored score reply and pack expectations match the pinned vendor-neutral fixture data")
    func scoreAndPackExpectations() throws {
        let reply = try AudioFixtureCorpus.decode(AudioFixtureCorpus.ScoreReply.self, "score/stored-score-reply.json")
        let expectations = try AudioFixtureCorpus.decode(AudioFixtureCorpus.PackExpectations.self, "score/pack-expectations.json")
        let replyBytes = try AudioFixtureCorpus.data("score/stored-score-reply.json")
        #expect(Asset.sha256(of: replyBytes) == expectations.storedReplySha256)
        #expect(reply.version == 1 && (40...240).contains(reply.tempo) && (1...4).contains(reply.tracks.count))
        let score = ReviewScore(tempo: reply.tempo, tracks: reply.tracks.map { track in
            ReviewScore.Track(program: track.program, notes: track.notes.map { note in
                ReviewScore.Note(startTick: note.startTick, endTick: note.endTick, pitch: note.pitch, velocity: note.velocity)
            })
        })
        let midi = try score.midi()
        #expect(midi.bytes.count == expectations.expectedMIDIBytes)
        #expect(midi.asset.digest == expectations.expectedMIDISha256)
        #expect(midi.asset.kind == .score && midi.asset.format == .mid && midi.asset.isExportable)

        #expect(MusicPack.name == expectations.packName)
        #expect(MusicPack.source.absoluteString == expectations.packSource)
        #expect(MusicPack.fileName == expectations.packFileName)
        #expect(MusicPack.bytes == expectations.packBytes && MusicPack.sha256 == expectations.packSha256)
        #expect(MusicPack.subsetBytes == expectations.subsetBytes && MusicPack.subsetSHA256 == expectations.subsetSha256)
        #expect(MusicPack.subsetPrograms == Set(expectations.subsetPrograms))
        #expect(expectations.subsetPrograms == expectations.fullBankPrograms || expectations.fullBankPrograms == [0, 127])
        #expect(!MusicPack.subsetPrograms.contains(expectations.unsupportedSubsetProgram))
        #expect(expectations.expectedSampleRate == ReviewAudio.sampleRate)
        #expect(expectations.expectedChannels == 2 && expectations.expectedMusicFrames == 1_440_000)
    }
}
