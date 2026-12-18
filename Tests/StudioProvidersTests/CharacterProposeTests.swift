import Foundation
import StudioCore
import Testing
@testable import StudioProviders

private enum CharacterProposeFixture {
    static let host = CharacterBase.host
    static let palette = ["accent": "#F5A623", "hair": "#3B2A20", "skin": "#E0B48C", "top": "#1E3A5F", "trousers": "#222222"]
    static let proportions = ["headScale": 1.0, "legLength": 1.0, "shoulderWidth": 1.0]
    static let outfit = ["top": "jacket", "bottom": "trousers"]

    static func definition(name: String = "mika", base: String = "host-v1",
                           proportions: [String: Double] = proportions,
                           palette: [String: String] = palette,
                           outfit: [String: String] = outfit,
                           poses: [String] = ["idle", "walk"],
                           expressions: [String] = ["happy", "neutral"]) -> CharacterDefinition {
        .init(name: name, base: base, proportions: proportions, palette: palette, outfit: outfit,
              poses: poses, expressions: expressions)
    }

    static func fact(id: UUID = UUID(), _ value: CharacterDefinition, status: CanonFact.Status = .draft,
                     source: String = "Text model bounded proposal") -> CanonFact {
        .init(id: id, version: 1, status: status, value: .character(value), source: source)
    }
}

private extension Result where Failure == ProviderFailure {
    var providerFailure: ProviderFailure? {
        guard case let .failure(failure) = self else { return nil }
        return failure
    }
}

@Suite struct CharacterProposeTests {
    /// A proposal is valid only when every value comes from the shipped base's bounded choices.
    @Test func valuesComeOnlyFromBoundedChoices() throws {
        try CharacterProposeFixture.definition().validate()

        let outOfRange: [(CharacterDefinition, CanonError)] = [
            (CharacterProposeFixture.definition(proportions: ["headScale": 1.2, "legLength": 1, "shoulderWidth": 1]), .invalidFact),
            (CharacterProposeFixture.definition(proportions: ["headScale": 1, "legLength": 1]), .invalidFact),
            (CharacterProposeFixture.definition(base: "host-v9"), .invalidReference),
            (CharacterProposeFixture.definition(palette: CharacterProposeFixture.palette.merging(["top": "orange"]) { _, new in new }), .invalidFact),
            (CharacterProposeFixture.definition(palette: ["top": "#1E3A5F"]), .invalidFact),
            (CharacterProposeFixture.definition(outfit: ["top": "cape", "bottom": "trousers"]), .invalidFact),
            (CharacterProposeFixture.definition(poses: ["dance"]), .invalidFact),
            (CharacterProposeFixture.definition(poses: ["walk", "idle"]), .invalidFact),
            (CharacterProposeFixture.definition(expressions: []), .invalidFact),
            (CharacterProposeFixture.definition(name: "Mika"), .invalidFact),
        ]
        for (definition, expected) in outOfRange {
            #expect(throws: expected) { try definition.validate() }
        }
    }

    /// The model proposal stays a draft and changes canon only after a separate user approval.
    @Test func proposalStaysDraftUntilSeparateUserApproval() throws {
        let draft = CharacterProposeFixture.fact(CharacterProposeFixture.definition())
        #expect(throws: CanonError.unapprovedFact) {
            try CanonRevision(id: UUID(), facts: [draft]).approved(assets: [])
        }
        let before = CanonRevision(id: UUID(), facts: [])
        let proposal = CanonProposal(baseRevisionID: before.id, facts: [draft])
        #expect(try before.review(proposal, assets: []).isEmpty)
        #expect(try before.approved(assets: []).characters.isEmpty)
        let approved = try before.approving(proposal, assets: [])
        #expect(try approved.approved(assets: []).characters["mika"] == CharacterProposeFixture.definition())
        #expect(try before.approved(assets: []).characters.isEmpty)
    }

    /// Approval of another operation cannot authorize a character proposal call.
    @Test func separateConsentIsRequiredForACharacterProposalOperation() async throws {
        let files = try FakeCharacterProposeDirectory()
        defer { files.clean() }
        let count = files.root.appending(path: "calls")
        let child = try files.script("""
            printf '%s\\n' "$1" >> "\(count.path)"
            printf ok
            """)
        let route = ProviderRoute(provider: .claude, capability: .text)!
        let sceneOperation = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route,
                                               purpose: .plan, prompt: "scene draft")
        let characterOperation = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route,
                                                   purpose: .plan, prompt: "character proposal")
        let runner = ProviderProcess(storage: files.root)
        let result = await runner.run(characterOperation, consent: ProviderConsent(approving: sceneOperation),
                                      command: ProcessCommand(executable: child, arguments: ["character"]))
        #expect(result.providerFailure == .denied)
        #expect(!FileManager.default.fileExists(atPath: count.path))
    }

    @Test(.disabled("T061: SceneAuthoring.characterPropose is not implemented yet"))
    func characterProposeMakesOneFakeChildCallWithBoundedChoices() {
        Issue.record("Enable when T061 adds SceneAuthoring.characterPropose over the text runner.")
    }

    @Test(.disabled("T061: SceneAuthoring.characterPropose is not implemented yet"))
    func characterProposeRefusesOutOfRangeValuesFromTheModel() {
        Issue.record("Enable when T061 validates characterPropose replies through CharacterDefinition.")
    }

    @Test(.disabled("T061: SceneAuthoring.characterPropose is not implemented yet"))
    func characterProposeRequiresSeparateConsentAndMakesNoCallWithoutIt() {
        Issue.record("Enable when T061 wires consent for a single characterPropose call.")
    }
}

private struct FakeCharacterProposeDirectory {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    func script(_ body: String) throws -> ExecutableIdentity {
        let path = root.appending(path: UUID().uuidString)
        try Data(("#!/bin/sh\n" + body + "\n").utf8).write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        return try #require(ExecutableIdentity.inspect(path))
    }

    func clean() { try? FileManager.default.removeItem(at: root) }
}
