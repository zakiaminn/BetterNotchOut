// AppKit provides NSApplication.
import AppKit

/// The app's entry point: an AppKit agent app with no main window and no Dock icon.
@main
enum BetterNotchOutMain {
    /// Creates the delegate and runs the event loop.
    @MainActor
    static func main() {
        // The shared application object.
        let app = NSApplication.shared
        // The delegate wires every service together.
        let delegate = AppDelegate()
        // Hand it to AppKit (which holds it weakly, so the local keeps it alive until run() returns).
        app.delegate = delegate
        // Agent app: no Dock icon, no app menu (Info.plist also sets LSUIElement).
        app.setActivationPolicy(.accessory)
        // Run until quit.
        app.run()
        // Keep the delegate alive for as long as the loop runs.
        withExtendedLifetime(delegate) {}
    }
}
