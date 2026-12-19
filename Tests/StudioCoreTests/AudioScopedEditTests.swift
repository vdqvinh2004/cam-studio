import Foundation
import StudioCore
import Testing

// T007 (004-audio-production). Existing graph/narrator scope regressions run now. Assertions for
// `setMusic`/`setSoundEffects`, multi-target effect/narration scope and audio-scoped preservation are
// compiled out with `AUDIO_SCOPED_EDIT` until T010/T011 add `Episode.audio`, `EpisodeAudio`,
// `SoundEffectCue` and the new edit operations; T011 removes the flag and disabled traits.

private struct ExistingNarratorScopeFixture {
    let head = UUID()
    let lineID = UUID()
    let effectDigest = Asset.sha256(of: Data("fixture effect".utf8))
    let voice = Asset(digest: Asset.sha256(of: Data("fixture en narration".utf8)), kind: .narration, format: .wav,
                      provenance: .init(origin: .userImport, source: "Fixture recording", rights: "Test-owned"),
                      exportUse: .cleared)
    let episode: Episode

    init() {
        let brief = ProductBrief(text: "Review the fixture.", productName: "Fixture")
        episode = Episode(id: UUID(), brief: brief, canonRevisionID: UUID(),
                          shots: (0..<3).map { index in
            Shot(id: UUID(), range: FrameRange(start: index * 300, end: (index + 1) * 300),
                 visual: ShotVisual(template: .productCard, palette: .neutral, layers: [.productName]))
        }, editions: [
            CutEdition(language: .en, script: [ScriptLine(id: lineID, text: "Fixture")]),
            CutEdition(language: .vi, script: [ScriptLine(id: lineID, text: "Fixture")]),
        ])
    }
}

@Test func existingEffectGraphScopeTargetsOnlyItsMixesAndOutputs() throws {
    let fixture = ExistingNarratorScopeFixture()
    let graph = try ArtifactGraph.review(fixture.episode, effectDigests: [fixture.effectDigest])
    let scope = try graph.scope(target: .effect(digest: fixture.effectDigest))
    #expect(scope.targetIDs == [.effect(digest: fixture.effectDigest)])
    #expect(scope.dependentIDs == [.mix(language: .en), .mix(language: .vi), .preview(language: .en),
                                  .preview(language: .vi), .export(language: .en), .export(language: .vi)])
    #expect(scope.preservedIDs.contains(.score) && scope.preservedIDs.contains(.music))
    #expect(scope.preservedIDs.contains(.narration(language: .en)) && scope.preservedIDs.contains(.narration(language: .vi)))
    #expect(scope.preservedIDs.contains(.visualPreview))
    for shot in fixture.episode.shots { #expect(scope.preservedIDs.contains(.shotRender(shotID: shot.id))) }
}

@Test func firstBindingNarratorScopeIsAllowedWhenEditionVoiceIsNil() throws {
    let fixture = ExistingNarratorScopeFixture()
    let intent = EditIntent(baseRevisionID: fixture.head, episodeID: fixture.episode.id,
                            operation: .changeNarrator(language: .en, voice: .recording(assetDigest: fixture.voice.digest)))
    let scope = try intent.scope(in: fixture.episode, acceptedHead: fixture.head, assets: [fixture.voice],
                                 effectDigests: [fixture.effectDigest])
    #expect(fixture.episode.edition(.en)?.voice == nil)
    #expect(scope.targetIDs == [.narration(language: .en)])
    #expect(scope.dependentIDs == [.captions(language: .en), .mix(language: .en),
                                  .preview(language: .en), .export(language: .en)])
    #expect(scope.preservedIDs.contains(.narration(language: .vi)))
    #expect(scope.preservedIDs.contains(.captions(language: .vi)))
    #expect(scope.preservedIDs.contains(.mix(language: .vi)))
    #expect(scope.preservedIDs.contains(.score) && scope.preservedIDs.contains(.music))
    #expect(scope.preservedIDs.contains(.effect(digest: fixture.effectDigest)))
    #expect(scope.preservedIDs.contains(.visualPreview))
    #expect(scope.preservedIDs.isDisjoint(with: scope.affectedIDs))
}

#if AUDIO_SCOPED_EDIT
private struct AudioEditFixture {
    let head = UUID()
    let lineID = UUID()
    let brief = ProductBrief(text: "Review the fixture.", productName: "Fixture")
    let narrationEN = asset("fixture en narration", .narration, .wav)
    let narrationVI = asset("fixture vi narration", .narration, .wav)
    let mixEN = asset("fixture en mix", .mix, .wav,
                      origin: .rendered(engine: "CamStudio Audio", revision: "1"))
    let mixVI = asset("fixture vi mix", .mix, .wav,
                      origin: .rendered(engine: "CamStudio Audio", revision: "1"))
    let score1 = asset("fixture score one", .score, .mid,
                       origin: .rendered(engine: "Fixture provider", revision: "1"))
    let score2 = asset("fixture score two", .score, .mid,
                       origin: .rendered(engine: "Fixture provider", revision: "2"))
    let music1 = asset("fixture music one", .music, .wav,
                       origin: .rendered(engine: "Fixture renderer", revision: "1"))
    let music2 = asset("fixture music two", .music, .wav,
                       origin: .rendered(engine: "Fixture renderer", revision: "2"))
    let effect1 = asset("fixture effect transition", .effect, .wav)
    let effect2 = asset("fixture effect closing", .effect, .wav)
    let extraEffectDigests = (0..<33).map { Asset.sha256(of: Data("fixture extra effect \($0)".utf8)) }

    private static func asset(_ seed: String, _ kind: Asset.Kind, _ format: Asset.Format,
                              origin: Asset.Provenance.Origin = .userImport,
                              use: Asset.ExportUse = .cleared) -> Asset {
        .init(digest: Asset.sha256(of: Data(seed.utf8)), kind: kind, format: format,
              provenance: .init(origin: origin, source: "Synthetic fixture \(kind.rawValue)",
                                rights: "Test-owned cleared fixture"),
              exportUse: use)
    }

    var assets: [Asset] {
        [narrationEN, narrationVI, mixEN, mixVI, score1, score2, music1, music2, effect1, effect2]
    }

    func cues(_ effects: [Asset] = []) -> [SoundEffectCue] {
        let picks = effects.isEmpty ? [effect1, effect2] : effects
        var result: [SoundEffectCue] = []
        if let first = picks.first {
            result.append(SoundEffectCue(assetDigest: first.digest, startSample: 480_000, gain: 0.25, tag: .transition))
        }
        if picks.count > 1 {
            result.append(SoundEffectCue(assetDigest: picks[1].digest, startSample: 1_200_000, gain: 0.20, tag: .closing))
        }
        return result
    }

    func audio(enabled: Bool = true, cues: [SoundEffectCue]? = nil,
               score: Asset? = nil, music: Asset? = nil) -> EpisodeAudio {
        let score = score ?? score1
        let music = music ?? music1
        return EpisodeAudio(scoreAssetDigest: score.digest, musicAssetDigest: music.digest,
                            soundEffectsEnabled: enabled, effectCues: cues ?? (enabled ? self.cues() : []))
    }

    func audioWithoutMusic(enabled: Bool = true, cues: [SoundEffectCue]? = nil) -> EpisodeAudio {
        EpisodeAudio(scoreAssetDigest: nil, musicAssetDigest: nil,
                     soundEffectsEnabled: enabled, effectCues: cues ?? (enabled ? self.cues() : []))
    }

    func episode(audio: EpisodeAudio?) -> Episode {
        let shots = (0..<3).map { index in
            Shot(id: UUID(uuidString: "CCCCCCCC-0000-4000-8000-00000000000\(index + 1)")!,
                 range: FrameRange(start: index * 300, end: (index + 1) * 300),
                 visual: ShotVisual(template: .productCard, palette: .neutral, layers: [.productName]))
        }
        let editions = [
            CutEdition(language: .en, script: [ScriptLine(id: lineID, text: "Fixture")],
                       voice: .recording(assetDigest: narrationEN.digest),
                       captions: [CaptionCue(lineID: lineID, text: "Fixture", range: .init(start: 0, end: 48_000))],
                       mixAssetDigest: mixEN.digest),
            CutEdition(language: .vi, script: [ScriptLine(id: lineID, text: "Fixture")],
                       voice: .recording(assetDigest: narrationVI.digest),
                       captions: [CaptionCue(lineID: lineID, text: "Fixture", range: .init(start: 0, end: 48_000))],
                       mixAssetDigest: mixVI.digest),
        ]
        return Episode(id: UUID(uuidString: "CCCCCCCC-0000-4000-8000-000000000010")!,
                       brief: brief, canonRevisionID: UUID(uuidString: "CCCCCCCC-0000-4000-8000-000000000020")!,
                       shots: shots, editions: editions, audio: audio)
    }
}

@Suite("Audio scoped edits (T007)")
struct AudioScopedEditTests {
    @Test("audio edit operations round-trip through Codable")
    func operationsRoundTrip() throws {
        let operations: [EditOperation] = [
            .setMusic(scoreAssetDigest: "a", musicAssetDigest: "b"),
            .setMusic(scoreAssetDigest: nil, musicAssetDigest: nil),
            .setSoundEffects(enabled: true),
            .setSoundEffects(enabled: false),
        ]
        for operation in operations {
            let intent = EditIntent(baseRevisionID: UUID(), episodeID: UUID(), operation: operation)
            let data = try JSONEncoder().encode(intent)
            #expect(try JSONDecoder().decode(EditIntent.self, from: data) == intent)
        }
    }

    @Test("first-binding narrator only creates missing narration and preserves shared audio and visuals")
    func firstBindingNarratorScope() throws {
        let fixture = AudioEditFixture()
        let incomplete = Episode(id: fixture.episode(audio: nil).id, brief: fixture.brief,
                                 canonRevisionID: fixture.episode(audio: nil).canonRevisionID,
                                 shots: fixture.episode(audio: nil).shots,
                                 editions: fixture.episode(audio: nil).editions.map { edition in
            CutEdition(language: edition.language, script: edition.script,
                       voice: edition.language == .en ? nil : edition.voice,
                       captions: edition.language == .en ? [] : edition.captions,
                       mixAssetDigest: edition.language == .en ? nil : edition.mixAssetDigest)
        }, audio: fixture.audio(enabled: true))
        #expect(incomplete.edition(.en)?.voice == nil)
        let intent = EditIntent(baseRevisionID: fixture.head, episodeID: incomplete.id,
                                operation: .changeNarrator(language: .en,
                                                           voice: .recording(assetDigest: fixture.narrationEN.digest)))
        let scope = try intent.scope(in: incomplete, acceptedHead: fixture.head, assets: fixture.assets)
        #expect(scope.targetIDs == [.narration(language: .en)])
        #expect(scope.dependentIDs == [.captions(language: .en), .mix(language: .en),
                                       .preview(language: .en), .export(language: .en)])
        #expect(scope.preservedIDs.contains(.narration(language: .vi)))
        #expect(scope.preservedIDs.contains(.captions(language: .vi)))
        #expect(scope.preservedIDs.contains(.mix(language: .vi)))
        #expect(scope.preservedIDs.contains(.score) && scope.preservedIDs.contains(.music))
        #expect(scope.preservedIDs.contains(.effect(digest: fixture.effect1.digest)))
        #expect(scope.preservedIDs.contains(.effect(digest: fixture.effect2.digest)))
        #expect(scope.preservedIDs.contains(.visualPreview))

        // First binding is only for a nil voice; the same voice is a no-op and an unknown asset is invalid.
        let sameVoice = EditIntent(baseRevisionID: fixture.head, episodeID: incomplete.id,
                                   operation: .changeNarrator(language: .en,
                                                              voice: .recording(assetDigest: fixture.narrationEN.digest)))
        #expect(try sameVoice.scope(in: incomplete, acceptedHead: fixture.head, assets: fixture.assets).targetIDs
                == [.narration(language: .en)])
        let replacing = EditIntent(baseRevisionID: fixture.head, episodeID: fixture.episode(audio: fixture.audio()).id,
                                   operation: .changeNarrator(language: .en,
                                                              voice: .recording(assetDigest: fixture.narrationEN.digest)))
        #expect(throws: ScopedEditError.noChange) {
            try replacing.scope(in: fixture.episode(audio: fixture.audio()), acceptedHead: fixture.head,
                                assets: fixture.assets)
        }
        let unknown = EditIntent(baseRevisionID: fixture.head, episodeID: incomplete.id,
                                 operation: .changeNarrator(language: .en,
                                                            voice: .recording(assetDigest: Asset.sha256(of: Data("missing".utf8)))))
        #expect(throws: ScopedEditError.invalidVoice) {
            try unknown.scope(in: incomplete, acceptedHead: fixture.head, assets: fixture.assets)
        }
    }

    @Test("setMusic replace and remove target shared score/music and both mixes, preserving editions and effects")
    func setMusicScopes() throws {
        let fixture = AudioEditFixture()
        let current = fixture.episode(audio: fixture.audio())
        let head = fixture.head
        let replace = EditIntent(baseRevisionID: head, episodeID: current.id,
                                 operation: .setMusic(scoreAssetDigest: fixture.score2.digest,
                                                      musicAssetDigest: fixture.music2.digest))
        let scope = try replace.scope(in: current, acceptedHead: head, assets: fixture.assets)
        #expect(scope.targetIDs == [.score, .music])
        #expect(scope.dependentIDs == [.mix(language: .en), .mix(language: .vi),
                                       .preview(language: .en), .preview(language: .vi),
                                       .export(language: .en), .export(language: .vi)])
        #expect(scope.preservedIDs.contains(.narration(language: .en)))
        #expect(scope.preservedIDs.contains(.narration(language: .vi)))
        #expect(scope.preservedIDs.contains(.captions(language: .en)))
        #expect(scope.preservedIDs.contains(.captions(language: .vi)))
        #expect(scope.preservedIDs.contains(.effect(digest: fixture.effect1.digest)))
        #expect(scope.preservedIDs.contains(.effect(digest: fixture.effect2.digest)))
        #expect(scope.preservedIDs.contains(.visualPreview))
        for shot in current.shots { #expect(scope.preservedIDs.contains(.shotRender(shotID: shot.id))) }
        #expect(scope.preservedIDs.isDisjoint(with: scope.affectedIDs))

        let remove = EditIntent(baseRevisionID: head, episodeID: current.id,
                                operation: .setMusic(scoreAssetDigest: nil, musicAssetDigest: nil))
        let removal = try remove.scope(in: current, acceptedHead: head, assets: fixture.assets)
        #expect(removal.targetIDs == [.score, .music])
        #expect(removal.dependentIDs == scope.dependentIDs)
        #expect(removal.preservedIDs.contains(.narration(language: .en)))
        #expect(removal.preservedIDs.contains(.effect(digest: fixture.effect1.digest)))

        // A music-only replacement keeps the score preserved; a score-only change makes music dependent.
        let musicOnly = EditIntent(baseRevisionID: head, episodeID: current.id,
                                   operation: .setMusic(scoreAssetDigest: fixture.score1.digest,
                                                        musicAssetDigest: fixture.music2.digest))
        let musicScope = try musicOnly.scope(in: current, acceptedHead: head, assets: fixture.assets)
        #expect(musicScope.targetIDs == [.music])
        #expect(musicScope.preservedIDs.contains(.score))
        #expect(musicScope.dependentIDs == scope.dependentIDs)
    }

    @Test("setMusic refuses stale, no-change, pair mismatch and invalid assets")
    func setMusicRefusals() throws {
        let fixture = AudioEditFixture()
        let current = fixture.episode(audio: fixture.audio())
        let head = fixture.head
        let valid = EditIntent(baseRevisionID: head, episodeID: current.id,
                               operation: .setMusic(scoreAssetDigest: fixture.score2.digest,
                                                    musicAssetDigest: fixture.music2.digest))
        #expect(throws: ScopedEditError.staleBase) {
            try valid.scope(in: current, acceptedHead: UUID(), assets: fixture.assets)
        }
        let same = EditIntent(baseRevisionID: head, episodeID: current.id,
                              operation: .setMusic(scoreAssetDigest: fixture.score1.digest,
                                                   musicAssetDigest: fixture.music1.digest))
        #expect(throws: ScopedEditError.noChange) {
            try same.scope(in: current, acceptedHead: head, assets: fixture.assets)
        }
        let alreadyRemoved = EditIntent(baseRevisionID: head, episodeID: fixture.episode(audio: fixture.audioWithoutMusic()).id,
                                        operation: .setMusic(scoreAssetDigest: nil, musicAssetDigest: nil))
        #expect(throws: ScopedEditError.noChange) {
            try alreadyRemoved.scope(in: fixture.episode(audio: fixture.audioWithoutMusic()),
                                     acceptedHead: head, assets: fixture.assets)
        }
        let scoreOnly = EditIntent(baseRevisionID: head, episodeID: current.id,
                                   operation: .setMusic(scoreAssetDigest: fixture.score2.digest, musicAssetDigest: nil))
        #expect(throws: ScopedEditError.invalidMusic) {
            try scoreOnly.scope(in: current, acceptedHead: head, assets: fixture.assets)
        }
        let musicOnly = EditIntent(baseRevisionID: head, episodeID: current.id,
                                   operation: .setMusic(scoreAssetDigest: nil, musicAssetDigest: fixture.music2.digest))
        #expect(throws: ScopedEditError.invalidMusic) {
            try musicOnly.scope(in: current, acceptedHead: head, assets: fixture.assets)
        }
        for assets in [
            fixture.assets.filter { $0.digest != fixture.score2.digest },
            fixture.assets.filter { $0.digest != fixture.music2.digest },
            fixture.assets.filter { $0.digest != fixture.score2.digest }
                + [Asset(digest: fixture.score2.digest, kind: .score, format: .wav,
                         provenance: fixture.score2.provenance, exportUse: .cleared)],
            fixture.assets.filter { $0.digest != fixture.score2.digest }
                + [Asset(digest: fixture.score2.digest, kind: .score, format: .mid,
                         provenance: fixture.score2.provenance, exportUse: .unknown)],
            fixture.assets.filter { $0.digest != fixture.music2.digest }
                + [Asset(digest: fixture.music2.digest, kind: .music, format: .wav,
                         provenance: fixture.music2.provenance, exportUse: .unknown)],
            fixture.assets.filter { $0.digest != fixture.music2.digest }
                + [Asset(digest: fixture.music2.digest, kind: .photo, format: .png,
                         provenance: fixture.music2.provenance, exportUse: .cleared)],
        ] {
            #expect(throws: ScopedEditError.invalidMusic) {
                try valid.scope(in: current, acceptedHead: head, assets: assets)
            }
        }
    }

    @Test("setSoundEffects toggles old and planned effect targets while preserving score, music and editions")
    func soundEffectsScopes() throws {
        let fixture = AudioEditFixture()
        let enabled = fixture.episode(audio: fixture.audio(enabled: true))
        let head = fixture.head
        let disable = EditIntent(baseRevisionID: head, episodeID: enabled.id,
                                 operation: .setSoundEffects(enabled: false))
        let disabledScope = try disable.scope(in: enabled, acceptedHead: head, assets: fixture.assets)
        #expect(disabledScope.targetIDs == [.effect(digest: fixture.effect1.digest),
                                            .effect(digest: fixture.effect2.digest)])
        #expect(disabledScope.dependentIDs == [.mix(language: .en), .mix(language: .vi),
                                                .preview(language: .en), .preview(language: .vi),
                                                .export(language: .en), .export(language: .vi)])
        #expect(disabledScope.preservedIDs.contains(.score) && disabledScope.preservedIDs.contains(.music))
        #expect(disabledScope.preservedIDs.contains(.narration(language: .en)))
        #expect(disabledScope.preservedIDs.contains(.captions(language: .vi)))
        #expect(disabledScope.preservedIDs.contains(.visualPreview))
        for shot in enabled.shots { #expect(disabledScope.preservedIDs.contains(.shotRender(shotID: shot.id))) }

        let disabledEpisode = fixture.episode(audio: fixture.audio(enabled: false))
        let newEffect = Asset(digest: fixture.extraEffectDigests[0], kind: .effect, format: .wav,
                              provenance: fixture.effect1.provenance, exportUse: .cleared)
        let enable = EditIntent(baseRevisionID: head, episodeID: disabledEpisode.id,
                                operation: .setSoundEffects(enabled: true))
        let enabledScope = try enable.scope(in: disabledEpisode, acceptedHead: head,
                                            assets: fixture.assets + [newEffect],
                                            effectDigests: [newEffect.digest])
        #expect(enabledScope.targetIDs == [.effect(digest: newEffect.digest)])
        #expect(enabledScope.dependentIDs == disabledScope.dependentIDs)
        #expect(enabledScope.preservedIDs.contains(.score) && enabledScope.preservedIDs.contains(.music))
        #expect(enabledScope.preservedIDs.contains(.narration(language: .en)))
        #expect(enabledScope.preservedIDs.contains(.captions(language: .en)))

        // Toggling to the current state is a no-op.
        let alreadyOff = EditIntent(baseRevisionID: head, episodeID: disabledEpisode.id,
                                    operation: .setSoundEffects(enabled: false))
        #expect(throws: ScopedEditError.noChange) {
            try alreadyOff.scope(in: disabledEpisode, acceptedHead: head, assets: fixture.assets)
        }
        // Re-enabling with the same accepted plan is also a no-op.
        let alreadyOn = EditIntent(baseRevisionID: head, episodeID: enabled.id,
                                   operation: .setSoundEffects(enabled: true))
        #expect(throws: ScopedEditError.noChange) {
            try alreadyOn.scope(in: enabled, acceptedHead: head, assets: fixture.assets,
                                effectDigests: [fixture.effect1.digest, fixture.effect2.digest])
        }
        // Over-cap plans (>32 cues) and stale bases fail closed.
        let extraAssets = fixture.extraEffectDigests.map { digest in
            Asset(digest: digest, kind: .effect, format: .wav,
                  provenance: fixture.effect1.provenance, exportUse: .cleared)
        }
        #expect(throws: ScopedEditError.invalidEffects) {
            try enable.scope(in: disabledEpisode, acceptedHead: head, assets: fixture.assets + extraAssets,
                             effectDigests: fixture.extraEffectDigests)
        }
        #expect(throws: ScopedEditError.staleBase) {
            try enable.scope(in: disabledEpisode, acceptedHead: UUID(), assets: fixture.assets,
                             effectDigests: [newEffect.digest])
        }
    }

    @Test("audio edits keep existing gradeScene behaviour unchanged")
    func gradeScopeUnchanged() throws {
        let fixture = AudioEditFixture()
        let current = fixture.episode(audio: fixture.audio())
        let grade = EditIntent(baseRevisionID: fixture.head, episodeID: current.id,
                               operation: .gradeScene(shotID: current.shots[2].id, grade: .darker))
        let scope = try grade.scope(in: current, acceptedHead: fixture.head, assets: fixture.assets)
        #expect(scope.targetIDs == [.shotRender(shotID: current.shots[2].id)])
        #expect(scope.dependentIDs == [.visualPreview, .preview(language: .en), .preview(language: .vi),
                                       .export(language: .en), .export(language: .vi)])
        #expect(scope.preservedIDs.contains(.score) && scope.preservedIDs.contains(.music))
        #expect(scope.preservedIDs.contains(.effect(digest: fixture.effect1.digest)))
    }
}
#endif
