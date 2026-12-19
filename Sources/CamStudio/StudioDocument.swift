import Foundation
import StudioCore
import SwiftUI
import UniformTypeIdentifiers
import os

@Observable final class StudioDocument: Document {
    static let readableContentTypes = [CamStudioApp.projectType]

    final class WrittenTokens: Sendable {
        private let tokens = OSAllocatedUnfairLock(initialState: [(token: UUID, generation: UUID?)]())
        func record(_ token: UUID, generation: UUID?) {
            tokens.withLock { $0 = Array(($0 + [(token, generation)]).suffix(4)) }
        }
        func contains(_ token: UUID, generation: UUID? = nil) -> Bool {
            tokens.withLock { $0.contains { $0.token == token && (generation == nil || $0.generation == generation) } }
        }
    }

    struct Snapshot: Sendable {
        let package: ProjectPackage
        let publicationToken: UUID
        let openedToken: UUID?
        let documentURL: URL?
        var writtenTokens: WrittenTokens? = nil
        var contentGeneration: UUID? = nil
        var nativeHandoff: NativeSaveHandoff.Ticket? = nil
    }

    struct DiskBase: Equatable, Sendable {
        let url: URL
        let token: UUID
    }

    @MainActor private(set) var package: ProjectPackage
    @MainActor private(set) var editEpoch = UUID()
    @MainActor private(set) var isAcceptingScene = false
    @MainActor private var selectedEpisodeID: UUID?
    @MainActor private var openedToken: UUID?
    @MainActor @ObservationIgnored private var contentGeneration = UUID()
    @MainActor @ObservationIgnored private var writtenTokens = WrittenTokens()
    @MainActor @ObservationIgnored private var saveRegistration: NativeSaveHandoff.Registration?
    @MainActor let configuration: URLDocumentConfiguration?
    @MainActor private let documentURLOverride: URL?
    @MainActor private let coordinatorFactory: (@MainActor () -> NSFileCoordinator)?

    @MainActor private var diskURL: URL? { configuration?.fileURL ?? documentURLOverride }

    @MainActor func observeSaveCoordination(at url: URL?) {
        guard saveRegistration?.presenter.presentedItemURL != url else { return }
        saveRegistration = url.map { NativeSaveHandoff.Registration(url: $0) }
    }

    @MainActor private func makeFileCoordinator() -> NSFileCoordinator {
        if let configuration { return configuration.makeFileCoordinator() }
        if let coordinatorFactory { return coordinatorFactory() }
        return NSFileCoordinator()
    }

    @MainActor var head: Revision? {
        package.graph.revisions.first { $0.id == package.graph.project.headRevisionID }
    }

    @MainActor var activeEpisode: Episode? {
        guard let refs = head?.snapshot.episodes,
              let ref = refs.first(where: { $0.episodeID == selectedEpisodeID }) ?? refs.last else { return nil }
        return package.episodes[ref]
    }

    @MainActor var sceneShotIssues: [UUID: SceneShotIssue] {
        guard let episode = activeEpisode else { return [:] }
        return package.sceneShotIssues(for: episode)
    }

    @MainActor func beginSceneAcceptance() -> Bool {
        guard !isAcceptingScene else { return false }
        isAcceptingScene = true
        return true
    }

    @MainActor func endSceneAcceptance() { isAcceptingScene = false }

    @MainActor func selectEpisode(_ id: UUID) {
        guard activeEpisode?.id != id, package.graph.project.episodeIDs.contains(id) else { return }
        selectedEpisodeID = id
        editEpoch = UUID()
    }

    @MainActor init(configuration: URLDocumentConfiguration? = nil, package: ProjectPackage = .empty(),
                    documentURL: URL? = nil, coordinator: (@MainActor () -> NSFileCoordinator)? = nil) {
        self.configuration = configuration
        self.package = package
        documentURLOverride = documentURL
        coordinatorFactory = coordinator
    }

    @MainActor func captureDiskBase() async throws -> DiskBase? {
        guard let url = diskURL else { return nil }
        let coordinator: NSFileCoordinator
        if let configuration { coordinator = configuration.makeFileCoordinator() }
        else if let coordinatorFactory { coordinator = coordinatorFactory() }
        else { coordinator = NSFileCoordinator() }
        let project: Project
        do { project = try await ProjectPackageIO.observedManifest(at: url, coordinator: coordinator) }
        catch { throw ProjectPackageIO.Issue.saveConflict }
        guard diskURL == url, recognizesSavedProject(project) else { throw ProjectPackageIO.Issue.saveConflict }
        return DiskBase(url: url, token: project.saveToken)
    }

    /// The broker supplies a manifest read through its checked descriptor. Querying this witness
    /// has no file-presenter side effects and cannot turn a draft into saved state.
    @MainActor func recognizesSavedProject(_ project: Project, atPhysicalPath path: String) -> Bool {
        guard let url = diskURL, let physical = realpath(url.path, nil) else { return false }
        defer { free(physical) }
        return String(validatingCString: physical) == path && recognizesSavedProject(project)
    }

    /// Equal heads are not enough: Undo can restore the saved head while adding unsaved history.
    @MainActor func hasSavedContent(matching token: UUID) -> Bool {
        writtenTokens.contains(token, generation: contentGeneration)
    }

    @MainActor private func recognizesSavedProject(_ project: Project) -> Bool {
        Project.supportedFormatVersions.contains(project.formatVersion) && project.id == package.graph.project.id
            && (project.saveToken == openedToken || writtenTokens.contains(project.saveToken))
    }

    @MainActor func commit(checking witness: DiskBase?, _ accept: @escaping @MainActor () throws -> Void) async throws {
        guard let witness else {
            guard diskURL == nil else { throw ProjectPackageIO.Issue.saveConflict }
            try accept()
            return
        }
        let expectedURL = diskURL
        guard expectedURL == witness.url else { throw ProjectPackageIO.Issue.saveConflict }
        let coordinator = makeFileCoordinator()
        let projectID = package.graph.project.id
        let intent = NSFileAccessIntent.readingIntent(with: witness.url, options: [])
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, any Error>) in
            // Wait for coordination off the main operation queue; only the capped manifest check and accept run on it.
            coordinator.coordinate(with: [intent], queue: .main) { error in
                MainActor.assumeIsolated {
                    guard error == nil, intent.url == witness.url, expectedURL == witness.url,
                          let disk = try? ProjectPackageIO.manifestCoordinated(at: intent.url),
                          disk.id == projectID, Project.supportedFormatVersions.contains(disk.formatVersion),
                          disk.saveToken == witness.token else {
                        completion.resume(throwing: ProjectPackageIO.Issue.saveConflict)
                        return
                    }
                    completion.resume(with: Result { try accept() })
                }
            }
        }
    }

    /// Opening a project is recovery: it holds the recovery lease so an update cannot replace the app mid-read.
    static func recoverPackage(from source: URL, activity: StudioActivity = .shared) throws -> ProjectPackage {
        try activity.withLease(.recovering) { try ProjectPackageIO.readCoordinated(from: source) }
    }

    struct Reader: DocumentReader {
        @concurrent func read(from source: sending URL, progress: consuming Subprogress) async throws -> sending Snapshot {
            do {
                let package = try StudioDocument.recoverPackage(from: source)
                let token = package.graph.project.saveToken
                return Snapshot(package: package, publicationToken: token, openedToken: token, documentURL: nil)
            } catch ProjectValidationError.unsupportedFormat {
                throw ProjectPackageIO.Issue.unsupportedVersion
            } catch let issue as ProjectPackageIO.Issue {
                throw issue
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ProjectPackageIO.Issue.invalidLayout
            }
        }
    }

    struct Writer: DocumentWriter {
        @concurrent func write(snapshot: sending Snapshot, to destination: sending URL, previous: sending Snapshot?,
                               progress: consuming Subprogress) async throws {
            let lease = StudioActivity.shared.begin(.saving)
            defer { StudioActivity.shared.end(.saving, lease) }
            do {
                _ = try ProjectPackageIO.saveCoordinated(snapshot.package, to: destination,
                                                         original: snapshot.documentURL,
                                                         expecting: previous?.publicationToken ?? snapshot.openedToken,
                                                         publicationToken: snapshot.publicationToken,
                                                         documentHandoff: snapshot.nativeHandoff)
                snapshot.writtenTokens?.record(snapshot.publicationToken, generation: snapshot.contentGeneration)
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
        writtenTokens = WrittenTokens()
        selectedEpisodeID = nil
        editEpoch = UUID()
        contentGeneration = editEpoch
        writtenTokens.record(snapshot.publicationToken, generation: contentGeneration)
    }

    @MainActor func snapshot(contentType: UTType) async throws -> sending Snapshot {
        let token = UUID()
        return Snapshot(package: try package.selecting(head: package.graph.project.headRevisionID, token: token),
                        publicationToken: token, openedToken: openedToken, documentURL: diskURL,
                        writtenTokens: writtenTokens, contentGeneration: contentGeneration,
                        nativeHandoff: saveRegistration?.presenter.ticket())
    }

    @MainActor func accept(_ candidate: ProjectPackage, undoManager: UndoManager) throws {
        let candidate = try candidate.preparingForWrite()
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
        contentGeneration = editEpoch
    }
}
