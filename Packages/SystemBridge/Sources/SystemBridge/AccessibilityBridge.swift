// ApplicationServices provides the Accessibility (AX) C API.
import ApplicationServices

/// The one place the app talks to the Accessibility API.
///
/// PRD rule: Accessibility calls never run synchronously on the main thread, because one slow
/// app can block an AX call for seconds. Being an actor puts every call on a background executor,
/// and `messagingTimeout` caps how long any element call may wait.
public actor AccessibilityBridge {
    /// The shared instance used by the permissions center and, later, AX-based features.
    public static let shared = AccessibilityBridge()

    /// The longest any AX element call may block, in seconds.
    public static let messagingTimeout: Float = 0.5

    /// The options-dictionary key that asks macOS to show its "allow Accessibility" prompt.
    ///
    /// Spelled out instead of using `kAXTrustedCheckOptionPrompt`, a global C variable that
    /// Swift 6 strict concurrency treats as unsafe shared state.
    private static let promptOptionKey = "AXTrustedCheckOptionPrompt"

    /// Creates the bridge and applies the global AX messaging timeout.
    public init() {
        // The system-wide element's timeout becomes the default for every element we create.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.messagingTimeout)
    }

    /// Returns true when the user has allowed this app under Privacy & Security → Accessibility.
    public func isProcessTrusted() -> Bool {
        // A quick check against the TCC database; no prompt is shown.
        AXIsProcessTrusted()
    }

    /// Shows macOS's own Accessibility prompt if the app isn't trusted yet.
    /// - Returns: Whether the app is trusted right now (the prompt itself doesn't change it).
    public func requestTrust() -> Bool {
        // Build the options dictionary that turns the prompt on.
        let options = [Self.promptOptionKey: true] as CFDictionary
        // Ask macOS; it shows the prompt only when the app isn't trusted.
        return AXIsProcessTrustedWithOptions(options)
    }
}
