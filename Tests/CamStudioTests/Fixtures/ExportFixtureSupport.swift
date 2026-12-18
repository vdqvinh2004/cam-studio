import Foundation
import StudioCore
@testable import CamStudio
@testable import StudioMedia

/// Shortened, cached exports for App tests that only exercise wiring. Full-length exports stay in
/// `ReviewFixtureTests` (both editions) for the real delivery path.
enum ExportFixtureSupport {
    /// One second of the 30 s cut; long enough for AAC and loudness checks without 900-frame encodes.
    static let shortFrameCount = 30

    private struct MissingFixture: Error {}

    @MainActor private static var cacheRoot: URL?
    @MainActor private static var cached: [String: Task<ReviewExport.Result, Error>] = [:]

    /// Renders an edition of the standard fixture once per key and shares the result across tests that
    /// only copy or read the delivered files. The first caller's equivalent fixture supplies the bytes.
    @MainActor
    static func sharedShortRenderedExport(key: String, package: ProjectPackage,
                                          language: EditionLanguage) async throws -> ReviewExport.Result {
        let cacheKey = "\(key)-\(language.rawValue)"
        if let existing = cached[cacheKey] { return try await existing.value }
        guard let episode = package.episodes.values.first else { throw MissingFixture() }
        let admitted = try package.graph.assets.map { asset in
            guard let bytes = package.media[asset.digest] else { throw MissingFixture() }
            return try MediaAdmission.admit(asset, bytes: bytes)
        }
        let root: URL
        if let cacheRoot {
            root = cacheRoot
        } else {
            root = FileManager.default.temporaryDirectory.appending(path: "CamStudioExportCache-\(UUID().uuidString)",
                                                                    directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            cacheRoot = root
        }
        let folderName = "Cache-\(language.rawValue)-\(shortFrameCount)"
        let facts = episode.brief.facts
        let mode = ReviewExportController.renderMode(for: episode, assets: package.graph.assets)
        let task = Task {
            try await ReviewExport.export(episode, language: language, assets: admitted, approvedFacts: facts,
                                          to: root, folderName: folderName, mode: mode,
                                          frameCount: shortFrameCount)
        }
        cached[cacheKey] = task
        return try await task.value
    }

    /// Copies one shared rendered result into the parent/folder requested by `ReviewExportController`.
    static func operationCopying(_ source: ReviewExport.Result) -> ReviewExportOperation {
        { _, _, _, _, parent, folderName, _, _, _ in
            try copy(source, to: parent, folderName: folderName)
        }
    }

    /// Real shortened export for preview wiring; full export folders still run the production path.
    static func shortPreviewOperation(frameCount: Int = shortFrameCount) -> ReviewExportOperation {
        { episode, language, assets, facts, parent, folderName, mode, characters, progress in
            if folderName.hasPrefix("preview-") {
                return try await ReviewExport.export(episode, language: language, assets: assets, approvedFacts: facts,
                                                     to: parent, folderName: folderName, mode: mode,
                                                     characters: characters, frameCount: frameCount, progress: progress)
            }
            return try await ReviewExport.export(episode, language: language, assets: assets,
                                                 approvedFacts: facts, to: parent, folderName: folderName,
                                                 mode: mode, characters: characters, progress: progress)
        }
    }

    static func copy(_ source: ReviewExport.Result, to parent: URL, folderName: String) throws -> ReviewExport.Result {
        let destination = parent.appending(path: folderName, directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: source.directory, to: destination)
        return ReviewExport.Result(directory: destination,
                                   movie: destination.appending(path: source.movie.lastPathComponent),
                                   captions: destination.appending(path: source.captions.lastPathComponent),
                                   loudness: source.loudness, frameCount: source.frameCount)
    }
}

/// Deterministic fixture audio is expensive to synthesize in debug builds; cache the verified bytes
/// so tests that only need a valid package share the same recordings and mixes.
enum FixtureMediaCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var recordings: [String: MediaAdmission.Admitted] = [:]
    nonisolated(unsafe) private static var mixes: [String: ReviewAudio.Mix] = [:]

    static func recording(_ key: String, make: () throws -> MediaAdmission.Admitted) throws -> MediaAdmission.Admitted {
        lock.lock()
        defer { lock.unlock() }
        if let cached = recordings[key] { return cached }
        let made = try make()
        recordings[key] = made
        return made
    }

    static func mix(_ key: String, make: () throws -> ReviewAudio.Mix) throws -> ReviewAudio.Mix {
        lock.lock()
        defer { lock.unlock() }
        if let cached = mixes[key] { return cached }
        let made = try make()
        mixes[key] = made
        return made
    }
}
