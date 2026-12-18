import CoreGraphics
import Foundation
import StudioCore
import Testing

// T054 (002-scene-dsl): rig tests for FR-015, FR-016 and SC-008.
// Same approved CharacterDefinition must give identical fixed-trait geometry across at least
// 3 poses and 3 expressions; proportions stay within the base's published bounds; output is
// deterministic.
//
// The behaviour tests drive CharacterRig, CharacterPoses and CharacterFaces, which arrive in
// T057-T060. Until then they are compiled out with `CHARACTER_RIG` and carry the disabled trait
// with the same reason; T057 removes the flag and the disabled traits when the rig lands. The
// fixture checks below run now.

private enum CharacterRigFixture {
    static let palette = [
        "accent": "#F5A623",
        "hair": "#3B2A20",
        "skin": "#E0B48C",
        "top": "#1E3A5F",
        "trousers": "#222222",
    ]
    static let outfit = ["bottom": "trousers", "top": "jacket"]
    static let proportions = ["headScale": 1.0, "legLength": 1.0, "shoulderWidth": 1.0]
    static let poses = ["idle", "point", "walk"]
    static let expressions = ["focused", "happy", "neutral"]

    static func definition(
        proportions: [String: Double] = proportions,
        palette: [String: String] = palette,
        outfit: [String: String] = outfit,
        poses: [String] = poses,
        expressions: [String] = expressions
    ) -> CharacterDefinition {
        .init(name: "mika", base: CharacterBase.host.id, proportions: proportions,
              palette: palette, outfit: outfit, poses: poses, expressions: expressions)
    }

    /// A definition with one bounded proportion at the low or high end of its published range.
    static func atBound(_ key: String, high: Bool) -> CharacterDefinition {
        guard let range = CharacterBase.host.proportions[key] else { return definition() }
        var values = proportions
        values[key] = high ? range.upperBound : range.lowerBound
        return definition(proportions: values)
    }
}

@Suite("Character rig fixture (T054)")
struct CharacterRigFixtureTests {
    @Test("fixture is a canonical approved definition with at least 3 poses and 3 expressions")
    func fixtureIsValid() throws {
        let definition = CharacterRigFixture.definition()
        try definition.validate()
        #expect(definition.base == CharacterBase.host.id)
        #expect(definition.poses.count >= 3)
        #expect(definition.expressions.count >= 3)
        #expect(definition.poses == definition.poses.sorted())
        #expect(Set(definition.poses).count == definition.poses.count)
        #expect(definition.expressions == definition.expressions.sorted())
        #expect(Set(definition.expressions).count == definition.expressions.count)
        #expect(Set(definition.palette.keys) == Set(CharacterBase.host.paletteSlots))
        #expect(Set(definition.outfit.keys) == Set(CharacterBase.host.outfit.keys))
        #expect(Set(definition.proportions.keys) == Set(CharacterBase.host.proportions.keys))
    }

    @Test("fixture proportions sit inside the base bounds and out-of-range values are refused")
    func proportionBounds() throws {
        let base = CharacterBase.host
        for (key, range) in base.proportions {
            let value = try #require(CharacterRigFixture.proportions[key])
            #expect(range.contains(value), "\(key)")
            let low = CharacterRigFixture.atBound(key, high: false)
            let high = CharacterRigFixture.atBound(key, high: true)
            try low.validate()
            try high.validate()
            #expect(low.proportions[key] == range.lowerBound)
            #expect(high.proportions[key] == range.upperBound)

            var bad = CharacterRigFixture.proportions
            bad[key] = range.upperBound + 0.01
            #expect(throws: CanonError.invalidFact) {
                try CharacterRigFixture.definition(proportions: bad).validate()
            }
            bad[key] = range.lowerBound - 0.01
            #expect(throws: CanonError.invalidFact) {
                try CharacterRigFixture.definition(proportions: bad).validate()
            }
        }
    }
}

#if CHARACTER_RIG
// Enabled with T057-T060: `CharacterRig(definition:)` throws CanonError for an invalid definition
// or trait values; `geometry(pose:expression:)` throws CanonError.invalidReference for a pose or
// expression not in the definition, and returns the fixed-trait, pose and expression parts.
// `Part.name` is a stable part key, `fill` is a resolved #RRGGBB colour, `points` are canvas-
// normalized geometry. Fixed-trait parts are body, head, outfit and palette geometry; pose parts
// are limb geometry; expression parts are face geometry.

@Suite("Character rig behaviour (T054)")
struct CharacterRigBehaviourTests {
    @Test("same definition gives identical fixed-trait geometry across 3 poses x 3 expressions",
          .disabled("T057-T060 pending: CharacterRig, poses, faces and scene character drawing not implemented"))
    func fixedTraitGeometryIsStableAcrossPosesAndExpressions() throws {
        let definition = CharacterRigFixture.definition()
        let rig = try CharacterRig(definition: definition)
        var baseline: CharacterRig.Geometry?
        var poseParts: [String: [CharacterRig.Part]] = [:]
        var expressionParts: [String: [CharacterRig.Part]] = [:]

        for pose in CharacterRigFixture.poses {
            for expression in CharacterRigFixture.expressions {
                let geometry = try rig.geometry(pose: pose, expression: expression)
                if let baseline {
                    #expect(geometry.fixedTraits == baseline.fixedTraits,
                            "fixed traits changed for pose \(pose) expression \(expression)")
                } else {
                    baseline = geometry
                    #expect(!geometry.fixedTraits.isEmpty)
                }
                poseParts[pose, default: []].append(contentsOf: geometry.pose)
                expressionParts[expression, default: []].append(contentsOf: geometry.expression)
            }
        }

        #expect(CharacterRigFixture.poses.count >= 3)
        #expect(CharacterRigFixture.expressions.count >= 3)
        for i in CharacterRigFixture.poses.indices {
            for j in CharacterRigFixture.poses.indices where j > i {
                let a = CharacterRigFixture.poses[i], b = CharacterRigFixture.poses[j]
                #expect(poseParts[a] != poseParts[b], "poses \(a) and \(b) must differ")
            }
        }
        for i in CharacterRigFixture.expressions.indices {
            for j in CharacterRigFixture.expressions.indices where j > i {
                let a = CharacterRigFixture.expressions[i], b = CharacterRigFixture.expressions[j]
                #expect(expressionParts[a] != expressionParts[b], "expressions \(a) and \(b) must differ")
            }
        }
    }

    @Test("fixed-trait geometry comes from the definition's body, palette and outfit values",
          .disabled("T057-T060 pending: CharacterRig, poses, faces and scene character drawing not implemented"))
    func fixedTraitsFollowTheDefinition() throws {
        let base = try CharacterRig(definition: CharacterRigFixture.definition())
            .geometry(pose: "idle", expression: "neutral")

        var palette = CharacterRigFixture.palette
        palette["top"] = "#8A1C1C"
        let changedPalette = try CharacterRig(definition: CharacterRigFixture.definition(palette: palette))
            .geometry(pose: "idle", expression: "neutral")
        #expect(changedPalette.fixedTraits != base.fixedTraits)

        var proportions = CharacterRigFixture.proportions
        proportions["headScale"] = 1.1
        proportions["legLength"] = 0.9
        let changedProportions = try CharacterRig(definition: CharacterRigFixture.definition(proportions: proportions))
            .geometry(pose: "walk", expression: "happy")
        #expect(changedProportions.fixedTraits != base.fixedTraits)

        let changedOutfit = try CharacterRig(definition: CharacterRigFixture.definition(
            outfit: ["bottom": "skirt", "top": "apron"]))
            .geometry(pose: "point", expression: "focused")
        #expect(changedOutfit.fixedTraits != base.fixedTraits)

        let sameDefinitionAgain = try CharacterRig(definition: CharacterRigFixture.definition())
            .geometry(pose: "walk", expression: "happy")
        #expect(sameDefinitionAgain.fixedTraits == base.fixedTraits)
    }

    @Test("proportions at the base bounds are accepted and out-of-range values are refused",
          .disabled("T057-T060 pending: CharacterRig, poses, faces and scene character drawing not implemented"))
    func proportionsStayWithinBounds() throws {
        for key in CharacterBase.host.proportions.keys {
            for high in [false, true] {
                let definition = CharacterRigFixture.atBound(key, high: high)
                let rig = try CharacterRig(definition: definition)
                let geometry = try rig.geometry(pose: "idle", expression: "neutral")
                #expect(!geometry.fixedTraits.isEmpty)
                for part in geometry.fixedTraits + geometry.pose + geometry.expression {
                    #expect(part.points.allSatisfy { $0.x.isFinite && $0.y.isFinite },
                            "non-finite point in \(part.name)")
                }

                let range = try #require(CharacterBase.host.proportions[key])
                var bad = CharacterRigFixture.proportions
                bad[key] = high ? range.upperBound + 0.01 : range.lowerBound - 0.01
                #expect(throws: CanonError.invalidFact) {
                    _ = try CharacterRig(definition: CharacterRigFixture.definition(proportions: bad))
                }
            }
        }

        let rig = try CharacterRig(definition: CharacterRigFixture.definition())
        #expect(throws: CanonError.invalidReference) {
            _ = try rig.geometry(pose: "dance", expression: "neutral")
        }
        #expect(throws: CanonError.invalidReference) {
            _ = try rig.geometry(pose: "idle", expression: "angry")
        }
    }

    @Test("geometry output is deterministic across repeated calls and rig instances",
          .disabled("T057-T060 pending: CharacterRig, poses, faces and scene character drawing not implemented"))
    func outputIsDeterministic() throws {
        let first = try CharacterRig(definition: CharacterRigFixture.definition())
        let second = try CharacterRig(definition: CharacterRigFixture.definition())
        for pose in CharacterRigFixture.poses {
            for expression in CharacterRigFixture.expressions {
                let a = try first.geometry(pose: pose, expression: expression)
                let b = try first.geometry(pose: pose, expression: expression)
                let c = try second.geometry(pose: pose, expression: expression)
                #expect(a == b, "repeat \(pose)/\(expression)")
                #expect(a == c, "fresh rig \(pose)/\(expression)")
            }
        }
    }
}
#endif
