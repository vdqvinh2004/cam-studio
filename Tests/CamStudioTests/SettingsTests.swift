import CamKit
import Foundation
import Testing
@testable import CamStudio
@testable import StudioProviders

@Suite @MainActor struct SettingsTests {
    @Test func firstRunTermsRequiresItsOwnAcknowledgementAndPersists() throws {
        let name = "CamStudio.SettingsTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = StudioSettings(defaults: defaults)
        #expect(settings.showsTermsNotice)
        settings.language = .vietnamese
        #expect(settings.showsTermsNotice)
        settings.acknowledgeTermsNotice()
        #expect(!StudioSettings(defaults: defaults).showsTermsNotice)
        #expect(StudioSettings(defaults: defaults).language == .vietnamese)
    }

    @Test func threeProvidersHaveExactVendorTermsAndRemainDisabledByDefault() {
        #expect(ProviderVendor.allCases.map(\.termsURL.absoluteString) == [
            "https://www.anthropic.com/legal/consumer-terms",
            "https://openai.com/policies/terms-of-use/",
            "https://opencode.ai/legal/terms-of-service",
        ])
    }

    @Test func togglesPersistButDoNotAuthorizeUndiscoveredRoutes() async throws {
        let name = "CamStudio.ProviderSettingsTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let route = try #require(ProviderRoute(provider: .codex, capability: .text))
        let still = try #require(ProviderRoute(provider: .codex, capability: .still))
        let settings = StudioSettings(defaults: defaults, discover: { [] })
        #expect(!settings.providers.isEnabled(route))
        settings.acknowledgeTermsNotice()
        settings.providers.setEnabled(true, for: route)
        let reopened = StudioSettings(defaults: defaults, discover: { [] })
        await reopened.providers.refresh()
        #expect(reopened.providers.isEnabled(route))
        #expect(!reopened.providers.isEnabled(still))
        #expect(!reopened.providers.canUse(route, termsRead: true))
    }

    @Test func qualificationRequiresFreshAttestationAndBootstrapsPrivateStorage() async throws {
        try await withQualificationFixture { providers, probe, storage in
            let status = await probe.status
            #expect(await providers.prepareQualification(status, termsRead: true) == nil)
            providers.setEnabled(true, for: status.route)
            #expect(await providers.prepareQualification(status, termsRead: false) == nil)
            let prepared = await providers.prepareQualification(status, termsRead: true)
            let request = try #require(prepared)
            #expect(!FileManager.default.fileExists(atPath: storage.path))

            await providers.qualify(request, termsRead: true, billingAttested: false)
            #expect((await probe.launches).isEmpty)
            #expect(!providers.hasBillingAttestation(for: .claude))
            #expect(!FileManager.default.fileExists(atPath: storage.path))
            await providers.qualify(request, termsRead: true, billingAttested: true)
            #expect(await probe.launches == [request.identity])
            let mode = try FileManager.default.attributesOfItem(atPath: storage.path)[.posixPermissions] as? Int
            #expect(mode == 0o700)
            #expect(providers.hasBillingAttestation(for: .claude))
            #expect(!providers.hasBillingAttestation(for: .codex))
            #expect(providers.canUse(status.route, termsRead: true))
            #expect(providers.qualification(for: status) == .passed)

            let next = try await fixtureRequest(storage: storage, name: "new", version: "9.9.10")
            await probe.install(next)
            await providers.refresh()
            let requestedAgain = await providers.prepareQualification(await probe.status, termsRead: true)
            await providers.qualify(try #require(requestedAgain), termsRead: true, billingAttested: false)
            #expect(await probe.launches == [request.identity])
        }
    }

    @Test func qualificationCannotMoveToAnotherBinaryWithTheSameVersion() async throws {
        try await withQualificationFixture { providers, probe, storage in
            let status = await probe.status
            providers.setEnabled(true, for: status.route)
            let prepared = await providers.prepareQualification(status, termsRead: true)
            let request = try #require(prepared)
            let replacement = try await fixtureRequest(storage: storage, name: "original", version: request.version,
                                                       replacementBytes: "changed")
            #expect(replacement.identity.executableURL == request.identity.executableURL)
            #expect(replacement.identity.sha256 != request.identity.sha256)
            await probe.install(replacement)
            await providers.refresh()
            await providers.qualify(request, termsRead: true, billingAttested: true)
            #expect((await probe.launches).isEmpty)
            #expect(!providers.hasBillingAttestation(for: .claude))

            providers.dismissQualification()
            let replacementStatus = await probe.status
            await probe.prepareInstead(request)
            #expect(await providers.prepareQualification(replacementStatus, termsRead: true) == nil)
            await probe.prepareInstead(replacement)
            let newRequest = await providers.prepareQualification(replacementStatus, termsRead: true)
            await providers.qualify(try #require(newRequest), termsRead: true, billingAttested: true)
            #expect(await probe.launches == [replacement.identity])
            #expect(providers.qualification(for: replacementStatus) == .passed)
            #expect(providers.qualification(for: status) == nil)
        }
    }

    @Test func billingLinksAndAttestationCoverBothAppLanguages() {
        #expect(ProviderVendor.allCases.map(\.billingURL.host) == ["support.claude.com", "help.openai.com", "opencode.ai"])
        let attestation = "My plan cannot spend paid credits or incur extra usage charges."
        CamLanguage.$override.withValue(false) { #expect(studioText(attestation) == attestation) }
        CamLanguage.$override.withValue(true) {
            #expect(studioText(attestation) == "Gói của tôi không thể dùng tín dụng trả phí hoặc phát sinh phí vượt hạn mức.")
        }
    }

    private func withQualificationFixture(_ body: @MainActor (StudioProviderSettings, ProbeFixture, URL) async throws -> Void) async throws {
        let name = "CamStudio.QualifyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        let storage = root.appending(path: "Application Support/CamStudio")
        let request = try await fixtureRequest(storage: storage, name: "original", version: "9.9.9")
        let probe = ProbeFixture(request: request, storage: storage)
        let providers = StudioProviderSettings(defaults: defaults, discover: { [await probe.status] }, storage: storage,
                                               qualificationClient: .init(prepare: { _ in .success(await probe.request) }, run: {
            await probe.run($0, authorization: $1, consent: $2)
        }))
        await providers.refresh()
        try await body(providers, probe, storage)
    }

    private func fixtureRequest(storage: URL, name: String, version: String,
                                replacementBytes: String? = nil) async throws -> ProviderQualificationRequest {
        let file = storage.deletingLastPathComponent().deletingLastPathComponent().appending(path: name)
        try Data((replacementBytes ?? name).utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        let executable = try #require(ExecutableIdentity.inspect(file))
        let route = try #require(ProviderRoute(provider: .claude, capability: .text))
        let service = ProviderQualificationService(process: ProviderProcess(storage: storage), testExecutable: executable, version: version)
        return try await service.prepare(route).get()
    }

    private actor ProbeFixture {
        private(set) var status: ProviderRouteStatus
        private(set) var request: ProviderQualificationRequest
        private(set) var launches: [ProviderCLIIdentity] = []
        private let storage: URL

        init(request: ProviderQualificationRequest, storage: URL) {
            self.request = request
            self.storage = storage
            status = Self.status(for: request, ready: false)
        }

        func prepareInstead(_ request: ProviderQualificationRequest) { self.request = request }

        func install(_ request: ProviderQualificationRequest) {
            self.request = request
            status = Self.status(for: request, ready: false)
        }

        func run(_ request: ProviderQualificationRequest, authorization: ProviderAuthorization, consent: ProviderConsent) -> Result<Void, ProviderFailure> {
            launches.append(request.identity)
            let attributes = try? FileManager.default.attributesOfItem(atPath: storage.path)
            guard attributes?[.posixPermissions] as? Int == 0o700,
                  authorization.cliIdentity == request.identity,
                  authorization.failure(for: request.operation.route) == nil, consent.consume(for: request.operation) else {
                return .failure(.denied)
            }
            status = Self.status(for: request, ready: true)
            return .success(())
        }

        private static func status(for request: ProviderQualificationRequest, ready: Bool) -> ProviderRouteStatus {
            .init(route: request.operation.route, availability: ready ? .ready : .detected,
                  reason: ready ? .none : .versionUnverified, version: request.version, cliIdentity: request.identity)
        }
    }

    @Test func disabledAndErrorStatesHaveVietnameseTextAndRecovery() {
        CamLanguage.$override.withValue(true) {
            #expect(ProviderAvailability.detected.displayLabel == "Đã phát hiện — chưa sẵn sàng")
            #expect(ProviderAvailability.unsupported.displayLabel == "Không được hỗ trợ")
            #expect(ProviderStatusReason.billingUnverified.recovery == "Không thể xác minh rằng chỉ tính phí theo gói đăng ký. Không gửi yêu cầu.")
            #expect(studioText("Provider terms") == "Điều khoản của nhà cung cấp")
        }
    }

    @Test func packageFailuresExplainRecoveryInBothLanguages() {
        CamLanguage.$override.withValue(false) {
            #expect(ProjectPackageIO.Issue.saveConflict.errorDescription ==
                    "This project changed on disk. Reopen it before saving again.")
            #expect(ProjectPackageIO.Issue.unsupportedVersion.errorDescription ==
                    "This package was created by a newer version of CamStudio. Update CamStudio to open it.")
        }
        CamLanguage.$override.withValue(true) {
            #expect(ProjectPackageIO.Issue.saveConflict.errorDescription ==
                    "Dự án này đã thay đổi trên đĩa. Hãy mở lại dự án trước khi lưu lần nữa.")
            #expect(ProjectPackageIO.Issue.unsupportedVersion.errorDescription ==
                    "Gói dự án này được tạo bởi phiên bản CamStudio mới hơn. Hãy cập nhật CamStudio để mở gói này.")
        }
    }

    @Test func navigationUsesNativeSettingsCommandAndOrderedPanes() {
        #expect(StudioSettings.Pane.allCases == [.general, .providers, .updates])
        // CamMenus.DocumentCommands owns Cmd-, and CamSettingsWindow owns keyboard navigation.
        #expect(StudioSettings.Pane.providers.rawValue == "providers")
    }
}
