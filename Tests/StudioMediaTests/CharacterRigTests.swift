import CoreGraphics
import Foundation
import ImageIO
import StudioCore
@testable import StudioMedia
import Testing
import UniformTypeIdentifiers

// T054 (002-scene-dsl): rig tests for FR-015, FR-016 and SC-008.
// Same approved CharacterDefinition must give identical fixed-trait geometry across at least
// 3 poses and 3 expressions; proportions stay within the base's published bounds; output is
// deterministic.
//
// T057 exercises the base, idle/neutral and the pose/expression composition seam. The full
// catalog matrix still needs T058 and T059.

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

@Suite("Character rig behaviour (T054, T057)")
struct CharacterRigBehaviourTests {
    @Test("same definition gives identical fixed-trait geometry across 3 poses x 3 expressions")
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

    @Test("every palette and outfit slot is visible, and all proportions affect the art")
    func fixedTraitsFollowTheDefinition() throws {
        func draw(_ definition: CharacterDefinition) throws -> CharacterRig.Geometry {
            try CharacterRig(definition: definition).geometry(pose: "idle", expression: "neutral")
        }
        let base = try draw(CharacterRigFixture.definition())
        for slot in CharacterBase.host.paletteSlots {
            let replacement = "#8A1C1C"
            var palette = CharacterRigFixture.palette
            palette[slot] = replacement
            let changed = try draw(CharacterRigFixture.definition(palette: palette))
            #expect(changed.fixedTraits.contains { $0.fill == replacement }, "painted palette slot \(slot)")
            #expect(changed.fixedTraits != base.fixedTraits)
        }
        for key in CharacterBase.host.proportions.keys {
            let low = try draw(CharacterRigFixture.atBound(key, high: false))
            let high = try draw(CharacterRigFixture.atBound(key, high: true))
            #expect(low.fixedTraits != high.fixedTraits, "proportion \(key)")
        }
        for top in ["apron", "jacket", "tee"] {
            for bottom in ["skirt", "trousers"] {
                let geometry = try draw(CharacterRigFixture.definition(outfit: ["bottom": bottom, "top": top]))
                #expect(geometry.fixedTraits.contains { $0.name == "top.\(top)" })
                #expect(geometry.fixedTraits.contains { $0.name == "bottom.\(bottom)" })
                #expect(geometry.pose.contains { $0.name == (bottom == "skirt" ? "leg.left.skin" : "leg.left.trousers") })
            }
        }
    }

    @Test("pose angles and face marks change independently of fixed traits")
    func fixedTraitsDoNotDependOnComposition() throws {
        let rig = try CharacterRig(definition: CharacterRigFixture.definition())
        let idle = try rig.geometry(pose: "idle", expression: "neutral")
        let anchors = CharacterRig.idle
        let raisedArm = CharacterRig.Pose(
            leftArm: .init(upper: -75, lower: -125), rightArm: anchors.rightArm,
            leftLeg: anchors.leftLeg, rightLeg: anchors.rightLeg, leftArmInFront: true
        )
        let neutralRaised = rig.geometry(pose: raisedArm, expression: idle.expression)
        let plainRaised = rig.geometry(pose: raisedArm, expression: [])
        #expect(!idle.expression.isEmpty)
        #expect(idle.fixedTraits == neutralRaised.fixedTraits)
        #expect(idle.pose != neutralRaised.pose)
        #expect(idle.expression == neutralRaised.expression)
        #expect(neutralRaised.fixedTraits == plainRaised.fixedTraits)
        #expect(neutralRaised.pose == plainRaised.pose)
        #expect(neutralRaised.expression != plainRaised.expression)
    }

    @Test("proportions at the base bounds are accepted and out-of-range values are refused")
    func proportionsStayWithinBounds() throws {
        for key in CharacterBase.host.proportions.keys {
            for high in [false, true] {
                let definition = CharacterRigFixture.atBound(key, high: high)
                let rig = try CharacterRig(definition: definition)
                let geometry = try rig.geometry(pose: "idle", expression: "neutral")
                #expect(!geometry.fixedTraits.isEmpty)
                for part in geometry.fixedTraits + geometry.pose + geometry.expression {
                    #expect(!part.points.isEmpty)
                    #expect(part.points.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) },
                            "out-of-box point in \(part.name)")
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

    @Test("idle/neutral geometry and sRGB pixels repeat across draws and rig instances")
    func outputIsDeterministic() throws {
        let first = try CharacterRig(definition: CharacterRigFixture.definition())
        let second = try CharacterRig(definition: CharacterRigFixture.definition())
        let a = try first.geometry(pose: "idle", expression: "neutral")
        let b = try first.geometry(pose: "idle", expression: "neutral")
        let c = try second.geometry(pose: "idle", expression: "neutral")
        #expect(a == b)
        #expect(a == c)
        let bitmap = try sample(a)
        let pixels = try #require(bitmap.makeImage()?.dataProvider?.data as Data?)
        let secondPixels = try #require(sample(c).makeImage()?.dataProvider?.data as Data?)
        #expect(pixels == secondPixels)
        let emptyPixels = try #require(sample(nil).makeImage()?.dataProvider?.data as Data?)
        #expect(pixels != emptyPixels)
    }

    @Test("T058 and T059 catalogs cover the base and stay in frame at proportion bounds and both bottoms")
    func catalogCoversBaseAtBounds() throws {
        let definition = CharacterRigFixture.definition(
            poses: CharacterBase.host.poses, expressions: CharacterBase.host.expressions)
        #expect(definition.poses.count >= 6)
        #expect(definition.expressions.count >= 5)
        for bottom in ["skirt", "trousers"] {
            for key in CharacterBase.host.proportions.keys {
                for high in [false, true] {
                    let adapted = CharacterDefinition(
                        name: definition.name, base: definition.base,
                        proportions: CharacterRigFixture.atBound(key, high: high).proportions,
                        palette: definition.palette, outfit: ["bottom": bottom, "top": "tee"],
                        poses: definition.poses, expressions: definition.expressions)
                    let rig = try CharacterRig(definition: adapted)
                    for pose in definition.poses {
                        for expression in definition.expressions {
                            let geometry = try rig.geometry(pose: pose, expression: expression)
                            for part in geometry.fixedTraits + geometry.pose + geometry.expression {
                                #expect(part.points.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) },
                                        "\(pose)/\(expression) \(part.name) at \(key) \(high) \(bottom)")
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("draw a contact sheet of every pose across three expressions for owner review")
    func contactSheet() throws {
        guard let evidence = ProcessInfo.processInfo.environment["CAMSTUDIO_T058_EVIDENCE_DIR"] else { return }
        let definition = CharacterRigFixture.definition(
            poses: CharacterBase.host.poses, expressions: CharacterBase.host.expressions)
        let rig = try CharacterRig(definition: definition)
        let poses = definition.poses
        let expressions = ["happy", "neutral", "surprised"]
        let cell = CGSize(width: 300, height: 400)
        let width = Int(cell.width) * poses.count
        let height = Int(cell.height) * expressions.count
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: width * 4, space: space,
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(red: 0.96, green: 0.93, blue: 0.87, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        for (column, pose) in poses.enumerated() {
            for (row, expression) in expressions.enumerated() {
                let origin = CGPoint(x: CGFloat(column) * cell.width, y: CGFloat(row) * cell.height)
                context.setFillColor(red: 0.88, green: 0.83, blue: 0.75, alpha: 1)
                context.fillEllipse(in: CGRect(x: origin.x + cell.width * 0.2, y: origin.y + cell.height * 0.85,
                                               width: cell.width * 0.6, height: cell.height * 0.05))
                let geometry = try rig.geometry(pose: pose, expression: expression)
                geometry.draw(in: context, bounds: CGRect(x: origin.x + 12, y: origin.y + 12,
                                                          width: cell.width - 24, height: cell.height - 24))
            }
        }
        let image = try #require(context.makeImage())
        let url = URL(fileURLWithPath: evidence, isDirectory: true)
            .appendingPathComponent("T058-T059-sheet.png")
        let output = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, image, nil)
        try #require(CGImageDestinationFinalize(output))
    }

    @Test("draw three original character variants at combined proportion bounds")
    func samples() throws {
        let options: [(String, CharacterDefinition)] = [
            ("T057-host-orchard", CharacterRigFixture.definition(
                proportions: ["headScale": 1.1, "legLength": 0.9, "shoulderWidth": 0.9],
                palette: ["accent": "#F6C255", "hair": "#542D37", "skin": "#DC9168",
                          "top": "#326F6F", "trousers": "#3E5468"],
                outfit: ["bottom": "trousers", "top": "jacket"])),
            ("T057-host-tide", CharacterRigFixture.definition(
                proportions: ["headScale": 0.9, "legLength": 1.1, "shoulderWidth": 1.1],
                palette: ["accent": "#93E1CB", "hair": "#2D2D4A", "skin": "#A96849",
                          "top": "#E87162", "trousers": "#424E72"],
                outfit: ["bottom": "skirt", "top": "tee"])),
            ("T057-host-marigold", CharacterRigFixture.definition(
                palette: ["accent": "#EAA73F", "hair": "#713E2F", "skin": "#F3BD92",
                          "top": "#55437D", "trousers": "#556348"],
                outfit: ["bottom": "trousers", "top": "apron"])),
        ]
        let evidence = ProcessInfo.processInfo.environment["CAMSTUDIO_T057_EVIDENCE_DIR"]
        for (name, definition) in options {
            let geometry = try CharacterRig(definition: definition).geometry(pose: "idle", expression: "neutral")
            for part in geometry.fixedTraits + geometry.pose + geometry.expression {
                #expect(part.points.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
            }
            let image = try #require(sample(geometry).makeImage())
            if let evidence {
                let url = URL(fileURLWithPath: evidence, isDirectory: true).appendingPathComponent("\(name).png")
                let output = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
                CGImageDestinationAddImage(output, image, nil)
                try #require(CGImageDestinationFinalize(output))
            }
        }
    }

    private func sample(_ geometry: CharacterRig.Geometry?) throws -> CGContext {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 480, height: 640, bitsPerComponent: 8,
                                            bytesPerRow: 480 * 4, space: space,
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.96, green: 0.93, blue: 0.87, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 480, height: 640))
        context.translateBy(x: 0, y: 640)
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(red: 0.88, green: 0.83, blue: 0.75, alpha: 1)
        context.fillEllipse(in: CGRect(x: 121, y: 562, width: 238, height: 28))
        geometry?.draw(in: context, bounds: CGRect(x: 24, y: 32, width: 432, height: 576))
        return context
    }
}
