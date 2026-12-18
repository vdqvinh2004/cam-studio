import CamKit
import CoreGraphics
import CryptoKit
import Foundation
import StudioCore
import StudioProviders
import Testing
@testable import StudioProviders
@testable import StudioMedia
@testable import CamStudio

private actor CharacterProposeLog {
    private(set) var operations: [ProviderOperation] = []
    func record(_ operation: ProviderOperation) { operations.append(operation) }
    func count() -> Int { operations.count }
}

private enum CanonFlowFixture {
    static let palette = ["accent": "#F5A623", "hair": "#3B2A20", "skin": "#E0B48C", "top": "#1E3A5F", "trousers": "#222222"]

    static func character(name: String = "mika", proportions: [String: Double] = ["headScale": 1, "legLength": 1, "shoulderWidth": 1],
                          palette: [String: String] = palette, outfit: [String: String] = ["top": "jacket", "bottom": "trousers"],
                          poses: [String] = ["idle", "think", "walk"],
                          expressions: [String] = ["focused", "happy", "neutral"]) -> CharacterDefinition {
        .init(name: name, base: "host-v1", proportions: proportions, palette: palette, outfit: outfit,
              poses: poses, expressions: expressions)
    }

    static func draft(_ value: CanonValue) -> CanonFact {
        .init(id: UUID(), version: 1, status: .draft, value: value, source: "Original character proposal")
    }
}

@Suite @MainActor struct CharacterCanonFlowTests {
    @Test func approvedCharacterIsReusedByEpisodeTwoAndUnconfirmedConflictChangesNothing() throws {
        try withPackageDirectory { directory in
            let fixture = try reviewFixture(in: .empty())
            let document = StudioDocument(package: fixture)
            let episodeOne = try #require(document.activeEpisode)
            let firstRef = try #require(document.head?.snapshot.episodes.first)
            let rootCanonID = episodeOne.canonRevisionID
            let undo = UndoManager()

            // Episode facts must be approved before episode two can continue from canon.
            let baseReview = try SeriesStore.reviewActiveEpisode(in: document)
            try SeriesStore.approve(baseReview, confirming: [], in: document, undoManager: undo)
            let baseCanon = try #require(SeriesStore.currentCanon(in: document))
            #expect(try baseCanon.approved(assets: document.package.graph.assets).characters.isEmpty)

            let mika = CanonFlowFixture.character()
            let draft = CanonFlowFixture.draft(.character(mika))
            let review = try SeriesStore.review(.init(baseRevisionID: baseCanon.id, facts: [draft]), in: document)
            #expect(review.conflicts.isEmpty)
            #expect(SeriesStore.currentCanon(in: document) == baseCanon)
            #expect(document.package.episodes[firstRef] == episodeOne)

            try SeriesStore.approve(review, confirming: [], in: document, undoManager: undo)
            let approvedCanon = try #require(SeriesStore.currentCanon(in: document))
            let approved = try approvedCanon.approved(assets: document.package.graph.assets)
            #expect(approved.characters["mika"] == mika)
            let approvedFact = try #require(approvedCanon.facts.first { $0.id == draft.id })
            #expect(approvedFact.status == .approved)
            #expect(approvedFact.version == 1)

            // Episode one keeps its original pinned canon version and payload.
            #expect(episodeOne.canonRevisionID == rootCanonID)
            #expect(document.package.episodes[firstRef] == episodeOne)
            let pinnedOne = try SeriesStore.pinnedCanon(in: document, for: episodeOne)
            #expect(pinnedOne?.characters.isEmpty == true)

            try SeriesStore.startEpisodeTwo(brief: "Episode two", in: document, undoManager: undo)
            let episodeTwo = try #require(document.activeEpisode)
            #expect(episodeTwo.id != episodeOne.id)
            #expect(episodeTwo.canonRevisionID == approvedCanon.id)
            let pinnedTwoValue = try SeriesStore.pinnedCanon(in: document, for: episodeTwo)
            let pinnedTwo = try #require(pinnedTwoValue)
            #expect(pinnedTwo.characters["mika"] == mika)
            for pose in mika.poses {
                for expression in mika.expressions {
                    let reference = CharacterReference(ref: "mika", pose: pose, expression: expression, x: 0.5, y: 0.5, size: 1)
                    try reference.validate(in: pinnedTwo)
                }
            }
            #expect(throws: CanonError.invalidReference) {
                try CharacterReference(ref: "mika", pose: "carry", expression: "happy", x: 0.5, y: 0.5, size: 1).validate(in: pinnedTwo)
            }
            #expect(document.head?.snapshot.episodes.first == firstRef)
            #expect(document.package.episodes[firstRef] == episodeOne)

            let url = directory.appending(path: "CharacterCanon.camstudio")
            let saved = try ProjectPackageIO.save(document.package, to: url, expecting: nil)
            let episodeURL = url.appending(path:
                "episodes/\(episodeOne.id.uuidString.lowercased())/\(firstRef.revisionID.uuidString.lowercased()).json")
            let episodeBytes = try Data(contentsOf: episodeURL)

            let changedPalette = CanonFlowFixture.palette.merging(["top": "#8A1C1C"]) { _, new in new }
            let changed = CanonFlowFixture.character(palette: changedPalette)
            let conflictProposal = CanonProposal(baseRevisionID: approvedCanon.id,
                                                 facts: [CanonFlowFixture.draft(.character(changed))])
            let conflictReview = try SeriesStore.review(conflictProposal, in: document)
            #expect(conflictReview.conflicts.map(\.accepted.id) == [draft.id])
            #expect(throws: CanonError.unconfirmedConflicts) {
                try SeriesStore.approve(conflictReview, confirming: [], in: document, undoManager: undo)
            }
            #expect(SeriesStore.currentCanon(in: document) == approvedCanon)
            #expect(document.package.episodes[firstRef] == episodeOne)
            #expect(try Data(contentsOf: episodeURL) == episodeBytes)
            let final = try ProjectPackageIO.read(from: url)
            #expect(final.graph.project.saveToken == saved.graph.project.saveToken)
            #expect(final.episodes[firstRef] == episodeOne)
            #expect(final.graph.project.episodeIDs == [episodeOne.id, episodeTwo.id])
        }
    }

    @Test func rejectedProposalChangesNeitherCanonNorEpisodeOne() throws {
        let fixture = try reviewFixture(in: .empty())
        let document = StudioDocument(package: fixture)
        let episodeOne = try #require(document.activeEpisode)
        let firstRef = try #require(document.head?.snapshot.episodes.first)
        let undo = UndoManager()
        let baseReview = try SeriesStore.reviewActiveEpisode(in: document)
        try SeriesStore.approve(baseReview, confirming: [], in: document, undoManager: undo)
        let baseCanon = try #require(SeriesStore.currentCanon(in: document))
        let mika = CanonFlowFixture.character()
        let review = try SeriesStore.review(.init(baseRevisionID: baseCanon.id,
                                                 facts: [CanonFlowFixture.draft(.character(mika))]), in: document)
        try SeriesStore.approve(review, confirming: [], in: document, undoManager: undo)
        let approvedCanon = try #require(SeriesStore.currentCanon(in: document))
        let head = try #require(document.head)
        let token = document.package.graph.project.saveToken

        // A proposal shown to the user and not approved (rejected) changes nothing.
        let rejected = CanonProposal(baseRevisionID: approvedCanon.id,
                                     facts: [CanonFlowFixture.draft(.character(CanonFlowFixture.character(name: "ken")))])
        let rejectedReview = try SeriesStore.review(rejected, in: document)
        #expect(rejectedReview.conflicts.isEmpty)
        #expect(rejectedReview.proposal.facts.allSatisfy { $0.status == .draft })
        #expect(SeriesStore.currentCanon(in: document) == approvedCanon)
        #expect(document.head == head)
        #expect(document.package.graph.project.saveToken == token)
        #expect(document.package.episodes[firstRef] == episodeOne)
        let pinnedOne = try SeriesStore.pinnedCanon(in: document, for: episodeOne)
        #expect(pinnedOne?.characters.isEmpty == true)
        #expect(pinnedOne?.productName == nil)
    }

    @Test func proposedCharacterComesFromProviderWithSeparateApproval() async throws {
        let fixture = try reviewFixture(in: .empty())
        let document = StudioDocument(package: fixture)
        let episodeOne = try #require(document.activeEpisode)
        let rootCanonID = episodeOne.canonRevisionID
        let firstRef = try #require(document.head?.snapshot.episodes.first)
        let undo = UndoManager()
        let baseReview = try SeriesStore.reviewActiveEpisode(in: document)
        try SeriesStore.approve(baseReview, confirming: [], in: document, undoManager: undo)
        let baseCanon = try #require(SeriesStore.currentCanon(in: document))
        let route = try #require(ProviderRoute(provider: .codex, capability: .text))
        let identity = ProviderCLIIdentity(executable: try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh"))),
                                           version: "1.2.3")
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        let definition = CanonFlowFixture.character()
        let log = CharacterProposeLog()
        let client = CharacterProposeClient(run: { operation, _, auth, _ in
            await log.record(operation)
            guard auth.route == operation.route else { return .failure(.denied) }
            return .success(definition)
        })
        let activity = ProviderActivity()
        let model = CharacterCanonModel()

        let proposal = try #require(model.prepare(route: route, in: document))
        #expect(proposal.route == route)
        #expect(proposal.operation.purpose == .characterPropose)
        #expect(proposal.operation.attachmentDigests.isEmpty)
        #expect(proposal.operation.prompt.contains("Base character: host-v1"))
        #expect(proposal.operation.prompt.contains("headScale: 0.9...1.1"))
        #expect(proposal.operation.prompt.contains("jacket"))
        #expect(proposal.operation.prompt.contains("idle"))
        #expect(await log.count() == 0)

        // Declining the shown approval sends nothing and changes no canon.
        model.decline()
        let declined = model.confirm(proposal, in: document, client: client, activity: activity,
                                     authorize: { _ in authorization })
        #expect(declined == nil)
        #expect(await log.count() == 0)
        #expect(SeriesStore.currentCanon(in: document) == baseCanon)

        let approvedProposal = try #require(model.prepare(route: route, in: document))
        let confirmed = model.confirm(approvedProposal, in: document, client: client,
                                      activity: activity, authorize: { _ in authorization })
        let task = try #require(confirmed)
        await task.value
        #expect(await log.count() == 1)
        #expect(model.phase == .review)
        let reviewed = try #require(model.pendingReview)
        #expect(reviewed.definition == definition)
        #expect(reviewed.conflicts.isEmpty)
        #expect(CharacterDisplay.poses(reviewed.definition).allSatisfy(CharacterBase.host.poses.contains))
        #expect(CharacterDisplay.expressions(reviewed.definition).allSatisfy(CharacterBase.host.expressions.contains))
        #expect(CharacterDisplay.outfitText(reviewed.definition).contains("top: jacket"))

        // The proposal is only a review until the separate approval button is pressed.
        #expect(SeriesStore.currentCanon(in: document) == baseCanon)
        #expect(try baseCanon.approved(assets: document.package.graph.assets).characters.isEmpty)

        try model.approve(confirming: [], in: document, undoManager: undo)
        #expect(model.pendingReview == nil)
        #expect(model.phase == .idle)
        let updated = try #require(SeriesStore.currentCanon(in: document))
        #expect(updated.id != baseCanon.id)
        let approved = try updated.approved(assets: document.package.graph.assets)
        #expect(approved.characters["mika"] == definition)
        let approvedFact = try #require(updated.facts.first { fact in
            if case let .character(value) = fact.value { return value == definition }
            return false
        })
        #expect(approvedFact.status == .approved)
        #expect(episodeOne.canonRevisionID == rootCanonID)
        #expect(document.package.episodes[firstRef] == episodeOne)
    }

    @Test func characterReviewRejectsProposalAndRefusesValuesOutsideBoundedChoices() async throws {
        let fixture = try reviewFixture(in: .empty())
        let document = StudioDocument(package: fixture)
        let undo = UndoManager()
        let baseReview = try SeriesStore.reviewActiveEpisode(in: document)
        try SeriesStore.approve(baseReview, confirming: [], in: document, undoManager: undo)
        let baseCanon = try #require(SeriesStore.currentCanon(in: document))
        let route = try #require(ProviderRoute(provider: .codex, capability: .text))
        let identity = ProviderCLIIdentity(executable: try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh"))),
                                           version: "1.2.3")
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        let activity = ProviderActivity()

        let bad = CanonFlowFixture.character(proportions: ["headScale": 1.5, "legLength": 1, "shoulderWidth": 1])
        let badCalls = CharacterProposeLog()
        let badClient = CharacterProposeClient(run: { operation, _, auth, _ in
            await badCalls.record(operation)
            guard auth.route == operation.route else { return .failure(.denied) }
            return .success(bad)
        })
        let model = CharacterCanonModel()
        let badProposal = try #require(model.prepare(route: route, in: document))
        let badConfirmed = model.confirm(badProposal, in: document, client: badClient,
                                         activity: activity, authorize: { _ in authorization })
        let badTask = try #require(badConfirmed)
        await badTask.value
        #expect(await badCalls.count() == 1)
        #expect(model.phase == .idle)
        #expect(model.issue == .invalidProposal)
        #expect(model.pendingReview == nil)
        #expect(SeriesStore.currentCanon(in: document) == baseCanon)
        #expect(try baseCanon.approved(assets: document.package.graph.assets).characters.isEmpty)

        let definition = CanonFlowFixture.character(name: "ken")
        let okCalls = CharacterProposeLog()
        let okClient = CharacterProposeClient(run: { operation, _, auth, _ in
            await okCalls.record(operation)
            guard auth.route == operation.route else { return .failure(.denied) }
            return .success(definition)
        })
        let proposal = try #require(model.prepare(route: route, in: document))
        let confirmed = model.confirm(proposal, in: document, client: okClient,
                                      activity: activity, authorize: { _ in authorization })
        let task = try #require(confirmed)
        await task.value
        #expect(await okCalls.count() == 1)
        #expect(model.pendingReview?.definition == definition)
        model.reject()
        #expect(model.pendingReview == nil)
        #expect(model.phase == .idle)
        #expect(SeriesStore.currentCanon(in: document) == baseCanon)
        #expect(try baseCanon.approved(assets: document.package.graph.assets).characters.isEmpty)
    }

    @Test func episodeTwoSceneDrawsApprovedCharacterIdenticallyWithoutANewCall() async throws {
        let fixture = try reviewFixture(in: .empty())
        let document = StudioDocument(package: fixture)
        let episodeOne = try #require(document.activeEpisode)
        let firstRef = try #require(document.head?.snapshot.episodes.first)
        let episodeOneCanonID = episodeOne.canonRevisionID
        let undo = UndoManager()
        let baseReview = try SeriesStore.reviewActiveEpisode(in: document)
        try SeriesStore.approve(baseReview, confirming: [], in: document, undoManager: undo)

        let route = try #require(ProviderRoute(provider: .codex, capability: .text))
        let identity = ProviderCLIIdentity(executable: try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh"))),
                                           version: "1.2.3")
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        let definition = CanonFlowFixture.character()
        let log = CharacterProposeLog()
        let client = CharacterProposeClient(run: { operation, _, auth, _ in
            await log.record(operation)
            guard auth.route == operation.route else { return .failure(.denied) }
            return .success(definition)
        })
        let activity = ProviderActivity()
        let model = CharacterCanonModel()
        let proposal = try #require(model.prepare(route: route, in: document))
        let confirmed = model.confirm(proposal, in: document, client: client, activity: activity,
                                      authorize: { _ in authorization })
        let task = try #require(confirmed)
        await task.value
        try model.approve(confirming: [], in: document, undoManager: undo)
        let approvedCanon = try #require(SeriesStore.currentCanon(in: document))
        let episodeOneCharacters = try approvedCanon.approved(assets: document.package.graph.assets).characters
        let episodeOneDefinition = try #require(episodeOneCharacters["mika"])
        #expect(episodeOneDefinition == definition)
        #expect(await log.count() == 1)
        #expect(episodeOne.canonRevisionID == episodeOneCanonID)
        #expect(document.package.episodes[firstRef] == episodeOne)

        try SeriesStore.startEpisodeTwo(brief: "Episode two", in: document, undoManager: undo)
        let episodeTwo = try #require(document.activeEpisode)
        let pinnedTwo = try #require(try SeriesStore.pinnedCanon(in: document, for: episodeTwo))
        let episodeTwoDefinition = try #require(pinnedTwo.characters["mika"])
        #expect(episodeTwo.id != episodeOne.id)
        #expect(episodeTwoDefinition == episodeOneDefinition)
        #expect(episodeTwoDefinition.base == episodeOneDefinition.base)
        #expect(episodeTwoDefinition.proportions == episodeOneDefinition.proportions)
        #expect(episodeTwoDefinition.palette == episodeOneDefinition.palette)
        #expect(episodeTwoDefinition.outfit == episodeOneDefinition.outfit)
        #expect(episodeTwoDefinition.poses == episodeOneDefinition.poses)
        #expect(episodeTwoDefinition.expressions == episodeOneDefinition.expressions)
        #expect(episodeOneDefinition.poses.count >= 3)
        #expect(episodeOneDefinition.expressions.count >= 3)
        #expect(await log.count() == 1)

        let rigOne = try CharacterRig(definition: episodeOneDefinition)
        let rigTwo = try CharacterRig(definition: episodeTwoDefinition)
        var fixedTraits: [CharacterRig.Part]?
        var framesByPose: [String: Data] = [:]
        var framesByExpression: [String: Data] = [:]
        let frameCount = 30
        for pose in episodeTwoDefinition.poses {
            for expression in episodeTwoDefinition.expressions {
                let geometryOne = try rigOne.geometry(pose: pose, expression: expression)
                let geometryTwo = try rigTwo.geometry(pose: pose, expression: expression)
                #expect(geometryOne == geometryTwo, "rig geometry differs for \(pose)/\(expression)")
                if let fixedTraits {
                    #expect(geometryTwo.fixedTraits == fixedTraits, "fixed traits changed for \(pose)/\(expression)")
                } else {
                    #expect(!geometryTwo.fixedTraits.isEmpty)
                    fixedTraits = geometryTwo.fixedTraits
                }

                let scene = SceneV1(style: .flat, nodes: [
                    SceneNode(id: "hero", kind: .character, x: 0.5, y: 0.5, size: 0.4,
                              ref: episodeTwoDefinition.name, pose: pose, expression: expression),
                ])
                let shot = Shot(id: UUID(), range: FrameRange(start: 0, end: frameCount),
                                visual: ShotVisual(template: .scene, palette: .neutral,
                                                   layers: [.scene(scene)],
                                                   keyframes: scene.cameraKeyframes(frameCount: frameCount)))
                let preparedOne = try ShotRenderer.prepare(shot, productName: episodeOne.brief.productName,
                                                           assets: [], mode: .photoAndNative,
                                                           characters: episodeOneCharacters)
                let preparedTwo = try ShotRenderer.prepare(shot, productName: episodeTwo.brief.productName,
                                                           assets: [], mode: .photoAndNative,
                                                           characters: pinnedTwo.characters)
                let pixelsOne = try renderedCharacterScenePixels(preparedOne.frame(at: shot.range.start))
                let pixelsTwo = try renderedCharacterScenePixels(preparedTwo.frame(at: shot.range.start))
                #expect(pixelsOne == pixelsTwo, "episode two draw differs for \(pose)/\(expression)")
                if pose == episodeTwoDefinition.poses[0], expression == episodeTwoDefinition.expressions[1] {
                    let repeatPixels = try renderedCharacterScenePixels(preparedTwo.frame(at: shot.range.start))
                    #expect(repeatPixels == pixelsTwo)
                }
                let hash = Data(SHA256.hash(data: pixelsTwo))
                if expression == episodeTwoDefinition.expressions[0] { framesByPose[pose] = hash }
                if pose == episodeTwoDefinition.poses[1] { framesByExpression[expression] = hash }
            }
        }
        #expect(framesByPose.count == 3 && Set(framesByPose.values).count == 3)
        #expect(framesByExpression.count == 3 && Set(framesByExpression.values).count == 3)

        let invalid = SceneV1(style: .flat, nodes: [
            SceneNode(id: "hero", kind: .character, x: 0.5, y: 0.5, size: 0.4,
                      ref: "mika", pose: "carry", expression: episodeTwoDefinition.expressions[0]),
        ])
        let invalidShot = Shot(id: UUID(), range: FrameRange(start: 0, end: frameCount),
                               visual: ShotVisual(template: .scene, palette: .neutral,
                                                  layers: [.scene(invalid)], keyframes: []))
        #expect(throws: SceneDecodeError(reason: .badReference, path: "nodes[0].pose")) {
            try ShotRenderer.prepare(invalidShot, productName: episodeTwo.brief.productName,
                                     assets: [], mode: .photoAndNative, characters: pinnedTwo.characters)
        }

        let override = Data("""
        {"version":1,"style":"flat","background":{"top":"#000000","bottom":"#000000"},"nodes":[{"id":"hero","kind":"character","x":0.5,"y":0.5,"size":0.4,"ref":"mika","pose":"idle","expression":"happy","palette":["#FF0000"]}]}
        """.utf8)
        do {
            _ = try SceneV1.decode(override)
            Issue.record("a character node with a trait override must be refused")
        } catch let error as SceneDecodeError {
            #expect(error.reason == .unknownKey)
            #expect(error.path == "nodes[0].palette")
        }
        #expect(await log.count() == 1)
        #expect(episodeOne.canonRevisionID == episodeOneCanonID)
        #expect(document.package.episodes[firstRef] == episodeOne)
    }

    @Test func preplannedEpisodeTwoContinuesWithPinnedCharacterScene() throws {
        let fixture = try reviewFixture(in: .empty())
        let document = StudioDocument(package: fixture)
        let undo = UndoManager()
        let baseReview = try SeriesStore.reviewActiveEpisode(in: document)
        try SeriesStore.approve(baseReview, confirming: [], in: document, undoManager: undo)
        let baseCanon = try #require(SeriesStore.currentCanon(in: document))
        let mira = CanonFlowFixture.character(name: "mira", outfit: ["top": "apron", "bottom": "trousers"],
                                              poses: ["carry", "idle", "point", "sit", "think", "walk"],
                                              expressions: ["focused", "happy", "neutral", "sad", "surprised"])
        let review = try SeriesStore.review(.init(baseRevisionID: baseCanon.id,
                                                 facts: [CanonFlowFixture.draft(.character(mira))]), in: document)
        try SeriesStore.approve(review, confirming: [], in: document, undoManager: undo)
        let approvedCanon = try #require(SeriesStore.currentCanon(in: document))

        let brief = ProductBrief(text: "Review the lamp", productName: "Đèn Mini")
        let planned = ReviewFixture.plan(for: brief, episodeID: UUID(), canonRevisionID: approvedCanon.id)
        let scene = SceneV1(style: .review, nodes: [
            .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#101010"),
            .init(id: "hero", kind: .character, x: 0.26, y: 0.16, size: 0.48,
                  ref: "mira", pose: "point", expression: "happy"),
        ])
        var shots = planned.shots.map { shot in
            Shot(id: shot.id, range: shot.range,
                 visual: ShotVisual(template: shot.visual.template, palette: .neutral,
                                    layers: shot.visual.layers, keyframes: shot.visual.keyframes))
        }
        shots[0] = Shot(id: shots[0].id, range: shots[0].range,
                        visual: ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)]),
                        sceneValidation: .init())
        let episodeTwo = Episode(id: planned.id, brief: planned.brief, canonRevisionID: approvedCanon.id,
                                 shots: shots, editions: planned.editions)
        try SeriesStore.startEpisodeTwo(episodeTwo, in: document, undoManager: undo)
        #expect(document.activeEpisode?.id == episodeTwo.id)
        let pinned = try #require(try SeriesStore.pinnedCanon(in: document, for: episodeTwo))
        #expect(pinned.characters["mira"] == mira)
        #expect(pinned.characters["mira"]?.outfit["top"] == "apron")
    }

    @Test func preplannedEpisodeTwoRejectsUnpairedSceneEditions() throws {
        let fixture = try reviewFixture(in: .empty())
        let document = StudioDocument(package: fixture)
        let undo = UndoManager()
        let baseReview = try SeriesStore.reviewActiveEpisode(in: document)
        try SeriesStore.approve(baseReview, confirming: [], in: document, undoManager: undo)
        let baseCanon = try #require(SeriesStore.currentCanon(in: document))
        let mira = CanonFlowFixture.character(name: "mira", outfit: ["top": "apron", "bottom": "trousers"],
                                              poses: ["carry", "idle", "point", "sit", "think", "walk"],
                                              expressions: ["focused", "happy", "neutral", "sad", "surprised"])
        let review = try SeriesStore.review(.init(baseRevisionID: baseCanon.id,
                                                 facts: [CanonFlowFixture.draft(.character(mira))]), in: document)
        try SeriesStore.approve(review, confirming: [], in: document, undoManager: undo)
        let approvedCanon = try #require(SeriesStore.currentCanon(in: document))

        let brief = ProductBrief(text: "Review the lamp", productName: "Đèn Mini")
        let planned = ReviewFixture.plan(for: brief, episodeID: UUID(), canonRevisionID: approvedCanon.id)
        let scene = SceneV1(style: .review, nodes: [
            .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#101010"),
            .init(id: "hero", kind: .character, x: 0.26, y: 0.16, size: 0.48,
                  ref: "mira", pose: "point", expression: "happy"),
        ])
        var shots = planned.shots.map { shot in
            Shot(id: shot.id, range: shot.range,
                 visual: ShotVisual(template: shot.visual.template, palette: .neutral,
                                    layers: shot.visual.layers, keyframes: shot.visual.keyframes))
        }
        shots[0] = Shot(id: shots[0].id, range: shots[0].range,
                        visual: ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)]),
                        sceneValidation: .init())
        let editions = planned.editions.map { edition in
            guard edition.language == .vi else { return edition }
            var script = edition.script
            script[0] = ScriptLine(id: UUID(), text: script[0].text, factID: script[0].factID)
            return CutEdition(language: edition.language, script: script, voice: edition.voice,
                              captions: edition.captions, mixAssetDigest: edition.mixAssetDigest)
        }
        let episodeTwo = Episode(id: planned.id, brief: planned.brief, canonRevisionID: approvedCanon.id,
                                 shots: shots, editions: editions)
        #expect(throws: CutPlanError.invalidEditions) {
            try SeriesStore.startEpisodeTwo(episodeTwo, in: document, undoManager: undo)
        }
        #expect(!document.package.graph.project.episodeIDs.contains(episodeTwo.id))
        #expect(document.activeEpisode?.id != episodeTwo.id)
    }

    @Test func characterApprovalAndReviewStringsCoverBothLanguages() throws {
        let name = "CamStudio.CharacterCanonStrings.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = StudioSettings(defaults: defaults, discover: { [] })
        let document = StudioDocument(package: try reviewFixture(in: .empty()))
        let client = CharacterProposeClient(run: { _, _, _, _ in .failure(.denied) })
        _ = CharacterCanonView(document: document, settings: settings, client: client)

        CamLanguage.$override.withValue(false) {
            #expect(studioText("Propose a character?") == "Propose a character?")
            #expect(studioText("One characterPropose call. There are no follow-up calls.") ==
                    "One characterPropose call. There are no follow-up calls.")
            #expect(studioText("Approve One Character Call") == "Approve One Character Call")
            #expect(studioText("Nothing is added to the series canon until you approve a proposed character.") ==
                    "Nothing is added to the series canon until you approve a proposed character.")
        }
        CamLanguage.$override.withValue(true) {
            #expect(studioText("Propose a character?") == "Đề xuất một nhân vật?")
            #expect(studioText("One characterPropose call. There are no follow-up calls.") ==
                    "Một lượt gọi characterPropose. Không có lượt gọi tiếp theo.")
            #expect(studioText("Approve One Character Call") == "Duyệt một lượt gọi nhân vật")
            #expect(studioText("Approve Character") == "Duyệt nhân vật")
            #expect(studioText("Nothing is added to the series canon until you approve a proposed character.") ==
                    "Không có gì được thêm vào kinh điển của loạt video cho đến khi bạn duyệt nhân vật được đề xuất.")
            #expect(studioText("Only approval adds this character to the series canon. Earlier episodes keep their original canon versions.") ==
                    "Chỉ khi bạn duyệt thì nhân vật này mới được thêm vào kinh điển của loạt video. Các tập trước vẫn giữ nguyên phiên bản kinh điển ban đầu.")
        }
    }
}

private func renderedCharacterScenePixels(_ image: CGImage) throws -> Data {
    try #require(image.dataProvider?.data as Data?)
}
