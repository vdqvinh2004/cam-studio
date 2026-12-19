import AppKit
import ApplicationServices
import CamKit
import StudioCore
import SwiftUI
import Testing
@testable import CamStudio
@testable import StudioProviders

@MainActor struct SceneShotAccessibilityTreeTests {
    enum PaneState: CaseIterable, Sendable { case candidate, refused, accepting }

    @Test(.serialized, arguments: PaneState.allCases)
    func postApprovePaneExposesNativeAccessibilityTree(state: PaneState) async throws {
        let validReply = state != .refused
        let scene = SceneV1(style: .review, palette: ["#101010", "#F0F0F0"],
                            background: .init(top: "p0", bottom: "p0"), nodes: [
            .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
            .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                  size: 0.08, color: "p1", align: .center, weight: .bold),
        ])
        let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
        let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
        let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
        let request = SceneApprovalRequest(route: route, identity: identity, shotID: UUID(), baseRevisionID: UUID(),
                                           style: .review, inputs: .init(shotBrief: "Review the fixture."), context: .init())
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        let model = SceneShotModel(approval: SceneApprovalBatch(approving: request))
        let call = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            let payload = validReply ? scene.canonicalBytes : Data(#"{"version":2}"#.utf8)
            return (.init(scene: scene, findings: [], validation: .init()),
                    ProviderSceneReply(operationID: claim.operation.id, payload: payload))
        })
        await call.value
        try #require((model.candidate != nil) == validReply)
        #expect(model.actualCallCount == 1)

        try await CamLanguage.$override.withValue(false) {
            let app = NSApplication.shared
            app.finishLaunching()
            let wasEnabled = app.isAccessibilityEnabled()
            app.setAccessibilityEnabled(true)
            defer { app.setAccessibilityEnabled(wasEnabled) }
            var focusRestorations = 0
            let pane = SceneShotView(model: model, onRestoreFocus: { focusRestorations += 1 })
            let host = NSHostingView(rootView: Form { pane }.formStyle(.grouped))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 780),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            let title = "T084 D1 AX \(UUID())"
            window.title = title
            defer { window.close() }
            window.orderBack(nil)
            if state == .accepting { pane.acceptScene() }
            // Settle NSHostingView layout on the main thread before an AX read takes its view hierarchy lock.
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()

            // Use the client API off-main so AppKit can serve each label and value on the main thread.
            let spoken = try await Task.detached { try await Self.spokenTree(windowTitle: title) }.value
            if state == .accepting {
                #expect(spoken[SceneShotView.acceptingIdentifier]?.contains("Accepting scene…") == true)
                #expect(spoken[SceneShotView.cancelIdentifier]?.contains("Cancel Scene Acceptance") == true)
                #expect(spoken[SceneShotView.acceptIdentifier] == nil)
                #expect(spoken[SceneShotView.discardIdentifier] == nil)
                pane.cancelSceneRequest()
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                let cancelled = try await Task.detached { try await Self.spokenTree(windowTitle: title) }.value
                #expect(cancelled[SceneShotView.acceptingIdentifier] == nil)
                #expect(cancelled[SceneShotView.cancelIdentifier] == nil)
                #expect(cancelled[SceneShotView.acceptIdentifier] == nil)
                #expect(cancelled[SceneShotView.failureIdentifier]?.contains("The shot is unchanged.") == true)
                #expect(focusRestorations == 1)
            } else if validReply {
                let description = SceneDescription.describe(scene)[.en]
                #expect(spoken["camstudio.sceneShot.preview"]?.contains(description) == true)
                #expect(spoken["camstudio.sceneShot.description"]?.contains(description) == true)
                #expect(spoken[SceneShotView.findingsEmptyIdentifier]?.contains("No scene findings") == true)
                #expect(spoken[SceneShotView.acceptIdentifier]?.contains("Accept scene candidate") == true)
                #expect(spoken[SceneShotView.discardIdentifier]?.contains("Discard scene candidate") == true)
            } else {
                let issue = try #require(spoken["camstudio.sceneShot.failure.issue.0"]?.value)
                #expect(issue.contains(SceneRefusalReason.unsupportedVersion.reasonText.en))
                #expect(issue.contains("At version"))
                #expect(spoken[SceneShotView.followUpIdentifier]?.contains("Repair scene") == true)
            }
        }
    }

    private nonisolated static func spokenTree(windowTitle: String) async throws -> [String: AXSpeech] {
        func attribute(_ element: AXUIElement, _ key: String) throws -> CFTypeRef? {
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(element, key as CFString, &value) {
            case .success: return value
            case .noValue, .attributeUnsupported: return nil
            case let error: throw AXReadError(attribute: key, code: error.rawValue)
            }
        }

        let application = AXUIElementCreateApplication(getpid())
        AXUIElementSetMessagingTimeout(application, 2)
        // AppKit publishes the window to AX asynchronously; wait for our titled window instead of racing its creation.
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        var target: AXUIElement?
        var lastError: Error?
        while target == nil {
            do {
                let windows = try attribute(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
                target = try windows.first { try attribute($0, kAXTitleAttribute) as? String == windowTitle }
            } catch {
                lastError = error
            }
            if target == nil {
                if ContinuousClock.now >= deadline {
                    throw lastError ?? AXReadError(attribute: kAXTitleAttribute, code: AXError.noValue.rawValue)
                }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        guard let window = target else {
            throw AXReadError(attribute: kAXTitleAttribute, code: AXError.noValue.rawValue)
        }
        var pending = [window]
        var visited = Set<AXUIElement>()
        var spoken: [String: AXSpeech] = [:]
        while let element = pending.popLast() {
            try #require(visited.insert(element).inserted, "Repeated element in the AX children tree")
            try #require(visited.count < 200, "AX tree walk did not terminate")
            let title = try attribute(element, kAXTitleAttribute) as? String
            let description = try attribute(element, kAXDescriptionAttribute) as? String
            let value = try attribute(element, kAXValueAttribute) as? String
            if let id = try attribute(element, kAXIdentifierAttribute) as? String {
                spoken[id] = AXSpeech(text: [title, description, value].compactMap { $0 }.joined(separator: " "),
                                       value: value)
            }
            pending.append(contentsOf: try attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
        }
        return spoken
    }

    private struct AXSpeech: Sendable {
        let text: String
        let value: String?

        func contains(_ phrase: String) -> Bool { text.contains(phrase) }
    }

    private struct AXReadError: Error {
        let attribute: String
        let code: Int32
    }
}
