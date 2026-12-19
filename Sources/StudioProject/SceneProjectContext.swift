import Foundation
import StudioCore
import StudioMedia

package struct Target: Codable, Equatable, Sendable {
    package let projectID: UUID
    package let episodeID: UUID
    package let shotID: UUID?
    package let baseRevisionID: UUID
    package let saveToken: UUID

    package init(projectID: UUID, episodeID: UUID, shotID: UUID?, baseRevisionID: UUID, saveToken: UUID) {
        self.projectID = projectID
        self.episodeID = episodeID
        self.shotID = shotID
        self.baseRevisionID = baseRevisionID
        self.saveToken = saveToken
    }
}

/// The only scene-authoring data disclosed by `context`. Do not encode the bound package or episode.
package struct SceneContext: Encodable, Sendable {
    package struct Photo: Encodable, Sendable {
        package let digest: String
        package let kind: Asset.Kind = .photo
        package let exportUse: String
    }

    package struct ShotSummary: Encodable, Sendable {
        package let shotID: UUID
        package let startFrame: Int
        package let endFrame: Int
        package let template: ShotVisual.Template
        package let acceptedStyle: SceneStyle?

        private enum CodingKeys: String, CodingKey { case shotID, startFrame, endFrame, template, acceptedStyle }

        package func encode(to encoder: any Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(shotID, forKey: .shotID)
            try fields.encode(startFrame, forKey: .startFrame)
            try fields.encode(endFrame, forKey: .endFrame)
            try fields.encode(template, forKey: .template)
            try fields.encode(acceptedStyle, forKey: .acceptedStyle)
        }
    }

    package let target: Target
    package let productName: String
    package let languages: [EditionLanguage]
    package let lines: [String: LocalizedText]
    package let facts: [String: LocalizedText]
    package let characters: [String: SceneValidationContext.CharacterChoices]
    package let photos: [Photo]
    package let shots: [ShotSummary]
    package let releasedStyles: [SceneStyle]
}

/// Resolves all inputs from one validated saved snapshot, never an app draft or a newer canon revision.
package struct SceneProjectContext: Sendable {
    package enum Issue: Error, Equatable {
        case unsupportedPackage, invalidPackage, missingEpisode, missingShot, unsafePath
    }

    package let target: Target
    package let episode: Episode
    package let shot: Shot?
    package let approvedCanon: ApprovedCanon
    package let photoBytes: [String: Data]
    package let photos: [Asset]
    private let releasedStyles: Set<SceneStyle>

    /// `url` is the admitted package path from the command. Only pass styles derived from passing
    /// shipped release evidence (or a synthetic catalog in a test); absence of evidence allows none.
    package static func read(from url: URL, admittedDirectory: Int32? = nil,
                             episodeID: UUID? = nil, shotID: UUID? = nil,
                             releasedStyles: Set<SceneStyle> = []) throws -> Self {
        try Task.checkCancellation()
        let snapshot: ProjectPackage
        do {
            snapshot = try ProjectPackageReader.read(from: url, admittedDirectory: admittedDirectory)
        } catch ProjectPackageReader.Issue.unsupportedVersion {
            throw Issue.unsupportedPackage
        } catch ProjectPackageReader.Issue.packagePathChanged {
            throw Issue.unsafePath
        } catch is ProjectPackageReader.Issue, is ProjectValidationError, is CanonError, is CutPlanError,
                is SceneDecodeError, is DecodingError, is MediaAdmission.Issue {
            throw Issue.invalidPackage
        }
        try Task.checkCancellation()
        let project = snapshot.graph.project
        guard let head = snapshot.graph.revisions.first(where: { $0.id == project.headRevisionID }) else {
            throw Issue.invalidPackage
        }
        let references = head.snapshot.episodes
        let reference = if let episodeID { references.first { $0.episodeID == episodeID } } else { references.last }
        guard let reference, shotID == nil || episodeID != nil else { throw Issue.missingEpisode }
        guard let episode = snapshot.episodes[reference],
              let canon = snapshot.canon.first(where: { $0.id == episode.canonRevisionID }) else { throw Issue.invalidPackage }
        let shot = shotID.flatMap { id in episode.shots.first { $0.id == id } }
        guard shotID == nil || shot != nil else { throw Issue.missingShot }
        let approved = try canon.approved(assets: snapshot.graph.assets)
        let target = Target(projectID: project.id, episodeID: episode.id, shotID: shot?.id,
                            baseRevisionID: head.id, saveToken: project.saveToken)
        let photos = eligiblePhotos(in: snapshot, for: episode, canon: approved)
        return Self(target: target, episode: episode, shot: shot, approvedCanon: approved,
                    photoBytes: photos.reduce(into: [:]) { $0[$1.digest] = snapshot.media[$1.digest] },
                    photos: photos, releasedStyles: releasedStyles)
    }

    package static func eligiblePhotos(in snapshot: ProjectPackage, for episode: Episode, canon: ApprovedCanon) -> [Asset] {
        let digests = Set(episode.record(revisionID: snapshot.graph.project.headRevisionID).assetDigests)
            .union(canon.visualReferences)
        return snapshot.graph.assets.filter {
            $0.kind == .photo && digests.contains($0.digest) && snapshot.media[$0.digest] != nil
        }.sorted { $0.digest < $1.digest }
    }

    package var validationContext: SceneValidationContext {
        episode.sceneValidationContext(approvedFacts: approvedCanon.productFacts, assets: photos,
                                       characters: approvedCanon.characters, releasedStyles: releasedStyles)
    }

    package var context: SceneContext {
        let validation = validationContext
        let episodeTarget = Target(projectID: target.projectID, episodeID: target.episodeID, shotID: nil,
                                   baseRevisionID: target.baseRevisionID, saveToken: target.saveToken)
        return SceneContext(target: episodeTarget, productName: episode.brief.productName,
                            languages: episode.editions.map(\.language).sorted { $0.rawValue < $1.rawValue },
                            lines: validation.lineTexts ?? [:], facts: validation.factTexts ?? [:], characters: validation.characters,
                            photos: photos.map { .init(digest: $0.digest, exportUse: $0.exportUse == .cleared ? "cleared" : "pending") },
                            shots: episode.shots.map {
                                .init(shotID: $0.id, startFrame: $0.range.start, endFrame: $0.range.end,
                                      template: $0.visual.template, acceptedStyle: $0.sceneLayer?.style)
                            }, releasedStyles: SceneStyle.allCases.filter(releasedStyles.contains))
    }
}
