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
    case photo(PhotoLayer), productName, accent, scene(SceneV1)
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
    public enum Template: String, Codable, Sendable { case photoMotion, productCard, scene }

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

private let storedReportKey = CodingUserInfoKey(rawValue: "CamStudio.storedSceneReports")!
private typealias StoredReportSource = (bytes: Data, ranges: [Int: Range<Int>])

public struct Shot: Codable, Equatable, Sendable {
    public let id: UUID
    public let range: FrameRange
    public let visual: ShotVisual
    public let renderAssetDigest: String?
    public let sceneValidation: ValidationReport?
    fileprivate let unreadableSceneValidation: Data?

    enum CodingKeys: String, CodingKey {
        case id, range, visual, renderAssetDigest, sceneValidation
    }

    public init(id: UUID, range: FrameRange, visual: ShotVisual, renderAssetDigest: String? = nil,
                sceneValidation: ValidationReport? = nil) {
        self.id = id
        self.range = range
        self.visual = visual
        self.renderAssetDigest = renderAssetDigest
        self.sceneValidation = sceneValidation
        unreadableSceneValidation = nil
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        range = try container.decode(FrameRange.self, forKey: .range)
        visual = try container.decode(ShotVisual.self, forKey: .visual)
        renderAssetDigest = try container.decodeIfPresent(String.self, forKey: .renderAssetDigest)
        var report: ValidationReport?
        var unreadable: Data?
        do {
            report = try container.decodeIfPresent(ValidationReport.self, forKey: .sceneValidation)
        } catch {
            let path = decoder.codingPath
            guard path.count == 2, path[0].stringValue == "shots", let index = path[1].intValue,
                  let source = decoder.userInfo[storedReportKey] as? StoredReportSource,
                  let range = source.ranges[index] else { throw error }
            let start = source.bytes.startIndex
            unreadable = source.bytes.subdata(in: (start + range.lowerBound)..<(start + range.upperBound))
        }
        sceneValidation = report
        unreadableSceneValidation = unreadable
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(range, forKey: .range)
        try container.encode(visual, forKey: .visual)
        try container.encodeIfPresent(renderAssetDigest, forKey: .renderAssetDigest)
        if let unreadableSceneValidation {
            guard encoder.userInfo[storedReportKey] as? Bool == true else {
                throw EncodingError.invalidValue(unreadableSceneValidation, .init(codingPath: encoder.codingPath,
                    debugDescription: "Unreadable scene reports require the package JSON writer"))
            }
            try container.encodeNil(forKey: .sceneValidation)
        } else {
            try container.encodeIfPresent(sceneValidation, forKey: .sceneValidation)
        }
    }

    package var hasUnreadableSceneValidation: Bool { unreadableSceneValidation != nil }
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
    case invalidScore, invalidMusic, invalidEffects
    case unexpectedIdentity, unexpectedOutput
}

package struct CutPlanViolation: Error {
    package let error: CutPlanError
    package let path: String
    package let rule: String

    init(_ error: CutPlanError, _ path: String, _ rule: String) {
        self.error = error
        self.path = path
        self.rule = rule
    }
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
    public let audio: EpisodeAudio?

    public init(id: UUID, brief: ProductBrief, canonRevisionID: UUID, shots: [Shot] = [], editions: [CutEdition] = [],
                audio: EpisodeAudio? = nil) {
        self.id = id
        self.brief = brief
        self.canonRevisionID = canonRevisionID
        self.shots = shots
        self.editions = editions
        self.audio = audio
    }

    package static func decodePackageJSON(_ data: Data, maxBytes: Int) throws -> Self {
        let ranges = try SceneV1.scanEpisodeJSON(data, maxBytes: maxBytes)
        let decoder = JSONDecoder()
        decoder.userInfo[storedReportKey] = (bytes: data, ranges: ranges)
        return try decoder.decode(Self.self, from: data)
    }

    package func encodePackageJSON(using encoder: JSONEncoder, maxBytes: Int) throws -> Data {
        guard shots.contains(where: \.hasUnreadableSceneValidation) else { return try encoder.encode(self) }
        encoder.userInfo[storedReportKey] = true
        defer { encoder.userInfo[storedReportKey] = nil }
        var bytes = try encoder.encode(self)
        let ranges = try SceneV1.scanEpisodeJSON(bytes, maxBytes: maxBytes)
        // Codable cannot emit literal JSON. Replace only the generated report placeholders, back to front.
        for index in shots.indices.reversed() {
            guard let report = shots[index].unreadableSceneValidation else { continue }
            guard let range = ranges[index] else {
                throw EncodingError.invalidValue(report, .init(codingPath: [], debugDescription: "Missing scene report placeholder"))
            }
            bytes.replaceSubrange(range, with: report)
        }
        return bytes
    }

    public func edition(_ language: EditionLanguage) -> CutEdition? { editions.first { $0.language == language } }

    /// True when a shot uses the 002 scene template and therefore resolves script line slots through paired editions.
    public var hasSceneShot: Bool {
        shots.contains { shot in
            shot.visual.layers.contains { layer in
                if case .scene = layer { return true }
                return false
            }
        }
    }

    /// Pairs script lines across language editions only when their explicit line ID matches one-to-one
    /// with the same claim identity in every edition. Unpaired, conflicting or position-only lines are
    /// omitted so scenes referencing them are refused as bad references.
    public var sceneLineTexts: [String: LocalizedText] { sceneScriptLinePairing.texts }

    /// Script line IDs a scene may reference for one edition; IDs must match explicitly across editions.
    public func sceneLineIDs(for language: EditionLanguage) -> [String] {
        guard editions.contains(where: { $0.language == language }) else { return [] }
        return sceneScriptLinePairing.texts.keys.sorted()
    }

    /// The episode brief facts plus approved canon facts, merged the same way export resolves them.
    public func sceneProductFacts(approvedFacts: [ProductFact] = []) -> [ProductFact] {
        var order: [UUID] = []
        var byID: [UUID: ProductFact] = [:]
        for fact in brief.facts + approvedFacts {
            if byID[fact.id] == nil { order.append(fact.id) }
            byID[fact.id] = fact
        }
        return order.compactMap { byID[$0] }
    }

    /// One shared resolution of scene line and fact text used by validation, lint, acceptance and export.
    public func sceneTextSlots(approvedFacts: [ProductFact] = []) -> (lines: [String: LocalizedText], facts: [String: LocalizedText]) {
        let facts = sceneProductFacts(approvedFacts: approvedFacts)
        return (sceneLineTexts, Dictionary(uniqueKeysWithValues: facts.map { ($0.id.uuidString, $0.text) }))
    }

    /// Scene validation context built from the shared text resolution. Line IDs must resolve in every shipping edition.
    public func sceneValidationContext(approvedFacts: [ProductFact] = [], assets: [Asset],
                                       characters: [String: CharacterDefinition] = [:],
                                       releasedStyles: Set<SceneStyle>? = nil) -> SceneValidationContext {
        let slots = sceneTextSlots(approvedFacts: approvedFacts)
        let assetInfo = assets.reduce(into: [String: SceneValidationContext.AssetInfo]()) { result, asset in
            result[asset.digest] = .init(kind: asset.kind.rawValue,
                                         exportUse: asset.exportUse == .cleared ? "cleared" : "pending")
        }
        let lineIDs: [String]
        if let first = editions.first?.language {
            var allowed = Set(sceneLineIDs(for: first))
            for edition in editions.dropFirst() { allowed.formIntersection(sceneLineIDs(for: edition.language)) }
            lineIDs = allowed.sorted()
        } else {
            lineIDs = []
        }
        let characterChoices = characters.mapValues {
            SceneValidationContext.CharacterChoices(poses: $0.poses, expressions: $0.expressions)
        }
        return SceneValidationContext(lines: lineIDs, facts: slots.facts.keys.sorted(),
                                      characters: characterChoices, assets: assetInfo,
                                      releasedStyles: releasedStyles, productName: brief.productName,
                                      lineTexts: slots.lines, factTexts: slots.facts)
    }

    private struct SceneScriptLinePairing {
        let texts: [String: LocalizedText]
    }

    private var sceneScriptLinePairing: SceneScriptLinePairing {
        let editionLanguages = Set(editions.map(\.language))
        guard !editions.isEmpty, editionLanguages.count == editions.count else { return .init(texts: [:]) }
        var occurrences: [UUID: [(language: EditionLanguage, line: ScriptLine)]] = [:]
        for edition in editions {
            for line in edition.script {
                occurrences[line.id, default: []].append((edition.language, line))
            }
        }
        var texts: [String: LocalizedText] = [:]
        for (id, group) in occurrences {
            let grouped = Dictionary(grouping: group, by: \.language)
            guard grouped.count == editionLanguages.count,
                  grouped.values.allSatisfy({ $0.count == 1 }),
                  let first = group.first?.line,
                  group.allSatisfy({ $0.line.factID == first.factID }),
                  first.factID != nil || group.allSatisfy({ $0.line.text == first.text })
            else { continue }
            let en = grouped[.en]?.first?.line.text
            let vi = grouped[.vi]?.first?.line.text
            let fallback = en ?? vi ?? first.text
            texts[id.uuidString] = LocalizedText(en: en ?? fallback, vi: vi ?? fallback)
        }
        return .init(texts: texts)
    }

    public func record(revisionID: UUID) -> EpisodeRecord {
        let visuals = shots.flatMap { shot in
            shot.visual.layers.flatMap { layer -> [String] in
                switch layer {
                case let .photo(photo): return [photo.assetDigest]
                case let .scene(scene): return scene.nodes.compactMap { $0.kind == .image ? $0.assetDigest : nil }
                case .productName, .accent: return []
                }
            } + [shot.renderAssetDigest].compactMap { $0 }
        }
        var audioDigests = editions.flatMap { [$0.voice?.assetDigest, $0.mixAssetDigest].compactMap { $0 } }
        if let audio {
            if let score = audio.scoreAssetDigest { audioDigests.append(score) }
            if let music = audio.musicAssetDigest { audioDigests.append(music) }
            audioDigests.append(contentsOf: audio.effectCues.map(\.assetDigest))
        }
        return .init(reference: .init(episodeID: id, revisionID: revisionID), canonRevisionID: canonRevisionID,
                     assetDigests: Set(visuals + audioDigests).sorted())
    }

    /// A provider can plan but not choose accepted identities or bind completed outputs.
    public func validateCandidate(expectedEpisodeID: UUID, expectedCanonRevisionID: UUID, expectedBrief: ProductBrief,
                                  approvedFacts: [ProductFact] = [], assets: [Asset],
                                  characters: [String: CharacterDefinition] = [:]) throws {
        do throws(CutPlanViolation) {
            try validateProviderCandidate(expectedEpisodeID: expectedEpisodeID, expectedCanonRevisionID: expectedCanonRevisionID,
                                          expectedBrief: expectedBrief, approvedFacts: approvedFacts, assets: assets,
                                          characters: characters)
        } catch { throw error.error }
    }

    package func validateProviderCandidate(expectedEpisodeID: UUID, expectedCanonRevisionID: UUID, expectedBrief: ProductBrief,
                                           approvedFacts: [ProductFact], assets: [Asset],
                                           characters: [String: CharacterDefinition] = [:]) throws(CutPlanViolation) {
        guard id == expectedEpisodeID else { throw .init(.unexpectedIdentity, "$.id", "must match the requested episode") }
        guard canonRevisionID == expectedCanonRevisionID else {
            throw .init(.unexpectedIdentity, "$.canonRevisionID", "must match the pinned canon revision")
        }
        if let i = shots.firstIndex(where: { $0.renderAssetDigest != nil }) {
            throw .init(.unexpectedOutput, "$.shots[\(i)].renderAssetDigest", "rendered outputs are not allowed in plans")
        }
        if audio != nil {
            throw .init(.unexpectedOutput, "$.audio", "audio bindings are not allowed in plans")
        }
        for (i, edition) in editions.enumerated() {
            let path = "$.editions[\(i)]"
            if edition.voice != nil { throw .init(.unexpectedOutput, path + ".voice", "voice bindings are not allowed in plans") }
            if !edition.captions.isEmpty { throw .init(.unexpectedOutput, path + ".captions", "captions must be empty in plans") }
            if edition.mixAssetDigest != nil { throw .init(.unexpectedOutput, path + ".mixAssetDigest", "mixes are not allowed in plans") }
        }
        try validate(expectedBrief: expectedBrief, approvedFacts: approvedFacts, assets: assets,
                     characters: characters, quality: .plan, requirePairedScriptLines: true,
                     validateScenes: true)
    }

    public func validatePlan(expectedBrief: ProductBrief, approvedFacts: [ProductFact] = [], assets: [Asset],
                             characters: [String: CharacterDefinition] = [:],
                             requirePairedScriptLines: Bool = true, validateScenes: Bool = true) throws {
        do throws(CutPlanViolation) {
            try validate(expectedBrief: expectedBrief, approvedFacts: approvedFacts, assets: assets,
                         characters: characters, quality: .plan,
                         requirePairedScriptLines: requirePairedScriptLines, validateScenes: validateScenes)
        } catch { throw error.error }
    }

    public func validateCompleted(expectedBrief: ProductBrief, approvedFacts: [ProductFact] = [], assets: [Asset],
                                  characters: [String: CharacterDefinition] = [:],
                                  requirePairedScriptLines: Bool = true) throws {
        do throws(CutPlanViolation) {
            try validate(expectedBrief: expectedBrief, approvedFacts: approvedFacts, assets: assets,
                         characters: characters, quality: .completed,
                         requirePairedScriptLines: requirePairedScriptLines, validateScenes: true)
        } catch { throw error.error }
    }

    /// Drafts may be empty or have one edition; every populated field is still validated.
    public func validateDraft(expectedBrief: ProductBrief, approvedFacts: [ProductFact] = [], assets: [Asset],
                              characters: [String: CharacterDefinition] = [:],
                              requirePairedScriptLines: Bool = true, validateScenes: Bool = true) throws {
        do throws(CutPlanViolation) {
            try validate(expectedBrief: expectedBrief, approvedFacts: approvedFacts, assets: assets,
                         characters: characters, quality: .draft,
                         requirePairedScriptLines: requirePairedScriptLines, validateScenes: validateScenes)
        } catch { throw error.error }
    }

    private enum Quality { case draft, plan, completed }

    private func validate(expectedBrief: ProductBrief, approvedFacts: [ProductFact], assets: [Asset],
                          characters: [String: CharacterDefinition], quality: Quality,
                          requirePairedScriptLines: Bool, validateScenes: Bool) throws(CutPlanViolation) {
        guard brief == expectedBrief else { throw .init(.invalidBrief, "$.brief", "must match the approved brief") }
        guard validCutText(brief.text, limit: 8192) else { throw .init(.invalidBrief, "$.brief.text", "invalid brief text") }
        guard validCutText(brief.productName, limit: 256) else { throw .init(.invalidBrief, "$.brief.productName", "invalid product name") }
        var facts: [UUID: LocalizedText] = [:]
        for (i, fact) in (expectedBrief.facts + approvedFacts).enumerated() {
            let path = i < expectedBrief.facts.count ? "$.brief.facts[\(i)]" : "$.approvedFacts[\(i - expectedBrief.facts.count)]"
            guard validCutText(fact.text.en) else { throw .init(.invalidFacts, path + ".text.en", "invalid fact text") }
            guard validCutText(fact.text.vi) else { throw .init(.invalidFacts, path + ".text.vi", "invalid fact text") }
            guard facts[fact.id].map({ $0 == fact.text }) != false else { throw .init(.invalidFacts, path + ".id", "conflicting fact ID") }
            facts[fact.id] = fact.text
        }
        var assetsByDigest: [String: Asset] = [:]
        for (i, asset) in assets.enumerated() {
            guard assetsByDigest.updateValue(asset, forKey: asset.digest) == nil else {
                throw .init(.duplicateAsset, "$.selectedAssets[\(i)].digest", "duplicate asset digest")
            }
        }
        if let audio {
            try audio.validate(assets: assetsByDigest, path: "$.audio")
        }
        if requirePairedScriptLines {
            try validatePairedScriptLineIDs(in: editions)
        }
        let sceneContexts = [sceneValidationContext(approvedFacts: approvedFacts, assets: assets, characters: characters)]
        if quality != .draft || !shots.isEmpty {
            guard (3...5).contains(shots.count) else { throw .init(.invalidTimeline, "$.shots", "expected 3–5 shots") }
            var ids = Set<UUID>()
            for (i, shot) in shots.enumerated() where !ids.insert(shot.id).inserted {
                throw .init(.duplicateShot, "$.shots[\(i)].id", "duplicate shot ID")
            }
            var end = 0
            for (i, shot) in shots.enumerated() {
                let path = "$.shots[\(i)]"
                guard shot.range.start == end else { throw .init(.invalidTimeline, path + ".range.start", "expected the previous end frame (or zero)") }
                guard shot.range.end > end, shot.range.end <= Self.frameCount else {
                    throw .init(.invalidTimeline, path + ".range.end", "end must follow start and stay within the episode")
                }
                try shot.validateVisual(assets: assetsByDigest, sceneContexts: sceneContexts, path: path,
                                        validateScenes: validateScenes)
                end = shot.range.end
            }
            guard end == Self.frameCount else {
                throw .init(.invalidTimeline, "$.shots[\(shots.count - 1)].range.end", "final end must equal the episode frame count")
            }
        }
        var languages = Set<EditionLanguage>()
        for (i, edition) in editions.enumerated() where !languages.insert(edition.language).inserted {
            throw .init(.invalidEditions, "$.editions[\(i)].language", "duplicate edition language")
        }
        guard quality == .draft || languages == [.en, .vi] else { throw .init(.invalidEditions, "$.editions", "expected EN and VI editions") }
        for (i, edition) in editions.enumerated() {
            try edition.validate(productName: expectedBrief.productName, facts: facts, assets: assetsByDigest,
                                 completed: quality == .completed, path: "$.editions[\(i)]")
        }
    }

    /// Pairing is only possible when EN and VI scripts carry the same line IDs in corresponding positions.
    private func validatePairedScriptLineIDs(in editions: [CutEdition]) throws(CutPlanViolation) {
        guard editions.filter({ $0.language == .en }).count == 1,
              editions.filter({ $0.language == .vi }).count == 1,
              let enIndex = editions.firstIndex(where: { $0.language == .en }),
              let viIndex = editions.firstIndex(where: { $0.language == .vi }) else { return }
        let en = editions[enIndex].script
        let vi = editions[viIndex].script
        guard en.count == vi.count else {
            throw .init(.invalidEditions, "$.editions[\(viIndex)].script",
                        "expected \(en.count) script lines with IDs matching the EN edition")
        }
        for index in en.indices where en[index].id != vi[index].id {
            throw .init(.invalidEditions, "$.editions[\(viIndex)].script[\(index)].id",
                        "must match the EN edition's script line ID")
        }
        for index in en.indices where en[index].factID != vi[index].factID {
            throw .init(.invalidEditions, "$.editions[\(viIndex)].script[\(index)].factID",
                        "must match the EN edition's script line factID")
        }
    }

}

private extension Shot {
    func validateVisual(assets: [String: Asset], sceneContexts: [SceneValidationContext],
                        path: String, validateScenes: Bool) throws(CutPlanViolation) {
        let visualPath = path + ".visual"
        guard (1...3).contains(visual.layers.count) else { throw .init(.invalidVisual, visualPath + ".layers", "expected 1–3 layers") }
        guard visual.keyframes.count <= 16 else { throw .init(.invalidVisual, visualPath + ".keyframes", "expected at most 16 keyframes") }
        var photoCount = 0, nameCount = 0, accentCount = 0, sceneCount = 0
        for (i, layer) in visual.layers.enumerated() {
            let layerPath = "\(visualPath).layers[\(i)]"
            switch layer {
            case let .photo(photo):
                photoCount += 1
                guard let asset = assets[photo.assetDigest], asset.kind == .photo, asset.isExportable else {
                    throw .init(.invalidVisual, layerPath + ".photo._0.assetDigest", "expected a selected exportable photo")
                }
                if case .generated = asset.provenance.origin, !photo.illustrative {
                    throw .init(.invalidVisual, layerPath + ".photo._0.illustrative", "generated photo must be marked illustrative")
                }
            case .productName: nameCount += 1
            case .accent: accentCount += 1
            case let .scene(scene):
                sceneCount += 1
                guard visual.template == .scene, visual.layers.count == 1 else {
                    throw .init(.invalidVisual, visualPath + ".layers", "scene template requires exactly one scene layer")
                }
                if validateScenes {
                    for context in sceneContexts {
                        if let issue = SceneValidator.validate(scene, context: context, mode: .draft).issues.first {
                            throw .init(.invalidVisual, layerPath + ".scene",
                                        "scene refused: \(issue.reason.rawValue) at \(issue.path)")
                        }
                    }
                }
            }
        }
        if visual.template == .scene {
            guard sceneCount == 1, visual.layers.count == 1 else {
                throw .init(.invalidVisual, visualPath + ".layers", "scene template requires exactly one scene layer")
            }
        } else {
            guard sceneCount == 0 else {
                throw .init(.invalidVisual, visualPath + ".layers", "scene layers require the scene template")
            }
            guard photoCount == (visual.template == .photoMotion ? 1 : 0) else {
                throw .init(.invalidVisual, visualPath + ".layers", "photoMotion requires one photo; productCard permits none")
            }
            guard nameCount <= 1, accentCount <= 1 else {
                throw .init(.invalidVisual, visualPath + ".layers", "duplicate productName or accent layer")
            }
        }
        var previous = -1
        for (i, keyframe) in visual.keyframes.enumerated() {
            let keyframePath = "\(visualPath).keyframes[\(i)]"
            guard keyframe.frame > previous, keyframe.frame < range.end - range.start else {
                throw .init(.invalidVisual, keyframePath + ".frame", "keyframes must increase within the shot range")
            }
            guard (0.25...4).contains(keyframe.scale) else { throw .init(.invalidVisual, keyframePath + ".scale", "scale must be in 0.25...4") }
            guard (-1...1).contains(keyframe.x) else { throw .init(.invalidVisual, keyframePath + ".x", "translation must be in -1...1") }
            guard (-1...1).contains(keyframe.y) else { throw .init(.invalidVisual, keyframePath + ".y", "translation must be in -1...1") }
            previous = keyframe.frame
        }
        if let digest = renderAssetDigest, !(assets[digest].map { $0.kind == .shotRender && $0.isExportable } ?? false) {
            throw .init(.invalidVisual, path + ".renderAssetDigest", "expected an exportable shot render")
        }
    }
}

private extension CutEdition {
    func validate(productName: String, facts: [UUID: LocalizedText], assets: [String: Asset], completed: Bool, path: String)
        throws(CutPlanViolation) {
        guard (1...64).contains(script.count) else { throw .init(.invalidEditions, path + ".script", "expected 1–64 script lines") }
        var ids = Set<UUID>()
        for (i, line) in script.enumerated() where !ids.insert(line.id).inserted {
            throw .init(.invalidEditions, "\(path).script[\(i)].id", "duplicate script line ID")
        }
        for (i, line) in script.enumerated() {
            let linePath = "\(path).script[\(i)]"
            let text: String
            if let id = line.factID {
                guard let fact = facts[id] else { throw .init(.unverifiedClaim, linePath + ".factID", "unknown reviewed fact ID") }
                text = fact[language]
            } else { text = productName }
            guard text.utf8.elementsEqual(line.text.utf8) else {
                throw .init(.unverifiedClaim, linePath + ".text", "must equal the reviewed text byte-for-byte")
            }
        }
        if completed && (voice == nil || mixAssetDigest == nil || captions.isEmpty) {
            throw .init(.incompleteEditions, path, "completed edition needs voice, mix and captions")
        }
        if let voice {
            do { try voice.validate(asset: assets[voice.assetDigest]) }
            catch { throw .init(.invalidVoice, path + ".voice", "invalid narration asset or provenance") }
        }
        if let digest = mixAssetDigest {
            guard let mix = assets[digest], mix.kind == .mix, mix.isExportable, voice != nil else {
                throw .init(.invalidMix, path + ".mixAssetDigest", "expected an exportable mix and a voice binding")
            }
        }
        if !captions.isEmpty {
            guard captions.count == script.count else { throw .init(.invalidCaptions, path + ".captions", "expected one cue per script line") }
            var end = 0
            for (i, pair) in zip(captions, script).enumerated() {
                let (cue, line) = pair
                let range = cue.range
                guard cue.lineID == line.id, cue.text.utf8.elementsEqual(line.text.utf8), range.start >= end,
                      range.endMilliseconds > range.startMilliseconds,
                      range.end <= Episode.durationSeconds * AudioSampleRange.sampleRate
                else { throw .init(.invalidCaptions, "\(path).captions[\(i)]", "cue must match script and stay within the non-overlapping timeline") }
                end = range.end
            }
        }
    }
}

func validCutText(_ text: String, limit: Int = 1024) -> Bool {
    !text.isEmpty && text.utf8.count <= limit && text == text.trimmingCharacters(in: .whitespacesAndNewlines)
}
