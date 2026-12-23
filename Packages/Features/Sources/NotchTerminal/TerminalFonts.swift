// AppKit knows the installed fonts.
import AppKit

/// The fonts a terminal can use: those whose letters are all equally wide.
@MainActor
enum TerminalFonts {
    /// The installed families, by name.
    static func families() -> [String] {
        // The system's list of fonts with a fixed width.
        let names = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
        // Their families.
        let families = Set(names.compactMap { NSFont(name: $0, size: 12)?.familyName })
        // Without the system's hidden ones.
        return families.filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The installed Nerd Font that suits a terminal best. These have the icons that prompts like Powerlevel10k use.
    /// - Parameter families: All installed families.
    nonisolated static func nerdFont(in families: [String]) -> String? {
        /// How well one suits: lower is better.
        func rank(_ name: String) -> Int? {
            // The one Powerlevel10k recommends and installs.
            if name == "MesloLGS NF" { return 0 }
            // Icons as wide as a letter.
            if name.hasSuffix("Nerd Font Mono") || name.hasSuffix(" NFM") { return 1 }
            // Wider icons.
            if name.hasSuffix("Nerd Font") || name.hasSuffix(" NF") { return 2 }
            // Not one of them.
            return nil
        }
        // The best, and among equals the first by name. The one with nothing but icons is no font to write with.
        return families.filter { !$0.hasPrefix("Symbols") }.compactMap { name in rank(name).map { ($0, name) } }
            .min { $0 < $1 }?.1
    }

    /// A font for the terminal.
    /// - Parameters:
    ///   - family: The family the user picked, or empty for the best one.
    ///   - size: In points.
    static func font(family: String, size: CGFloat) -> NSFont {
        // Everything there is.
        let families = families()
        // The font with icons.
        let nerd = nerdFont(in: families)
        // The user's, or the one with icons, or the system's.
        let name = families.contains(family) ? family : nerd
        // As a font.
        let font =
            name.flatMap { NSFontManager.shared.font(withFamily: $0, traits: [], weight: 5, size: size) }
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        // Icons that it doesn't have come from one that does.
        let icons = ["Symbols Nerd Font Mono", "Symbols Nerd Font"].filter(
            NSFontManager.shared.availableFontFamilies.contains)
        // The fonts to look into after this one.
        let others = (icons + [nerd].compactMap { $0 }).filter { $0 != font.familyName }
        // None: as it is.
        guard !others.isEmpty else { return font }
        // In this order.
        let cascade = others.map { NSFontDescriptor(fontAttributes: [.family: $0]) }
        // The same font, with somewhere to look.
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.cascadeList: cascade]), size: size) ?? font
    }
}
