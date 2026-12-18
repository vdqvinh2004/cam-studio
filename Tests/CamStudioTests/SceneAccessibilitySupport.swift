import AppKit
import ApplicationServices
import SwiftUI
@testable import CamStudio

/// One accessibility node from a hosted SwiftUI scene view, with the live AX element for actions.
struct SceneAXNode: @unchecked Sendable {
    let element: AXUIElement
    let role: String
    let title: String
    let value: String
    let description: String
    let identifier: String

    var searchableText: String {
        [title, value, description].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

@MainActor
enum SceneAXSnapshot {
    private static var launched = false
    private static var available = false

    /// System AX can be unavailable while the GUI session is locked; assertions use the tree only when present.
    static var isAvailable: Bool { available }

    static func nodes<Content: View>(_ view: Content, size: NSSize = NSSize(width: 520, height: 960)) async -> [SceneAXNode] {
        await Task { @MainActor in nodesSync(view, size: size) }.value
    }

    @MainActor
    private static func nodesSync<Content: View>(_ view: Content, size: NSSize) -> [SceneAXNode] {
        let app = NSApplication.shared
        if !launched {
            app.setActivationPolicy(.accessory)
            app.finishLaunching()
            launched = true
        }
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        defer { window.orderOut(nil) }

        var nodes: [SceneAXNode] = []
        let appElement = AXUIElementCreateApplication(getpid())
        if let windows = attribute(appElement, kAXWindowsAttribute) as? [AXUIElement] {
            for windowElement in windows { walk(windowElement, into: &nodes, depth: 0) }
        }
        available = nodes.contains { $0.role == "AXWindow" }
        return nodes
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func walk(_ element: AXUIElement, into nodes: inout [SceneAXNode], depth: Int) {
        guard depth < 30 else { return }
        nodes.append(SceneAXNode(
            element: element,
            role: attribute(element, kAXRoleAttribute) as? String ?? "",
            title: attribute(element, kAXTitleAttribute) as? String ?? "",
            value: attribute(element, kAXValueAttribute) as? String ?? "",
            description: attribute(element, kAXDescriptionAttribute) as? String ?? "",
            identifier: attribute(element, "AXIdentifier") as? String ?? ""))
        if let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
            for child in children { walk(child, into: &nodes, depth: depth + 1) }
        }
    }
}

actor HeldSceneDraft {
    let draft: SceneShotModel.Draft
    private var entered = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var released: SceneShotModel.Draft?
    private var result: CheckedContinuation<SceneShotModel.Draft, Never>?

    init(_ draft: SceneShotModel.Draft) { self.draft = draft }

    func waitForEntry() async {
        if entered { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func fetch() async -> SceneShotModel.Draft {
        entered = true
        for waiter in entryWaiters { waiter.resume() }
        entryWaiters.removeAll()
        if let released { return released }
        return await withCheckedContinuation { result = $0 }
    }

    func release() {
        released = draft
        if let result {
            self.result = nil
            result.resume(returning: draft)
        }
    }
}
