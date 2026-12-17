import CoreGraphics
import Foundation
import ImageIO
import StudioCore
import Testing
import UniformTypeIdentifiers
@testable import StudioMedia

let fixtureRights = Asset.Provenance(origin: .userImport, source: "Synthetic fixture", rights: "Test-owned")

@Test func importsActualPhotoTypeAndHashesVerbatimBytes() throws {
    let pixels = try fixturePhoto(.png)
    try withMediaFixture(pixels, name: "misleading.wav") { url in
        let result = try MediaAdmission.importFile(url, kind: .photo, provenance: fixtureRights, exportUse: .cleared)
        #expect(result.bytes == pixels)
        #expect(result.asset.format == .png)
        #expect(result.asset.digest == Asset.sha256(of: pixels))
        #expect(try result.asset.relativePath().hasSuffix(".png"))
        #expect(try MediaAdmission.admit(result.asset, bytes: pixels) == result)
    }
}

@Test func photoOrientationIsAppliedWithoutChangingAcceptedBytes() throws {
    let rotated = try fixturePhoto(.jpeg, orientation: 6)
    let image = try MediaAdmission.orientedPhoto(rotated)
    #expect(image.width == 12)
    #expect(image.height == 20)
}

@Test func rejectsDisguisedOrOversizedInput() throws {
    try withMediaFixture(Data("not a photo".utf8), name: "sample.png") { url -> Void in
        #expect(throws: MediaAdmission.Issue.invalidMedia) {
            try MediaAdmission.importFile(url, kind: .photo, provenance: fixtureRights, exportUse: .cleared)
        }
    }
    try withMediaFixture(try fixturePhoto(.png), name: "sample.png") { url in
        #expect(throws: MediaAdmission.Issue.byteLimit) {
            try MediaAdmission.importFile(url, kind: .photo, provenance: fixtureRights, exportUse: .cleared, byteLimit: 32)
        }
        let symlink = url.deletingLastPathComponent().appending(path: "link.png")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: url)
        #expect(throws: MediaAdmission.Issue.unreadableFile) {
            try MediaAdmission.importFile(symlink, kind: .photo, provenance: fixtureRights, exportUse: .cleared)
        }
    }
    let oversized = try fixturePhoto(.png, width: 5000, height: 4801)
    #expect(throws: MediaAdmission.Issue.decodeLimit) { try MediaAdmission.orientedPhoto(oversized) }
}

@Test func verifiesNarrationDecodeAndThirtySecondLimit() throws {
    let wav = fixtureWAV(frames: 4_800)
    try withMediaFixture(wav, name: "recording.png") { url in
        let result = try MediaAdmission.importFile(url, kind: .narration, provenance: fixtureRights, exportUse: .cleared)
        #expect(result.asset.format == .wav)
        #expect(result.asset.isExportable)
    }
    try withMediaFixture(fixtureWAV(frames: 30 * 8_000 + 1, sampleRate: 8_000), name: "over.wav") { url -> Void in
        #expect(throws: MediaAdmission.Issue.decodeLimit) {
            try MediaAdmission.importFile(url, kind: .narration, provenance: fixtureRights, exportUse: .cleared)
        }
    }
    try withMediaFixture(Data(wav.dropLast(32)), name: "truncated.wav") { url -> Void in
        #expect(throws: MediaAdmission.Issue.invalidMedia) {
            try MediaAdmission.importFile(url, kind: .narration, provenance: fixtureRights, exportUse: .cleared)
        }
    }
}

@Test func rightsAndDigestCannotBePromotedByDecoding() throws {
    try withMediaFixture(try fixturePhoto(.png), name: "fixture.png") { url in
        let unknown = try MediaAdmission.importFile(url, kind: .photo, provenance: fixtureRights, exportUse: .unknown)
        #expect(!unknown.asset.isExportable)
        #expect(throws: ProjectValidationError.assetDigestMismatch) {
            try MediaAdmission.admit(unknown.asset, bytes: unknown.bytes + Data([0]))
        }
        let system = Asset.Provenance(origin: .systemVoice, source: "system", rights: "private")
        #expect(throws: ProjectValidationError.privateAsset) {
            try MediaAdmission.importFile(url, kind: .photo, provenance: system, exportUse: .cleared)
        }
        #expect(throws: ProjectValidationError.privateAsset) {
            try MediaAdmission.importFile(url, kind: .photo, provenance: fixtureRights, exportUse: .privatePreview)
        }
    }
}

func fixturePhoto(_ type: UTType, orientation: Int = 1, width: Int = 20, height: Int = 12) throws -> Data {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}

func fixtureWAV(frames: Int, sampleRate: Int = 48_000, signal: (Int) -> Int16 = { _ in 100 }) -> Data {
    var bytes = Data("RIFF".utf8)
    func append<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { bytes.append(contentsOf: $0) }
    }
    append(UInt32(36 + frames * 2))
    bytes.append(contentsOf: "WAVEfmt ".utf8)
    append(UInt32(16))
    append(UInt16(1))
    append(UInt16(1))
    append(UInt32(sampleRate))
    append(UInt32(sampleRate * 2))
    append(UInt16(2))
    append(UInt16(16))
    bytes.append(contentsOf: "data".utf8)
    append(UInt32(frames * 2))
    for i in 0..<frames { append(signal(i)) }
    return bytes
}

func withMediaFixture<T>(_ bytes: Data, name: String, _ work: (URL) throws -> T) throws -> T {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appending(path: name)
    try bytes.write(to: file)
    return try work(file)
}
