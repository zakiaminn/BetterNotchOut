// SwiftUI provides CGRect and Color.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchUI

/// Tests for colors, the theme, the pill outline and motion presets.
@MainActor
@Suite("Theme")
struct ThemeTests {
    /// Hex strings parse and print back the same; bad input is rejected.
    @Test func hexColorsRoundTrip() throws {
        // A six-digit color.
        let teal = try #require(RGBAColor(hex: "#1A9E8F"))
        // Prints back unchanged.
        #expect(teal.hex == "#1A9E8F")
        // The "#" is optional and alpha is kept when present.
        let translucent = try #require(RGBAColor(hex: "1A9E8F80"))
        // Alpha prints as a fourth pair.
        #expect(translucent.hex == "#1A9E8F80")
        // Roughly half opaque.
        #expect(abs(translucent.alpha - 128.0 / 255) < 0.001)
        // Wrong lengths and non-hex digits fail.
        #expect(RGBAColor(hex: "#12345") == nil)
        // Non-hex letters fail too.
        #expect(RGBAColor(hex: "#GGGGGG") == nil)
    }

    /// Levels are green, amber or red, unless monochrome or color coding is off.
    @Test func levelColorsFollowTheSwitches() {
        // The default theme codes levels.
        var theme = IslandTheme()
        // A full battery is healthy.
        #expect(theme.levelColor(0.9) == IslandPalette.levelHigh)
        // A third is worth watching.
        #expect(theme.levelColor(0.3) == IslandPalette.levelMedium)
        // Almost empty needs attention.
        #expect(theme.levelColor(0.1) == IslandPalette.levelLow)
        // For usage, high is bad.
        #expect(theme.levelColor(0.95, higherIsBetter: false) == IslandPalette.levelLow)
        // Monochrome turns everything white.
        theme.monochrome = true
        // Even a low level.
        #expect(theme.levelColor(0.1) == IslandPalette.primary)
        // Back to color, but with coding off.
        theme.monochrome = false
        // Turn coding off.
        theme.colorCodedLevels = false
        // Plain white again.
        #expect(theme.levelColor(0.1) == IslandPalette.primary)
    }

    /// Monochrome replaces the accent with white.
    @Test func monochromeAccentIsWhite() {
        // A monochrome theme.
        let theme = IslandTheme(monochrome: true)
        // The accent is the primary white.
        #expect(theme.accent == IslandPalette.primary)
    }

    /// The linear gradient's points follow the angle.
    @Test func gradientAngleSetsDirection() {
        // 90° runs top to bottom.
        let down = IslandFill(style: .linearGradient, angle: 90).linearPoints
        // Starts at the top center.
        #expect(abs(down.start.x - 0.5) < 0.001 && abs(down.start.y) < 0.001)
        // Ends at the bottom center.
        #expect(abs(down.end.x - 0.5) < 0.001 && abs(down.end.y - 1) < 0.001)
        // 0° runs left to right.
        let right = IslandFill(style: .linearGradient, angle: 0).linearPoints
        // Starts at the left middle.
        #expect(abs(right.start.x) < 0.001 && abs(right.start.y - 0.5) < 0.001)
    }

    /// The pill outline fills its frame's corners less than the flared outline does.
    @Test func pillOutlineIsInsideItsFrame() {
        // A pill-sized frame.
        let rect = CGRect(x: 0, y: 0, width: 200, height: 32)
        // The floating style.
        let pill = IslandShape(topCornerRadius: 16, bottomCornerRadius: 16, flaresTop: false).path(in: rect)
        // The very top-left corner is outside a rounded pill.
        #expect(!pill.contains(CGPoint(x: 1, y: 1)))
        // The middle is inside.
        #expect(pill.contains(CGPoint(x: 100, y: 16)))
        // The notch style reaches the top-left corner with its flare.
        let notch = IslandShape(topCornerRadius: 6, bottomCornerRadius: 10).path(in: rect)
        // Inside the flare, between the top edge and its curve, is filled.
        #expect(notch.contains(CGPoint(x: 5, y: 1)))
    }

    /// Style presets change the springs; balanced keeps the nominal ones.
    @Test func motionStylesAdjustSprings() {
        // The nominal open spring.
        let nominal = MotionSystem.spring(for: .open)
        // Balanced is unchanged.
        #expect(MotionSystem.spring(for: .open, style: .balanced) == nominal)
        // Snappy is quicker.
        #expect(MotionSystem.spring(for: .open, style: .snappy).response < nominal.response)
        // Bouncy has less damping.
        #expect(MotionSystem.spring(for: .open, style: .bouncy).dampingFraction < nominal.dampingFraction)
        // Gentle never overshoots.
        #expect(MotionSystem.spring(for: .open, style: .gentle).dampingFraction == 1)
    }

    /// Haptics play only when switched on and motion isn't reduced.
    @Test func hapticsRespectReduceMotion() {
        // A motion system with the system setting off.
        let motion = MotionSystem(readSystemReduceMotion: { false })
        // Off by default.
        #expect(!motion.playsHaptics)
        // Switch them on.
        motion.hapticsEnabled = true
        // Now they play.
        #expect(motion.playsHaptics)
        // Reduce Motion silences them.
        motion.appReduceMotion = true
        // Not any more.
        #expect(!motion.playsHaptics)
    }

    /// Fonts scale with the text size and the layout scale.
    @Test func textSizeScalesFonts() {
        // Default and extra large themes.
        let standard = IslandTheme()
        // Extra large text.
        let large = IslandTheme(textSize: .extraLarge)
        // Different sizes produce different fonts.
        #expect(standard.font(.body) != large.font(.body))
        // The same settings produce the same font.
        #expect(standard.font(.body) == IslandTheme().font(.body))
    }
}
