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
        } else {
            ProbeApp.main()
        }
    }
}

private struct ProbeApp: App {
    var body: some SwiftUI.Scene {
        DocumentGroup(allowCreating: false) { (document: ProbeDocument) in
            ProbeView(probe: document)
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
            let details = "previous=\(previous?.publicationToken.uuidString ?? "nil") opened=\(snapshot.openedToken?.uuidString ?? "nil") head=\(snapshot.package.graph.project.headRevisionID) token=\(snapshot.publicationToken)"
            do {
                try await StudioDocument.Writer().write(snapshot: snapshot, to: destination, previous: previous, progress: progress)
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
            .task {
                guard !probe.ran else { return }
                probe.ran = true
                do { try await run(); status = "Probe finished" }
                catch { status = "Probe stopped: \(error)"; try? record(status) }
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
        guard let undoManager, let url = probe.document.configuration?.fileURL,
              let native = NSDocumentController.shared.document(for: url), let type = native.fileType,
              native.undoManager === undoManager else { throw CocoaError(.featureUnsupported) }
        let document = probe.document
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
        await Task.yield()
        try state("undone")
        guard document.package.graph.project.headRevisionID == initialHead, undoManager.canRedo else {
            throw CocoaError(.featureUnsupported)
        }
        undoManager.redo()
        try await wait { native.isDocumentEdited && native.hasUnautosavedChanges }
        try state("redone")
        guard document.package.graph.project.headRevisionID == editedHead else { throw CocoaError(.featureUnsupported) }
        try await wait(for: .seconds(45)) {
            !native.hasUnautosavedChanges && (try? ProjectPackageIO.manifestCoordinated(at: url).headRevisionID) == editedHead
        }
        try state("autosaved")
        guard !native.isDocumentEdited, undoManager.canUndo else { throw CocoaError(.featureUnsupported) }

        let replacement = try await Task.detached {
            let base = try ProjectPackageIO.read(from: url)
            return try ProjectPackageIO.save(successor(of: base), to: url, expecting: base.graph.project.saveToken)
        }.value
        try await wait { !presenter.events.isEmpty }
        try await Task.sleep(for: .seconds(1))
        try state("external")
        let externalHead = replacement.graph.project.headRevisionID
        guard NSDocumentController.shared.document(for: url) === native, !native.isDocumentEdited,
              !native.hasUnautosavedChanges else { throw CocoaError(.featureUnsupported) }
        try record("trying native revert")
        try native.revert(toContentsOf: url, ofType: type)
        try state("revert returned")
        try await wait { document.package.graph.project.headRevisionID == externalHead }
        try state("after native revert")
        guard !native.isDocumentEdited, !native.hasUnautosavedChanges, !undoManager.canUndo else {
            throw CocoaError(.featureUnsupported)
        }
        try edit()
        let finalHead = document.package.graph.project.headRevisionID
        try await wait(for: .seconds(45)) {
            !native.hasUnautosavedChanges && (try? ProjectPackageIO.manifestCoordinated(at: url).headRevisionID) == finalHead
        }
        try state("autosaved against external baseline")
        try record("PASS")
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
