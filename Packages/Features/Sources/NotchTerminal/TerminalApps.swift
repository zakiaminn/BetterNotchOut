// AppKit finds and opens apps.
import AppKit

/// The user's terminal apps, for opening the current folder in one.
@MainActor
enum TerminalApps {
    /// Terminals we know, by bundle ID.
    nonisolated static let known = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty", "co.zeit.hyper", "org.tabby",
    ]

    /// An installed terminal.
    struct App: Equatable, Identifiable {
        /// Its bundle ID.
        let id: String
        /// Its name.
        let name: String
        /// Where it is.
        let url: URL
    }

    /// The installed ones that open a folder when it's given to them.
    static func installed() -> [App] {
        // In our order.
        known.compactMap { id in
            // It's there, and says that it opens folders.
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
                let info = Bundle(url: url)?.infoDictionary, id == known[0] || opensFolders(info)
            else { return nil }
            // With its name in the user's language.
            return App(id: id, name: FileManager.default.displayName(atPath: url.path), url: url)
        }
    }

    /// Whether an app says that it opens folders.
    /// - Parameter info: Its Info.plist.
    nonisolated static func opensFolders(_ info: [String: Any]) -> Bool {
        // The kinds of documents it opens.
        let types = info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        // One of them is a folder, said in the new or the old way.
        return types.contains { type in
            // By type.
            let names = type["LSItemContentTypes"] as? [String] ?? []
            // By code.
            let codes = type["CFBundleTypeOSTypes"] as? [String] ?? []
            // Either.
            return names.contains { ["public.folder", "public.directory"].contains($0) } || codes.contains("fold")
        }
    }

    /// Opens a folder in a terminal app.
    /// - Parameters:
    ///   - folder: The folder.
    ///   - id: The app the user picked; Terminal if it's gone.
    static func open(_ folder: URL, in id: String) {
        // What's there.
        let apps = installed()
        // The user's, or the first, which is Terminal.
        guard let app = apps.first(where: { $0.id == id }) ?? apps.first else { return }
        // A new window or tab there.
        NSWorkspace.shared.open([folder], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration())
    }
}
