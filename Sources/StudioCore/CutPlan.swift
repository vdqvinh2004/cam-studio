import Foundation

public struct LocalizedText: Codable, Equatable, Sendable {
    public let en: String
    public let vi: String

    public init(en: String, vi: String) {
        self.en = en
        self.vi = vi
    }

    public subscript(language: EditionLanguage) -> String { language == .en ? en : vi }
}

public struct ProductFact: Codable, Equatable, Sendable {
    public let id: UUID
    public let text: LocalizedText

    public init(id: UUID, text: LocalizedText) {
        self.id = id
        self.text = text
    }
}

public struct ProductBrief: Codable, Equatable, Sendable {
    public let text: String
    public let productName: String
    public let facts: [ProductFact]

    public init(text: String, productName: String, facts: [ProductFact] = []) {
        self.text = text
        self.productName = productName
        self.facts = facts
    }
}

public struct FrameRange: Codable, Equatable, Sendable {
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

public enum Palette: String, Codable, Sendable {
    case neutral, warm, cool
}

public enum ShotGrade: String, Codable, Sendable {
    case neutral, darker, brighter
}

public struct PhotoLayer: Codable, Equatable, Sendable {
    public let assetDigest: String
    public let illustrative: Bool

    public init(assetDigest: String, illustrative: Bool) {
        self.assetDigest = assetDigest
        self.illustrative = illustrative
    }
}

public enum ShotLayer: Codable, Equatable, Sendable {
    case photo(PhotoLayer), productName, accent
}

public struct CameraKeyframe: Codable, Equatable, Sendable {
    /// Position in the shot's own frame range, starting at zero.
    public let frame: Int
    public let scale: Double
    /// Translations are fractions of the output dimensions.
    public let x: Double
    public let y: Double

    public init(frame: Int, scale: Double = 1, x: Double = 0, y: Double = 0) {
        self.frame = frame
        self.scale = scale
        self.x = x
        self.y = y
    }
}

public struct ShotVisual: Codable, Equatable, Sendable {
    public enum Template: String, Codable, Sendable { case photoMotion, productCard }

    public let template: Template
    public let palette: Palette
    public let layers: [ShotLayer]
    public let keyframes: [CameraKeyframe]
    public let grade: ShotGrade

    public init(template: Template, palette: Palette, layers: [ShotLayer],
                keyframes: [CameraKeyframe] = [], grade: ShotGrade = .neutral) {
        self.template = template
        self.palette = palette
        self.layers = layers
        self.keyframes = keyframes
        self.grade = grade
    }
}

public struct Shot: Codable, Equatable, Sendable {
    public let id: UUID
    public let range: FrameRange
    public let visual: ShotVisual
    public let renderAssetDigest: String?

    public init(id: UUID, range: FrameRange, visual: ShotVisual, renderAssetDigest: String? = nil) {
        self.id = id
        self.range = range
        self.visual = visual
        self.renderAssetDigest = renderAssetDigest
    }
}

public struct ScriptLine: Codable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    /// A nil claim ID permits the exact reviewed product name, not free-form copy.
    public let factID: UUID?

    public init(id: UUID, text: String, factID: UUID? = nil) {
        self.id = id
        self.text = text
        self.factID = factID
    }
}

public struct AudioSampleRange: Codable, Equatable, Sendable {
    public static let sampleRate = 48_000
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }

    public var startMilliseconds: Int { start / 48 }
    public var endMilliseconds: Int { end / 48 }
}

public struct CaptionCue: Codable, Equatable, Sendable {
    public let lineID: UUID
    public let text: String
    public let range: AudioSampleRange

    public init(lineID: UUID, text: String, range: AudioSampleRange) {
        self.lineID = lineID
        self.text = text
        self.range = range
    }
}

public struct PresetVoice: Codable, Equatable, Sendable {
    public let engine: String
    public let modelRevision: String
    public let preset: String

    public init(engine: String, modelRevision: String, preset: String) {
        self.engine = engine
        self.modelRevision = modelRevision
        self.preset = preset
    }
}

public enum VoiceBinding: Codable, Equatable, Sendable {
    case recording(assetDigest: String)
    case preset(PresetVoice, assetDigest: String)

    public var assetDigest: String {
        switch self {
        case let .recording(digest), let .preset(_, digest): digest
        }
    }

    func validate(asset: Asset?) throws {
        guard let asset, asset.digest == assetDigest, asset.kind == .narration, asset.isExportable else {
            throw CutPlanError.invalidVoice
        }
        switch self {
        case .recording:
            guard asset.provenance.origin == .userImport else { throw CutPlanError.invalidVoice }
        case let .preset(voice, _):
            guard asset.provenance.origin == .preset(engine: voice.engine, modelRevision: voice.modelRevision, preset: voice.preset)
            else { throw CutPlanError.invalidVoice }
        }
    }
}

public struct CutEdition: Codable, Equatable, Sendable {
    public let language: EditionLanguage
    public let script: [ScriptLine]
    public let voice: VoiceBinding?
    public let captions: [CaptionCue]
    public let mixAssetDigest: String?

    public init(language: EditionLanguage, script: [ScriptLine], voice: VoiceBinding? = nil,
                captions: [CaptionCue] = [], mixAssetDigest: String? = nil) {
        self.language = language
        self.script = script
        self.voice = voice
        self.captions = captions
        self.mixAssetDigest = mixAssetDigest
    }
}

public enum CutPlanError: Error, Equatable, Sendable {
    case invalidBrief, invalidFacts, unverifiedClaim, invalidTimeline, duplicateShot, invalidVisual
    case duplicateAsset, invalidEditions, incompleteEditions, invalidVoice, invalidCaptions, invalidMix
    case unexpectedIdentity, unexpectedOutput
}

public struct Episode: Codable, Equatable, Sendable {
    public static let framesPerSecond = 30
    public static let durationSeconds = 30
    public static let frameCount = framesPerSecond * durationSeconds

    public let id: UUID
    public let brief: ProductBrief
    public let canonRevisionID: UUID
    public let shots: [Shot]
    public let editions: [CutEdition]

    public init(id: UUID, brief: ProductBrief, canonRevisionID: UUID, shots: [Shot] = [], editions: [CutEdition] = []) {
        self.id = id
        self.brief = brief
        self.canonRevisionID = canonRevisionID
        self.shots = shots
        self.editions = editions
    }

    public func edition(_ language: EditionLanguage) -> CutEdition? { editions.first { $0.language == language } }

    public func record(revisionID: UUID) -> EpisodeRecord {
        let visuals = shots.flatMap { shot in
            shot.visual.layers.compactMap { layer -> String? in
                if case let .photo(photo) = layer { return photo.assetDigest }
                return nil
            } + [shot.renderAssetDigest].compactMap { $0 }
        }
        let audio = editions.flatMap { [$0.voice?.assetDigest, $0.mixAssetDigest].compactMap { $0 } }
        return .init(reference: .init(episodeID: id, revisionID: revisionID), canonRevisionID: canonRevisionID,
                     assetDigests: Set(visuals + audio).sorted())
    }

    /// A provider can plan but not choose accepted identities or bind completed outputs.
    public func validateCandidate(expectedEpisodeID: UUID, expectedCanonRevisionID: UUID, expectedBrief: ProductBrief,
                                  approvedFacts: [ProductFact] = [], assets: [Asset]) throws {
        guard id == expectedEpisodeID, canonRevisionID == expectedCanonRevisionID else { throw CutPlanError.unexpectedIdentity }
        guard shots.allSatisfy({ $0.renderAssetDigest == nil }),
              editions.allSatisfy({ $0.voice == nil && $0.captions.isEmpty && $0.mixAssetDigest == nil })
        else { throw CutPlanError.unexpectedOutput }
        try validatePlan(expectedBrief: expectedBrief, approvedFacts: approvedFacts, assets: assets)
    }

    public func validatePlan(expectedBrief: ProductBrief, approvedFacts: [ProductFact] = [], assets: [Asset]) throws {
        try validate(expectedBrief: expectedBrief, approvedFacts: approvedFacts, assets: assets, quality: .plan)
    }

    public func validateCompleted(expectedBrief: ProductBrief, approvedFacts: [ProductFact] = [], assets: [Asset]) throws {
        try validate(expectedBrief: expectedBrief, approvedFacts: approvedFacts, assets: assets, quality: .completed)
    }

    /// Drafts may be empty or have one edition; every populated field is still validated.
    public func validateDraft(expectedBrief: ProductBrief, approvedFacts: [ProductFact] = [], assets: [Asset]) throws {
        try validate(expectedBrief: expectedBrief, approvedFacts: approvedFacts, assets: assets, quality: .draft)
    }

    private enum Quality { case draft, plan, completed }

    private func validate(expectedBrief: ProductBrief, approvedFacts: [ProductFact], assets: [Asset], quality: Quality) throws {
        guard brief == expectedBrief, validCutText(brief.text, limit: 8192), validCutText(brief.productName, limit: 256)
        else { throw CutPlanError.invalidBrief }
        var facts: [UUID: LocalizedText] = [:]
        for fact in expectedBrief.facts + approvedFacts {
            guard validCutText(fact.text.en), validCutText(fact.text.vi),
                  facts[fact.id].map({ $0 == fact.text }) != false else { throw CutPlanError.invalidFacts }
            facts[fact.id] = fact.text
        }
        var assetsByDigest: [String: Asset] = [:]
        for asset in assets {
            guard assetsByDigest.updateValue(asset, forKey: asset.digest) == nil else { throw CutPlanError.duplicateAsset }
        }
        if quality != .draft || !shots.isEmpty {
            guard (3...5).contains(shots.count) else { throw CutPlanError.invalidTimeline }
            guard Set(shots.map(\.id)).count == shots.count else { throw CutPlanError.duplicateShot }
            var end = 0
            for shot in shots {
                guard shot.range.start == end, shot.range.end > end, shot.range.end <= Self.frameCount
                else { throw CutPlanError.invalidTimeline }
                try shot.validateVisual(assets: assetsByDigest)
                end = shot.range.end
            }
            guard end == Self.frameCount else { throw CutPlanError.invalidTimeline }
        }
        let languages = Set(editions.map(\.language))
        guard languages.count == editions.count, quality == .draft || languages == [.en, .vi] else {
            throw CutPlanError.invalidEditions
        }
        for edition in editions {
            try edition.validate(productName: expectedBrief.productName, facts: facts, assets: assetsByDigest,
                                 completed: quality == .completed)
        }
    }
}

private extension Shot {
    func validateVisual(assets: [String: Asset]) throws {
        guard (1...3).contains(visual.layers.count), visual.keyframes.count <= 16 else { throw CutPlanError.invalidVisual }
        var photoCount = 0, nameCount = 0, accentCount = 0
        for layer in visual.layers {
            switch layer {
            case let .photo(photo):
                photoCount += 1
                guard let asset = assets[photo.assetDigest], asset.kind == .photo, asset.isExportable
                else { throw CutPlanError.invalidVisual }
                if case .generated = asset.provenance.origin, !photo.illustrative { throw CutPlanError.invalidVisual }
            case .productName: nameCount += 1
            case .accent: accentCount += 1
            }
        }
        guard photoCount == (visual.template == .photoMotion ? 1 : 0), nameCount <= 1, accentCount <= 1
        else { throw CutPlanError.invalidVisual }
        var previous = -1
        for keyframe in visual.keyframes {
            guard keyframe.frame > previous, keyframe.frame < range.end - range.start,
                  (0.25...4).contains(keyframe.scale), (-1...1).contains(keyframe.x), (-1...1).contains(keyframe.y)
            else { throw CutPlanError.invalidVisual }
            previous = keyframe.frame
        }
        if let digest = renderAssetDigest {
            guard let asset = assets[digest], asset.kind == .shotRender, asset.isExportable else { throw CutPlanError.invalidVisual }
        }
    }
}

private extension CutEdition {
    func validate(productName: String, facts: [UUID: LocalizedText], assets: [String: Asset], completed: Bool) throws {
        guard (1...64).contains(script.count), Set(script.map(\.id)).count == script.count else {
            throw CutPlanError.invalidEditions
        }
        for line in script {
            let trusted: String? = if let id = line.factID { facts[id]?[language] } else { productName }
            guard let trusted, trusted.utf8.elementsEqual(line.text.utf8) else { throw CutPlanError.unverifiedClaim }
        }
        if completed && (voice == nil || mixAssetDigest == nil || captions.isEmpty) { throw CutPlanError.incompleteEditions }
        if let voice { try voice.validate(asset: assets[voice.assetDigest]) }
        if let digest = mixAssetDigest {
            guard let mix = assets[digest], mix.kind == .mix, mix.isExportable, voice != nil else { throw CutPlanError.invalidMix }
        }
        if !captions.isEmpty {
            guard captions.count == script.count else { throw CutPlanError.invalidCaptions }
            var end = 0
            for (cue, line) in zip(captions, script) {
                let range = cue.range
                guard cue.lineID == line.id, cue.text.utf8.elementsEqual(line.text.utf8), range.start >= end,
                      range.endMilliseconds > range.startMilliseconds,
                      range.end <= Episode.durationSeconds * AudioSampleRange.sampleRate
                else { throw CutPlanError.invalidCaptions }
                end = range.end
            }
        }
    }
}

func validCutText(_ text: String, limit: Int = 1024) -> Bool {
    !text.isEmpty && text.utf8.count <= limit && text == text.trimmingCharacters(in: .whitespacesAndNewlines)
}
