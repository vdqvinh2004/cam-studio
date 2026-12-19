import AppKit
import Foundation
import StudioCore
import SwiftUI
import os
@testable import CamStudio

// The probe's own presenter is independent of SwiftUI's document presenter.
private final class ReplacementWitness: NSObject, NSFilePresenter, Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let log = OSAllocatedUnfairLock(initialState: [String]())

    init(_ url: URL) { presentedItemURL = url }
    var events: [String] { log.withLock { $0 } }
    func presentedItemDidChange() { log.withLock { $0.append("change") } }
    func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable (Error?) -> Void) {
        log.withLock { $0.append("deletion accommodation") }
        completionHandler(nil)
    }
}

private func successor(of base: ProjectPackage) throws -> ProjectPackage {
    let graph = base.graph
    guard let head = graph.revisions.first(where: { $0.id == graph.project.headRevisionID }) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    let revision = Revision(id: UUID(), parentID: head.id, snapshot: head.snapshot)
    let project = Project(id: graph.project.id, headRevisionID: revision.id, episodeIDs: graph.project.episodeIDs)
    return ProjectPackage(graph: .init(project: project, revisions: graph.revisions + [revision],
                                      episodes: graph.episodes, canonRevisionIDs: graph.canonRevisionIDs,
                                      assets: graph.assets), media: base.media, episodes: base.episodes, canon: base.canon)
}

#if T002_NATIVE
import UniformTypeIdentifiers

@main enum ExternalBaselineProbe {
    static func main() throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--seed" {
            _ = try ProjectPackageIO.save(.empty(), to: URL(filePath: CommandLine.arguments[2]), expecting: nil)
            return
        }
        // A blocked native revert can stop even the main actor's timeout. End only this fixture process.
        let timeoutReceipt = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "watchdog.txt")
        DispatchQueue.global().asyncAfter(deadline: .now() + 40) {
            try? Data("Fixture watchdog expired after 40 s\n".utf8).write(to: timeoutReceipt, options: .withoutOverwriting)
            _exit(124)
        }
        ProbeApp.main()
    }
}

private struct ProbeApp: App {
    var body: some SwiftUI.Scene {
        DocumentGroup(allowCreating: false) { (document: ProbeDocument) in
            ProbeView(probe: document)
                .onChange(of: document.document.configuration?.fileURL, initial: true) { _, url in
                    document.document.observeSaveCoordination(at: url)
                }
        } makeDocument: { configuration, _ in
            ProbeDocument(configuration: configuration)
        }
    }
}

@Observable private final class ProbeDocument: Document {
    static let readableContentTypes = [UTType(exportedAs: "com.camstudio.t002.fixture", conformingTo: .package)]
    let document: StudioDocument
    let writes = OSAllocatedUnfairLock(initialState: [String]())
    @MainActor var applies: [String] = []
    @MainActor var ran = false

    @MainActor init(configuration: URLDocumentConfiguration) {
        document = StudioDocument(configuration: configuration)
    }

    struct Writer: DocumentWriter {
        let log: OSAllocatedUnfairLock<[String]>
        @concurrent func write(snapshot: sending StudioDocument.Snapshot, to destination: sending URL,
                               previous: sending StudioDocument.Snapshot?, progress: consuming Subprogress) async throws {
            let base = snapshot.documentURL
            let baseToken = base.flatMap { try? ProjectPackageIO.manifestCoordinated(at: $0).saveToken }
            let files = try? FileManager.default.contentsOfDirectory(atPath: destination.path)
            var info = stat()
            let links = lstat(destination.appending(path: "manifest.json").path, &info) == 0 ? info.st_nlink : 0
            let details = "previous=\(previous?.publicationToken.uuidString ?? "nil") opened=\(snapshot.openedToken?.uuidString ?? "nil") head=\(snapshot.package.graph.project.headRevisionID) token=\(snapshot.publicationToken) base=\(base?.absoluteString ?? "nil") destination=\(destination.absoluteString) equal=\(base?.standardizedFileURL == destination.standardizedFileURL) baseToken=\(baseToken?.uuidString ?? "nil") manifestLinks=\(links) files=\(files ?? [])"
            do {
                if CommandLine.arguments.contains("--fixture-writer") {
                    guard let base, base.lastPathComponent == "Baseline.t002fixture",
                          destination.deletingLastPathComponent() == base.deletingLastPathComponent(),
                          destination.lastPathComponent.hasPrefix("Baseline.t002fixture.sb-") else {
                        throw CocoaError(.fileWriteInvalidFileName)
                    }
                    // Only in the fixture: materialize AppKit's hard-linked input in private scratch.
                    let copy = destination.deletingLastPathComponent().appending(path: UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: copy) }
                    try FileManager.default.copyItem(at: destination, to: copy)
                    _ = try ProjectPackageIO.saveCoordinated(snapshot.package, to: copy, original: copy,
                                                             expecting: previous?.publicationToken ?? snapshot.openedToken,
                                                             publicationToken: snapshot.publicationToken)
                    guard renameatx_np(AT_FDCWD, copy.path, AT_FDCWD, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    snapshot.writtenTokens?.record(snapshot.publicationToken)
                } else {
                    try await StudioDocument.Writer().write(snapshot: snapshot, to: destination, previous: previous, progress: progress)
                }
                log.withLock { $0.append("ok \(details)") }
            } catch {
                log.withLock { $0.append("error \(error) \(details)") }
                throw error
            }
        }
    }

    func reader(configuration: sending ReadConfiguration) -> sending StudioDocument.Reader { .init() }
    func writer(configuration: sending WriteConfiguration) -> sending Writer { Writer(log: writes) }
    @MainActor func apply(snapshot: sending StudioDocument.Snapshot, previous: sending StudioDocument.Snapshot?) async throws {
        applies.append("token=\(snapshot.publicationToken) previous=\(previous?.publicationToken.uuidString ?? "nil")")
        try await document.apply(snapshot: snapshot, previous: previous)
    }
    @MainActor func snapshot(contentType: UTType) async throws -> sending StudioDocument.Snapshot {
        try await document.snapshot(contentType: contentType)
    }
}

private struct ProbeView: View {
    let probe: ProbeDocument
    @Environment(\.undoManager) private var undoManager
    @State private var status = "Waiting for native document"

    var body: some View {
        Text(status).padding().frame(minWidth: 400, minHeight: 100)
            .onAppear {
                guard !probe.ran else { return }
                probe.ran = true
                // The receipt must survive if file coordination closes the document window.
                Task {
                    do { try await run(); status = "Probe finished" }
                    catch {
                        status = "Probe stopped: \(error)"
                        try? record("\(status); writes=\(probe.writes.withLock { $0 })")
                    }
                }
            }
    }

    @MainActor private func record(_ line: String) throws {
        let report = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "receipt.txt")
        if !FileManager.default.fileExists(atPath: report.path) { try Data().write(to: report) }
        let file = try FileHandle(forWritingTo: report)
        defer { try? file.close() }
        _ = try file.seekToEnd()
        try file.write(contentsOf: Data((line + "\n").utf8))
    }

    @MainActor private func run() async throws {
        try await wait { undoManager != nil && probe.document.configuration?.fileURL != nil && !probe.applies.isEmpty }
        let fixture = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "Baseline.t002fixture")
        guard let undoManager, let configuration = probe.document.configuration, let url = configuration.fileURL,
              url.resolvingSymlinksInPath().path == fixture.resolvingSymlinksInPath().path,
              let native = NSDocumentController.shared.document(for: url), let type = native.fileType,
              native.undoManager === undoManager else { throw CocoaError(.featureUnsupported) }
        let document = probe.document
        try record("default autosavingDelay=\(NSDocumentController.shared.autosavingDelay) autosavesInPlace=\(Swift.type(of: native).autosavesInPlace)")
        let presenter = ReplacementWitness(url)
        NSFileCoordinator.addFilePresenter(presenter)
        defer { NSFileCoordinator.removeFilePresenter(presenter) }

        func state(_ label: String) throws {
            let disk = try ProjectPackageIO.manifestCoordinated(at: url)
            try record("\(label) edited=\(native.isDocumentEdited) unautosaved=\(native.hasUnautosavedChanges) undo=\(undoManager.canUndo) redo=\(undoManager.canRedo) open=\(NSDocumentController.shared.document(for: url) === native) modelHead=\(document.package.graph.project.headRevisionID) diskHead=\(disk.headRevisionID) diskToken=\(disk.saveToken) applies=\(probe.applies) writes=\(probe.writes.withLock { $0 }) events=\(presenter.events)")
        }
        func edit() throws {
            undoManager.beginUndoGrouping()
            defer { undoManager.endUndoGrouping() }
            try document.accept(successor(of: document.package), undoManager: undoManager)
        }
        try state("opened")
        guard !native.isDocumentEdited, !native.hasUnautosavedChanges else { throw CocoaError(.fileReadUnknown) }
        let initialHead = document.package.graph.project.headRevisionID
        try edit()
        let editedHead = document.package.graph.project.headRevisionID
        try state("edited same turn")
        try await wait { native.isDocumentEdited && native.hasUnautosavedChanges }
        try state("edited settled")
        guard undoManager.canUndo else { throw CocoaError(.featureUnsupported) }
        undoManager.undo()
        try await wait { !native.isDocumentEdited && !native.hasUnautosavedChanges }
        try state("undone")
        guard document.package.graph.project.headRevisionID == initialHead, undoManager.canRedo else {
            throw CocoaError(.featureUnsupported)
        }
        undoManager.redo()
        try await wait { native.isDocumentEdited && native.hasUnautosavedChanges }
        try state("redone")
        guard document.package.graph.project.headRevisionID == editedHead else { throw CocoaError(.featureUnsupported) }
        try await native.autosave(withImplicitCancellability: false)
        try await wait { !native.hasUnautosavedChanges }
        try state("autosaved")
        let savedBase = try ProjectPackageIO.readCoordinated(from: url)
        guard savedBase.graph.project.headRevisionID == editedHead else { throw CocoaError(.fileWriteUnknown) }
        guard !native.isDocumentEdited, undoManager.canUndo else { throw CocoaError(.featureUnsupported) }

        let dirty = CommandLine.arguments.contains("--dirty")
        if dirty {
            try edit()
            try await wait { native.hasUnautosavedChanges }
        }
        let localHead = document.package.graph.project.headRevisionID
        if CommandLine.arguments.contains("--revert-only") {
            try record("trying explicit native revert with no external writer")
            try native.revert(toContentsOf: url, ofType: type)
            try state("explicit revert returned")
            return
        }
        let writeCount = probe.writes.withLock { $0.count }
        let useContentUpdate = CommandLine.arguments.contains("--content-update")
        let ownPresenter = CommandLine.arguments.contains("--document-coordinator")
        try state("before external replacement: dirty=\(dirty) contentUpdate=\(useContentUpdate) documentCoordinator=\(ownPresenter)")
        let replacement = try await replace(savedBase, at: url,
                                            using: ownPresenter ? configuration.makeFileCoordinator() : NSFileCoordinator(),
                                            options: useContentUpdate ? [] : .forReplacing)
        try await wait { presenter.events.contains("change") }
        try await Task.sleep(for: .seconds(1))
        try state("external")
        guard probe.writes.withLock({ $0.count }) == writeCount,
              try ProjectPackageIO.manifestCoordinated(at: url) == replacement.graph.project else {
            throw CocoaError(.fileWriteUnknown)
        }
        if dirty {
            guard NSDocumentController.shared.document(for: url) === native, native.isDocumentEdited,
                  native.hasUnautosavedChanges, undoManager.canUndo,
                  document.package.graph.project.headRevisionID == localHead else { throw CocoaError(.featureUnsupported) }
            try record("PASS: dirty window preserved")
            return
        }
        let externalHead = replacement.graph.project.headRevisionID
        guard NSDocumentController.shared.document(for: url) === native, !native.isDocumentEdited,
              !native.hasUnautosavedChanges else { throw CocoaError(.featureUnsupported) }
        if document.package.graph.project.headRevisionID != externalHead {
            try record("trying native revert")
            try native.revert(toContentsOf: url, ofType: type)
            try await wait { document.package.graph.project.headRevisionID == externalHead }
        }
        try state("after native read")
        guard NSDocumentController.shared.document(for: url) === native, !native.isDocumentEdited,
              !native.hasUnautosavedChanges, !undoManager.canUndo, !undoManager.canRedo,
              probe.writes.withLock({ $0.count }) == writeCount,
              try ProjectPackageIO.manifestCoordinated(at: url) == replacement.graph.project else {
            throw CocoaError(.featureUnsupported)
        }
        try edit()
        let finalHead = document.package.graph.project.headRevisionID
        try await wait { native.hasUnautosavedChanges }
        try await native.autosave(withImplicitCancellability: false)
        try await wait { !native.hasUnautosavedChanges }
        try state("autosaved against external baseline")
        guard try ProjectPackageIO.manifestCoordinated(at: url).headRevisionID == finalHead else {
            throw CocoaError(.fileWriteUnknown)
        }
        try record("PASS: native external baseline")
    }

    @concurrent private func replace(_ base: ProjectPackage, at url: URL, using coordinator: sending NSFileCoordinator,
                                     options: NSFileCoordinator.WritingOptions) async throws -> ProjectPackage {
        let next = try successor(of: base)
        var error: NSError?
        var result: Result<ProjectPackage, Error>?
        coordinator.coordinate(writingItemAt: url, options: options, error: &error) { target in
            result = Result { try ProjectPackageIO.saveCoordinated(next, to: target, original: target,
                                                                   expecting: base.graph.project.saveToken,
                                                                   publicationToken: UUID()) }
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }

    @MainActor private func wait(for timeout: Duration = .seconds(5), _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !ready() {
            guard ContinuousClock.now < deadline else { throw CocoaError(.userCancelled) }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
#else
import Testing

struct ExternalBaselineSpikeTests {
    @MainActor @Test func directDocumentFixtureDoesNotAdoptAnExternalSameHeadToken() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Baseline.camstudio", directoryHint: .isDirectory)
        let base = try ProjectPackageIO.save(.empty(), to: url, expecting: nil)
        let progress = ProgressManager(totalCount: 1)
        let read = try await StudioDocument.Reader().read(from: url, progress: progress.subprogress(assigningCount: 1))
        let document = StudioDocument(documentURL: url)
        try await document.apply(snapshot: read, previous: nil)
        let witness = try await document.captureDiskBase()
        #expect(witness?.token == base.graph.project.saveToken)

        let external = try ProjectPackageIO.save(base, to: url, expecting: base.graph.project.saveToken)
        #expect(external.graph.project.headRevisionID == base.graph.project.headRevisionID)
        #expect(external.graph.project.saveToken != witness?.token)
        await #expect(throws: ProjectPackageIO.Issue.saveConflict) { _ = try await document.captureDiskBase() }
        #expect(document.package.graph.project == base.graph.project)
    }

    @Test func coordinatedAtomicReplacementNotifiesPackagePresenter() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Baseline.camstudio", directoryHint: .isDirectory).resolvingSymlinksInPath()
        var base = try ProjectPackageIO.save(.empty(), to: url, expecting: nil)
        let presenter = ReplacementWitness(url)
        NSFileCoordinator.addFilePresenter(presenter)
        defer { NSFileCoordinator.removeFilePresenter(presenter) }

        // A second swap rules out a notification tied only to the original directory inode.
        for _ in 0..<2 {
            let eventCount = presenter.events.filter { $0 == "change" }.count
            let token = base.graph.project.saveToken
            base = try ProjectPackageIO.save(successor(of: base), to: url, expecting: token)
            #expect(base.graph.project.saveToken != token)
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while presenter.events.filter({ $0 == "change" }).count == eventCount, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(presenter.events.filter { $0 == "change" }.count > eventCount, "\(presenter.events)")
            #expect(try ProjectPackageIO.read(from: url).graph.project == base.graph.project)
        }
    }
}
#endif
