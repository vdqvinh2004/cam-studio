import Foundation

public enum EditOperation: Codable, Equatable, Sendable {
    case gradeScene(shotID: UUID, grade: ShotGrade)
    case changeNarrator(language: EditionLanguage, voice: VoiceBinding)
    /// Replaces the target shot's picture with a scene, preserving its range, palette, grade and media identity.
    case replaceScene(shotID: UUID, scene: SceneV1)
}

/// Untrusted proposal. A scope is always resolved locally against the accepted cut.
public struct EditIntent: Codable, Equatable, Sendable {
    public let baseRevisionID: UUID
    public let episodeID: UUID
    public let operation: EditOperation

    public init(baseRevisionID: UUID, episodeID: UUID, operation: EditOperation) {
        self.baseRevisionID = baseRevisionID
        self.episodeID = episodeID
        self.operation = operation
    }

    public func scope(in episode: Episode, acceptedHead: UUID, assets: [Asset], effectDigests: [String] = []) throws -> EditScope {
        let target = try target(in: episode, acceptedHead: acceptedHead, assets: assets)
        var dependencies = try ArtifactGraph.review(episode, effectDigests: effectDigests).dependencies
        if case let .replaceScene(shotID, scene) = operation {
            let photos = Set(scene.nodes.compactMap { $0.kind == .image ? $0.assetDigest : nil }.map(ArtifactID.photo))
            for photo in photos { dependencies[photo] = dependencies[photo] ?? [] }
            dependencies[.shotRender(shotID: shotID)] = photos
        }
        return try ArtifactGraph(dependencies: dependencies).scope(target: target)
    }

    /// New asset inputs introduced by an edit that the accepted episode's record cannot list yet.
    public var prospectiveInputAssetDigests: Set<String> {
        if case let .replaceScene(_, scene) = operation {
            return Set(scene.nodes.compactMap { $0.kind == .image ? $0.assetDigest : nil })
        }
        return []
    }

    /// Validates the requested change and preserved values. The app also checks the attempt epoch and disk save token,
    /// validates the candidate cut and assets, and publishes only the matching staged result.
    public func validateResult(_ result: Episode, against episode: Episode, acceptedHead: UUID, assets: [Asset]) throws {
        _ = try target(in: episode, acceptedHead: acceptedHead, assets: assets)
        guard result.id == episode.id, result.brief == episode.brief, result.canonRevisionID == episode.canonRevisionID,
              result.shots.map(\.id) == episode.shots.map(\.id),
              result.editions.map(\.language) == episode.editions.map(\.language) else { throw ScopedEditError.changedPreservedInputs }
        switch operation {
        case let .gradeScene(shotID, grade):
            guard result.editions == episode.editions else { throw ScopedEditError.changedPreservedInputs }
            for (before, after) in zip(episode.shots, result.shots) {
                if before.id == shotID {
                    let visual = before.visual
                    guard after.range == before.range,
                          after.visual == ShotVisual(template: visual.template, palette: visual.palette, layers: visual.layers,
                                                     keyframes: visual.keyframes, grade: grade)
                    else { throw ScopedEditError.changedPreservedInputs }
                } else if before != after { throw ScopedEditError.changedPreservedInputs }
            }
        case let .changeNarrator(language, voice):
            guard result.shots == episode.shots else { throw ScopedEditError.changedPreservedInputs }
            for (before, after) in zip(episode.editions, result.editions) {
                if before.language == language {
                    guard before.script == after.script, after.voice == voice else { throw ScopedEditError.changedPreservedInputs }
                } else if before != after { throw ScopedEditError.changedPreservedInputs }
            }
        case let .replaceScene(shotID, scene):
            guard result.editions == episode.editions else { throw ScopedEditError.changedPreservedInputs }
            for (before, after) in zip(episode.shots, result.shots) {
                if before.id == shotID {
                    guard after.range == before.range, after.visual == sceneVisual(for: before, scene: scene) else {
                        throw ScopedEditError.changedPreservedInputs
                    }
                } else if before != after { throw ScopedEditError.changedPreservedInputs }
            }
        }
    }

    private func target(in episode: Episode, acceptedHead: UUID, assets: [Asset]) throws -> ArtifactID {
        guard baseRevisionID == acceptedHead else { throw ScopedEditError.staleBase }
        guard episodeID == episode.id else { throw ScopedEditError.invalidTarget }
        switch operation {
        case let .gradeScene(shotID, grade):
            let matches = episode.shots.filter { $0.id == shotID }
            guard matches.count == 1, let shot = matches.first else { throw ScopedEditError.invalidTarget }
            guard shot.visual.grade != grade else { throw ScopedEditError.noChange }
            return .shotRender(shotID: shotID)
        case let .changeNarrator(language, voice):
            let matches = episode.editions.filter { $0.language == language }
            guard matches.count == 1, let edition = matches.first else { throw ScopedEditError.invalidTarget }
            guard edition.voice != voice else { throw ScopedEditError.noChange }
            let matchingAssets = assets.filter { $0.digest == voice.assetDigest }
            guard matchingAssets.count == 1, (try? voice.validate(asset: matchingAssets.first)) != nil
            else { throw ScopedEditError.invalidVoice }
            return .narration(language: language)
        case let .replaceScene(shotID, scene):
            let matches = episode.shots.filter { $0.id == shotID }
            guard matches.count == 1, let shot = matches.first else { throw ScopedEditError.invalidTarget }
            guard shot.visual != sceneVisual(for: shot, scene: scene) else { throw ScopedEditError.noChange }
            return .shotRender(shotID: shotID)
        }
    }

    private func sceneVisual(for shot: Shot, scene: SceneV1) -> ShotVisual {
        let visual = shot.visual
        return ShotVisual(template: .scene, palette: visual.palette, layers: [.scene(scene)],
                          keyframes: scene.cameraKeyframes(frameCount: shot.range.end - shot.range.start),
                          grade: visual.grade)
    }
}

public enum ArtifactID: Codable, Hashable, Sendable {
    case photo(digest: String)
    case shotRender(shotID: UUID)
    case narration(language: EditionLanguage)
    case captions(language: EditionLanguage)
    case score, music
    case effect(digest: String)
    case mix(language: EditionLanguage)
    case visualPreview
    case preview(language: EditionLanguage)
    case export(language: EditionLanguage)
}

public struct EditScope: Equatable, Sendable {
    public let targetIDs: Set<ArtifactID>
    public let dependentIDs: Set<ArtifactID>
    public let preservedIDs: Set<ArtifactID>

    public var affectedIDs: Set<ArtifactID> { targetIDs.union(dependentIDs) }

    init(targetIDs: Set<ArtifactID>, dependentIDs: Set<ArtifactID>, preservedIDs: Set<ArtifactID>) {
        self.targetIDs = targetIDs
        self.dependentIDs = dependentIDs
        self.preservedIDs = preservedIDs
    }
}

public enum ScopedEditError: Error, Equatable, Sendable {
    case staleBase, invalidTarget, noChange, invalidVoice, invalidGraph, invalidFingerprintInput, changedPreservedInputs
}

public struct ArtifactGraph: Sendable {
    public let dependencies: [ArtifactID: Set<ArtifactID>]
    private let downstream: [ArtifactID: Set<ArtifactID>]

    public init(dependencies: [ArtifactID: Set<ArtifactID>]) throws {
        var counts = dependencies.mapValues(\.count)
        var ready = counts.compactMap { $0.value == 0 ? $0.key : nil }
        var downstream: [ArtifactID: Set<ArtifactID>] = [:]
        for (id, inputs) in dependencies {
            for input in inputs {
                guard dependencies[input] != nil else { throw ScopedEditError.invalidGraph }
                downstream[input, default: []].insert(id)
            }
        }
        var visited = 0
        while let id = ready.popLast() {
            visited += 1
            for child in downstream[id, default: []] {
                counts[child, default: 0] -= 1
                if counts[child] == 0 { ready.append(child) }
            }
        }
        guard visited == dependencies.count else { throw ScopedEditError.invalidGraph }
        self.dependencies = dependencies
        self.downstream = downstream
    }

    public static func review(_ episode: Episode, effectDigests: [String] = []) throws -> Self {
        let shotIDs = Set(episode.shots.map { ArtifactID.shotRender(shotID: $0.id) })
        guard shotIDs.count == episode.shots.count, Set(episode.editions.map(\.language)).count == episode.editions.count
        else { throw ScopedEditError.invalidGraph }
        var dependencies: [ArtifactID: Set<ArtifactID>] = [.score: [], .music: [.score], .visualPreview: shotIDs]
        let effectIDs = Set(effectDigests.map { ArtifactID.effect(digest: $0) })
        for effect in effectIDs { dependencies[effect] = [] }
        for shot in episode.shots {
            var photos: Set<ArtifactID> = []
            for layer in shot.visual.layers {
                switch layer {
                case let .photo(photo):
                    let id = ArtifactID.photo(digest: photo.assetDigest)
                    dependencies[id] = []
                    photos.insert(id)
                case let .scene(scene):
                    for node in scene.nodes where node.kind == .image {
                        guard let digest = node.assetDigest else { continue }
                        let id = ArtifactID.photo(digest: digest)
                        dependencies[id] = []
                        photos.insert(id)
                    }
                case .productName, .accent:
                    break
                }
            }
            dependencies[.shotRender(shotID: shot.id)] = photos
        }
        for edition in episode.editions {
            let language = edition.language
            let audio = ArtifactID.narration(language: language)
            let captions = ArtifactID.captions(language: language)
            let mix = ArtifactID.mix(language: language)
            dependencies[audio] = []
            dependencies[captions] = [audio]
            dependencies[mix] = Set([audio, .music]).union(effectIDs)
            dependencies[.preview(language: language)] = [.visualPreview, captions, mix]
            dependencies[.export(language: language)] = [.visualPreview, captions, mix]
        }
        return try Self(dependencies: dependencies)
    }

    public func scope(target: ArtifactID) throws -> EditScope {
        guard dependencies[target] != nil else { throw ScopedEditError.invalidTarget }
        var affected: Set<ArtifactID> = [target]
        var pending = [target]
        while let current = pending.popLast() {
            for child in downstream[current, default: []] where affected.insert(child).inserted { pending.append(child) }
        }
        return .init(targetIDs: [target], dependentIDs: affected.subtracting([target]),
                     preservedIDs: Set(dependencies.keys).subtracting(affected))
    }

    /// Search only entries from accepted work. Verify bounded bytes, not a digest claimed by an untrusted file.
    public func acceptedCacheHit(id: ArtifactID, fingerprint: String, actualOutput: Data, accepted: [Artifact]) -> Artifact? {
        guard let inputs = dependencies[id] else { return nil }
        let matches = accepted.filter { $0.id == id && $0.fingerprint == fingerprint }
        guard matches.count == 1, let match = matches.first, match.dependencies == inputs,
              Asset.sha256(of: actualOutput) == match.outputDigest else { return nil }
        return match
    }
}

public struct Artifact: Equatable, Sendable {
    public let id: ArtifactID
    public let fingerprint: String
    public let dependencies: Set<ArtifactID>
    public let outputDigest: String

    public init(id: ArtifactID, fingerprint: String, dependencies: Set<ArtifactID>, outputDigest: String) {
        self.id = id
        self.fingerprint = fingerprint
        self.dependencies = dependencies
        self.outputDigest = outputDigest
    }

    /// Inputs include only what affects this node (e.g. one shot's grade, not the entire episode).
    public static func fingerprint(id: ArtifactID, inputs: [String: String], dependencyDigests: [ArtifactID: String],
                                   settings: [String: String], schemaVersion: Int, toolRevision: String,
                                   providerRevision: String? = nil) throws -> String {
        guard schemaVersion > 0, validCutText(toolRevision), providerRevision.map({ validCutText($0) }) != false,
              dependencyDigests.values.allSatisfy(Asset.isValidDigest)
        else { throw ScopedEditError.invalidFingerprintInput }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var deps: [String: String] = [:]
        for (input, digest) in dependencyDigests {
            deps[String(decoding: try encoder.encode(input), as: UTF8.self)] = digest
        }
        return Asset.sha256(of: try encoder.encode(FingerprintInput(id: id, inputs: inputs, dependencies: deps, settings: settings,
                                                                  schemaVersion: schemaVersion, toolRevision: toolRevision,
                                                                  providerRevision: providerRevision)))
    }

    private struct FingerprintInput: Encodable {
        let id: ArtifactID
        let inputs: [String: String]
        let dependencies: [String: String]
        let settings: [String: String]
        let schemaVersion: Int
        let toolRevision: String
        let providerRevision: String?
    }
}
