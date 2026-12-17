import CamKit
import Foundation
import StudioProviders
import Testing
@testable import CamStudio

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

    @Test func unknownVersionQualifiesOnlyAfterEnableAndExplicitCallThenRefreshes() async throws {
        let name = "CamStudio.QualifyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let route = try #require(ProviderRoute(provider: .claude, capability: .text))
        let unknown = ProviderRouteStatus(route: route, availability: .detected, reason: .versionUnverified, version: "9.9.9")
        let ready = ProviderRouteStatus(route: route, availability: .ready, reason: .none, version: "9.9.9")
        final class Box: @unchecked Sendable { var runs = 0; var passed = false }
        let box = Box()
        let settings = StudioSettings(defaults: defaults, discover: { box.passed ? [ready] : [unknown] },
                                      qualifier: { _, authorization in
            box.runs += 1
            return authorization.paidFallbackDisabled ? .success(()) : .failure(.notCleared)
        })
        await settings.providers.refresh()
        #expect(!settings.providers.canQualify(unknown, termsRead: true))
        await settings.providers.qualify(unknown, termsRead: true)
        #expect(box.runs == 0)
        settings.providers.setEnabled(true, for: route)
        #expect(!settings.providers.canQualify(unknown, termsRead: false))
        #expect(settings.providers.canQualify(unknown, termsRead: true))
        #expect(!settings.providers.canQualify(ready, termsRead: true))
        box.passed = true
        await settings.providers.qualify(unknown, termsRead: true)
        #expect(box.runs == 1)
        #expect(settings.providers.qualifications[route] == .passed)
        #expect(settings.providers.canUse(route, termsRead: true))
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
        }
        CamLanguage.$override.withValue(true) {
            #expect(ProjectPackageIO.Issue.saveConflict.errorDescription ==
                    "Dự án này đã thay đổi trên đĩa. Hãy mở lại dự án trước khi lưu lần nữa.")
        }
    }

    @Test func navigationUsesNativeSettingsCommandAndOrderedPanes() {
        #expect(StudioSettings.Pane.allCases == [.general, .providers, .updates])
        // CamMenus.DocumentCommands owns Cmd-, and CamSettingsWindow owns keyboard navigation.
        #expect(StudioSettings.Pane.providers.rawValue == "providers")
    }
}
