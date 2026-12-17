import CoreGraphics
import Foundation
import StudioCore
import Testing
@testable import StudioMedia

@Test func nativePhotoMotionPreservesInputAndChangesWithFrame() throws {
    let source = try fixturePhoto(.png)
    let photo = try withMediaFixture(source, name: "photo.png") {
        try MediaAdmission.importFile($0, kind: .photo, provenance: fixtureRights, exportUse: .cleared)
    }
    let shot = Shot(id: UUID(), range: .init(start: 30, end: 60), visual: .init(
        template: .photoMotion, palette: .cool,
        layers: [.photo(.init(assetDigest: photo.asset.digest, illustrative: false)), .productName],
        keyframes: [.init(frame: 0), .init(frame: 29, scale: 1.2, x: 0.07, y: -0.03)]))
    let prepared = try ShotRenderer.prepare(shot, productName: "Bình Sao", assets: [photo], mode: .photoAndNative)
    let first = try prepared.frame(at: 30)
    #expect(first.width == 1080 && first.height == 1920)
    #expect(try pixels(first) == pixels(prepared.frame(at: 30)))
    #expect(try pixels(first) != pixels(prepared.frame(at: 59)))
    #expect(photo.bytes == source)
    #expect(throws: ShotRenderer.Issue.invalidFrame) { try prepared.frame(at: 60) }
}

@Test func nativeChoiceRejectsGeneratedPhotosAndRequiresIllustrativeMark() throws {
    let provenance = Asset.Provenance(origin: .generated(provider: "Fixture", revision: "1"),
                                      source: "Synthetic illustration", rights: "Test-owned")
    let still = try withMediaFixture(try fixturePhoto(.png), name: "fixture.png") {
        try MediaAdmission.importFile($0, kind: .photo, provenance: provenance, exportUse: .cleared)
    }
    func shot(illustrative: Bool) -> Shot {
        .init(id: UUID(), range: .init(start: 0, end: 300), visual: .init(template: .photoMotion, palette: .warm,
              layers: [.photo(.init(assetDigest: still.asset.digest, illustrative: illustrative))]))
    }
    #expect(throws: ShotRenderer.Issue.generatedVisualNotSelected) {
        try ShotRenderer.prepare(shot(illustrative: true), productName: "Fixture", assets: [still], mode: .photoAndNative)
    }
    #expect(throws: ShotRenderer.Issue.invalidVisual) {
        try ShotRenderer.prepare(shot(illustrative: false), productName: "Fixture", assets: [still], mode: .admittedVisuals)
    }
    let illustrative = try ShotRenderer.prepare(shot(illustrative: true), productName: "Fixture", assets: [still], mode: .admittedVisuals)
    #expect(try illustrative.frame(at: 299).height == 1920)
}

@Test func productCardIsNativeAndGradeChangesItsPixels() throws {
    func render(_ grade: ShotGrade) throws -> CGImage {
        let shot = Shot(id: UUID(), range: .init(start: 0, end: 300), visual: .init(
            template: .productCard, palette: .warm, layers: [.accent, .productName], grade: grade))
        return try ShotRenderer.prepare(shot, productName: "Bình Sao", assets: [], mode: .photoAndNative).frame(at: 0)
    }
    #expect(try pixels(render(.darker)) != pixels(render(.neutral)))
}

private func pixels(_ image: CGImage) throws -> Data {
    let data = try #require(image.dataProvider?.data)
    return data as Data
}
