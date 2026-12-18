import CamKit
import Foundation
import Testing
@testable import CamStudio

@Suite @MainActor struct AccessibilityTests {
    @Test func briefFieldLabelsAreLocalized() {
        #expect(BriefAccessibility.productNameLabel == "Product name")
        #expect(BriefAccessibility.promptLabel == "What should the review cover?")
        CamLanguage.$override.withValue(true) {
            #expect(BriefAccessibility.productNameLabel == "Tên sản phẩm")
            #expect(BriefAccessibility.promptLabel == "Bạn muốn video đánh giá đề cập đến điều gì?")
        }
    }

    @Test func packControlIdentifiersAreUniqueAndLabelsAreLocalized() {
        let musicLinks = (0..<AudioPackConsent.musicOffer.termsURLs.count).map {
            AudioPackAccessibility.termsLink(for: .music, index: $0)
        }
        let voiceLinks = (0..<AudioPackConsent.voiceOffer.termsURLs.count).map {
            AudioPackAccessibility.termsLink(for: .voice, index: $0)
        }
        let controls = musicLinks + voiceLinks + [
            AudioPackAccessibility.installButton(for: .music),
            AudioPackAccessibility.installButton(for: .voice),
        ]
        #expect(!controls.isEmpty)
        #expect(Set(controls.map(\.identifier)).count == controls.count)
        #expect(musicLinks.allSatisfy { $0.label == "Pack terms and license" })
        #expect(AudioPackAccessibility.installButton(for: .music).label == "Install Music Pack…")
        #expect(AudioPackAccessibility.installButton(for: .voice).label == "Install Voice Pack…")
        CamLanguage.$override.withValue(true) {
            let localizedLinks = (0..<AudioPackConsent.musicOffer.termsURLs.count).map {
                AudioPackAccessibility.termsLink(for: .music, index: $0)
            }
            #expect(localizedLinks.allSatisfy { $0.label == "Điều khoản và giấy phép của gói" })
            #expect(AudioPackAccessibility.installButton(for: .music).label == "Cài gói nhạc…")
            #expect(AudioPackAccessibility.installButton(for: .voice).label == "Cài gói giọng đọc…")
        }
    }

    @Test func windowAndScrollbarLabelsAreLocalized() {
        let labels = WindowAccessibility.Control.allCases.map(WindowAccessibility.label)
        #expect(labels.allSatisfy { !$0.isEmpty })
        #expect(Set(labels).count == labels.count)
        #expect(WindowAccessibility.scrollControl(subrole: "AXIncrementArrow", vertical: true) == .scrollDown)
        #expect(WindowAccessibility.scrollControl(subrole: "AXDecrementPage", vertical: false) == .pageLeft)
        #expect(WindowAccessibility.scrollControl(subrole: "AXValueIndicator", vertical: true) == nil)
        #expect(WindowAccessibility.label(.close) == "Close")
        #expect(WindowAccessibility.label(.fullScreen) == "Full Screen")
        #expect(WindowAccessibility.label(.scrollDown) == "Scroll down")
        CamLanguage.$override.withValue(true) {
            let localized = WindowAccessibility.Control.allCases.map(WindowAccessibility.label)
            #expect(Set(localized).count == localized.count)
            #expect(WindowAccessibility.label(.close) == "Đóng")
            #expect(WindowAccessibility.label(.minimize) == "Thu nhỏ")
            #expect(WindowAccessibility.label(.fullScreen) == "Toàn màn hình")
            #expect(WindowAccessibility.label(.pageUp) == "Lên một trang")
        }
    }
}
