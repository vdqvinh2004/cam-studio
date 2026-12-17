import Foundation
import StudioCore
import SwiftUI
import UniformTypeIdentifiers

@Observable final class StudioDocument: Document {
    static let readableContentTypes = [CamStudioApp.projectType]

    struct Snapshot: Sendable {
        let package: ProjectPackage
        let publicationToken: UUID
        let openedToken: UUID?
        let documentURL: URL?
    }

    @MainActor private(set) var package: ProjectPackage
    @MainActor private(set) var editEpoch = UUID()
    @MainActor private var selectedEpisodeID: UUID?
    @MainActor private var openedToken: UUID?
    @MainActor let configuration: URLDocumentConfiguration?

    @MainActor var head: Revision? {
        package.graph.revisions.first { $0.id == package.graph.project.headRevisionID }
    }

    @MainActor var activeEpisode: Episode? {
        guard let refs = head?.snapshot.episodes,
              let ref = refs.first(where: { $0.episodeID == selectedEpisodeID }) ?? refs.last else { return nil }
        return package.episodes[ref]
    }

    @MainActor func selectEpisode(_ id: UUID) {
        guard activeEpisode?.id != id, package.graph.project.episodeIDs.contains(id) else { return }
        selectedEpisodeID = id
        editEpoch = UUID()
    }

    @MainActor init(configuration: URLDocumentConfiguration? = nil, package: ProjectPackage = .empty()) {
        self.configuration = configuration
        self.package = package
    }

    struct Reader: DocumentReader {
        @concurrent func read(from source: sending URL, progress: consuming Subprogress) async throws -> sending Snapshot {
            do {
                let package = try ProjectPackageIO.readCoordinated(from: source)
                let token = package.graph.project.saveToken
                return Snapshot(package: package, publicationToken: token, openedToken: token, documentURL: nil)
            } catch ProjectValidationError.unsupportedFormat {
                throw ProjectPackageIO.Issue.unsupportedVersion
            } catch let issue as ProjectPackageIO.Issue {
                throw issue
            } catch {
                throw ProjectPackageIO.Issue.invalidLayout
            }
        }
    }

    struct Writer: DocumentWriter {
        @concurrent func write(snapshot: sending Snapshot, to destination: sending URL, previous: sending Snapshot?,
                               progress: consuming Subprogress) async throws {
            do {
                _ = try ProjectPackageIO.saveCoordinated(snapshot.package, to: destination,
                                                         original: snapshot.documentURL,
                                                         expecting: previous?.publicationToken ?? snapshot.openedToken,
                                                         publicationToken: snapshot.publicationToken,
                                                         beforePublish: { try Task.checkCancellation() })
            } catch let issue as ProjectPackageIO.Issue {
                throw issue
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ProjectPackageIO.Issue.saveFailed
            }
        }
    }

    func reader(configuration: sending ReadConfiguration) -> sending Reader { Reader() }
    func writer(configuration: sending WriteConfiguration) -> sending Writer { Writer() }

    @MainActor func apply(snapshot: sending Snapshot, previous: sending Snapshot?) async throws {
        package = snapshot.package
        openedToken = snapshot.publicationToken
        selectedEpisodeID = nil
        editEpoch = UUID()
    }

    @MainActor func snapshot(contentType: UTType) async throws -> sending Snapshot {
        let token = UUID()
        return Snapshot(package: try package.selecting(head: package.graph.project.headRevisionID, token: token),
                        publicationToken: token, openedToken: openedToken, documentURL: configuration?.fileURL)
    }

    @MainActor func accept(_ candidate: ProjectPackage, undoManager: UndoManager) throws {
        try candidate.validate(extending: package)
        let head = candidate.graph.project.headRevisionID
        guard candidate.graph.revisions.first(where: { $0.id == head })?.parentID == package.graph.project.headRevisionID,
              !package.graph.revisions.contains(where: { $0.id == head }) else { throw ProjectPackageIO.Issue.saveConflict }
        // Preserve accepted history on Undo; only its presentation head changes.
        let previous = try candidate.selecting(head: package.graph.project.headRevisionID)
        show(candidate, undoingTo: previous, using: undoManager)
    }

    @MainActor private func show(_ next: ProjectPackage, undoingTo previous: ProjectPackage, using undo: UndoManager) {
        undo.registerUndo(withTarget: self) { [weak undo] target in
            MainActor.assumeIsolated {
                if let undo, let restored = try? target.package.selecting(head: previous.graph.project.headRevisionID) {
                    target.show(restored, undoingTo: target.package, using: undo)
                }
            }
        }
        package = next
        if let id = selectedEpisodeID, !next.graph.project.episodeIDs.contains(id) { selectedEpisodeID = nil }
        editEpoch = UUID()
    }
}