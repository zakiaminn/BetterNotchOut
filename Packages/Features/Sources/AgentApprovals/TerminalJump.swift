// AppKit knows the running apps.
import AppKit
// QuickMessage runs AppleScript.
import QuickMessage
// SystemBridge knows which terminal a process is in.
import SystemBridge

/// The way back to the terminal an agent runs in.
package struct TerminalPlace: Equatable, Sendable {
    /// The app.
    package var app: pid_t
    /// Its bundle ID.
    package var bundleID: String?
    /// The terminal's device, like "/dev/ttys003", which tells its tabs apart.
    package var device: String?

    /// Whether it's the terminal in the island.
    package var isOwn: Bool {
        // Our own process.
        app == getpid()
    }
}

/// Brings the terminal of an agent to the front, down to the tab if the app allows it.
@MainActor
package struct TerminalJump {
    /// Runs a script for the apps that can choose a tab.
    var scripts: any AppleScriptRunning = OSAScriptRunner()

    /// Where a hook was run. Has to be asked while the hook still runs.
    /// - Parameters:
    ///   - process: The process that ran it.
    ///   - bundleID: The app, as far as the hook knows.
    package nonisolated static func place(of process: pid_t, app bundleID: String?) -> TerminalPlace? {
        // The hook's shell, the agent, the user's shell, the terminal app.
        let line = ProcessTreeBridge.lineage(of: process)
        // The island's own terminal: it's a tab, not an app to bring to the front.
        if line.contains(getpid()) { return TerminalPlace(app: getpid(), bundleID: nil, device: nil) }
        // The first one with a window of its own.
        let above = line.lazy.compactMap(NSRunningApplication.init(processIdentifier:)).first {
            // Not a helper.
            $0.activationPolicy == .regular
        }
        // Inside tmux nobody is above; the environment still names the app.
        let named = bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        // Neither.
        guard let app = above ?? named else { return nil }
        // With its terminal: hooks have none of their own in some versions, so whoever above has one.
        return TerminalPlace(
            app: app.processIdentifier, bundleID: app.bundleIdentifier,
            device: line.lazy.compactMap(ProcessTreeBridge.terminal(of:)).first)
    }

    /// Goes there.
    /// - Parameter place: Where.
    func go(to place: TerminalPlace) {
        // The app first, so that something happens at once.
        NSRunningApplication(processIdentifier: place.app)?.activate()
        // Then the tab.
        guard let script = Self.script(for: place) else { return }
        // macOS asks once whether we may; without that, the app in front has to do.
        Task { [scripts] in try? await scripts.run(script) }
    }

    /// A script that chooses the tab, for the two apps that can.
    /// - Parameter place: Where.
    static func script(for place: TerminalPlace) -> String? {
        // A device name and nothing else goes into a script.
        guard let device = place.device, device.range(of: #"^/dev/tty[a-z0-9]+$"#, options: .regularExpression) != nil
        else { return nil }
        // By app.
        switch place.bundleID {
        // Terminal.
        case "com.apple.Terminal":
            // Each tab of each window.
            return """
                tell application id "com.apple.Terminal"
                    repeat with aWindow in windows
                        repeat with aTab in tabs of aWindow
                            if tty of aTab is "\(device)" then
                                set selected of aTab to true
                                set index of aWindow to 1
                                return
                            end if
                        end repeat
                    end repeat
                end tell
                """
        // iTerm.
        case "com.googlecode.iterm2":
            // Each part of each tab of each window.
            return """
                tell application id "com.googlecode.iterm2"
                    repeat with aWindow in windows
                        repeat with aTab in tabs of aWindow
                            repeat with aSession in sessions of aTab
                                if tty of aSession is "\(device)" then
                                    select aWindow
                                    select aTab
                                    select aSession
                                    return
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                """
        // Others are only brought to the front.
        default: return nil
        }
    }
}
