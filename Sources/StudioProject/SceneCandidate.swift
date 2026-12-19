import Foundation
import StudioCore
import StudioMedia

/// One strict, bounded, draft-validated SceneV1 candidate bound to a saved target's resolved inputs.
package struct SceneCandidate: Sendable {
    /// Closed failure carrying the exact Core report for the refused bytes.
    package struct Failure: Error, Equatable, Sendable {
        package let report: ValidationReport
        package var issues: [ValidationReport.Issue] { report.issues }

        package init(_ report: ValidationReport) {
            self.report = report
        }
    }

    /// Typed scene decoded from the exact candidate bytes.
    package let scene: SceneV1
    /// Core canonical bytes: one stable identity for digesting and app review.
    package let bytes: Data
    package let sceneDigest: String
    package let validation: ValidationReport

    /// Strict decode plus the shared draft validator and cost admission; never clears export rights.
    package static func validate(_ data: Data, context: SceneValidationContext) throws -> SceneCandidate {
        guard data.count <= SceneSchema.maxReplyBytes else {
            throw Failure(ValidationReport(issues: [.init(reason: .sceneTooLarge, path: "nodes")]))
        }
        let scene: SceneV1
        do {
            scene = try SceneV1.decode(data)
        } catch let error as SceneDecodeError {
            throw Failure(ValidationReport(issues: [.init(reason: error.reason, path: error.path)]))
        } catch {
            throw Failure(ValidationReport(issues: [.init(reason: .unknownKey, path: "")]))
        }
        let report = SceneValidator.validate(scene, context: context, mode: .draft)
        guard report.isPass else { throw Failure(report) }
        guard !SceneCost.isOverBudget(scene) else {
            throw Failure(ValidationReport(issues: [.init(reason: .costOverBudget, path: "$")]))
        }
        let bytes = scene.canonicalBytes
        return Self(scene: scene, bytes: bytes, sceneDigest: Asset.sha256(of: bytes), validation: report)
    }

    /// Validate references against the same selected saved episode/target used for lint, preview or review.
    package static func validate(_ data: Data, in saved: SceneProjectContext) throws -> SceneCandidate {
        try validate(data, context: saved.validationContext)
    }

    /// Advisory findings over the validated scene using explicit lint context.
    package func findings(with input: SceneLint.Input) -> [Finding] {
        SceneLint.findings(in: scene, input: input)
    }

    /// Advisory findings over the same selected saved target and admitted photo data.
    package func findings(in saved: SceneProjectContext) -> [Finding] {
        findings(with: saved.lintInput)
    }
}

package extension SceneProjectContext {
    /// The shared resolved slots, saved product name and admitted photo metadata for lint.
    var lintInput: SceneLint.Input {
        let validation = validationContext
        let productName = LocalizedText(en: episode.brief.productName, vi: episode.brief.productName)
        return SceneLint.Input(productName: productName, lines: validation.lineTexts ?? [:],
                               facts: validation.factTexts ?? [:],
                               images: SceneLint.imageInfos(assets: photos, media: photoBytes))
    }
}
