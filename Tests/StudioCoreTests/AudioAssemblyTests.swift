import Foundation
import StudioCore
import Testing

// T006 (004-audio-production). Fixture integrity and legacy-format checks run now. API assertions for
// `EpisodeAudio`, `SoundEffectCue`, `Episode.audio`, audio validation and format-2 package validation are
// compiled out with `AUDIO_ASSEMBLY` until T009/T010 add the types and compatibility guard; T010 removes the
// flag and the disabled traits.

private enum AudioAssemblyFixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "Fixtures/Audio/Assembly", directoryHint: .isDirectory)

    struct Case: Decodable {
        let file: String
        let valid: Bool
        let error: String?
        let decodeError: Bool?
        let description: String
    }

    struct EpisodeFixture: Decodable {
        let file: String
        let formatVersion: Int
        let hasAudio: Bool
        let description: String
    }

    struct Manifest: Decodable {
        let audioBearingPackageFormatVersion: Int
        let legacyPackageFormatVersion: Int
        let closedTags: [String]
        let closedErrors: [String]
        let maxCues: Int
        let cutSampleCount: Int
        let cases: [Case]
        let episodeFixtures: [EpisodeFixture]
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
        try Set(FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".json") }).subtracting(["cases.json"])
    }
}

@Suite("Audio assembly fixtures (T006)")
struct AudioAssemblyFixtureTests {
    @Test("manifest covers every fixture file with unique entries")
    func manifestCoversFiles() throws {
        let manifest = try AudioAssemblyFixtures.manifest()
        let listed = manifest.cases.map(\.file) + manifest.episodeFixtures.map(\.file)
        #expect(manifest.cases.count >= 14)
        #expect(Set(listed).count == listed.count)
        #expect(Set(listed) == (try AudioAssemblyFixtures.jsonFiles()))
        #expect(manifest.closedTags == ["transition", "productIntro", "claim", "closing"])
        #expect(manifest.maxCues == 32)
        #expect(manifest.cutSampleCount == 1_440_000)
        #expect(manifest.legacyPackageFormatVersion == 1)
        #expect(manifest.audioBearingPackageFormatVersion == 2)
    }

    @Test("audio cases stay within the closed key and tag vocabulary")
    func casesUseClosedShape() throws {
        let manifest = try AudioAssemblyFixtures.manifest()
        let tags = Set(manifest.closedTags)
        let allowedTop: Set<String> = ["scoreAssetDigest", "musicAssetDigest", "soundEffectsEnabled", "effectCues"]
        let allowedCue: Set<String> = ["tag", "assetDigest", "startSample", "gain"]
        let errors = Set(manifest.closedErrors)
        for entry in manifest.cases {
            let object = try AudioAssemblyFixtures.object(entry.file)
            #expect(Set(object.keys).isSubset(of: allowedTop), "\(entry.file)")
            #expect(object["soundEffectsEnabled"] is Bool, "\(entry.file)")
            let cues = try #require(object["effectCues"] as? [[String: Any]], "\(entry.file)")
            for cue in cues {
                #expect(Set(cue.keys).isSubset(of: allowedCue), "\(entry.file)")
                let tag = try #require(cue["tag"] as? String)
                let digest = try #require(cue["assetDigest"] as? String)
                #expect(digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) },
                        "\(entry.file)")
                if entry.file != "defect-unknown-tag.json" { #expect(tags.contains(tag), "\(entry.file): \(tag)") }
            }
            for key in ["scoreAssetDigest", "musicAssetDigest"] {
                if let digest = object[key] {
                    #expect(digest is NSNull || (digest is String), "\(entry.file): \(key)")
                }
            }
            if !entry.valid {
                #expect(entry.error.map(errors.contains) == true || entry.decodeError == true, "\(entry.file)")
            }
        }
    }

    @Test("legacy episode fixture validates without any audio key")
    func legacyEpisodeFixtureIsAudioFree() throws {
        let object = try AudioAssemblyFixtures.object("legacy-episode-v1.json")
        #expect(object["audio"] == nil)
        let data = try AudioAssemblyFixtures.data("legacy-episode-v1.json")
        let decoded = try JSONDecoder().decode(Episode.self, from: data)
        try decoded.validatePlan(expectedBrief: decoded.brief, assets: [])
        #expect(decoded.editions.map(\.language) == [.en, .vi])
        #expect(decoded.editions[1].script[0].text == "Chứa được 500 mL.")
        #expect(try JSONDecoder().decode(Episode.self, from: JSONEncoder().encode(decoded)) == decoded)
    }

    @Test("audio-bearing episode fixture carries audio and is declared format 2")
    func audioEpisodeFixtureIsFormatTwo() throws {
        let manifest = try AudioAssemblyFixtures.manifest()
        let fixture = try #require(manifest.episodeFixtures.first { $0.file == "audio-episode-v2.json" })
        #expect(fixture.formatVersion == 2 && fixture.hasAudio)
        let object = try AudioAssemblyFixtures.object("audio-episode-v2.json")
        #expect(object["audio"] is [String: Any])
    }
}

#if AUDIO_ASSEMBLY
private extension AudioAssemblyFixtures {
    static func audio(_ file: String) throws -> EpisodeAudio {
        try JSONDecoder().decode(EpisodeAudio.self, from: data(file))
    }
}

@Suite("Audio assembly values and validation (T006)")
struct AudioAssemblyTests {
    @Test("EpisodeAudio and SoundEffectCue round-trip and compare all cue fields")
    func audioValueRoundTrip() throws {
        let manifest = try AudioAssemblyFixtures.manifest()
        let audio = try AudioAssemblyFixtures.audio("valid-music-effects.json")
        #expect(audio.scoreAssetDigest == "0e5af092fe9ba21e5b24ff95d2229595cced69220ed8ce68f6a5e3b4f762ab7e")
        #expect(audio.musicAssetDigest == "ec5629501676a3312837ad66b75a3a6ddabea504b0267c37e2ab9fc15c804acc")
        #expect(audio.soundEffectsEnabled)
        #expect(audio.effectCues.map(\.tag.rawValue) == ["productIntro", "claim", "transition", "closing"])
        #expect(audio.effectCues.map(\.startSample) == [0, 0, 480_000, 1_200_000])
        #expect(zip(audio.effectCues.map(\.gain), [0.20, 0.15, 0.25, 0.20]).allSatisfy { abs(Double($0) - $1) < 0.0001 })
        let encoded = try JSONEncoder().encode(audio)
        #expect(try JSONDecoder().decode(EpisodeAudio.self, from: encoded) == audio)

        let intro = audio.effectCues[0]
        #expect(SoundEffectCue(assetDigest: intro.assetDigest, startSample: intro.startSample,
                               gain: intro.gain, tag: .productIntro) == intro)
        #expect(SoundEffectCue(assetDigest: intro.assetDigest, startSample: intro.startSample,
                               gain: intro.gain, tag: .claim) != intro)
        #expect(SoundEffectCue(assetDigest: intro.assetDigest, startSample: 1,
                               gain: intro.gain, tag: .productIntro) != intro)
        #expect(SoundEffectCue(assetDigest: intro.assetDigest, startSample: intro.startSample,
                               gain: 0.10, tag: .productIntro) != intro)

        let noMusic = try AudioAssemblyFixtures.audio("valid-no-music.json")
        #expect(noMusic.scoreAssetDigest == nil && noMusic.musicAssetDigest == nil)
        #expect(noMusic.soundEffectsEnabled && noMusic.effectCues.count == 2)

        let noEffects = try AudioAssemblyFixtures.audio("valid-no-effects.json")
        #expect(noEffects.scoreAssetDigest != nil && noEffects.musicAssetDigest != nil)
        #expect(!noEffects.soundEffectsEnabled && noEffects.effectCues.isEmpty)

        #expect(throws: DecodingError.self) { try AudioAssemblyFixtures.audio("defect-unknown-tag.json") }
    }

    @Test("legacy episodes decode audio as nil and audio-bearing episodes round-trip")
    func legacyAndAudioEpisodeDecoding() throws {
        let legacyData = try AudioAssemblyFixtures.data("legacy-episode-v1.json")
        let legacy = try JSONDecoder().decode(Episode.self, from: legacyData)
        #expect(legacy.audio == nil)
        let legacyObject = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
        #expect(legacyObject["audio"] == nil)

        let audioEpisodeData = try AudioAssemblyFixtures.data("audio-episode-v2.json")
        let audioEpisode = try JSONDecoder().decode(Episode.self, from: audioEpisodeData)
        #expect(audioEpisode.audio == (try AudioAssemblyFixtures.audio("valid-music-effects.json")))
        let reopened = try JSONDecoder().decode(Episode.self, from: JSONEncoder().encode(audioEpisode))
        #expect(reopened == audioEpisode)
        #expect(reopened.audio?.effectCues.count == 4)
    }

    @Test("record digest list includes voice, mix, score, music and every effect cue")
    func recordIncludesAudioDigests() throws {
        let fixture = AudioEpisodeFixture()
        let audio = try AudioAssemblyFixtures.audio("valid-music-effects.json")
        let episode = fixture.episode(audio: audio)
        let digests = episode.record(revisionID: UUID()).assetDigests
        let expected = Set(fixture.renderAssets.map(\.digest)
            + [fixture.narrationEN.digest, fixture.narrationVI.digest, fixture.mixEN.digest, fixture.mixVI.digest,
               fixture.score.digest, fixture.music.digest] + fixture.effects.map(\.digest))
        #expect(Set(digests) == expected)
        #expect(digests == digests.sorted())
        #expect(Set(digests).count == digests.count)

        let silent = fixture.episode(audio: nil)
        let silentDigests = Set(silent.record(revisionID: UUID()).assetDigests)
        #expect(silentDigests == Set(fixture.renderAssets.map(\.digest)
            + [fixture.narrationEN.digest, fixture.narrationVI.digest, fixture.mixEN.digest, fixture.mixVI.digest]))
    }

    @Test("valid fixture audio passes completed-plan validation; defect fixtures fail closed")
    func validatesFixtures() throws {
        let manifest = try AudioAssemblyFixtures.manifest()
        let fixture = AudioEpisodeFixture()
        let assets = fixture.assets(score: fixture.score, music: fixture.music, effects: fixture.effects)
        for entry in manifest.cases where entry.valid {
            let audio = try AudioAssemblyFixtures.audio(entry.file)
            try fixture.episode(audio: audio).validateCompleted(expectedBrief: fixture.brief, assets: assets)
        }
        let expectedErrors: [String: CutPlanError] = [
            "invalidScore": .invalidScore, "invalidMusic": .invalidMusic, "invalidEffects": .invalidEffects,
        ]
        for entry in manifest.cases where !entry.valid && entry.decodeError != true {
            let audio = try AudioAssemblyFixtures.audio(entry.file)
            let expected = try #require(expectedErrors[try #require(entry.error)], "\(entry.file)")
            let error = #expect(throws: CutPlanError.self) {
                try fixture.episode(audio: audio).validateCompleted(expectedBrief: fixture.brief, assets: assets)
            }
            #expect(error == expected, "\(entry.file): \(String(describing: error))")
        }
        for gain in [Double.nan, .infinity, -.infinity] {
            let cue = SoundEffectCue(assetDigest: fixture.effects[0].digest, startSample: 0, gain: gain, tag: .productIntro)
            let audio = EpisodeAudio(scoreAssetDigest: nil, musicAssetDigest: nil,
                                     soundEffectsEnabled: true, effectCues: [cue])
            #expect(throws: CutPlanError.invalidEffects) {
                try fixture.episode(audio: audio).validateCompleted(expectedBrief: fixture.brief, assets: assets)
            }
        }
    }

    @Test("audio validation refuses missing, wrong-kind, wrong-format and uncleared assets")
    func validatesAudioAssets() throws {
        let fixture = AudioEpisodeFixture()
        let audio = try AudioAssemblyFixtures.audio("valid-music-effects.json")
        let episode = fixture.episode(audio: audio)
        func validate(score: Asset? = nil, music: Asset? = nil, effects: [Asset]? = nil) throws {
            let assets = fixture.assets(score: score ?? fixture.score, music: music ?? fixture.music,
                                        effects: effects ?? fixture.effects)
            try episode.validateCompleted(expectedBrief: fixture.brief, assets: assets)
        }
        // Missing referenced assets.
        #expect(throws: CutPlanError.invalidScore) {
            try episode.validateCompleted(expectedBrief: fixture.brief,
                assets: fixture.assets(score: nil, music: fixture.music, effects: fixture.effects))
        }
        #expect(throws: CutPlanError.invalidMusic) {
            try episode.validateCompleted(expectedBrief: fixture.brief,
                assets: fixture.assets(score: fixture.score, music: nil, effects: fixture.effects))
        }
        #expect(throws: CutPlanError.invalidEffects) {
            try episode.validateCompleted(expectedBrief: fixture.brief,
                assets: fixture.assets(score: fixture.score, music: fixture.music, effects: []))
        }
        // Wrong kind, wrong container format and uncleared rights.
        let wrongScoreKind = Asset(digest: fixture.score.digest, kind: .music, format: .wav,
                                   provenance: fixture.score.provenance, exportUse: .cleared)
        #expect(throws: CutPlanError.invalidScore) { try validate(score: wrongScoreKind) }
        let wrongScoreFormat = Asset(digest: fixture.score.digest, kind: .score, format: .wav,
                                     provenance: fixture.score.provenance, exportUse: .cleared)
        #expect(throws: CutPlanError.invalidScore) { try validate(score: wrongScoreFormat) }
        let unclearedScore = Asset(digest: fixture.score.digest, kind: .score, format: .mid,
                                   provenance: fixture.score.provenance, exportUse: .unknown)
        #expect(throws: CutPlanError.invalidScore) { try validate(score: unclearedScore) }

        let wrongMusicKind = Asset(digest: fixture.music.digest, kind: .score, format: .mid,
                                   provenance: fixture.music.provenance, exportUse: .cleared)
        #expect(throws: CutPlanError.invalidMusic) { try validate(music: wrongMusicKind) }
        let wrongMusicFormat = Asset(digest: fixture.music.digest, kind: .music, format: .aiff,
                                     provenance: fixture.music.provenance, exportUse: .cleared)
        #expect(throws: CutPlanError.invalidMusic) { try validate(music: wrongMusicFormat) }
        let unclearedMusic = Asset(digest: fixture.music.digest, kind: .music, format: .wav,
                                   provenance: fixture.music.provenance, exportUse: .unknown)
        #expect(throws: CutPlanError.invalidMusic) { try validate(music: unclearedMusic) }

        let effect = fixture.effects[0]
        let wrongEffectKind = Asset(digest: effect.digest, kind: .narration, format: .wav,
                                    provenance: effect.provenance, exportUse: .cleared)
        #expect(throws: CutPlanError.invalidEffects) { try validate(effects: [wrongEffectKind]) }
        let unclearedEffect = Asset(digest: effect.digest, kind: .effect, format: .wav,
                                    provenance: effect.provenance, exportUse: .unknown)
        #expect(throws: CutPlanError.invalidEffects) { try validate(effects: [unclearedEffect]) }
        let wrongEffectFormat = Asset(digest: effect.digest, kind: .effect, format: .mid,
                                      provenance: effect.provenance, exportUse: .cleared)
        #expect(throws: CutPlanError.invalidEffects) { try validate(effects: [wrongEffectFormat]) }
    }

    @Test("core package versions accept legacy 1 and audio format 2, refusing others")
    func packageFormatVersions() throws {
        let base = PackageGraph.empty()
        try base.validate()
        for version in [1, 2] {
            let project = Project(formatVersion: version, id: base.project.id, headRevisionID: base.project.headRevisionID,
                                  saveToken: UUID(), episodeIDs: [])
            let graph = PackageGraph(project: project, revisions: base.revisions, episodes: [],
                                     canonRevisionIDs: base.canonRevisionIDs, assets: [])
            try graph.validate()
        }
        for version in [0, 3] {
            let project = Project(formatVersion: version, id: base.project.id, headRevisionID: base.project.headRevisionID,
                                  saveToken: UUID(), episodeIDs: [])
            let graph = PackageGraph(project: project, revisions: base.revisions, episodes: [],
                                     canonRevisionIDs: base.canonRevisionIDs, assets: [])
            #expect(throws: ProjectValidationError.unsupportedFormat(version)) { try graph.validate() }
        }
    }
}

private struct AudioEpisodeFixture {
    let fact = ProductFact(id: UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000001")!,
                           text: .init(en: "Fits 500 mL.", vi: "Chứa được 500 mL."))
    let lineID = UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000002")!
    var brief: ProductBrief {
        .init(text: "Review Bình Sao in 30 seconds.", productName: "Bình Sao", facts: [fact])
    }
    let score = asset("fixture score midi", .score, .mid,
                      origin: .rendered(engine: "Fixture provider", revision: "1"))
    let music = asset("fixture music wav", .music, .wav,
                      origin: .rendered(engine: "Fixture renderer", revision: "1"))
    let effects = [
        asset("fixture sfx transition", .effect, .wav),
        asset("fixture sfx productIntro", .effect, .wav),
        asset("fixture sfx claim", .effect, .wav),
        asset("fixture sfx closing", .effect, .wav),
    ]
    let narrationEN = asset("fixture narration en", .narration, .wav)
    let narrationVI = asset("fixture narration vi", .narration, .wav)
    let mixEN = asset("fixture mix en", .mix, .wav, origin: .rendered(engine: "CamStudio Audio", revision: "1"))
    let mixVI = asset("fixture mix vi", .mix, .wav, origin: .rendered(engine: "CamStudio Audio", revision: "1"))
    let renderAssets = (0..<3).map { index in
        asset("fixture render \(index)", .shotRender, .png, origin: .rendered(engine: "CamStudio", revision: "1"))
    }

    private static func asset(_ seed: String, _ kind: Asset.Kind, _ format: Asset.Format,
                              origin: Asset.Provenance.Origin = .userImport,
                              use: Asset.ExportUse = .cleared) -> Asset {
        .init(digest: Asset.sha256(of: Data(seed.utf8)), kind: kind, format: format,
              provenance: .init(origin: origin, source: "Synthetic fixture \(kind.rawValue)",
                                rights: "Test-owned cleared fixture"),
              exportUse: use)
    }

    func assets(score: Asset?, music: Asset?, effects: [Asset]) -> [Asset] {
        [score, music].compactMap { $0 } + effects
            + [narrationEN, narrationVI, mixEN, mixVI] + renderAssets
    }

    func episode(audio: EpisodeAudio?) -> Episode {
        let shots = (0..<3).map { index in
            Shot(id: UUID(uuidString: "BBBBBBBB-0000-4000-8000-00000000000\(index + 1)")!,
                 range: FrameRange(start: index * 300, end: (index + 1) * 300),
                 visual: ShotVisual(template: .productCard, palette: .neutral, layers: [.productName]),
                 renderAssetDigest: renderAssets[index].digest)
        }
        let editions = [
            CutEdition(language: .en, script: [ScriptLine(id: lineID, text: fact.text.en, factID: fact.id)],
                       voice: .recording(assetDigest: narrationEN.digest),
                       captions: [CaptionCue(lineID: lineID, text: fact.text.en,
                                             range: .init(start: 0, end: 48_000))],
                       mixAssetDigest: mixEN.digest),
            CutEdition(language: .vi, script: [ScriptLine(id: lineID, text: fact.text.vi, factID: fact.id)],
                       voice: .recording(assetDigest: narrationVI.digest),
                       captions: [CaptionCue(lineID: lineID, text: fact.text.vi,
                                             range: .init(start: 0, end: 48_000))],
                       mixAssetDigest: mixVI.digest),
        ]
        return Episode(id: UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000003")!,
                       brief: brief, canonRevisionID: UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000004")!,
                       shots: shots, editions: editions, audio: audio)
    }
}
#endif
