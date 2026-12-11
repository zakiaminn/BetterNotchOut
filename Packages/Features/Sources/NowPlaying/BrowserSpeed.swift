// AppKit provides NSAppleScript and NSWorkspace.
import AppKit

/// Changes the playback speed of video and audio playing in a web browser (MUS-11). Browsers
/// ignore MediaRemote's speed command, so this runs a line of JavaScript in each of the browser's
/// tabs through Apple Events. It only works after the user turns on "Allow JavaScript from Apple
/// Events" in that browser and lets BetterNotchOut control it, so each browser is opted in on
/// its own in Settings.
enum BrowserSpeed {
    /// How a browser runs JavaScript from AppleScript.
    enum Dialect: Equatable, Sendable {
        /// Safari: `do JavaScript ... in tab`.
        case safari
        /// Chrome and the browsers built on it: `execute tab javascript ...`.
        case chromium
    }

    /// Browsers that can run JavaScript from Apple Events, and how. Firefox can't.
    static let supported: [String: Dialect] = [
        // Safari.
        "com.apple.Safari": .safari,
        // Safari Technology Preview.
        "com.apple.SafariTechnologyPreview": .safari,
        // Chrome.
        "com.google.Chrome": .chromium,
        // Brave.
        "com.brave.Browser": .chromium,
        // Edge.
        "com.microsoft.edgemac": .chromium,
        // Arc.
        "company.thebrowser.Browser": .chromium,
        // Vivaldi.
        "com.vivaldi.Vivaldi": .chromium,
        // Opera.
        "com.operasoftware.Opera": .chromium,
        // Chromium.
        "org.chromium.Chromium": .chromium,
    ]

    /// The speeds offered (PRD: 1× to 2×).
    static let speeds: [Double] = [1, 1.25, 1.5, 1.75, 2]

    /// The supported browsers installed on this Mac, in a stable order.
    static func installedBrowsers() -> [String] {
        // Sorted, so Settings lists them the same way every time.
        supported.keys.sorted().filter { bundleID in
            // Launch Services knows where it is.
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        }
    }

    /// JavaScript that sets the speed of every playing video and audio element in a page and
    /// leaves paused ones alone.
    /// - Parameter rate: The new speed, kept between 0.5× and 2×.
    static func javaScript(rate: Double) -> String {
        // A safe number, whatever came in.
        let safe = rate.isFinite ? min(max(rate, 0.5), 2) : 1
        // One line, with double quotes only inside, so it fits in an AppleScript string.
        return "document.querySelectorAll('video,audio').forEach(function(m){if(!m.paused){m.playbackRate=\(safe)}});"
    }

    /// The AppleScript that runs `javaScript(rate:)` in every tab of every window of a browser.
    /// - Parameters:
    ///   - bundleID: The browser.
    ///   - rate: The new speed.
    /// - Returns: The script, or nil for a browser that can't run JavaScript from Apple Events.
    static func appleScript(bundleID: String, rate: Double) -> String? {
        // Only browsers we know how to talk to.
        guard let dialect = supported[bundleID] else { return nil }
        // The JavaScript, which has no double quotes or backslashes to escape.
        let js = javaScript(rate: rate)
        // The command that runs it in tab `t`.
        let run =
            switch dialect {
            // Safari's form.
            case .safari: "do JavaScript \"\(js)\" in t"
            // Chrome's form.
            case .chromium: "execute t javascript \"\(js)\""
            }
        // Every tab of every window; a tab that refuses (a settings page) is skipped.
        return """
            tell application id "\(bundleID)"
                repeat with w in windows
                    repeat with t in tabs of w
                        try
                            \(run)
                        end try
                    end repeat
                end repeat
            end tell
            """
    }

    /// One queue for every script, off the main thread: a browser with many tabs takes a moment.
    private static let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.browser-speed")

    /// Sets the speed in a browser, then reports whether the script ran.
    /// - Parameters:
    ///   - bundleID: The browser.
    ///   - rate: The new speed.
    ///   - completion: Called on the main actor with false when the browser refused (JavaScript
    ///     from Apple Events off, or permission denied) or isn't supported.
    static func apply(
        bundleID: String, rate: Double, completion: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        // Nothing to run for unsupported browsers.
        guard let source = appleScript(bundleID: bundleID, rate: rate) else {
            // Report it.
            Task { @MainActor in completion(false) }
            // Done.
            return
        }
        // Run it in the background.
        queue.async {
            // Compile and run; the error dictionary is set on failure.
            var error: NSDictionary?
            // NSAppleScript is used from this one queue only.
            _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
            // Whether it worked.
            let succeeded = error == nil
            // Back to the main actor.
            Task { @MainActor in completion(succeeded) }
        }
    }
}
