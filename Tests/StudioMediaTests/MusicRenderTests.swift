import Foundation
import StudioCore
import Testing
@testable import StudioMedia

// T019 (004-audio-production): score validation, canonical MIDI, verified sampler render, pinned pack
// verification/provenance and no-partial-render checks. All fixtures are synthetic and offline.

private enum MusicRenderFixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appending(path: "Fixtures/Audio/score", directoryHint: .isDirectory)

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
        let expectedMIDIBytes: Int
        let expectedMIDISha256: String
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: root.appending(path: name))
    }

    static func reply() throws -> ScoreReply {
        try JSONDecoder().decode(ScoreReply.self, from: data("stored-score-reply.json"))
    }

    static func expectations() throws -> PackExpectations {
        try JSONDecoder().decode(PackExpectations.self, from: data("pack-expectations.json"))
    }

    static func reviewScore(_ reply: ScoreReply) -> ReviewScore {
        ReviewScore(tempo: reply.tempo, tracks: reply.tracks.map { track in
            ReviewScore.Track(program: track.program, notes: track.notes.map { note in
                ReviewScore.Note(startTick: note.startTick, endTick: note.endTick,
                                 pitch: note.pitch, velocity: note.velocity)
            })
        })
    }
}

@Suite("Music render and pack verification (T019)")
struct MusicRenderTests {
    @Test("stored ScoreV1 reply validates to canonical MIDI matching the fixture digest")
    func scoreValidationToCanonicalMIDI() throws {
        let expectations = try MusicRenderFixtures.expectations()
        let replyData = try MusicRenderFixtures.data("stored-score-reply.json")
        let score = try ScoreV1.decode(replyData)
        try score.validate()
        let review = MusicRenderFixtures.reviewScore(try MusicRenderFixtures.reply())
        let midi = try review.midi()
        #expect(midi.bytes.count == expectations.expectedMIDIBytes)
        #expect(midi.asset.digest == expectations.expectedMIDISha256)
        #expect(Asset.sha256(of: midi.bytes) == expectations.expectedMIDISha256)
        #expect(try score.canonicalMIDIBytes() == midi.bytes)
        #expect(midi.asset.kind == .score && midi.asset.format == .mid && midi.asset.isExportable)
        #expect(midi.asset.exportUse == .cleared)
        #expect(midi.asset.provenance.origin == .rendered(engine: "CamStudio MIDI", revision: "1"))
        #expect(!midi.asset.provenance.source.isEmpty && !midi.asset.provenance.rights.isEmpty)
        #expect(try MediaAdmission.admit(midi.asset, bytes: midi.bytes) == midi)

        let decoded = try ReviewScore.decodeMIDI(midi.bytes)
        #expect(decoded.tempo == review.tempo && decoded.tracks.count == review.tracks.count)
        for (actual, expected) in zip(decoded.tracks, review.tracks) {
            #expect(actual.program == expected.program && actual.notes.count == expected.notes.count)
            #expect(zip(actual.notes, expected.notes).allSatisfy {
                $0.startTick == $1.startTick && $0.endTick == $1.endTick
                    && $0.pitch == $1.pitch && $0.velocity == $1.velocity
            })
        }
        for invalid in [Data(), Data("MThd".utf8), Data(midi.bytes.prefix(midi.bytes.count - 1))] {
            #expect(throws: ReviewScore.Issue.invalidScore) { _ = try ReviewScore.decodeMIDI(invalid) }
        }
    }

    @Test("invalid score values are refused before MIDI or render output exists")
    func invalidScoresProduceNoMIDI() throws {
        let note = ReviewScore.Note(startTick: 0, endTick: 480, pitch: 60, velocity: 96)
        let invalidScores: [ReviewScore] = [
            ReviewScore(tempo: 39, tracks: [.init(program: 0, notes: [note])]),
            ReviewScore(tempo: 241, tracks: [.init(program: 0, notes: [note])]),
            ReviewScore(tempo: 120, tracks: []),
            ReviewScore(tempo: 120, tracks: [.init(program: 128, notes: [note])]),
            ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: [])]),
            ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: 480, endTick: 480, pitch: 60, velocity: 96)])]),
            ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: 0, endTick: 28_801, pitch: 60, velocity: 96)])]),
            ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: 0, endTick: 480, pitch: 128, velocity: 96)])]),
            ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: 0, endTick: 480, pitch: 60, velocity: 0)])]),
            ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: (0..<17).map {
                .init(startTick: 0, endTick: 480, pitch: 48 + $0, velocity: 96)
            })])
        ]
        for score in invalidScores {
            #expect(throws: ReviewScore.Issue.invalidScore) { _ = try score.midi() }
            #expect(throws: ScoreDecodeError.self) {
                try ScoreV1(tempo: score.tempo, tracks: score.tracks.map { track in
                    ScoreV1.Track(program: track.program, notes: track.notes.map {
                        ScoreV1.Note(startTick: $0.startTick, endTick: $0.endTick, pitch: $0.pitch, velocity: $0.velocity)
                    })
                }).validate()
            }
        }
        // Simultaneous 17 voices across tracks.
        let first = (0..<9).map { ReviewScore.Note(startTick: 0, endTick: 480, pitch: 48 + $0, velocity: 96) }
        let second = (0..<8).map { ReviewScore.Note(startTick: 0, endTick: 480, pitch: 60 + $0, velocity: 96) }
        #expect(throws: ReviewScore.Issue.invalidScore) {
            _ = try ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: first), .init(program: 32, notes: second)]).midi()
        }
    }

    @Test("canonical MIDI renders through the verified sampler path with cleared music provenance")
    func canonicalMIDIProducesClearedMusic() throws {
        let score = ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: [
            .init(startTick: 0, endTick: 240, pitch: 60, velocity: 105),
            .init(startTick: 480, endTick: 720, pitch: 64, velocity: 96),
        ])])
        let midi = try score.midi()
        let bankBytes = syntheticSoundFont()
        let bankDigest = Asset.sha256(of: bankBytes)
        let pcm = try withMediaFixture(bankBytes, name: "synthetic.sf2") { bank in
            try ReviewScore.decodeMIDI(midi.bytes).renderPCM(soundBank: bank)
        }
        #expect(pcm.count == ReviewAudio.sampleCount * 2 && pcm.allSatisfy(\.isFinite))
        #expect(pcm.contains { abs($0) > 0.001 })
        #expect(pcm.prefix(20_000).allSatisfy { abs($0) < 0.0001 })
        let music = try ReviewAudio.encode(pcm, kind: .music,
                                           source: "\(MusicPack.name) / \(bankDigest)")
        #expect(music.asset.kind == .music && music.asset.format == .wav && music.asset.isExportable)
        #expect(music.asset.exportUse == .cleared)
        #expect(music.asset.provenance.source.contains(MusicPack.name))
        #expect(music.asset.provenance.source.contains(bankDigest))
        #expect(!music.asset.provenance.rights.isEmpty)
        #expect(try ReviewAudio.decode(music).count == ReviewAudio.sampleCount * 2)

        // A failed sampler load returns no partial PCM/music asset.
        var rejected = false
        try withMediaFixture(Data("not a sound font".utf8), name: "broken.sf2") { bank in
            do {
                _ = try ReviewScore.decodeMIDI(midi.bytes).renderPCM(soundBank: bank)
            } catch {
                rejected = true
            }
        }
        #expect(rejected)
    }

    @Test("pinned music pack identity matches fixtures and missing or tampered installs fail closed")
    func pinnedPackVerificationAndNoPartialInstall() async throws {
        let expectations = try MusicRenderFixtures.expectations()
        #expect(MusicPack.name == expectations.packName)
        #expect(MusicPack.source.absoluteString == expectations.packSource)
        #expect(MusicPack.fileName == expectations.packFileName)
        #expect(MusicPack.bytes == expectations.packBytes && MusicPack.sha256 == expectations.packSha256)
        #expect(MusicPack.subsetBytes == expectations.subsetBytes && MusicPack.subsetSHA256 == expectations.subsetSha256)
        #expect(MusicPack.subsetPrograms == Set(expectations.subsetPrograms))
        #expect(!MusicPack.subsetPrograms.contains(expectations.unsupportedSubsetProgram))
        #expect(MusicPack.terms.absoluteString.contains("COPYING"))

        let root = try temporaryMediaFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: MusicPack.Issue.missing) { try MusicPack.installed(in: root) }

        let installedFile = root.appending(path: MusicPack.fileName)
        try Data("tampered bank".utf8).write(to: installedFile)
        #expect(throws: MusicPack.Issue.unverified) { try MusicPack.installed(in: root) }
        try FileManager.default.removeItem(at: installedFile)

        // Pinned-size file with a changed hash (sparse zeros) is still refused without activation.
        try Data(count: MusicPack.subsetBytes).write(to: installedFile)
        #expect(throws: MusicPack.Issue.unverified) { try MusicPack.installed(in: root) }
        try FileManager.default.removeItem(at: installedFile)

        let staged = root.appending(path: "staged.sf2")
        try Data("wrong staged bytes".utf8).write(to: staged)
        let approval = MusicPack.approveInstall(in: root)
        await #expect(throws: MusicPack.Issue.unverified) { try await approval.activate(stagedFile: staged) }
        await #expect(throws: MusicPack.Issue.consentConsumed) { try await approval.activate(stagedFile: staged) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["staged.sf2"])
        #expect(throws: MusicPack.Issue.missing) { try MusicPack.installed(in: root) }
    }
}
