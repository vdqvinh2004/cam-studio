import AppKit
import ApplicationServices
import Foundation
import StudioCore
import SwiftUI
import Testing
@testable import CamStudio

/// D1 regression: an AX label cycle in the scene pane crashed CamStudio (stack overflow) on any AX query.
@Suite @MainActor struct SceneShotAccessibilityTreeTests {
    private static let reference = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "StudioCoreTests/Fixtures/Scenes/reference/review.json")

    /// Walks the live tree through the AX client API (as VoiceOver and cua-driver do), reading label and value.
    nonisolated private func walk(_ element: AXUIElement, depth: Int, into labels: inout [String]) {
        #expect(depth < 40, "accessibility tree too deep")
        guard depth < 40 else { return }
        func string(_ attribute: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
            return value as? String
        }
        for attribute in [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute] {
            if let text = string(attribute) { labels.append(text) }
        }
        var children: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
        for child in children as? [AXUIElement] ?? [] { walk(child, depth: depth + 1, into: &labels) }
    }

    @Test func postApprovePaneAccessibilityTreeResolvesWithoutRecursion() throws {
        for name in ["AXManualAccessibility", "AXEnhancedUserInterface"] {
            NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: name))
        }
        let scene = try SceneV1.decode(Data(contentsOf: Self.reference))
        let model = SceneShotModel(shotID: UUID(), baseRevisionID: UUID(), style: .review, acceptedScene: scene)
        let host = NSHostingView(rootView: SceneShotView(model: model).frame(width: 420, height: 700))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        // AX requests to our own process are served by the main thread, so walk from a background queue.
        final class Box: @unchecked Sendable { var labels: [String] = []; var done = false }
        let box = Box()
        let pid = getpid()
        DispatchQueue.global().async {
            var found: [String] = []
            self.walk(AXUIElementCreateApplication(pid), depth: 0, into: &found)
            DispatchQueue.main.async { box.labels = found; box.done = true }
        }
        let deadline = Date().addingTimeInterval(45)
        while !box.done, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        #expect(box.done, "accessibility walk did not finish")
        let labels = box.labels
        print("AXLABELS", labels)
        #expect(labels.contains("Scene shot pane"))
        #expect(labels.contains(SceneDescription.describe(scene)[.en]))
    }
}
