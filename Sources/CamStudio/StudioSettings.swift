import AppKit
import CamKit
import StudioProviders
import SwiftUI

func studioText(_ key: String) -> String { CamLanguage.text(key, bundle: .module) }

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

    let providers: StudioProviderSettings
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
    private var piTermsRead: Bool

    init(defaults: UserDefaults = .standard, applyLanguage: @escaping (CamLanguageChoice) -> Void = { _ in },
         discover: @escaping @Sendable () async -> [ProviderRouteStatus] = { await ProviderDetection().discover() },
         providerStorage: URL = URL.applicationSupportDirectory.appending(path: "CamStudio", directoryHint: .isDirectory),
         providerClient: ReviewProviderClient? = nil) {
        self.defaults = defaults
        providers = StudioProviderSettings(defaults: defaults, discover: discover, storage: providerStorage, client: providerClient)
        self.applyLanguage = applyLanguage
        language = defaults.string(forKey: "studio.language").flatMap(CamLanguageChoice.init(rawValue:)) ?? .system
        showsTermsNotice = !defaults.bool(forKey: "studio.providerTermsRead")
        piTermsRead = defaults.bool(forKey: "studio.piProviderTermsRead")
        applyLanguage(language)
    }

    func providerAuthorization(for route: ProviderRoute) -> ProviderAuthorization? {
        providers.authorization(for: route, termsRead: termsRead(for: route.provider))
    }

    func termsRead(for vendor: ProviderVendor) -> Bool {
        !showsTermsNotice && (vendor != .pi || piTermsRead)
    }

    func acknowledgeTermsNotice() {
        showsTermsNotice = false
        defaults.set(true, forKey: "studio.providerTermsRead")
        piTermsRead = true
        defaults.set(true, forKey: "studio.piProviderTermsRead")
        noticeWindow?.close()
        noticeWindow = nil
    }

    func showTermsNoticeIfNeeded(for vendor: ProviderVendor? = nil) {
        guard showsTermsNotice || (vendor == .pi && !piTermsRead) else { return }
        if let noticeWindow {
            noticeWindow.makeKeyAndOrderFront(nil)
            return
        }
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
                .fixedSize(horizontal: false, vertical: true)
            ForEach(ProviderVendor.allCases, id: \.self) { provider in
                Link(provider.displayName, destination: provider.termsURL)
                    .accessibilityLabel(String(format: studioText("%@ terms"), provider.displayName))
            }
            Link(studioText("OpenCode Go terms"), destination: ProviderVendor.opencode.termsURL)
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
                    ProviderRoutesPane(settings: settings)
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
