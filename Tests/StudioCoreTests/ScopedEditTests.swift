import Foundation
import StudioCore
import Testing

@Test func editIntentRoundTripsOnlyTheProposedOperationAndBase() throws {
    let intent = EditIntent(baseRevisionID: UUID(), episodeID: UUID(),
                            operation: .gradeScene(shotID: UUID(), grade: .darker))
    let bytes = try JSONEncoder().encode(intent)
    #expect(try JSONDecoder().decode(EditIntent.self, from: bytes) == intent)
    let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(Set(json.keys) == ["baseRevisionID", "episodeID", "operation"])
}

private struct EditFixture {
    let base = UUID()
    let episode: Episode

    init() {
        let lineID = UUID()
        episode = Episode(id: UUID(), brief: .init(text: "Review the Cam Flask.", productName: "Cam Flask"),
                          canonRevisionID: UUID(), shots: (0..<3).map { index in
            .init(id: UUID(), range: .init(start: index * 300, end: (index + 1) * 300),
                  visual: .init(template: .productCard, palette: .neutral, layers: [.productName]),
                  renderAssetDigest: Asset.sha256(of: Data("shot \(index)".utf8)))
        }, editions: [.init(language: .en, script: [.init(id: lineID, text: "Cam Flask")]),
                      .init(language: .vi, script: [.init(id: lineID, text: "Cam Flask")])])
    }

    var grade: EditIntent {
        .init(baseRevisionID: base, episodeID: episode.id, operation: .gradeScene(shotID: episode.shots[2].id, grade: .darker))
    }

    let voice = Asset(digest: Asset.sha256(of: Data("new VI voice".utf8)), kind: .narration, format: .wav,
                      provenance: .init(origin: .userImport, source: "Fixture", rights: "Cleared"), exportUse: .cleared)
}

@Test func gradeOnlyInvalidatesTheRequestedShotAndDownstreamVisuals() throws {
    let fixture = EditFixture()
    let scope = try fixture.grade.scope(in: fixture.episode, acceptedHead: fixture.base, assets: [])
    #expect(scope.targetIDs == [.shotRender(shotID: fixture.episode.shots[2].id)])
    #expect(scope.dependentIDs == [.visualPreview, .preview(language: .en), .preview(language: .vi),
                                  .export(language: .en), .export(language: .vi)])
    #expect(scope.preservedIDs.contains(.shotRender(shotID: fixture.episode.shots[0].id)))
    #expect(scope.preservedIDs.contains(.narration(language: .vi)))
    #expect(scope.preservedIDs.contains(.captions(language: .en)))
    #expect(scope.preservedIDs.contains(.mix(language: .en)))
    #expect(scope.preservedIDs.isDisjoint(with: scope.affectedIDs))
}

@Test func narratorEditRequiresClearedVoiceAndLeavesTheOtherEditionAndVisualsAlone() throws {
    let fixture = EditFixture()
    let edit = EditIntent(baseRevisionID: fixture.base, episodeID: fixture.episode.id,
                          operation: .changeNarrator(language: .vi, voice: .recording(assetDigest: fixture.voice.digest)))
    #expect(throws: ScopedEditError.invalidVoice) { try edit.scope(in: fixture.episode, acceptedHead: fixture.base, assets: []) }
    let scope = try edit.scope(in: fixture.episode, acceptedHead: fixture.base, assets: [fixture.voice])
    #expect(scope.targetIDs == [.narration(language: .vi)])
    #expect(scope.dependentIDs == [.captions(language: .vi), .mix(language: .vi), .preview(language: .vi), .export(language: .vi)])
    #expect(scope.preservedIDs.contains(.export(language: .en)))
    #expect(scope.preservedIDs.contains(.music))
    #expect(scope.preservedIDs.contains(.visualPreview))
    #expect(fixture.episode.shots.allSatisfy { scope.preservedIDs.contains(.shotRender(shotID: $0.id)) })
}

@Test func staleAndUnresolvedEditScopesAreRefused() {
    let fixture = EditFixture()
    #expect(throws: ScopedEditError.staleBase) { try fixture.grade.scope(in: fixture.episode, acceptedHead: UUID(), assets: []) }
    let missing = EditIntent(baseRevisionID: fixture.base, episodeID: fixture.episode.id,
                             operation: .gradeScene(shotID: UUID(), grade: .darker))
    #expect(throws: ScopedEditError.invalidTarget) { try missing.scope(in: fixture.episode, acceptedHead: fixture.base, assets: []) }
}

@Test func graphRejectsMissingEdgesAndCycles() {
    #expect(throws: ScopedEditError.invalidGraph) { try ArtifactGraph(dependencies: [.music: [.score]]) }
    #expect(throws: ScopedEditError.invalidGraph) {
        try ArtifactGraph(dependencies: [.music: [.score], .score: [.music]])
    }
}

@Test func fingerprintsIgnoreDictionaryOrderButBindRelevantInputsAndActualOutput() throws {
    let id = ArtifactID.mix(language: .vi)
    let output = Data("accepted bytes".utf8)
    let narration = Asset.sha256(of: Data("narration bytes".utf8))
    let music = Asset.sha256(of: Data("music bytes".utf8))
    func fingerprint(inputs: [String: String], dependencies: [ArtifactID: String], tool: String = "mixer-1",
                     provider: String? = "provider-1", settings: [String: String] = ["sampleRate": "48000"]) throws -> String {
        try Artifact.fingerprint(id: id, inputs: inputs, dependencyDigests: dependencies, settings: settings,
                                 schemaVersion: 1, toolRevision: tool, providerRevision: provider)
    }
    let deps: [ArtifactID: String] = [.narration(language: .vi): narration, .music: music]
    let original = try fingerprint(inputs: ["b": "2", "a": "1"], dependencies: deps)
    #expect(original == (try fingerprint(inputs: ["a": "1", "b": "2"], dependencies: [.music: music, .narration(language: .vi): narration])))
    #expect(original != (try fingerprint(inputs: ["a": "2", "b": "2"], dependencies: deps)))
    #expect(original != (try fingerprint(inputs: ["b": "2", "a": "1"], dependencies: deps, tool: "mixer-2")))
    #expect(original != (try fingerprint(inputs: ["b": "2", "a": "1"], dependencies: deps, provider: nil)))
    #expect(original != (try fingerprint(inputs: ["b": "2", "a": "1"], dependencies: deps, settings: ["sampleRate": "44100"])))
    #expect(original != (try fingerprint(inputs: ["b": "2", "a": "1"], dependencies: [.music: narration, .narration(language: .vi): music])))
    let accepted = Artifact(id: id, fingerprint: original, dependencies: Set(deps.keys), outputDigest: Asset.sha256(of: output))
    let graph = try ArtifactGraph(dependencies: [id: Set(deps.keys), .music: [], .narration(language: .vi): []])
    #expect(graph.acceptedCacheHit(id: id, fingerprint: original, actualOutput: output, accepted: [accepted]) == accepted)
    #expect(graph.acceptedCacheHit(id: id, fingerprint: original, actualOutput: Data("changed".utf8), accepted: [accepted]) == nil)
    #expect(graph.acceptedCacheHit(id: id, fingerprint: music, actualOutput: output, accepted: [accepted]) == nil)
    #expect(graph.acceptedCacheHit(id: id, fingerprint: original, actualOutput: output, accepted: [accepted, accepted]) == nil)
}

@Test func commitRejectsUnrelatedRenderChangesEvenWhenTheIntendedGradeIsCorrect() throws {
    let fixture = EditFixture()
    let base = fixture.episode
    func candidate(tamper: Bool) -> Episode {
        .init(id: base.id, brief: base.brief, canonRevisionID: base.canonRevisionID,
              shots: base.shots.enumerated().map { index, shot in
            if index == 2 {
                return .init(id: shot.id, range: shot.range,
                             visual: .init(template: .productCard, palette: .neutral, layers: [.productName], grade: .darker))
            }
            return index == 0 && tamper ? .init(id: shot.id, range: shot.range, visual: shot.visual) : shot
        }, editions: base.editions)
    }
    try fixture.grade.validateResult(candidate(tamper: false), against: base, acceptedHead: fixture.base, assets: [])
    #expect(throws: ScopedEditError.changedPreservedInputs) {
        try fixture.grade.validateResult(candidate(tamper: true), against: base, acceptedHead: fixture.base, assets: [])
    }
    #expect(throws: ScopedEditError.staleBase) {
        try fixture.grade.validateResult(candidate(tamper: false), against: base, acceptedHead: UUID(), assets: [])
    }
}
