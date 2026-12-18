import AVFoundation
import Foundation
import StudioCore
import StudioProviders
import Testing
@testable import CamStudio
@testable import StudioMedia

/// Opt-in attests that the signed-in Claude plan cannot incur paid extras and approves this one synthetic send.
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["CAMSTUDIO_LIVE"] == "1", "Opt-in Claude subscription smoke test"))
func liveClaudeReviewExportsAndReopens() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "CamStudioLive-\(UUID())", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "CamStudio.LiveReview.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let storage = root.appending(path: "Providers", directoryHint: .isDirectory)
    let capture = ProcessInfo.processInfo.environment["CAMSTUDIO_LIVE_CLAUDE_CAPTURE"].map { URL(filePath: $0) }
    let client = ReviewProviderClient.installed(storage: storage, observeTextStdout: { bytes in
        guard let capture else { return }
        do {
            // Caller creates a private temp directory; never overwrite an earlier attempt.
            try bytes.write(to: capture, options: .withoutOverwriting)
        } catch { Issue.record("Could not save private Claude stdout capture") }
    })
    let settings = StudioSettings(defaults: defaults, providerStorage: storage, providerClient: client)
    let route = try #require(ProviderRoute(provider: .claude, capability: .text))
    await settings.providers.refresh()
    settings.acknowledgeTermsNotice()
    settings.providers.setEnabled(true, for: route)
    settings.providers.setBillingAttestation(true, for: .claude)
    let authorization = try #require(settings.providerAuthorization(for: route), "A qualified Claude installation is required; never qualify or fall back here")
    let identity = try #require(authorization.cliIdentity)
    try #require(await ProviderQualificationService(storage: storage).hasEvidence(for: route, authorization: authorization),
                 "The exact Claude installation must already have built-in qualification")
    print("live-claude-review runtime version=\(identity.version) sha256=\(identity.sha256)")

    let document = StudioDocument()
    let workspace = ReviewWorkspace()
    workspace.productName = ReviewFixture.productName
    workspace.prompt = """
        Review this fictional lamp in exactly three equally long native product-card shots, with no photo or motion. \
        For each edition, use exactly three lines: the product name first, then the two provided facts in order, \
        verbatim in the edition's language with the matching fact IDs. Do not add any other claims.
        """
    workspace.visuals = .photosAndGraphics
    let undo = UndoManager()
    try workspace.saveBrief(in: document, undoManager: undo)
    let draft = try #require(document.activeEpisode)
    let brief = ProductBrief(text: draft.brief.text, productName: draft.brief.productName, facts: ReviewFixture.facts)
    let withFacts = Episode(id: draft.id, brief: brief, canonRevisionID: draft.canonRevisionID)
    try document.accept(packageWithEpisode(withFacts, extending: document.package), undoManager: undo)
    let base = try #require(document.head?.id)
    let session = ReviewSession()
    let proposal = try session.preparePlan(via: route, visuals: .photosAndGraphics, selectedPhotos: [], in: document)
    try #require(proposal.operation.attachmentDigests.isEmpty)
    // Exactly one confirmation, no retry and no other provider can be selected.
    let work = try #require(session.confirm(proposal, in: document, undo: undo, settings: settings))
    await work.value
    print("live-claude-review plan status=\(session.status)")
    if let capture { try #require(FileManager.default.fileExists(atPath: capture.path), "No Claude stdout capture") }
    try #require(session.status == .accepted)
    let revision = try #require(document.head)
    try #require(revision.id != base && revision.parentID == base)
    let planned = try #require(document.activeEpisode)
    try #require(planned.shots.allSatisfy { $0.visual.template == .productCard && $0.renderAssetDigest == nil })
    try #require(planned.editions.allSatisfy { $0.script.count == ReviewFixture.cueRanges.count })
    print("live-claude-review accepted shots=\(planned.shots.count) editions=\(planned.editions.count)")

    // Only narration is supplied by the synthetic local fixture. Retain the real shots and scripts.
    let completed = try ReviewFixture.completed(from: planned)
    try document.accept(packageWithEpisode(completed.episode, extending: document.package,
                                           assets: completed.assets, media: completed.media), undoManager: undo)
    let exporter = ReviewExportController(activity: StudioActivity())
    for language in [EditionLanguage.en, .vi] {
        workspace.language = language
        let task = try #require(exporter.export(in: document, workspace: workspace, to: root))
        await task.value
        guard case .finished(_, let movie, let captions, let frames) = exporter.exportStatus else {
            Issue.record("\(language.rawValue) native export did not finish")
            return
        }
        try #require(frames == Episode.frameCount)
        // Verify the published file, not just writer success: decode every H.264 frame and the AAC audio.
        try await PortraitMovie.check(movie, frameCount: Episode.frameCount, hasAudio: true)
        let audioFrames = try decodedAudioFloats(at: movie).count / 2
        try #require(abs(audioFrames - ReviewAudio.sampleCount) <= 1600)
        let seconds = try await AVURLAsset(url: movie).load(.duration).seconds
        try #require(abs(seconds - 30) <= 1.0 / 30 + 0.000_001)
        let edition = try #require(completed.episode.edition(language))
        let cues = try checkCaptionBounds(at: captions, duration: seconds, count: edition.script.count)
        print("live-claude-review export language=\(language.rawValue) duration=\(seconds) videoFrames=\(frames) decodedAudioFrames=\(audioFrames) cueCount=\(cues)")
    }

    let url = root.appending(path: "Review.camstudio", directoryHint: .isDirectory)
    try ProjectPackageIO.save(document.package, to: url, expecting: nil)
    let reopenedPackage = try StudioDocument.recoverPackage(from: url, activity: StudioActivity())
    let token = reopenedPackage.graph.project.saveToken
    let reopened = StudioDocument()
    try await reopened.apply(snapshot: .init(package: reopenedPackage, publicationToken: token,
                                             openedToken: token, documentURL: url), previous: nil)
    let sameRevision = reopened.head == document.head
    let sameEpisode = reopened.activeEpisode == completed.episode
    let retainedPlan = reopenedPackage.graph.revisions.contains(revision)
    try #require(sameRevision && sameEpisode && retainedPlan)
    print("live-claude-review package reopened=true acceptedPlanRetained=true")
}

private func checkCaptionBounds(at url: URL, duration: Double, count: Int) throws -> Int {
    let blocks = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .newlines).components(separatedBy: "\n\n")
    try #require(blocks.count == count && count > 0)
    let timing = /00:00:([0-9]{2}),([0-9]{3}) --> 00:00:([0-9]{2}),([0-9]{3})/
    var previous = 0
    for (index, block) in blocks.enumerated() {
        let lines = block.split(separator: "\n", maxSplits: 2)
        let validCue = lines.count == 3 && Int(lines[0]) == index + 1 && !lines[2].isEmpty
        try #require(validCue)
        let match = lines[1].wholeMatch(of: timing)
        let stamp = try #require(match)
        let start = 1000 * (try #require(Int(stamp.1))) + (try #require(Int(stamp.2)))
        let end = 1000 * (try #require(Int(stamp.3))) + (try #require(Int(stamp.4)))
        try #require(start >= previous && end > start && end <= 30_000 && Double(end) / 1000 <= duration)
        previous = end
    }
    return blocks.count
}
