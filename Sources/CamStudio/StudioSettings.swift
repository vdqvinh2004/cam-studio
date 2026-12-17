import AppKit
import CamKit
import SwiftUI

func studioText(_ key: String) -> String { CamLanguage.text(key, bundle: .module) }

enum ProviderStatus: Equatable {
    case notChecked, failed
    var canPlan: Bool { false }

    var description: String {
        switch self {
        case .notChecked: studioText("Not checked")
        case .failed: studioText("Couldn’t check installation")
        }
    }

    var recovery: String {
        switch self {
        case .notChecked: studioText("No route has been qualified. Sign in only through the vendor’s CLI.")
        case .failed: studioText("Check the CLI installation and try again in Providers.")
        }
    }
}

extension ProviderPresentation {
    var termsURL: URL {
        switch self {
        case .claude: URL(string: "https://www.anthropic.com/legal/consumer-terms")!
        case .codex: URL(string: "https://openai.com/policies/terms-of-use/")!
        case .opencode: URL(string: "https://opencode.ai/legal/terms-of-service")!
        }
    }

    var defaultStatus: ProviderStatus { .notChecked }
}

@MainActor @Observable final class StudioSettings {
    enum Pane: String, CaseIterable {
        case general, providers, updates

        var title: String {
            switch self {
            case .general: studioText("General")
            case .providers: studioText("Providers")
            case .updates: studioText("Updates")
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .providers: "puzzlepiece.extension"
            case .updates: "arrow.down.circle"
            }
        }
    }

    private let defaults: UserDefaults
    private let applyLanguage: (CamLanguageChoice) -> Void
    @ObservationIgnored private var settingsWindow: CamSettingsWindow?
    @ObservationIgnored private var noticeWindow: NSWindow?
    var language: CamLanguageChoice {
        didSet {
            defaults.set(language.rawValue, forKey: "studio.language")
            applyLanguage(language)
            settingsWindow?.refreshLabels()
        }
    }
    private(set) var showsTermsNotice: Bool

    init(defaults: UserDefaults = .standard, applyLanguage: @escaping (CamLanguageChoice) -> Void = { _ in }) {
        self.defaults = defaults
        self.applyLanguage = applyLanguage
        language = defaults.string(forKey: "studio.language").flatMap(CamLanguageChoice.init(rawValue:)) ?? .system
        showsTermsNotice = !defaults.bool(forKey: "studio.providerTermsRead")
        applyLanguage(language)
    }

    func acknowledgeTermsNotice() {
        showsTermsNotice = false
        defaults.set(true, forKey: "studio.providerTermsRead")
        noticeWindow?.close()
        noticeWindow = nil
    }

    func showTermsNoticeIfNeeded() {
        guard showsTermsNotice, noticeWindow == nil else { return }
        let host = NSHostingController(rootView: VStack(alignment: .leading, spacing: 14) {
            ProviderTerms()
            Button(studioText("Continue"), action: acknowledgeTermsNotice)
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(24).frame(width: 470))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = studioText("Provider terms")
        window.isReleasedWhenClosed = false
        window.center()
        noticeWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    func show(_ pane: Pane? = nil, updates: UpdateController) {
        if settingsWindow == nil {
            settingsWindow = CamSettingsWindow(name: "CamStudio", panes: Pane.allCases.map { pane in
                CamSettingsWindow.Pane(id: pane.rawValue, symbol: pane.symbol, title: { pane.title })
            }, selected: defaults.string(forKey: "studio.settingsPane") ?? Pane.general.rawValue) { [weak self] id in
                if let self { StudioSettingsPane(settings: self, pane: Pane(rawValue: id) ?? .general, updates: updates) }
            }
            settingsWindow?.onSelect = { [weak self] id in self?.defaults.set(id, forKey: "studio.settingsPane") }
        }
        if let pane {
            settingsWindow?.select(pane.rawValue)
            defaults.set(pane.rawValue, forKey: "studio.settingsPane")
        }
        CamMenus.bringToFront()
        settingsWindow?.window.makeKeyAndOrderFront(nil)
    }
}

private struct ProviderTerms: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(studioText("Provider terms")).font(.headline).accessibilityAddTraits(.isHeader)
            Text(studioText("You are responsible for your own provider account and plan terms. CamStudio does not sign you in, switch providers, or fall back to paid API usage."))
            ForEach(ProviderPresentation.allCases) { provider in
                Link(provider.name, destination: provider.termsURL)
                    .accessibilityLabel(String(format: studioText("%@ terms"), provider.name))
            }
        }
    }
}

private struct StudioSettingsPane: View {
    @Bindable var settings: StudioSettings
    let pane: StudioSettings.Pane
    @ObservedObject var updates: UpdateController
    @State private var loginItem = CamLoginItem()

    var body: some View {
        CamSettingsPane {
            switch pane {
            case .general:
                CamAppSection(language: $settings.language, loginItem: loginItem,
                              launchHelp: studioText("Start CamStudio when you log in to this Mac."))
            case .providers:
                Section(studioText("Providers")) {
                    ForEach(ProviderPresentation.allCases) { provider in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(provider.name, value: provider.defaultStatus.description)
                            Text(provider.defaultStatus.recovery).font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("camstudio.providers.\(provider.rawValue)")
                    }
                }
                Section { ProviderTerms() }
            case .updates:
                CamUpdatesSettings(automaticChecks: Binding(get: { updates.automaticChecks }, set: { updates.setAutomaticChecks($0) })) {
                    CamUpdatesView(identity: updates.identity, snapshot: updates.snapshot, canCheck: updates.canCheck,
                                   describe: StudioUpdates.describe, onCheck: updates.check)
                }
            }
        }
    }
}
