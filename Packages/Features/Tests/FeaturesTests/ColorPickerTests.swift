import Foundation
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
import Testing

@testable import ColorPicker

/// The color picker's formats, history and picking.
@MainActor
@Suite("Color picker")
struct ColorPickerTests {
    /// Dodger blue in every format.
    @Test func formats() {
        // #1E90FF.
        let blue = PickedColor(red: 30, green: 144, blue: 255)
        // Hex.
        #expect(ColorFormat.hex.text(for: blue) == "#1E90FF")
        // RGB.
        #expect(ColorFormat.rgb.text(for: blue) == "rgb(30, 144, 255)")
        // HSL.
        #expect(ColorFormat.hsl.text(for: blue) == "hsl(210, 100%, 56%)")
        // SwiftUI.
        #expect(ColorFormat.swiftUI.text(for: blue) == "Color(red: 0.118, green: 0.565, blue: 1.000)")
        // AppKit.
        #expect(ColorFormat.appKit.text(for: blue) == "NSColor(srgbRed: 0.118, green: 0.565, blue: 1.000, alpha: 1)")
        // Pure red in OKLCH matches the published value.
        #expect(ColorFormat.oklch.text(for: PickedColor(red: 255, green: 0, blue: 0)) == "oklch(0.628 0.258 29.2)")
        // White has no chroma or hue.
        #expect(ColorFormat.oklch.text(for: PickedColor(red: 255, green: 255, blue: 255)) == "oklch(1.000 0.000 0.0)")
        // Gray has no hue in HSL either.
        #expect(ColorFormat.hsl.text(for: PickedColor(red: 128, green: 128, blue: 128)) == "hsl(0, 0%, 50%)")
    }

    /// Hex text reads back; channels are clamped.
    @Test func parsing() {
        // With a hash.
        #expect(PickedColor(hex: "#1E90FF") == PickedColor(red: 30, green: 144, blue: 255))
        // Without.
        #expect(PickedColor(hex: "00ff00") == PickedColor(red: 0, green: 255, blue: 0))
        // Not a color.
        #expect(PickedColor(hex: "#12345") == nil)
        // Wide-gamut values are clamped.
        #expect(PickedColor(unitRed: 1.2, green: -0.1, blue: 0.5) == PickedColor(red: 255, green: 0, blue: 128))
    }

    /// The history keeps twelve, newest first, each once.
    @Test func history() {
        // Twelve grays.
        var list = (0..<12).map { PickedColor(red: $0, green: $0, blue: $0) }.reversed().map { $0 }
        // A new one pushes the oldest out.
        list = ColorHistory.adding(PickedColor(red: 200, green: 0, blue: 0), to: list)
        // Still twelve.
        #expect(list.count == 12 && list.first == PickedColor(red: 200, green: 0, blue: 0))
        // The oldest gray is gone.
        #expect(!list.contains(PickedColor(red: 0, green: 0, blue: 0)))
        // Picking one again moves it to the front without a copy.
        list = ColorHistory.adding(PickedColor(red: 5, green: 5, blue: 5), to: list)
        // Once, first.
        #expect(list.first == PickedColor(red: 5, green: 5, blue: 5) && list.filter { $0.red == 5 }.count == 1)
    }

    /// Picking keeps the color, saves it and copies it in the chosen format.
    @Test func picking() async throws {
        // Settings of their own.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // CSS rgb().
        settings.set(ColorFormat.rgb.rawValue, for: ColorPickerSettings.format)
        // The context.
        let context = FeatureContext(
            featureID: ColorPickerFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry())
        // What was copied.
        var copied: [String] = []
        // A sampler that always finds red.
        let feature = ColorPickerFeature(
            context: context,
            environment: ColorPickerEnvironment(
                sample: { PickedColor(red: 255, green: 0, blue: 0) }, copy: { copied.append($0) }))
        // Started.
        try await feature.start()
        // Picked.
        await feature.runPick()
        // Copied as rgb().
        #expect(copied == ["rgb(255, 0, 0)"])
        // Saved.
        #expect(settings.value(ColorPickerSettings.recent) == ["#FF0000"])
        // Cleared.
        feature.clearRecent()
        // Gone.
        #expect(feature.model.recent.isEmpty && settings.value(ColorPickerSettings.recent).isEmpty)
        // Stopped.
        await feature.stop()
    }
}
