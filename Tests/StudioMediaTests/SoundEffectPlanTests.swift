import Foundation
import StudioCore
import Testing
@testable import StudioMedia

// T019 (004-audio-production): cleared catalog verification, deterministic SFX planning and mix hook tests.
// Offline fixture/shipped catalog only; no network, provider or real user media.

private enum SFXCatalogPaths {
    static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appending(path: "Fixtures/Audio/sfx", directoryHint: .isDirectory)
    static let shipped = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Sources/CamStudio/Resources/SoundEffects", directoryHint: .isDirectory)

    static func temporaryCopy(of source: URL) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let destination = root.appending(path: "SoundEffects", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    static func mutateManifest(in directory: URL, _ body: (inout [String: Any]) throws -> Void) throws {
        let url = directory.appending(path: "manifest.json")
        guard var object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try body(&object)
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }

    static func entries(in manifest: inout [String: Any]) -> [[String: Any]] {
        manifest["entries"] as? [[String: Any]] ?? []
    }
}

private func sfxUUID(_ value: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", value))!
}

private func sfxShot(_ id: Int, _ start: Int, _ end: Int) -> Shot {
    Shot(id: sfxUUID(id), range: .init(start: start, end: end),
         visual: .init(template: .productCard, palette: .neutral, layers: [.accent]))
}

@Suite("Cleared SFX catalog (T019/T022)")
struct SoundEffectCatalogTests {
    @Test("shipped and fixture catalogs verify exact hashes, closed tags and clip bounds")
    func shippedAndFixtureCatalogsVerify() throws {
        let fixture = try SoundEffectCatalog(directory: SFXCatalogPaths.fixture)
        let shipped = try SoundEffectCatalog(directory: SFXCatalogPaths.shipped)
        #expect(fixture.entries.count == 4 && shipped.entries.count == 4)
        #expect(fixture.entries.map(\.tag) == SoundEffectTag.allCases)
        #expect(shipped.entries.map(\.tag) == SoundEffectTag.allCases)
        #expect(Set(fixture.entries.map(\.id)).count == 4)
        for (fixtureEntry, shippedEntry) in zip(fixture.entries, shipped.entries) {
            #expect(fixtureEntry.tag == shippedEntry.tag)
            #expect(fixtureEntry.id == shippedEntry.id)
            #expect(fixtureEntry.frames == 12_000 && shippedEntry.frames == 12_000)
            #expect(fixtureEntry.asset.asset.digest == shippedEntry.asset.asset.digest)
            #expect(fixtureEntry.asset.bytes == shippedEntry.asset.bytes)
            #expect(fixtureEntry.asset.asset.digest == Asset.sha256(of: fixtureEntry.asset.bytes))
            #expect(fixtureEntry.asset.asset.kind == .effect && fixtureEntry.asset.asset.exportUse == .cleared)
            #expect(fixtureEntry.asset.asset.isExportable)
            #expect(shippedEntry.asset.asset.isExportable)
            #expect(!fixtureEntry.licence.isEmpty && !shippedEntry.licence.isEmpty)
            #expect(!fixtureEntry.source.isEmpty && !shippedEntry.source.isEmpty)
            #expect(!fixtureEntry.provenance.isEmpty && !shippedEntry.provenance.isEmpty)
            #expect(fixtureEntry.asset.asset.provenance.source == fixtureEntry.source)
            #expect(fixtureEntry.asset.asset.provenance.rights == fixtureEntry.licence)
            #expect(shippedEntry.asset.asset.provenance.source == shippedEntry.source)
            #expect(shippedEntry.asset.asset.provenance.rights == shippedEntry.licence)
            #expect(fixtureEntry.frames > 0 && fixtureEntry.frames <= SoundEffectCatalog.maximumClipFrames)
            #expect(try ReviewAudio.decode(fixtureEntry.asset).count == fixtureEntry.frames * 2)
            #expect(shipped.entry(for: fixtureEntry.tag)?.asset.asset.digest == fixtureEntry.asset.asset.digest)
        }
        #expect(fixture.asset(for: .transition)?.asset.kind == .effect)
        #expect(fixture.assets.map(\.asset.digest).sorted() == shipped.assets.map(\.asset.digest).sorted())
    }

    @Test("catalog refuses missing, tampered, malformed, extra and invalid-clip manifests")
    func catalogRefusesUnsafeManifests() throws {
        let empty = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(throws: SoundEffectCatalog.Issue.missingManifest) { _ = try SoundEffectCatalog(directory: empty) }

        let tampered = try SFXCatalogPaths.temporaryCopy(of: SFXCatalogPaths.fixture)
        defer { try? FileManager.default.removeItem(at: tampered.deletingLastPathComponent()) }
        let claim = tampered.appending(path: "claim.wav")
        let originalClaim = try Data(contentsOf: claim)
        var bytes = originalClaim
        bytes[20] ^= 0xff
        try bytes.write(to: claim)
        #expect(throws: SoundEffectCatalog.Issue.tampered) { _ = try SoundEffectCatalog(directory: tampered) }
        try originalClaim.write(to: claim)

        let extra = tampered.appending(path: "extra.wav")
        try Data("extra".utf8).write(to: extra)
        #expect(throws: SoundEffectCatalog.Issue.tampered) { _ = try SoundEffectCatalog(directory: tampered) }
        try FileManager.default.removeItem(at: extra)

        try SFXCatalogPaths.mutateManifest(in: tampered) { manifest in
            var entries = SFXCatalogPaths.entries(in: &manifest)
            entries[2]["sha256"] = String(repeating: "0", count: 64)
            manifest["entries"] = entries
        }
        #expect(throws: SoundEffectCatalog.Issue.tampered) { _ = try SoundEffectCatalog(directory: tampered) }

        let malformed = try SFXCatalogPaths.temporaryCopy(of: SFXCatalogPaths.fixture)
        defer { try? FileManager.default.removeItem(at: malformed.deletingLastPathComponent()) }
        for (label, mutate) in [
            ("version", { (manifest: inout [String: Any]) in manifest["version"] = 2 }),
            ("unknown tag", { (manifest: inout [String: Any]) in
                var entries = SFXCatalogPaths.entries(in: &manifest)
                entries[0]["tag"] = "bogus"
                manifest["entries"] = entries
            }),
            ("duplicate tag", { (manifest: inout [String: Any]) in
                var entries = SFXCatalogPaths.entries(in: &manifest)
                entries[1]["tag"] = entries[0]["tag"]
                manifest["entries"] = entries
            }),
            ("traversal", { (manifest: inout [String: Any]) in
                var entries = SFXCatalogPaths.entries(in: &manifest)
                entries[0]["file"] = "../transition.wav"
                manifest["entries"] = entries
            }),
            ("unknown key", { (manifest: inout [String: Any]) in manifest["extra"] = true }),
            ("empty licence", { (manifest: inout [String: Any]) in
                var entries = SFXCatalogPaths.entries(in: &manifest)
                entries[0]["licence"] = "  "
                manifest["entries"] = entries
            }),
            ("missing entry", { (manifest: inout [String: Any]) in
                var entries = SFXCatalogPaths.entries(in: &manifest)
                entries.removeLast()
                manifest["entries"] = entries
            }),
        ] as [(String, (inout [String: Any]) -> Void)] {
            let copy = try SFXCatalogPaths.temporaryCopy(of: SFXCatalogPaths.fixture)
            defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
            try SFXCatalogPaths.mutateManifest(in: copy) { mutate(&$0) }
            #expect(throws: SoundEffectCatalog.Issue.invalidManifest, "\(label)") {
                _ = try SoundEffectCatalog(directory: copy)
            }
        }

        let longClip = try SFXCatalogPaths.temporaryCopy(of: SFXCatalogPaths.fixture)
        defer { try? FileManager.default.removeItem(at: longClip.deletingLastPathComponent()) }
        let replacement = fixtureWAV(frames: SoundEffectCatalog.maximumClipFrames + 1)
        let replacedURL = longClip.appending(path: "claim.wav")
        try replacement.write(to: replacedURL)
        try SFXCatalogPaths.mutateManifest(in: longClip) { manifest in
            var entries = SFXCatalogPaths.entries(in: &manifest)
            let index = entries.firstIndex { ($0["tag"] as? String) == "claim" }!
            entries[index]["bytes"] = replacement.count
            entries[index]["sha256"] = Asset.sha256(of: replacement)
            manifest["entries"] = entries
        }
        #expect(throws: SoundEffectCatalog.Issue.invalidClip) { _ = try SoundEffectCatalog(directory: longClip) }
    }
}

@Suite("Deterministic SFX planner and mix hooks (T019/T022)")
struct SoundEffectPlanTests {
    private func fixtureCatalog() throws -> SoundEffectCatalog {
        try SoundEffectCatalog(directory: SFXCatalogPaths.fixture)
    }

    @Test("planner derives sorted fixed-tag gains and anchors deterministically")
    func deterministicPlanWithFixedTagsGainsAnchors() throws {
        let catalog = try fixtureCatalog()
        let fact1 = ProductFact(id: sfxUUID(10), text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
        let fact2 = ProductFact(id: sfxUUID(11), text: .init(en: "Long battery.", vi: "Pin bền."))
        let lines = [
            ScriptLine(id: sfxUUID(1), text: "Bình Sao"),
            ScriptLine(id: sfxUUID(2), text: fact1.text.en, factID: fact1.id),
            ScriptLine(id: sfxUUID(3), text: fact2.text.en, factID: fact2.id),
            ScriptLine(id: sfxUUID(4), text: "Cảm ơn."),
        ]
        let ranges = [(0, 48_000), (48_000, 96_000), (96_000, 144_000), (144_000, 192_000)]
        let captions = zip(lines, ranges).map { line, range in
            CaptionCue(lineID: line.id, text: line.text, range: .init(start: range.0, end: range.1))
        }
        let edition = CutEdition(language: .en, script: lines, captions: captions)
        let shots = [sfxShot(21, 0, 300), sfxShot(22, 300, 600), sfxShot(23, 600, 900)]
        let plan = try SoundEffectPlanner.plan(shots: shots, edition: edition, catalog: catalog)
        #expect(plan == (try SoundEffectPlanner.plan(shots: shots, edition: edition, catalog: catalog)))
        #expect(plan.map(\.tag) == [.productIntro, .claim, .claim, .closing, .transition, .transition])
        #expect(plan.map(\.startSample) == [0, 48_000, 96_000, 192_000, 480_000, 960_000])
        #expect(zip(plan.map(\.gain), [0.20, 0.15, 0.15, 0.20, 0.25, 0.25]).allSatisfy { abs($0 - $1) <= 1e-9 })
        for cue in plan {
            let entry = try #require(catalog.entry(for: cue.tag))
            #expect(cue.assetDigest == entry.asset.asset.digest)
        }
        let episode = Episode(id: sfxUUID(30), brief: .init(text: "Original fictional product review", productName: "Bình Sao"),
                              canonRevisionID: sfxUUID(31), shots: shots, editions: [edition])
        #expect(try SoundEffectPlanner.plan(episode: episode, language: .en, catalog: catalog) == plan)
        #expect(try SoundEffectPlanner.plan(shots: shots, edition: edition, catalog: catalog, enabled: false).isEmpty)
    }

    @Test("planner caps output at 32 cues and skips clips that would overrun the cut")
    func plannerCapsAndSkipsOverrunClips() throws {
        let catalog = try fixtureCatalog()
        let fact = ProductFact(id: sfxUUID(40), text: .init(en: "Fact line.", vi: "Dữ kiện."))
        let lines = (0..<40).map { index in
            ScriptLine(id: sfxUUID(100 + index), text: "Fact line.", factID: fact.id)
        }
        let captions = lines.enumerated().map { index, line in
            CaptionCue(lineID: line.id, text: line.text, range: .init(start: index * 1_000, end: (index + 1) * 1_000))
        }
        let edition = CutEdition(language: .en, script: lines, captions: captions)
        let shots = [sfxShot(21, 0, 300), sfxShot(22, 300, 600), sfxShot(23, 600, 900)]
        let capped = try SoundEffectPlanner.plan(shots: shots, edition: edition, catalog: catalog)
        #expect(capped.count == EpisodeAudio.maxCues)
        #expect(capped.first?.tag == .productIntro && capped.first?.startSample == 0)
        #expect(capped[1].tag == .claim && capped[1].startSample == 0)
        #expect(capped.last?.tag == .claim && capped.last?.startSample == 30_000)
        #expect(Set(capped.map(\.tag)).isSubset(of: Set(SoundEffectTag.allCases)))

        let lateLine = ScriptLine(id: sfxUUID(200), text: "Fact line.", factID: fact.id)
        let lateEdition = CutEdition(language: .en, script: [ScriptLine(id: sfxUUID(199), text: "Bình Sao"), lateLine],
                                     captions: [
                                        .init(lineID: sfxUUID(199), text: "Bình Sao", range: .init(start: 0, end: 48_000)),
                                        .init(lineID: sfxUUID(200), text: "Fact line.", range: .init(start: 1_432_000, end: 1_435_000)),
                                     ])
        let lateShots = [sfxShot(21, 0, 300), sfxShot(22, 300, 895), sfxShot(23, 895, 900)]
        let skipped = try SoundEffectPlanner.plan(shots: lateShots, edition: lateEdition, catalog: catalog)
        #expect(skipped.map(\.tag) == [.productIntro])
        #expect(skipped.map(\.startSample) == [0])
    }

    @Test("mix hook refuses wrong digest, gain, order, over-cap and overrun cues")
    func mixHookRefusesInvalidCues() throws {
        let catalog = try fixtureCatalog()
        let claim = try #require(catalog.entry(for: .claim))
        let transition = try #require(catalog.entry(for: .transition))
        let good = SoundEffectCue(assetDigest: claim.asset.asset.digest, startSample: 48_000, gain: 0.15, tag: .claim)
        let resolved = try ReviewAudio.effectCues([good], catalog: catalog)
        #expect(resolved.count == 1 && resolved[0].asset == claim.asset)
        #expect(resolved[0].startSample == 48_000 && abs(resolved[0].gain - 0.15) <= 1e-6)

        #expect(throws: ReviewAudio.Issue.wrongAsset) {
            try ReviewAudio.effectCues([.init(assetDigest: transition.asset.asset.digest, startSample: 48_000,
                                              gain: 0.15, tag: .claim)], catalog: catalog)
        }
        #expect(throws: ReviewAudio.Issue.timingConflict) {
            try ReviewAudio.effectCues([.init(assetDigest: claim.asset.asset.digest, startSample: 48_000,
                                              gain: 0.30, tag: .claim)], catalog: catalog)
        }
        #expect(throws: ReviewAudio.Issue.timingConflict) {
            try ReviewAudio.effectCues([.init(assetDigest: claim.asset.asset.digest, startSample: 1_440_000 - 6_000,
                                              gain: 0.15, tag: .claim)], catalog: catalog)
        }
        #expect(throws: ReviewAudio.Issue.timingConflict) {
            try ReviewAudio.effectCues([.init(assetDigest: claim.asset.asset.digest, startSample: 1_440_000,
                                              gain: 0.15, tag: .claim)], catalog: catalog)
        }
        #expect(throws: ReviewAudio.Issue.timingConflict) {
            try ReviewAudio.effectCues([.init(assetDigest: claim.asset.asset.digest, startSample: -1,
                                              gain: 0.15, tag: .claim)], catalog: catalog)
        }
        let first = SoundEffectCue(assetDigest: claim.asset.asset.digest, startSample: 96_000, gain: 0.15, tag: .claim)
        let second = SoundEffectCue(assetDigest: claim.asset.asset.digest, startSample: 48_000, gain: 0.15, tag: .claim)
        #expect(throws: ReviewAudio.Issue.timingConflict) {
            try ReviewAudio.effectCues([first, second], catalog: catalog)
        }
        #expect(throws: ReviewAudio.Issue.timingConflict) {
            try ReviewAudio.effectCues(Array(repeating: good, count: EpisodeAudio.maxCues + 1), catalog: catalog)
        }
        #expect(try ReviewAudio.effectCues([], catalog: catalog).isEmpty)
    }

    @Test("four mix combinations meet delivery loudness and duck music under speech")
    func fourMixCombinationsMeetTargetAndDuck() throws {
        let catalog = try fixtureCatalog()
        let line = ScriptLine(id: sfxUUID(300), text: "Bình Sao")
        let cue = CaptionCue(lineID: line.id, text: line.text, range: .init(start: 240_000, end: 384_000))
        let narration = try fixtureAudio(kind: .narration, frames: 400_000) { frame in
            (240_000..<384_000).contains(frame) ? Int16(4_000 * sin(2 * .pi * 700 * Double(frame) / 48_000)) : 0
        }
        let music = try fixtureAudio(kind: .music, frames: ReviewAudio.sampleCount) { frame in
            Int16(3_000 * sin(2 * .pi * 1000 * Double(frame) / 48_000))
        }
        let voice = VoiceBinding.recording(assetDigest: narration.asset.digest)
        let shots = [sfxShot(21, 0, 100), sfxShot(22, 100, 200), sfxShot(23, 200, 900)]
        let edition = CutEdition(language: .en, script: [line], voice: voice, captions: [cue])
        let plan = try SoundEffectPlanner.plan(shots: shots, edition: edition, catalog: catalog)
        #expect(plan.map(\.tag) == [.transition, .productIntro, .transition, .closing])
        #expect(plan.map(\.startSample) == [160_000, 240_000, 320_000, 384_000])
        let effects = try ReviewAudio.effectCues(plan, catalog: catalog)

        func verify(_ mix: ReviewAudio.Mix) throws -> [Float] {
            #expect(mix.asset.asset.kind == .mix && mix.asset.asset.isExportable)
            #expect(mix.asset.asset.exportUse == .cleared)
            #expect(mix.captions == [cue])
            #expect(mix.loudness.meetsDeliveryTarget)
            #expect(abs(mix.loudness.integratedLUFS + 23) <= 0.5)
            #expect(mix.loudness.truePeakDBTP <= -1)
            let pcm = try ReviewAudio.decode(mix.asset)
            #expect(pcm.count == ReviewAudio.sampleCount * 2 && pcm.allSatisfy(\.isFinite))
            return pcm
        }

        let narrationOnly = try verify(ReviewAudio.mix(edition: edition, narration: narration, music: nil))
        #expect(narrationOnly.count == ReviewAudio.sampleCount * 2)
        let musicOnly = try verify(ReviewAudio.mix(edition: edition, narration: narration, music: music))
        let effectsOnly = try verify(ReviewAudio.mix(edition: edition, narration: narration, music: nil, effects: effects))
        let both = try verify(ReviewAudio.mix(edition: edition, narration: narration, music: music, effects: effects))
        let bothViaPlan = try verify(ReviewAudio.mix(edition: edition, narration: narration, music: music,
                                                     effects: plan, catalog: catalog))
        #expect(bothViaPlan.count == both.count)
        #expect(try ReviewAudio.decode(ReviewAudio.mix(edition: edition, narration: narration, music: music,
                                                      effects: plan, catalog: catalog).asset)
                == ReviewAudio.decode(try ReviewAudio.mix(edition: edition, narration: narration, music: music,
                                                          effects: effects).asset))
        _ = musicOnly
        _ = effectsOnly

        func musicProjection(_ pcm: [Float], at start: Int) -> Double {
            abs((start..<(start + 4_800)).reduce(0.0) { value, i in
                value + Double(pcm[2 * i]) * sin(2 * .pi * 1000 * Double(i) / 48_000)
            })
        }
        for pcm in [musicOnly, both] {
            let speech = musicProjection(pcm, at: 300_000)
            let bed = musicProjection(pcm, at: 600_000)
            #expect(speech < bed / 3, "music should duck under speech")
            #expect(bed > 1)
        }
    }
}
