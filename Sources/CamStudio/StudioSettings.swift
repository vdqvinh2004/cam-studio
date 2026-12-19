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

    struct SkillInstallRequest: Identifiable, Equatable {
        let id: UUID
        let plan: SkillInstaller.Plan
    }

    enum SkillInstallStatus: Equatable {
        case idle
        case refused(String)
        case installed(destination: URL, updated: Bool)
    }

    let providers: StudioProviderSettings
    private(set) var pendingSkillInstall: SkillInstallRequest?
    private(set) var skillInstallStatus: SkillInstallStatus = .idle
    private let defaults: UserDefaults
    private let applyLanguage: (CamLanguageChoice) -> Void
    @ObservationIgnored private let skillSource: URL?
    @ObservationIgnored private let skillDestinationPicker: @MainActor () -> URL?
    @ObservationIgnored private let skillInstaller: SkillInstaller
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
         providerClient: ReviewProviderClient? = nil,
         skillSource: URL? = StudioSettings.bundledSkillSource(),
         chooseSkillDestination: (@MainActor () -> URL?)? = nil,
         skillInstaller: SkillInstaller = SkillInstaller()) {
        self.defaults = defaults
        providers = StudioProviderSettings(defaults: defaults, discover: discover, storage: providerStorage, client: providerClient)
        self.applyLanguage = applyLanguage
        self.skillSource = skillSource
        self.skillDestinationPicker = chooseSkillDestination ?? StudioSettings.presentSkillDestinationPicker
        self.skillInstaller = skillInstaller
        language = defaults.string(forKey: "studio.language").flatMap(CamLanguageChoice.init(rawValue:)) ?? .system
        showsTermsNotice = !defaults.bool(forKey: "studio.providerTermsRead")
        piTermsRead = defaults.bool(forKey: "studio.piProviderTermsRead")
        applyLanguage(language)
    }

    /// The skill folder staged in the app bundle by the build/release flow; nil until distributed.
    static func bundledSkillSource(bundle: Bundle = .main) -> URL? {
        let roots = [bundle.resourceURL, Bundle.module.resourceURL].compactMap { $0 }
        for root in roots {
            for relative in ["skills/camstudio", "Skills/camstudio", "camstudio"] {
                let url = root.appending(path: relative, directoryHint: .isDirectory)
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    return url
                }
            }
        }
        return nil
    }

    @MainActor private static func presentSkillDestinationPicker() -> URL? {
        let panel = NSOpenPanel()
        panel.title = studioText("Choose skill install folder")
        panel.message = studioText("CamStudio creates a camstudio folder inside the folder you choose. Existing unrelated content is never overwritten.")
        panel.prompt = studioText("Choose")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    func chooseSkillDestination() {
        guard pendingSkillInstall == nil else { return }
        skillInstallStatus = .idle
        guard skillSource != nil else {
            skillInstallStatus = .refused(SkillInstaller.Issue.invalidSource.message)
            return
        }
        guard let scope = skillDestinationPicker() else { return }
        prepareSkillInstall(destinationScope: scope)
    }

    func prepareSkillInstall(destinationScope: URL) {
        guard pendingSkillInstall == nil else { return }
        guard let source = skillSource else {
            skillInstallStatus = .refused(SkillInstaller.Issue.invalidSource.message)
            return
        }
        do {
            let plan = try skillInstaller.plan(source: source, destinationScope: destinationScope)
            pendingSkillInstall = SkillInstallRequest(id: UUID(), plan: plan)
            skillInstallStatus = .idle
        } catch let issue as SkillInstaller.Issue {
            skillInstallStatus = .refused(issue.message)
        } catch {
            skillInstallStatus = .refused(SkillInstaller.Issue.ioFailure.message)
        }
    }

    func confirmSkillInstall() {
        guard let request = pendingSkillInstall else { return }
        pendingSkillInstall = nil
        do {
            let summary = try skillInstaller.install(source: request.plan.source,
                                                     destinationScope: request.plan.destinationScope,
                                                     confirmedOverwrite: true)
            skillInstallStatus = .installed(destination: summary.destination, updated: summary.updated)
        } catch let issue as SkillInstaller.Issue {
            skillInstallStatus = .refused(issue.message)
        } catch {
            skillInstallStatus = .refused(SkillInstaller.Issue.ioFailure.message)
        }
    }

    func declineSkillInstall() { pendingSkillInstall = nil }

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
                AgentSkillSection(settings: settings)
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


/// Native Settings › General disclosure and one-time confirmation for the opt-in local skill install.
struct AgentSkillSection: View {
    let settings: StudioSettings

    var sectionTitle: String { studioText("Agent skill") }
    var installButtonTitle: String { studioText("Install CamStudio Skill…") }
    var localDisclosure: String {
        studioText("CamStudio copies local skill files into the folder you choose. It does not install or run an agent, change shell profiles, or contact a vendor.")
    }
    var sharingDisclosure: String {
        studioText("When you later use the skill with your own agent, project text you share may be sent to that agent’s vendor and use your own plan quota. Choose what to share.")
    }
    var confirmTitle: String {
        settings.pendingSkillInstall?.plan.existing == .owned
            ? studioText("Update CamStudio skill?") : studioText("Install CamStudio skill?")
    }
    var confirmActionTitle: String {
        settings.pendingSkillInstall?.plan.existing == .owned
            ? studioText("Update Skill") : studioText("Install Skill")
    }
    var confirmDestinationNote: String {
        studioText("This creates a camstudio folder inside the folder you chose. Nothing outside that folder is changed.")
    }
    var confirmUpdateNote: String {
        studioText("This replaces the existing CamStudio-owned skill at this location. Other content is left untouched.")
    }
    var statusText: String? {
        switch settings.skillInstallStatus {
        case .idle:
            return nil
        case .refused(let message):
            return message
        case .installed(let destination, let updated):
            let format = updated ? studioText("CamStudio skill updated at %@.") : studioText("CamStudio skill installed at %@.")
            return String(format: format, destination.path)
        }
    }

    var body: some View {
        Section(sectionTitle) {
            Text(localDisclosure)
                .fixedSize(horizontal: false, vertical: true)
            Text(sharingDisclosure)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(installButtonTitle) { settings.chooseSkillDestination() }
                .accessibilityLabel(installButtonTitle)
                .accessibilityIdentifier("camstudio.skill.install")
                .disabled(settings.pendingSkillInstall != nil)
            if let statusText {
                Text(statusText)
                    .foregroundStyle(statusTone)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("camstudio.skill.status")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(sectionTitle)
        .accessibilityIdentifier("camstudio.skill")
        .sheet(item: Binding(get: { settings.pendingSkillInstall }, set: { next in
            if next == nil, settings.pendingSkillInstall != nil { settings.declineSkillInstall() }
        })) { request in
            confirmationSheet(request)
        }
    }

    private var statusTone: Color {
        if case .refused = settings.skillInstallStatus { return .secondary }
        return .primary
    }

    private func confirmationSheet(_ request: StudioSettings.SkillInstallRequest) -> some View {
        let size = ByteCountFormatter.string(fromByteCount: Int64(request.plan.byteCount), countStyle: .file)
        return VStack(alignment: .leading, spacing: 12) {
            Text(confirmTitle)
                .font(.title2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("camstudio.skill.confirmTitle")
            Text(confirmDestinationNote)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                LabeledContent(studioText("Source")) {
                    Text(verbatim: request.plan.source.path).textSelection(.enabled)
                }
                LabeledContent(studioText("Destination")) {
                    Text(verbatim: request.plan.destination.path).textSelection(.enabled)
                }
                LabeledContent(studioText("Files"), value: String(request.plan.fileCount))
                LabeledContent(studioText("Size"), value: size)
            }
            .formStyle(.grouped)
            if request.plan.existing == .owned {
                Text(confirmUpdateNote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(studioText("Cancel"), role: .cancel) { settings.declineSkillInstall() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("camstudio.skill.cancel")
                Button(confirmActionTitle) { settings.confirmSkillInstall() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("camstudio.skill.confirm")
            }
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 560)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(confirmTitle)
        .accessibilityIdentifier("camstudio.skill.sheet")
    }
}
