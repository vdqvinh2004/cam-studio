import Foundation
import StudioCore
import Testing

private struct Review {
    let identity = UUID()
    let canon = UUID()
    let fact = ProductFact(id: UUID(), text: .init(en: "It holds 500 mL.", vi: "Bình chứa được 500 mL."))

    var brief: ProductBrief { .init(text: "Review the Cam Flask.", productName: "Cam Flask", facts: [fact]) }

    func episode(ranges: [FrameRange] = [.init(start: 0, end: 300), .init(start: 300, end: 600), .init(start: 600, end: 900)],
                 visual: ShotVisual = .init(template: .productCard, palette: .neutral, layers: [.productName]),
                 claim: UUID? = nil) -> Episode {
        let lineID = UUID()
        return .init(id: identity, brief: brief, canonRevisionID: canon,
              shots: ranges.map { .init(id: UUID(), range: $0, visual: visual) },
              editions: [
                .init(language: .en, script: [.init(id: lineID, text: fact.text.en, factID: claim ?? fact.id)]),
                .init(language: .vi, script: [.init(id: lineID, text: fact.text.vi, factID: claim ?? fact.id)]),
              ])
    }
}

@Test(arguments: [3, 4, 5]) func bilingualPlanSharesOneThirtySecondCut(shotCount: Int) throws {
    let fixture = Review()
    let episode = fixture.episode(ranges: (0..<shotCount).map {
        .init(start: $0 * 900 / shotCount, end: ($0 + 1) * 900 / shotCount)
    })
    let decoded = try JSONDecoder().decode(Episode.self, from: JSONEncoder().encode(episode))
    try decoded.validatePlan(expectedBrief: fixture.brief, assets: [])
    #expect(decoded == episode)
    #expect(decoded.edition(.vi)?.script.first?.text == "Bình chứa được 500 mL.")
}

@Test(arguments: [2, 6]) func cutRejectsUnsupportedShotCounts(count: Int) {
    let fixture = Review()
    let episode = fixture.episode(ranges: (0..<count).map {
        .init(start: $0 * 900 / count, end: ($0 + 1) * 900 / count)
    })
    #expect(throws: CutPlanError.invalidTimeline) { try episode.validatePlan(expectedBrief: fixture.brief, assets: []) }
}

@Test(arguments: [299, 301, 600]) func cutRejectsOverlapGapsOrEmptyShots(secondStart: Int) {
    let fixture = Review()
    let episode = fixture.episode(ranges: [.init(start: 0, end: 300), .init(start: secondStart, end: 600), .init(start: 600, end: 900)])
    #expect(throws: CutPlanError.invalidTimeline) { try episode.validatePlan(expectedBrief: fixture.brief, assets: []) }
}

@Test func cutRequiresExactlyNineHundredFramesAndUniqueShotIDs() {
    let fixture = Review()
    let plan = fixture.episode(ranges: [.init(start: 0, end: 300), .init(start: 300, end: 600), .init(start: 600, end: 899)])
    #expect(throws: CutPlanError.invalidTimeline) { try plan.validatePlan(expectedBrief: fixture.brief, assets: []) }
    let repeated = Episode(id: plan.id, brief: plan.brief, canonRevisionID: plan.canonRevisionID,
                           shots: plan.shots.enumerated().map { index, shot in
        .init(id: plan.shots[0].id, range: .init(start: index * 300, end: (index + 1) * 300), visual: shot.visual)
    }, editions: plan.editions)
    #expect(throws: CutPlanError.duplicateShot) { try repeated.validatePlan(expectedBrief: fixture.brief, assets: []) }
}

@Test func claimsMustMatchTrustedBriefOrCanonTextInTheCorrectLanguage() throws {
    let fixture = Review()
    let canonFact = ProductFact(id: UUID(), text: .init(en: fixture.fact.text.en, vi: fixture.fact.text.vi))
    let plan = fixture.episode(claim: canonFact.id)
    #expect(throws: CutPlanError.unverifiedClaim) { try plan.validatePlan(expectedBrief: fixture.brief, assets: []) }
    try plan.validatePlan(expectedBrief: fixture.brief, approvedFacts: [canonFact], assets: [])
    let falseClaim = Episode(id: plan.id, brief: plan.brief, canonRevisionID: plan.canonRevisionID, shots: plan.shots,
                             editions: [plan.editions[0], .init(language: .vi, script: [
                                .init(id: plan.editions[0].script[0].id, text: "Nặng 500 g.", factID: canonFact.id),
                             ])])
    #expect(throws: CutPlanError.unverifiedClaim) {
        try falseClaim.validatePlan(expectedBrief: fixture.brief, approvedFacts: [canonFact], assets: [])
    }
    let anotherBrief = ProductBrief(text: "Another product", productName: "Cam Flask", facts: [fixture.fact])
    #expect(throws: CutPlanError.invalidBrief) { try plan.validatePlan(expectedBrief: anotherBrief, assets: []) }
}

@Test func providerPlanCannotForgeAcceptedIDsOrUseAcceptedRenderReferences() throws {
    let fixture = Review(), plan = fixture.episode()
    try plan.validateCandidate(expectedEpisodeID: fixture.identity, expectedCanonRevisionID: fixture.canon,
                               expectedBrief: fixture.brief, assets: [])
    #expect(throws: CutPlanError.unexpectedIdentity) {
        try plan.validateCandidate(expectedEpisodeID: UUID(), expectedCanonRevisionID: fixture.canon,
                                   expectedBrief: fixture.brief, assets: [])
    }
    #expect(throws: CutPlanError.unexpectedIdentity) {
        try plan.validateCandidate(expectedEpisodeID: fixture.identity, expectedCanonRevisionID: UUID(),
                                   expectedBrief: fixture.brief, assets: [])
    }
    let forged = Episode(id: plan.id, brief: plan.brief, canonRevisionID: plan.canonRevisionID,
                         shots: plan.shots.map { .init(id: $0.id, range: $0.range, visual: $0.visual, renderAssetDigest: "forged") },
                         editions: plan.editions)
    #expect(throws: CutPlanError.unexpectedOutput) {
        try forged.validateCandidate(expectedEpisodeID: fixture.identity, expectedCanonRevisionID: fixture.canon,
                                     expectedBrief: fixture.brief, assets: [])
    }
}

@Test(arguments: ["  ", " Untrimmed", String(repeating: "ế", count: 2_731)])
func briefMustBeTrimmedAndBoundedInUTF8(text: String) {
    let fixture = Review(), plan = fixture.episode()
    let invalid = ProductBrief(text: text, productName: "Cam Flask", facts: [fixture.fact])
    let episode = Episode(id: plan.id, brief: invalid, canonRevisionID: plan.canonRevisionID, shots: plan.shots, editions: plan.editions)
    #expect(throws: CutPlanError.invalidBrief) { try episode.validatePlan(expectedBrief: invalid, assets: []) }
}

@Test func planRejectsDuplicateLocaleAndMalformedLayerValues() throws {
    let fixture = Review()
    let plan = fixture.episode()
    let duplicate = Episode(id: plan.id, brief: plan.brief, canonRevisionID: plan.canonRevisionID,
                            shots: plan.shots, editions: [plan.editions[0], plan.editions[0]])
    #expect(throws: CutPlanError.invalidEditions) { try duplicate.validatePlan(expectedBrief: fixture.brief, assets: []) }

    let invalid = fixture.episode(visual: .init(template: .productCard, palette: .neutral, layers: [.productName],
                                                keyframes: [.init(frame: 0, scale: .infinity)]))
    #expect(throws: CutPlanError.invalidVisual) { try invalid.validatePlan(expectedBrief: fixture.brief, assets: []) }
    let json = Data(#"{"url":{"path":"/tmp/untrusted.png"}}"#.utf8)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(ShotLayer.self, from: json) }
}

@Test func generatedPhotoMustBeIllustrativeAndUseAResolvedClearedAsset() throws {
    let fixture = Review()
    let asset = Asset(digest: Asset.sha256(of: Data("still".utf8)), kind: .photo, format: .png,
                      provenance: .init(origin: .generated(provider: "Codex", revision: "test"), source: "Fixture", rights: "Cleared"),
                      exportUse: .cleared)
    func plan(illustrative: Bool) -> Episode {
        fixture.episode(visual: .init(template: .photoMotion, palette: .neutral, layers: [
            .photo(.init(assetDigest: asset.digest, illustrative: illustrative)),
        ]))
    }
    #expect(throws: CutPlanError.invalidVisual) { try plan(illustrative: false).validatePlan(expectedBrief: fixture.brief, assets: [asset]) }
    #expect(throws: CutPlanError.invalidVisual) { try plan(illustrative: true).validatePlan(expectedBrief: fixture.brief, assets: []) }
    try plan(illustrative: true).validatePlan(expectedBrief: fixture.brief, assets: [asset])
}

@Test func completedEditionNeedsClearedAudioAndOrderedCaptionsFromSameScript() throws {
    let fixture = Review()
    let plan = fixture.episode()
    #expect(throws: CutPlanError.incompleteEditions) {
        try plan.validateCompleted(expectedBrief: fixture.brief, assets: [])
    }
    func audio(_ kind: Asset.Kind, _ id: String) -> Asset {
        .init(digest: Asset.sha256(of: Data(id.utf8)), kind: kind, format: .wav,
              provenance: .init(origin: .userImport, source: "Fixture", rights: "Cleared"), exportUse: .cleared)
    }
    let narration = audio(.narration, "narration"), mix = audio(.mix, "mix")
    func completed(captionEnd: Int) -> Episode {
        Episode(id: plan.id, brief: plan.brief, canonRevisionID: plan.canonRevisionID, shots: plan.shots,
                editions: plan.editions.map { edition in
            let script = edition.script[0]
            return .init(language: edition.language, script: edition.script,
                         voice: .recording(assetDigest: narration.digest),
                         captions: [.init(lineID: script.id, text: script.text, range: .init(start: 48_000, end: captionEnd))],
                         mixAssetDigest: mix.digest)
        })
    }
    let valid = completed(captionEnd: 144_000)
    try valid.validateCompleted(expectedBrief: fixture.brief, assets: [narration, mix])
    #expect(Set(valid.record(revisionID: UUID()).assetDigests) == [narration.digest, mix.digest])
    #expect(throws: CutPlanError.invalidCaptions) {
        try completed(captionEnd: 1_440_001).validateCompleted(expectedBrief: fixture.brief, assets: [narration, mix])
    }
    #expect(throws: CutPlanError.invalidVoice) { try valid.validateCompleted(expectedBrief: fixture.brief, assets: [mix]) }
}

@Test func planRefusesPerEditionScriptLineIDsWithAClearReason() throws {
    let fixture = Review()
    let plan = fixture.episode()
    let perEdition = Episode(id: plan.id, brief: plan.brief, canonRevisionID: plan.canonRevisionID, shots: plan.shots,
                             editions: plan.editions.map { edition in
        CutEdition(language: edition.language, script: edition.script.map { line in
            ScriptLine(id: UUID(), text: line.text, factID: line.factID)
        })
    })
    let error = #expect(throws: CutPlanError.invalidEditions) {
        try perEdition.validatePlan(expectedBrief: fixture.brief, assets: [])
    }
    #expect(error == .invalidEditions)
    #expect(throws: CutPlanError.invalidEditions) {
        try perEdition.validateCandidate(expectedEpisodeID: fixture.identity, expectedCanonRevisionID: fixture.canon,
                                         expectedBrief: fixture.brief, assets: [])
    }
    // Legacy photo/product-card exports may explicitly skip pairing; scene plans cannot.
    try plan.validatePlan(expectedBrief: fixture.brief, assets: [], requirePairedScriptLines: false)
}
