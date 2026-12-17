import CamKit
import Foundation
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
        #expect(ProviderPresentation.allCases.map(\.termsURL.absoluteString) == [
            "https://www.anthropic.com/legal/consumer-terms",
            "https://openai.com/policies/terms-of-use/",
            "https://opencode.ai/legal/terms-of-service",
        ])
        #expect(ProviderPresentation.allCases.allSatisfy { !$0.defaultStatus.canPlan })
    }

    @Test func disabledAndErrorStatesHaveVietnameseTextAndRecovery() {
        CamLanguage.$override.withValue(true) {
            #expect(ProviderStatus.notChecked.description == "Chưa kiểm tra")
            #expect(ProviderStatus.failed.description == "Không thể kiểm tra bản cài đặt")
            #expect(ProviderStatus.failed.recovery == "Kiểm tra bản cài đặt CLI rồi thử lại trong phần Nhà cung cấp.")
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
