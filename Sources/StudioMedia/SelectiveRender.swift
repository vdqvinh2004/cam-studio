import Foundation
import StudioCore

/// The immutable media candidate has no package or publication authority. The app rechecks its
/// attempt epoch and disk head before accepting the candidate or rebuilding invalidated previews.
public enum SelectiveRender {
    public enum Issue: Error, Equatable, Sendable { case scopeChanged }

    public struct Candidate: Sendable {
        public let episode: Episode
        public let createdAssets: [MediaAdmission.Admitted]
        public let scope: EditScope
    }

    @concurrent public static func apply(_ intent: EditIntent, to episode: Episode, acceptedHead: UUID,
                                        approvedScope: EditScope, assets: [MediaAdmission.Admitted],
                                        approvedFacts: [ProductFact] = [], mode: ShotRenderer.Mode,
                                        measuredRanges: [UUID: AudioSampleRange] = [:],
                                        acceptedMusic: MediaAdmission.Admitted? = nil,
                                        acceptedEffects: [ReviewAudio.EffectCue] = [],
                                        characters: [String: CharacterDefinition] = [:],
                                        sceneValidation: ValidationReport? = nil) async throws -> Candidate {
        try Task.checkCancellation()
        let records = assets.map(\.asset)
        let scope = try intent.scope(in: episode, acceptedHead: acceptedHead, assets: records,
                                     effectDigests: acceptedEffects.map { $0.asset.asset.digest })
        guard scope == approvedScope else { throw Issue.scopeChanged }
        try episode.validatePlan(expectedBrief: episode.brief, approvedFacts: approvedFacts, assets: records,
                                 characters: characters, requirePairedScriptLines: false,
                                 validateScenes: false)
        var shots = episode.shots
        var editions = episode.editions
        let sceneSlots = ReviewExport.sceneTextSlots(for: episode, approvedFacts: approvedFacts)
        let sceneLanguage = episode.edition(.en)?.language ?? episode.editions.first?.language ?? .en
        let sceneContext = episode.sceneValidationContext(approvedFacts: approvedFacts, assets: records, characters: characters)
        let output: MediaAdmission.Admitted
        switch intent.operation {
        case let .gradeScene(shotID, grade):
            guard scope.targetIDs == [.shotRender(shotID: shotID)], let i = shots.firstIndex(where: { $0.id == shotID })
            else { throw Issue.scopeChanged }
            let original = shots[i], visual = original.visual
            let replacement = ShotVisual(template: visual.template, palette: visual.palette, layers: visual.layers,
                                         keyframes: visual.keyframes, grade: grade)
            let staged = Shot(id: shotID, range: original.range, visual: replacement)
            output = try await ReviewExport.renderShot(staged, productName: episode.brief.productName, assets: assets,
                                                       mode: mode, language: sceneLanguage,
                                                       lines: sceneSlots.lines, facts: sceneSlots.facts,
                                                       characters: characters)
            let report = visual.layers.compactMap { layer -> SceneV1? in
                if case let .scene(scene) = layer { scene } else { nil }
            }.first.map { SceneValidator.validate($0, context: sceneContext, mode: .draft) }
            shots[i] = Shot(id: shotID, range: original.range, visual: replacement, renderAssetDigest: output.asset.digest,
                            sceneValidation: report)
        case let .changeNarrator(language, voice):
            guard scope.targetIDs == [.narration(language: language)],
                  scope.dependentIDs.contains(.captions(language: language)), scope.dependentIDs.contains(.mix(language: language)),
                  let i = editions.firstIndex(where: { $0.language == language }),
                  let narration = assets.first(where: { $0.asset.digest == voice.assetDigest }) else { throw Issue.scopeChanged }
            let script = editions[i].script
            let captions = try ReviewAudio.captions(for: script, measuredRanges: measuredRanges)
            let staged = CutEdition(language: language, script: script, voice: voice, captions: captions)
            output = try ReviewAudio.mix(edition: staged, narration: narration, music: acceptedMusic, effects: acceptedEffects).asset
            editions[i] = CutEdition(language: language, script: script, voice: voice, captions: captions,
                                     mixAssetDigest: output.asset.digest)
        case let .replaceScene(shotID, scene):
            guard scope.targetIDs == [.shotRender(shotID: shotID)], let i = shots.firstIndex(where: { $0.id == shotID })
            else { throw Issue.scopeChanged }
            let original = shots[i], visual = original.visual
            let replacement = ShotVisual(template: .scene, palette: visual.palette, layers: [.scene(scene)],
                                         keyframes: scene.cameraKeyframes(frameCount: original.range.end - original.range.start),
                                         grade: visual.grade)
            let staged = Shot(id: shotID, range: original.range, visual: replacement)
            output = try await ReviewExport.renderShot(staged, productName: episode.brief.productName, assets: assets,
                                                       mode: mode, language: sceneLanguage,
                                                       lines: sceneSlots.lines, facts: sceneSlots.facts,
                                                       characters: characters)
            let report = sceneValidation?.isPass == true
                ? sceneValidation! : SceneValidator.validate(scene, context: sceneContext, mode: .draft)
            shots[i] = Shot(id: shotID, range: original.range, visual: replacement, renderAssetDigest: output.asset.digest,
                            sceneValidation: report)
        case .setMusic, .setSoundEffects:
            throw Issue.scopeChanged
        }
        try Task.checkCancellation()
        let candidate = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                                shots: shots, editions: editions, audio: episode.audio)
        try intent.validateResult(candidate, against: episode, acceptedHead: acceptedHead, assets: records)
        let existing = assets.first(where: { $0.asset.digest == output.asset.digest })
        guard existing.map({ $0 == output }) != false else { throw Issue.scopeChanged }
        let created = existing == nil ? [output] : []
        try candidate.validatePlan(expectedBrief: episode.brief, approvedFacts: approvedFacts, assets: records + created.map(\.asset),
                                   characters: characters, requirePairedScriptLines: false,
                                   validateScenes: false)
        return Candidate(episode: candidate, createdAssets: created, scope: scope)
    }
}
