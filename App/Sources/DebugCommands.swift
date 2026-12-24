// Only debug builds listen for commands; release builds contain none of this.
#if DEBUG
    // AppKit provides the distributed notification center.
    import AppKit
    // The core services.
    import NotchKit
    // NotchUI provides RGBAColor.
    import NotchUI

    /// Lets a developer drive the island from Terminal in debug builds, for on-device checks where
    /// clicking the island by hand isn't possible:
    /// `Scripts/island-command.sh toggle`, `… set look.material=glass`, `… swipe down`.
    ///
    /// Commands arrive as distributed notifications named `io.github.zakiaminn.betternotchout.debug`
    /// whose object is the command text.
    @MainActor
    final class DebugCommands {
        /// The notification name.
        static let notificationName = Notification.Name("io.github.zakiaminn.betternotchout.debug")

        /// The islands.
        private let displays: DisplayCoordinator
        /// The shared services.
        private let services: IslandServices
        /// The tour and What's New.
        private let welcome: WelcomeController
        /// The observer token.
        private var observer: NSObjectProtocol?

        /// Creates the listener.
        /// - Parameters:
        ///   - displays: The islands.
        ///   - services: The shared services.
        ///   - welcome: The tour and What's New.
        init(displays: DisplayCoordinator, services: IslandServices, welcome: WelcomeController) {
            // Store the islands.
            self.displays = displays
            // Store the services.
            self.services = services
            // Store the tour.
            self.welcome = welcome
        }

        /// Starts listening.
        func start() {
            // Listen on the user's distributed center.
            observer = DistributedNotificationCenter.default().addObserver(
                forName: Self.notificationName, object: nil, queue: .main
            ) { [weak self] note in
                // The command text.
                let command = note.object as? String ?? ""
                // Delivered on the main queue.
                MainActor.assumeIsolated {
                    // Run it.
                    self?.run(command)
                }
            }
        }

        /// Runs one command.
        /// - Parameter command: The command text: a verb and an optional argument after a space.
        private func run(_ command: String) {
            // Split the verb from its argument.
            let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
            // The verb.
            let verb = parts.first ?? ""
            // The argument, if any.
            let argument = parts.count > 1 ? parts[1] : ""
            // The island the command acts on.
            let island = displays.islandUnderPointer()
            // Log it.
            Log.app.debug("debug command: \(command, privacy: .public)")
            // Dispatch.
            switch verb {
            // Same as ⌃⌥N.
            case "toggle": displays.toggleIslandUnderPointer()
            // Same as ⌥Space.
            case "hide": displays.toggleHidden()
            // Open on a tab, like a tab shortcut.
            case "tab": displays.openTab(argument)
            // ⌘1…⌘9.
            case "select": island?.selectTab(number: Int(argument) ?? 1)
            // ← or →.
            case "step": island?.stepTab(Int(argument) ?? 1)
            // Pin or unpin.
            case "pin": island.map { $0.setPinned(!$0.isPinned) }
            // Pointer over the island or not.
            case "hover": island?.pointerMoved(inside: argument != "0")
            // A click with a count.
            case "click": _ = island?.handleClick(count: Int(argument) ?? 1)
            // A two-finger swipe; "header" as a second word starts it in the notch row.
            case "swipe":
                // Direction and where it started.
                let words = argument.split(separator: " ").map(String.init)
                // Parse the direction.
                if let swipe = IslandSwipe(rawValue: words.first ?? "") {
                    // Send it.
                    island?.handleSwipe(swipe, inHeader: words.contains("header"))
                }
            // A sample popup.
            case "popup": displays.showPopup(IslandPopup(systemImage: "bell.fill", title: argument, duration: 3))
            // A sample status item on the leading or trailing wing, or none.
            case "status": setStatus(argument)
            // Change a setting: `set key=value`.
            case "set": setValue(argument)
            // Open Settings on a page.
            case "settings": services.actions.openSettings(argument.isEmpty ? nil : argument)
            // Open the tour, or what's new with `welcome new`.
            case "welcome": argument == "new" ? welcome.showWhatsNew() : welcome.showTour()
            // Act on one display from now on: `on <display number>`, or `on pointer`.
            case "on": displays.debugDisplay = UInt32(argument)
            // Clicks, drags and typing in the app's own windows.
            case _ where DebugPointer.run(verb, argument): break
            // Unknown.
            default: Log.app.error("unknown debug command \(verb, privacy: .public)")
            }
        }

        /// Shows or removes a sample status item.
        /// - Parameter argument: "leading", "trailing" or "off".
        private func setStatus(_ argument: String) {
            // Off removes both.
            guard let side = StatusSide(rawValue: argument) else {
                // Remove them.
                services.status.remove(id: "debug.leading")
                // And the other.
                services.status.remove(id: "debug.trailing")
                // Done.
                return
            }
            // A sample item.
            services.status.set(
                IslandStatusItem(
                    id: "debug.\(side.rawValue)", systemImage: side == .leading ? "moon.fill" : "circle.fill",
                    tint: side == .leading ? nil : RGBAColor(red: 0.2, green: 0.85, blue: 0.4), badge: nil, side: side,
                    priority: 0, accessibilityLabel: "Sample"))
        }

        /// Writes a setting from `key=value` text: booleans, numbers, comma lists or text.
        /// - Parameter argument: The assignment.
        private func setValue(_ argument: String) {
            // Split at the first "=".
            let pieces = argument.split(separator: "=", maxSplits: 1).map(String.init)
            // Both sides are needed.
            guard pieces.count == 2 else { return }
            // The raw text.
            let text = pieces[1]
            // The typed value.
            let value: Any? =
                if text == "true" || text == "false" {
                    // A switch.
                    text == "true"
                } else if let number = Double(text) {
                    // A slider.
                    number
                } else if text == "-" {
                    // Remove, back to the default.
                    nil
                } else if text.hasPrefix("[") {
                    // A list.
                    text.dropFirst().dropLast().split(separator: ",").map(String.init)
                } else {
                    // Text or an enum's raw value.
                    text
                }
            // Write it.
            services.settings.setStoredValue(value, forKeyNamed: pieces[0])
        }
    }
#endif
