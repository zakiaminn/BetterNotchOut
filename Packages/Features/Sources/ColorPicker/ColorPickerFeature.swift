import AppKit
import NotchKit
import Observation
import SwiftUI

/// The color picker's settings.
enum ColorPickerSettings {
    /// The format used for a plain click and after picking.
    static let format = SettingKey<String>("colorPicker.format", default: ColorFormat.hex.rawValue)
    /// Copy a color as soon as it's picked.
    static let copyOnPick = SettingKey<Bool>("colorPicker.copyOnPick", default: true)
    /// The recent colors, newest first, as "#RRGGBB".
    static let recent = SettingKey<[String]>("colorPicker.recent", default: [])
}

/// What the tab shows.
@MainActor
@Observable
final class ColorPickerModel {
    /// The recent colors, newest first.
    var recent: [PickedColor] = []
    /// Whether the sampler is showing.
    var isPicking = false
}

/// What the picker needs from the outside world.
struct ColorPickerEnvironment {
    /// Shows the system's magnifier and returns the color clicked, or nil if cancelled.
    var sample: @MainActor () async -> PickedColor?
    /// Puts text on the clipboard.
    var copy: @MainActor (String) -> Void

    /// The real world.
    @MainActor static var live: ColorPickerEnvironment {
        // Each piece.
        ColorPickerEnvironment(
            sample: {
                // The system's sampler (needs no Screen Recording permission).
                await withCheckedContinuation { continuation in
                    // Kept alive by the handler until it answers.
                    let sampler = NSColorSampler()
                    // Shown; the handler runs on the main thread.
                    sampler.show { color in
                        // Hold the sampler until here.
                        _ = sampler
                        // In sRGB, or nothing if cancelled.
                        let picked = color?.usingColorSpace(.sRGB).map {
                            // 8-bit channels.
                            PickedColor(unitRed: $0.redComponent, green: $0.greenComponent, blue: $0.blueComponent)
                        }
                        // Answered.
                        continuation.resume(returning: picked)
                    }
                }
            },
            copy: { text in
                // The general clipboard.
                NSPasteboard.general.clearContents()
                // As text.
                NSPasteboard.general.setString(text, forType: .string)
            })
    }
}

/// Picks any color on screen, keeps the last twelve and copies them in the format you need.
@MainActor
final class ColorPickerFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "colorPicker"
    /// Its place in Settings.
    static let group: FeatureGroup = .screen
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Color Picker", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(localized: "Pick any color on screen and copy it as hex, CSS or code.", bundle: .texts)
    }
    /// Starts picking.
    static let pickShortcut = FeatureShortcut(id, "pickColor")
    /// The running feature, for the settings page's Clear button.
    static weak var running: ColorPickerFeature?

    /// The feature's context.
    let context: FeatureContext
    /// The outside world.
    private let environment: ColorPickerEnvironment
    /// What the tab shows.
    let model = ColorPickerModel()

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // The live environment.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: ColorPickerEnvironment) {
        // Keep the context.
        self.context = context
        // Keep the world.
        self.environment = environment
    }

    /// Loads the recent colors and adds the tab and the shortcut.
    func start() async throws {
        // Saved colors.
        model.recent = context.settings.value(ColorPickerSettings.recent).compactMap(PickedColor.init(hex:))
        // The tab.
        context.addTab(
            IslandTab(
                id: "colorPicker", title: String(localized: "Colors", bundle: .texts),
                systemImage: "eyedropper.halffull", preferredHeight: 150
            ) {
                [model, settings = context.settings, weak self] in
                // The tab's view.
                ColorPickerView(
                    model: model, settings: settings, onPick: { self?.pick() }, onCopy: { self?.copy($0, as: $1) })
            })
        // The shortcut.
        context.onShortcut(Self.pickShortcut) { [weak self] in self?.pick() }
        // Reachable from Settings.
        Self.running = self
        // Note it.
        context.logger.info("color picker started")
    }

    /// Releases everything.
    func stop() async {
        // Tab and shortcut.
        context.resources.releaseAll()
        // Not reachable any more.
        if Self.running === self { Self.running = nil }
        // Note it.
        context.logger.info("color picker stopped")
    }

    /// Shows the magnifier.
    func pick() {
        // Once at a time.
        guard !model.isPicking else { return }
        // Asynchronously.
        Task { await runPick() }
    }

    /// Shows the magnifier, then keeps and copies the color.
    func runPick() async {
        // Once at a time.
        guard !model.isPicking else { return }
        // Picking.
        model.isPicking = true
        // Whatever happens.
        defer { model.isPicking = false }
        // Out of the way.
        context.closeIsland()
        // The color, or cancelled.
        guard let color = await environment.sample() else { return }
        // Kept.
        model.recent = ColorHistory.adding(color, to: model.recent)
        // Saved.
        context.settings.set(model.recent.map(\.hex), for: ColorPickerSettings.recent)
        // Copied, if wanted.
        if context.settings.value(ColorPickerSettings.copyOnPick) {
            // In the chosen format.
            copy(color, as: nil)
        } else {
            // Just said.
            context.showPopup(IslandPopup(systemImage: "eyedropper", title: color.hex, duration: 2))
        }
    }

    /// Copies a color.
    /// - Parameters:
    ///   - color: The color.
    ///   - format: The format, or nil for the chosen one.
    func copy(_ color: PickedColor, as format: ColorFormat?) {
        // The format.
        let format = format ?? ColorFormat(rawValue: context.settings.value(ColorPickerSettings.format)) ?? .hex
        // The text.
        let text = format.text(for: color)
        // Copied.
        environment.copy(text)
        // Said.
        context.showPopup(
            IslandPopup(
                systemImage: "eyedropper", title: String(localized: "\(text) copied", bundle: .texts), duration: 2))
    }

    /// Forgets the recent colors.
    func clearRecent() {
        // Gone.
        model.recent = []
        // Saved.
        context.settings.set([], for: ColorPickerSettings.recent)
    }
}
