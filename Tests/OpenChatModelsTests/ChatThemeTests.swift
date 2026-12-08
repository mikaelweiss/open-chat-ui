import Foundation
import Testing
@testable import OpenChatModels

@Suite("ChatTheme")
struct ChatThemeTests {
    @Test func defaultDarkMatchesReferencePalette() {
        let colors = ChatTheme.defaultDark.colors
        #expect(colors.canvas.hexString == "#1A1918")
        #expect(colors.surface.hexString == "#242321")
        #expect(colors.userBubble.hexString == "#212936")
        #expect(colors.primaryText.hexString == "#F3F2EE")
        #expect(colors.secondaryText.hexString == "#9E9C96")
        #expect(colors.mutedText.hexString == "#787671")
        #expect(colors.accent.hexString == "#D97757")
    }

    @Test func parsesHexForms() {
        #expect(RGBAColor(hex: "#fff") == RGBAColor(red: 1, green: 1, blue: 1))
        #expect(RGBAColor(hex: "D97757")?.hexString == "#D97757")
        #expect(RGBAColor(hex: "#00000080")?.alpha == Double(0x80) / 255)
        #expect(RGBAColor(hex: "#12345") == nil)
        #expect(RGBAColor(hex: "#GGGGGG") == nil)
        #expect(RGBAColor(hex: "") == nil)
        #expect(RGBAColor(hex: "#１２３") == nil)
    }

    @Test func componentsAreClamped() {
        let color = RGBAColor(red: 2, green: -1, blue: .nan, alpha: 5)
        #expect(color == RGBAColor(red: 1, green: 0, blue: 0, alpha: 1))
    }

    @Test func themeRoundTripsThroughJSON() throws {
        let brand = OpenChatBrandConfig(appName: "Demo", darkTheme: .defaultDark)
        let decoded = try JSONDecoder().decode(OpenChatBrandConfig.self, from: JSONEncoder().encode(brand))
        #expect(decoded == brand)
    }
}
