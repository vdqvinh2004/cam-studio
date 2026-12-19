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

    @Test func providersHaveExactVendorTerms() {
        #expect(ProviderVendor.allCases.map(\.termsURL.absoluteString) == [
            "https://www.anthropic.com/legal/consumer-terms",
            "https://openai.com/policies/terms-of-use/",
            "https://opencode.ai/legal/terms-of-service",
            "https://pi.dev/terms",
        ])
    }

    @Test func piRequiresNewTermsAndItsOwnBillingAttestation() async throws {
        let name = "CamStudio.PiSettingsTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "studio.providerTermsRead")
        let route = try #require(ProviderRoute(provider: .pi, capability: .scene))
        let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/sh")))
        let identity = ProviderCLIIdentity(executable: executable, version: "1.10.0")
        let settings = StudioSettings(defaults: defaults, discover: {
            [ProviderRouteStatus(route: route, availability: .ready, reason: .none, version: identity.version, cliIdentity: identity)]
        })
        await settings.providers.refresh()
        #expect(!settings.providers.isEnabled(route))
        #expect(settings.termsRead(for: .claude))
        #expect(!settings.termsRead(for: .pi))
        settings.providers.setEnabled(true, for: route)
        settings.providers.setBillingAttestation(true, for: .claude)
        #expect(settings.providerAuthorization(for: route) == nil)
        settings.acknowledgeTermsNotice()
        #expect(settings.providerAuthorization(for: route) == nil)
        settings.providers.setBillingAttestation(true, for: .pi)
        #expect(settings.providerAuthorization(for: route)?.cliIdentity == identity)
        CamLanguage.$override.withValue(true) {
            #expect(route.capabilityLabel == "Cảnh")
            #expect(ProviderVendor.pi.billingAttestationLabel.contains("Dùng số dư"))
        }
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
        #expect(ProviderVendor.allCases.map(\.billingURL.host) == ["support.claude.com", "help.openai.com", "opencode.ai", "opencode.ai"])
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

    @Test(arguments: [ProviderVendor.claude, ProviderVendor.codex])
    func sceneQualificationRunsFixedProbeStoresRecordAndShowsReady(vendor: ProviderVendor) async throws {
        let payload = try #require(JSONSerialization.jsonObject(with: Data(ProviderQualificationService.probeSceneJSON.utf8)) as? [String: Any])
        try await withSceneQualificationFixture(provider: vendor, payload: payload) { fixture in
            let providers = fixture.providers
            let status = fixture.status
            #expect(providers.showsBillingAttestation(for: status))
            #expect(status.availability == .detected && status.reason == .qualificationMissing)
            #expect(!providers.canQualify(status, termsRead: true))
            providers.setEnabled(true, for: fixture.route)
            #expect(!providers.canQualify(status, termsRead: false))
            #expect(providers.canQualify(status, termsRead: true))
            let prepared = await providers.prepareQualification(status, termsRead: true)
            let request = try #require(prepared)
            #expect(fixture.callCount() == 0)
            #expect(request.operation.route == fixture.route)
            #expect(request.operation.purpose == .sceneQualification)
            #expect(request.operation.prompt == ProviderQualificationService.prompt(for: .sceneQualification))
            #expect(request.identity == status.cliIdentity)
            #expect(providers.canConfirm(request, termsRead: true))

            await providers.qualify(request, termsRead: true, billingAttested: false)
            #expect(fixture.callCount() == 0)
            #expect(providers.qualification(for: status) == nil)
            #expect(!providers.hasBillingAttestation(for: vendor))

            await providers.qualify(request, termsRead: true, billingAttested: true)
            #expect(fixture.callCount() == 1)
            #expect(providers.qualification(for: status) == .passed)
            #expect(providers.hasBillingAttestation(for: vendor))
            #expect(providers.canUse(fixture.route, termsRead: true))
            let ready = try #require(providers.routes.first { $0.route == fixture.route })
            #expect(ready.availability == .ready && ready.reason == .none)
            #expect(ready.cliIdentity == request.identity)
            #expect(!providers.canQualify(ready, termsRead: true))

            let record = fixture.storage.appending(path: "ProviderQualification/\(vendor.rawValue)-scene-0.179.0.json")
            let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: record)) as? [String: Any])
            #expect(object["vendor"] as? String == vendor.rawValue)
            #expect(object["capability"] as? String == "scene")
            #expect(object["schemaSHA256"] as? String == ProviderQualificationService.sceneDigest)
            let mode = try FileManager.default.attributesOfItem(atPath: record.path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
        }
    }

    @Test func sceneQualificationFailureShowsLocalizedReasonAndStoresNoRecord() async throws {
        try await withSceneQualificationFixture(provider: .codex, payload: ["ok": true]) { fixture in
            let providers = fixture.providers
            providers.setEnabled(true, for: fixture.route)
            let prepared = await providers.prepareQualification(fixture.status, termsRead: true)
            let request = try #require(prepared)
            await providers.qualify(request, termsRead: true, billingAttested: true)
            #expect(fixture.callCount() == 1)
            let phase = try #require(providers.qualification(for: fixture.status))
            guard case .failed(.invalidOutput) = phase else {
                Issue.record("expected invalidOutput failure, got \(phase)")
                return
            }
            let record = fixture.storage.appending(path: "ProviderQualification/codex-scene-0.179.0.json")
            #expect(!FileManager.default.fileExists(atPath: record.path))
            #expect(providers.routes.first?.availability == .detected)

            CamLanguage.$override.withValue(false) {
                #expect(ProviderAvailability.ready.displayLabel == "Ready")
                #expect(ProviderAvailability.notCleared.displayLabel == "Not qualified")
                #expect(phase.statusLabel == "The provider did not return a valid result for this project.")
            }
            CamLanguage.$override.withValue(true) {
                #expect(ProviderAvailability.ready.displayLabel == "Sẵn sàng")
                #expect(ProviderAvailability.notCleared.displayLabel == "Chưa được thẩm định")
                #expect(phase.statusLabel == "Nhà cung cấp không trả về kết quả hợp lệ cho dự án này.")
            }
        }
    }

    private func withSceneQualificationFixture(
        provider: ProviderVendor, payload: [String: Any],
        _ body: @MainActor (SceneQualificationFixture) async throws -> Void
    ) async throws {
        let name = "CamStudio.SceneQualifyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        let storage = root.appending(path: "Application Support/CamStudio")
        let version = "0.179.0"
        let countURL = root.appending(path: "calls")
        let replyURL = root.appending(path: "reply.jsonl")
        try Data(try sceneQualificationEnvelope(provider, payload: payload).utf8).write(to: replyURL)
        let script = root.appending(path: "fake-child")
        let bodyText = """
        #!/bin/sh
        prompt=$(/bin/cat)
        printf 'call\\n' >> '\(countURL.path)'
        case "$prompt" in
          *"Return exactly this JSON object"*) /bin/cat '\(replyURL.path)' ;;
          *) exit 41 ;;
        esac
        """
        try Data((bodyText + "\n").utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let child = try #require(ExecutableIdentity.inspect(script))
        let route = try #require(ProviderRoute(provider: provider, capability: .scene))
        let identity = ProviderCLIIdentity(executable: child, version: version)
        let service = ProviderQualificationService(process: ProviderProcess(storage: storage), testExecutable: child, version: version)
        let client = StudioProviderSettings.QualificationClient(
            prepare: { route in await service.prepare(route) },
            run: { request, authorization, consent in
                await service.qualify(request, authorization: authorization, consent: consent).map { _ in }
            })
        let providers = StudioProviderSettings(defaults: defaults, discover: {
            let ready = RuntimeQualificationStore(storage: storage).contains(route: route, version: version, executable: child)
            return [ProviderRouteStatus(route: route, availability: ready ? .ready : .detected,
                                        reason: ready ? .none : .qualificationMissing,
                                        version: version, cliIdentity: identity)]
        }, storage: storage, qualificationClient: client)
        await providers.refresh()
        let status = try #require(providers.routes.first { $0.route == route })
        try await body(SceneQualificationFixture(providers: providers, status: status, route: route,
                                                 storage: storage, countURL: countURL))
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
            let saveConflict: any Error = ProjectPackageIO.Issue.saveConflict
            #expect(saveConflict.localizedDescription == "This project changed on disk. Reopen it before saving again.")
            #expect(ProjectPackageIO.Issue.unsupportedVersion.errorDescription ==
                    "This package was created by a newer version of CamStudio. Update CamStudio to open it.")
        }
        CamLanguage.$override.withValue(true) {
            let saveConflict: any Error = ProjectPackageIO.Issue.saveConflict
            #expect(saveConflict.localizedDescription == "Dự án này đã thay đổi trên đĩa. Hãy mở lại dự án trước khi lưu lần nữa.")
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


@MainActor
private struct SceneQualificationFixture {
    let providers: StudioProviderSettings
    let status: ProviderRouteStatus
    let route: ProviderRoute
    let storage: URL
    let countURL: URL

    func callCount() -> Int {
        guard let text = try? String(contentsOf: countURL, encoding: .utf8) else { return 0 }
        return text.split(separator: "\n").count
    }
}

private func sceneQualificationEnvelope(_ vendor: ProviderVendor, payload: [String: Any]) throws -> String {
    func record(_ fields: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }
    switch vendor {
    case .claude:
        return try record(["type": "system", "subtype": "ui_invalidate"])
            + record(["type": "system", "subtype": "init", "tools": ["StructuredOutput"], "mcp_servers": [],
                      "apiKeySource": "none", "permissionMode": "dontAsk"])
            + record(["type": "system", "subtype": "status", "status": "requesting"])
            + record(["type": "stream_event", "event": ["type": "content_block_start",
                                                        "content_block": ["type": "tool_use", "name": "StructuredOutput"]]])
            + record(["type": "assistant", "message": ["content": [["type": "tool_use", "name": "StructuredOutput", "input": payload]]]])
            + record(["type": "user", "message": ["content": [["type": "tool_result"]]]])
            + record(["type": "result", "subtype": "success", "is_error": false, "stop_reason": "tool_use",
                      "structured_output": payload])
    case .codex:
        let answerData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        let answer = String(decoding: answerData, as: UTF8.self)
        return try record(["type": "thread.started", "thread_id": "fixture-thread"])
            + record(["type": "turn.started"])
            + record(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": answer]])
            + record(["type": "turn.completed", "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
    case .opencode, .pi:
        throw CocoaError(.fileReadUnsupportedScheme)
    }
}
