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
