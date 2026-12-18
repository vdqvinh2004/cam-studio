import AppKit
import SwiftUI

enum BriefAccessibility {
    static var productNameLabel: String { studioText("Product name") }
    static var promptLabel: String { studioText("What should the review cover?") }
}

enum AudioPackAccessibility {
    struct Control: Equatable {
        let identifier: String
        let label: String
    }

    static func termsLink(for pack: AudioPackConsent.Pack, index: Int) -> Control {
        Control(identifier: "camstudio.packs.\(pack.rawValue).terms.\(index)",
                label: studioText("Pack terms and license"))
    }

    static func installButton(for pack: AudioPackConsent.Pack) -> Control {
        Control(identifier: "camstudio.packs.\(pack.rawValue).install",
                label: pack == .music ? studioText("Install Music Pack…") : studioText("Install Voice Pack…"))
    }
}

/// Localized names for AppKit's window chrome and scrollbar parts, which expose no title of their own.
enum WindowAccessibility {
    enum Control: String, CaseIterable {
        case close = "Close"
        case minimize = "Minimize"
        case fullScreen = "Full Screen"
        case scrollUp = "Scroll up"
        case scrollDown = "Scroll down"
        case pageUp = "Page up"
        case pageDown = "Page down"
        case scrollLeft = "Scroll left"
        case scrollRight = "Scroll right"
        case pageLeft = "Page left"
        case pageRight = "Page right"
    }

    static func label(_ control: Control) -> String { studioText(control.rawValue) }

    static func scrollControl(subrole: String, vertical: Bool) -> Control? {
        switch (vertical, subrole) {
        case (true, "AXDecrementArrow"): .scrollUp
        case (true, "AXIncrementArrow"): .scrollDown
        case (true, "AXDecrementPage"): .pageUp
        case (true, "AXIncrementPage"): .pageDown
        case (false, "AXDecrementArrow"): .scrollLeft
        case (false, "AXIncrementArrow"): .scrollRight
        case (false, "AXDecrementPage"): .pageLeft
        case (false, "AXIncrementPage"): .pageRight
        default: nil
        }
    }

    @MainActor
    static func configure(window: NSWindow) {
        for (type, control) in [(NSWindow.ButtonType.closeButton, Control.close),
                                (.miniaturizeButton, .minimize),
                                (.zoomButton, .fullScreen)] {
            guard let button = window.standardWindowButton(type) else { continue }
            let label = label(control)
            if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
        }
        if let content = window.contentView {
            labelScrollbars(in: content)
        }
    }

    @MainActor
    private static func labelScrollbars(in view: NSView) {
        if let scroller = view as? NSScroller {
            let enclosing = scroller.enclosingScrollView
            let vertical = scroller === enclosing?.verticalScroller
                || (scroller !== enclosing?.horizontalScroller && scroller.frame.height >= scroller.frame.width)
            label(scroller, vertical: vertical)
        }
        for subview in view.subviews {
            labelScrollbars(in: subview)
        }
    }

    @MainActor
    private static func label(_ scroller: NSScroller, vertical: Bool) {
        for child in scroller.accessibilityChildren() ?? [] {
            guard let element = child as? NSAccessibilityElement,
                  element.accessibilityRole()?.rawValue == "AXButton",
                  let subrole = element.accessibilitySubrole()?.rawValue,
                  let control = scrollControl(subrole: subrole, vertical: vertical) else { continue }
            let label = label(control)
            if element.accessibilityLabel() != label { element.setAccessibilityLabel(label) }
        }
    }
}

struct WindowAccessibilityBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ProbeView() }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? ProbeView)?.scheduleConfiguration()
    }

    private final class ProbeView: NSView {
        private var pending = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleConfiguration()
        }

        func scheduleConfiguration() {
            guard !pending else { return }
            pending = true
            Task { @MainActor [weak self] in
                self?.pending = false
                guard let window = self?.window else { return }
                WindowAccessibility.configure(window: window)
            }
        }
    }
}
