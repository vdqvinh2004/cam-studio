import Foundation
import StudioCore
import Testing

private enum CharacterFixture {
    static let headFactID = UUID()
    static let otherFactID = UUID()
    static let base = CharacterBase.host
    static let palette = ["accent": "#F5A623", "hair": "#3B2A20", "skin": "#E0B48C", "top": "#1E3A5F", "trousers": "#222222"]

    static func character(name: String = "mika", proportions: [String: Double] = ["headScale": 1, "legLength": 1, "shoulderWidth": 1],
                          palette: [String: String] = palette, outfit: [String: String] = ["top": "jacket", "bottom": "trousers"],
                          poses: [String] = ["idle", "walk"], expressions: [String] = ["happy", "neutral"],
                          base: String = "host-v1") -> CharacterDefinition {
        .init(name: name, base: base, proportions: proportions, palette: palette, outfit: outfit, poses: poses, expressions: expressions)
    }

    static func fact(_ id: UUID, _ value: CharacterDefinition, status: CanonFact.Status = .approved, version: Int = 1) -> CanonFact {
        .init(id: id, version: version, status: status, value: .character(value), source: "Approved by owner")
    }
}

@Test func characterNamesAreBoundedAndSlugLike() throws {
    for name in ["", "Mika", "a b", String(repeating: "a", count: 33), "mika/2"] {
        #expect(throws: CanonError.invalidFact) { try CharacterFixture.character(name: name).validate() }
    }
    try CharacterFixture.character(name: String(repeating: "a", count: 32)).validate()
    try CharacterFixture.character(name: "mika-2_b").validate()
}

@Test func onlyOneCanonSlotPerCharacterName() throws {
    let first = CharacterFixture.fact(CharacterFixture.headFactID, CharacterFixture.character())
    let second = CharacterFixture.fact(CharacterFixture.otherFactID, CharacterFixture.character(palette: CharacterFixture.palette.merging(["hair": "#000000"]) { _, new in new }))
    #expect(throws: CanonError.invalidFact) {
        try CanonRevision(id: UUID(), facts: [first, second]).approved(assets: [])
    }
}

@Test func proportionsPaletteAndOutfitAreBoundedToTheBase() throws {
    #expect(throws: CanonError.invalidFact) {
        try CharacterFixture.character(proportions: ["headScale": 9, "legLength": 1, "shoulderWidth": 1]).validate()
    }
    #expect(throws: CanonError.invalidFact) {
        try CharacterFixture.character(proportions: ["headScale": 1, "legLength": 1]).validate()
    }
    #expect(throws: CanonError.invalidFact) {
        try CharacterFixture.character(palette: CharacterFixture.palette.merging(["top": "1E3A5F"]) { _, new in new }).validate()
    }
    #expect(throws: CanonError.invalidFact) {
        try CharacterFixture.character(palette: ["accent": "#F5A623"]).validate()
    }
    #expect(throws: CanonError.invalidFact) {
        try CharacterFixture.character(outfit: ["top": "tuxedo", "bottom": "trousers"]).validate()
    }
    #expect(throws: CanonError.invalidReference) {
        try CharacterFixture.character(base: "host-v9").validate()
    }
}

@Test func posesAndExpressionsAreNonEmptyCanonicalSubsetsOfTheBase() throws {
    #expect(throws: CanonError.invalidFact) { try CharacterFixture.character(poses: []).validate() }
    #expect(throws: CanonError.invalidFact) { try CharacterFixture.character(poses: ["dance"]).validate() }
    #expect(throws: CanonError.invalidFact) { try CharacterFixture.character(poses: ["walk", "idle"]).validate() }
    #expect(throws: CanonError.invalidFact) { try CharacterFixture.character(expressions: ["happy", "happy"]).validate() }
    #expect(CharacterBase.host.poses.count >= 6)
    #expect(CharacterBase.host.expressions.count >= 5)
}

@Test func draftCharacterIsNotApprovedUntilTheUserApprovesIt() throws {
    let draft = CharacterFixture.fact(CharacterFixture.headFactID, CharacterFixture.character(), status: .draft)
    #expect(throws: CanonError.unapprovedFact) {
        try CanonRevision(id: UUID(), facts: [draft]).approved(assets: [])
    }
    let empty = CanonRevision(id: UUID(), facts: [])
    let proposal = CanonProposal(baseRevisionID: empty.id, facts: [draft])
    let approved = try empty.approving(proposal, assets: [])
    #expect(try approved.approved(assets: []).characters["mika"] == CharacterFixture.character())
    let reference = CharacterReference(ref: "mika", pose: "walk", expression: "happy", x: 0.5, y: 0.6, size: 1)
    #expect(throws: CanonError.invalidReference) {
        try reference.validate(in: try empty.approved(assets: []))
    }
}

@Test func sceneReferencesCannotOverrideFixedTraitsOrUseUnknownPoses() throws {
    let json = Data(##"{"ref":"mika","pose":"walk","expression":"happy","x":0.5,"y":0.6,"size":1,"palette":{"top":"#000000"}}"##.utf8)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(CharacterReference.self, from: json) }
    let valid = Data(#"{"ref":"mika","pose":"walk","expression":"happy","x":0.5,"y":0.6,"size":1}"#.utf8)
    let reference = try JSONDecoder().decode(CharacterReference.self, from: valid)
    let fact = CharacterFixture.fact(CharacterFixture.headFactID, CharacterFixture.character())
    let canon = try CanonRevision(id: UUID(), facts: [fact]).approved(assets: [])
    try reference.validate(in: canon)
    let unknownPose = CharacterReference(ref: "mika", pose: "carry", expression: "happy", x: 0.5, y: 0.6, size: 1)
    #expect(throws: CanonError.invalidReference) { try unknownPose.validate(in: canon) }
    let unknownName = CharacterReference(ref: "ken", pose: "walk", expression: "happy", x: 0.5, y: 0.6, size: 1)
    #expect(throws: CanonError.invalidReference) { try unknownName.validate(in: canon) }
    let badSize = CharacterReference(ref: "mika", pose: "walk", expression: "happy", x: 0.5, y: 0.6, size: 0)
    #expect(throws: CanonError.invalidFact) { try badSize.validate(in: canon) }
}

@Test func approvalIsolatesOlderRevisionsAndCharacterRoundTrips() throws {
    let fact = CharacterFixture.fact(CharacterFixture.headFactID, CharacterFixture.character())
    let before = try CanonRevision(id: UUID(), facts: [fact])
    let bytes = try JSONEncoder().encode(before)
    #expect(try JSONDecoder().decode(CanonRevision.self, from: bytes) == before)

    let changedPalette = CharacterFixture.palette.merging(["top": "#8A1C1C"]) { _, new in new }
    let changed = CharacterFixture.fact(CharacterFixture.otherFactID, CharacterFixture.character(palette: changedPalette), status: .draft)
    let proposal = CanonProposal(baseRevisionID: before.id, facts: [changed])
    let conflicts = try before.review(proposal, assets: [])
    #expect(conflicts.map(\.accepted.id) == [CharacterFixture.headFactID])
    let after = try before.approving(proposal, confirming: [CharacterFixture.headFactID], assets: [])
    #expect(try after.approved(assets: []).characters["mika"]?.palette["top"] == "#8A1C1C")
    #expect(try before.approved(assets: []).characters["mika"]?.palette["top"] == "#1E3A5F")
}
