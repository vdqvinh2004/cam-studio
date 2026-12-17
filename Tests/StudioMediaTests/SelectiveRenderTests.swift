import Foundation
import StudioCore
import Testing
@testable import StudioMedia

@Test func scopedGradeAndNarratorPreserveUnrelatedAcceptedArtifacts() async throws {
    let language = EditionLanguage.vi
    let head = UUID()
    let brief = ProductBrief(text: "Synthetic product review", productName: "Bình Sao")
    let line = ScriptLine(id: UUID(), text: brief.productName)
    let original = try fixtureAudio(kind: .narration, frames: 48_000)
    let replacement = try fixtureAudio(kind: .narration, frames: 72_000) { frame in
        Int16(5_000 * sin(2 * .pi * 900 * Double(frame) / 48_000))
    }
    let originalVoice = VoiceBinding.recording(assetDigest: original.asset.digest)
    let replacementVoice = VoiceBinding.recording(assetDigest: replacement.asset.digest)
    let oldCue = CaptionCue(lineID: line.id, text: line.text, range: .init(start: 0, end: 48_000))
    let oldMix = try ReviewAudio.mix(edition: .init(language: language, script: [line], voice: originalVoice, captions: [oldCue]),
                                     narration: original, music: nil).asset
    let oldEdition = CutEdition(language: language, script: [line], voice: originalVoice, captions: [oldCue], mixAssetDigest: oldMix.asset.digest)
    let otherEdition = CutEdition(language: .en, script: [line], voice: originalVoice, captions: [oldCue], mixAssetDigest: oldMix.asset.digest)
    let ranges = [FrameRange(start: 0, end: 892), .init(start: 892, end: 896), .init(start: 896, end: 900)]
    var shots: [Shot] = []
    var assets = [original, replacement, oldMix]
    for (range, palette) in zip(ranges, [Palette.neutral, .warm, .cool]) {
        let shot = Shot(id: UUID(), range: range, visual: .init(template: .productCard, palette: palette, layers: [.accent, .productName]))
        if range.start > 0 {
            let rendered = try await ReviewExport.renderShot(shot, productName: brief.productName, assets: [], mode: .photoAndNative)
            assets.append(rendered)
            shots.append(.init(id: shot.id, range: shot.range, visual: shot.visual, renderAssetDigest: rendered.asset.digest))
        } else {
            shots.append(shot)
        }
    }
    let before = Episode(id: UUID(), brief: brief, canonRevisionID: UUID(), shots: shots, editions: [otherEdition, oldEdition])
    let grade = EditIntent(baseRevisionID: head, episodeID: before.id, operation: .gradeScene(shotID: shots[2].id, grade: .darker))
    let voice = EditIntent(baseRevisionID: head, episodeID: before.id, operation: .changeNarrator(language: language, voice: replacementVoice))
    let gradeScope = try grade.scope(in: before, acceptedHead: head, assets: assets.map(\.asset))
    let voiceScope = try voice.scope(in: before, acceptedHead: head, assets: assets.map(\.asset))

    let newGrade = try await SelectiveRender.apply(grade, to: before, acceptedHead: head, approvedScope: gradeScope,
                                                   assets: assets, mode: .photoAndNative)
    #expect(newGrade.createdAssets.map(\.asset.kind) == [.shotRender])
    #expect(newGrade.episode.shots.prefix(2).elementsEqual(before.shots.prefix(2)))
    #expect(newGrade.episode.editions == before.editions)
    #expect(newGrade.episode.shots[2].renderAssetDigest != before.shots[2].renderAssetDigest)
    #expect(newGrade.scope.preservedIDs.contains(.mix(language: language)))

    let timings = [line.id: AudioSampleRange(start: 0, end: 72_000)]
    let newVoice = try await SelectiveRender.apply(voice, to: before, acceptedHead: head, approvedScope: voiceScope,
                                                   assets: assets, mode: .photoAndNative, measuredRanges: timings)
    #expect(newVoice.createdAssets.map(\.asset.kind) == [.mix])
    #expect(newVoice.episode.shots == before.shots)
    #expect(newVoice.episode.edition(.en) == otherEdition)
    #expect(newVoice.episode.edition(language)?.captions.map(\.range) == [try #require(timings[line.id])])
    #expect(newVoice.episode.edition(language)?.mixAssetDigest != oldMix.asset.digest)
    let accepted = try before.record(revisionID: head).assetDigests.map { digest in
        try #require(assets.first { $0.asset.digest == digest })
    }
    for asset in accepted { #expect(Asset.sha256(of: asset.bytes) == asset.asset.digest) }

    await #expect(throws: ScopedEditError.staleBase) {
        try await SelectiveRender.apply(grade, to: before, acceptedHead: UUID(), approvedScope: gradeScope,
                                        assets: assets, mode: .photoAndNative)
    }
    await #expect(throws: SelectiveRender.Issue.scopeChanged) {
        try await SelectiveRender.apply(grade, to: before, acceptedHead: head, approvedScope: voiceScope,
                                        assets: assets, mode: .photoAndNative)
    }
}
