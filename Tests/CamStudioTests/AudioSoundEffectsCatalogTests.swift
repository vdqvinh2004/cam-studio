import CryptoKit
import Foundation
import Testing
@testable import CamStudio

// T024 (004-audio-production): owner-approved cleared SFX catalog from OD-3 (CamStudio-made, synthesized
// locally, no third-party or network assets). The shipped catalog must match the committed T008 fixture tags
// and hashes and carry per-file provenance/licence records.

private struct SFXCatalogManifest: Decodable {
    struct Entry: Decodable {
        let id: String
        let tag: String
        let file: String
        let bytes: Int
        let sha256: String
        let licence: String
        let source: String
        let provenance: String
    }
    let version: Int
    let entries: [Entry]
}

private enum SFXCatalogFixture {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let sourceDir = root.appending(path: "Sources/CamStudio/Resources/SoundEffects", directoryHint: .isDirectory)
    static let mediaFixtureDir = root.appending(path: "Tests/StudioMediaTests/Fixtures/Audio/sfx", directoryHint: .isDirectory)
    static let tags = ["transition", "productIntro", "claim", "closing"]

    static func manifest(at directory: URL) throws -> SFXCatalogManifest {
        try JSONDecoder().decode(SFXCatalogManifest.self, from: Data(contentsOf: directory.appending(path: "manifest.json")))
    }

    static func hexDigest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func runVerifier(_ directory: URL) throws -> (status: Int32, output: String) {
        let script = root.appending(path: "scripts/generate-sfx-catalog.py")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", script.path, "--verify", directory.path]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    static func copySource(to directory: URL) throws {
        try FileManager.default.copyItem(at: sourceDir, to: directory)
    }
}

@Suite("Shipped SFX catalog (T024)")
struct AudioSoundEffectsCatalogTests {
    @Test("shipped manifest has four closed tags with hashes matching the T008 catalog fixture")
    func manifestMatchesT008Fixture() throws {
        let manifest = try SFXCatalogFixture.manifest(at: SFXCatalogFixture.sourceDir)
        let fixture = try SFXCatalogFixture.manifest(at: SFXCatalogFixture.mediaFixtureDir)
        #expect(manifest.version == 1)
        #expect(manifest.entries.count == 4)
        #expect(manifest.entries.map(\.tag) == SFXCatalogFixture.tags)
        #expect(fixture.entries.map(\.tag) == SFXCatalogFixture.tags)
        for (shipped, expected) in zip(manifest.entries, fixture.entries) {
            #expect(shipped.tag == expected.tag)
            #expect(shipped.file == expected.file)
            #expect(shipped.bytes == expected.bytes)
            #expect(shipped.sha256 == expected.sha256)
            #expect(shipped.bytes == 48_044 && shipped.sha256.utf8.count == 64)
        }
        let files = Set(try FileManager.default.contentsOfDirectory(atPath: SFXCatalogFixture.sourceDir.path))
        #expect(files == Set(manifest.entries.map(\.file)).union(["manifest.json", "PROVENANCE.md"]))
        for entry in manifest.entries {
            #expect(!entry.file.contains("/") && !entry.file.contains(".."))
            let url = SFXCatalogFixture.sourceDir.appending(path: entry.file)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            #expect(values.isRegularFile == true && values.isSymbolicLink != true)
            let data = try Data(contentsOf: url)
            #expect(data.count == entry.bytes)
            #expect(SFXCatalogFixture.hexDigest(data) == entry.sha256)
        }
        let bundled = try #require(Bundle.module.url(forResource: "SoundEffects", withExtension: nil))
        let bundledFiles = Set(try FileManager.default.contentsOfDirectory(atPath: bundled.path))
        #expect(bundledFiles == files)
        for file in files {
            #expect(try Data(contentsOf: bundled.appending(path: file))
                    == Data(contentsOf: SFXCatalogFixture.sourceDir.appending(path: file)))
        }
    }

    @Test("manifest and provenance record declare CamStudio ownership with no third-party or network source")
    func provenanceAndLicenceRecords() throws {
        let manifest = try SFXCatalogFixture.manifest(at: SFXCatalogFixture.sourceDir)
        let provenanceURL = SFXCatalogFixture.sourceDir.appending(path: "PROVENANCE.md")
        let values = try provenanceURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        #expect(values.isRegularFile == true && values.isSymbolicLink != true)
        let record = try String(contentsOf: provenanceURL, encoding: .utf8)
        let lower = record.lowercased()
        #expect(lower.contains("original camstudio work, no third-party source"))
        #expect(lower.contains("license") || lower.contains("licence"))
        for name in ["manifest.json"] + manifest.entries.map(\.file) {
            #expect(record.contains("`Sources/CamStudio/Resources/SoundEffects/\(name)`"), "\(name)")
        }
        for text in [record] + manifest.entries.flatMap({ [$0.licence, $0.source, $0.provenance] }) {
            #expect(!text.lowercased().contains("http://") && !text.lowercased().contains("https://"))
            for forbidden in ["kenney", "opengameart", "creative commons", "cc-by", "cc0", "freesound", "third-party pack"] {
                #expect(!text.lowercased().contains(forbidden), "\(forbidden): \(text)")
            }
        }
        for entry in manifest.entries {
            #expect(entry.licence == "CamStudio repository license (see PROVENANCE.md)")
            #expect(entry.source == "CamStudio original tone synthesized by scripts/generate-sfx-catalog.py")
            #expect(entry.provenance == "Original CamStudio work, no third-party source")
        }
    }

    @Test("release verifier accepts the shipped catalog and refuses tampered, extra, unprovenanced or third-party assets")
    func verifierRefusesUnsafeCatalog() throws {
        let script = SFXCatalogFixture.root.appending(path: "scripts/generate-sfx-catalog.py")
        #expect(FileManager.default.isExecutableFile(atPath: "/usr/bin/env"))
        #expect(FileManager.default.fileExists(atPath: script.path))
        let clean = try SFXCatalogFixture.runVerifier(SFXCatalogFixture.sourceDir)
        #expect(clean.status == 0, "\(clean.output)")

        let work = FileManager.default.temporaryDirectory.appending(path: "sfx-catalog-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        let copy = work.appending(path: "SoundEffects", directoryHint: .isDirectory)
        try SFXCatalogFixture.copySource(to: copy)

        // Tampered audio byte.
        let claim = copy.appending(path: "claim.wav")
        var bytes = try Data(contentsOf: claim)
        bytes[20] ^= 0xff
        try bytes.write(to: claim)
        let corrupted = try SFXCatalogFixture.runVerifier(copy)
        #expect(corrupted.status != 0, "corrupted clip must be refused")

        // Reset and tamper manifest licence to third-party.
        try FileManager.default.removeItem(at: copy)
        try SFXCatalogFixture.copySource(to: copy)
        let manifestURL = copy.appending(path: "manifest.json")
        let original = try Data(contentsOf: manifestURL)
        var text = String(decoding: original, as: UTF8.self)
        text = text.replacingOccurrences(of: "CamStudio repository license (see PROVENANCE.md)",
                                         with: "CC-BY 4.0 third-party sample")
        try Data(text.utf8).write(to: manifestURL)
        let thirdParty = try SFXCatalogFixture.runVerifier(copy)
        #expect(thirdParty.status != 0, "third-party licence must be refused")

        // Extra unprovenanced asset.
        try original.write(to: manifestURL)
        try Data("third-party sample".utf8).write(to: copy.appending(path: "extra-unprovenanced.wav"))
        let extra = try SFXCatalogFixture.runVerifier(copy)
        #expect(extra.status != 0, "extra asset must be refused")

        // Missing provenance record.
        try FileManager.default.removeItem(at: copy.appending(path: "extra-unprovenanced.wav"))
        try FileManager.default.removeItem(at: copy.appending(path: "PROVENANCE.md"))
        let unprovenanced = try SFXCatalogFixture.runVerifier(copy)
        #expect(unprovenanced.status != 0, "missing provenance record must be refused")
    }
}
