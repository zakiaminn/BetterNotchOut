// Only debug builds can be clicked from Terminal; release builds contain none of this.
#if DEBUG
    // AppKit provides windows and events.
    import AppKit
    // NotchKit provides the log.
    import NotchKit

    /// Clicks, drags and types inside the app's own windows, for on-device checks where nobody is
    /// there to do it by hand. Events are queued for this app's windows only, so no other app can get
    /// one, and no permission is needed.
    ///
    /// Points are in the coordinates `screencapture -R` uses: from the top left of the main display.
    @MainActor
    enum DebugPointer {
        /// How long a click holds the button, in seconds.
        private static let clickTime = 0.06
        /// How many steps a drag takes.
        private static let dragSteps = 20

        /// Runs one command.
        /// - Parameters:
        ///   - verb: `windows`, `press`, `drag`, `type` or `key`.
        ///   - argument: What follows it.
        /// - Returns: Whether the verb is one of these.
        static func run(_ verb: String, _ argument: String) -> Bool {
            // The numbers in the argument.
            let numbers = argument.split(separator: " ").compactMap { Double($0) }
            // Dispatch.
            switch verb {
            // Log the open windows.
            case "windows": logWindows()
            // Click: `press x y`, then `right`, `double` or `hold` if wanted.
            case "press" where numbers.count >= 2:
                // Where.
                press(CGPoint(x: numbers[0], y: numbers[1]), words: argument.split(separator: " ").map(String.init))
            // Drag: `drag x1 y1 x2 y2`.
            case "drag" where numbers.count >= 4:
                // From and to.
                drag(from: CGPoint(x: numbers[0], y: numbers[1]), to: CGPoint(x: numbers[2], y: numbers[3]))
            // Type text.
            case "type": typeText(argument)
            // Press a named key.
            case "key": key(argument)
            // Not ours.
            default: return false
            }
            // Handled.
            return true
        }

        /// Logs every visible window: its number, class, title and frame.
        private static func logWindows() {
            // Each window on screen.
            for window in NSApp.windows where window.isVisible {
                // Its frame from the top left.
                let frame = flipped(window.frame)
                // What it is.
                let name = "\(type(of: window)) \"\(window.title)\""
                // Where it is.
                let place = "\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width)),\(Int(frame.height))"
                // One line each.
                Log.app.notice(
                    "debug window \(window.windowNumber) \(name, privacy: .public) \(place, privacy: .public)")
            }
        }

        /// Clicks a point.
        /// - Parameters:
        ///   - point: Where, from the top left.
        ///   - words: The command's words; `right`, `double` and `hold` change the click.
        private static func press(_ point: CGPoint, words: [String]) {
            // The window there.
            guard let window = window(at: point) else { return }
            // The right button or the left.
            let isRight = words.contains("right")
            // How long the button stays down.
            let time = words.contains("hold") ? 1.2 : clickTime
            // The button going down.
            let down: NSEvent.EventType = isRight ? .rightMouseDown : .leftMouseDown
            // The button coming up.
            let up: NSEvent.EventType = isRight ? .rightMouseUp : .leftMouseUp
            // One click, or two.
            for click in 1...(words.contains("double") ? 2 : 1) {
                // When this click starts.
                let start = Double(click - 1) * (time + 0.08)
                // Down.
                post(down, at: point, in: window, clicks: click, after: start)
                // Up.
                post(up, at: point, in: window, clicks: click, after: start + time)
            }
        }

        /// Drags from one point to another with the left button.
        /// - Parameters:
        ///   - start: Where the button goes down.
        ///   - end: Where it comes up.
        private static func drag(from start: CGPoint, to end: CGPoint) {
            // The window the drag starts in gets every event, as with a real pointer.
            guard let window = window(at: start) else { return }
            // Down, long enough for a card to be picked up.
            post(.leftMouseDown, at: start, in: window, clicks: 1, after: 0)
            // Each step on the way.
            for step in 1...dragSteps {
                // How far along.
                let part = Double(step) / Double(dragSteps)
                // The point there.
                let point = CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)
                // Move.
                post(.leftMouseDragged, at: point, in: window, clicks: 1, after: 0.6 + part * 0.6)
            }
            // Up.
            post(.leftMouseUp, at: end, in: window, clicks: 1, after: 1.5)
        }

        /// Types text into the window that has the keyboard.
        /// - Parameter text: The text.
        private static func typeText(_ text: String) {
            // Each character in turn.
            for (index, character) in text.enumerated() {
                // A key press that carries the character.
                postKey(String(character), code: 0, flags: [], after: Double(index) * 0.03)
            }
        }

        /// Presses a named key.
        /// - Parameter name: `return`, `escape`, `tab`, `delete`, `left`, `right`, `down`, `up` or one
        ///   character, after `cmd+` for a shortcut.
        private static func key(_ name: String) {
            // Whether ⌘ is held.
            let isCommand = name.hasPrefix("cmd+")
            // The key itself.
            let plain = isCommand ? String(name.dropFirst(4)) : name
            // The keys with names: what they type and their hardware codes.
            let named: [String: (String, UInt16)] = [
                "return": ("\r", 36), "escape": ("\u{1B}", 53), "tab": ("\t", 48), "delete": ("\u{7F}", 51),
                "left": ("\u{F702}", 123), "right": ("\u{F703}", 124), "down": ("\u{F701}", 125),
                "up": ("\u{F700}", 126),
            ]
            // The named key, or the character itself.
            let (characters, code) = named[plain] ?? (plain, 0)
            // Press it.
            postKey(characters, code: code, flags: isCommand ? .command : [], after: 0)
        }

        /// The app's front window at a point.
        /// - Parameter point: The point, from the top left.
        private static func window(at point: CGPoint) -> NSWindow? {
            // The same point from the bottom left.
            let place = flipped(point)
            // Visible windows there, the highest level first.
            let found = NSApp.windows
                .filter { $0.isVisible && $0.frame.contains(place) }
                .max { $0.level.rawValue < $1.level.rawValue }
            // Say so when there's nothing to click.
            if found == nil { Log.app.notice("debug pointer: no window at \(Int(point.x)),\(Int(point.y))") }
            // The window.
            return found
        }

        /// Queues a mouse event for a window.
        /// - Parameters:
        ///   - kind: The event.
        ///   - point: Where, from the top left.
        ///   - window: The window that gets it.
        ///   - clicks: Which click in a row this is.
        ///   - delay: Seconds from now.
        private static func post(
            _ kind: NSEvent.EventType, at point: CGPoint, in window: NSWindow, clicks: Int, after delay: Double
        ) {
            // The point in the window.
            let place = window.convertPoint(fromScreen: flipped(point))
            // When it's time.
            later(delay) {
                // The event, stamped with the time it's sent.
                let event = NSEvent.mouseEvent(
                    with: kind, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks,
                    pressure: kind == .leftMouseUp || kind == .rightMouseUp ? 0 : 1)
                // Through the app's queue, where controls that track the button look for it.
                if let event { NSApp.postEvent(event, atStart: false) }
            }
        }

        /// Queues a key press for the window that has the keyboard.
        /// - Parameters:
        ///   - characters: What it types.
        ///   - code: The hardware key code.
        ///   - flags: The modifiers held.
        ///   - delay: Seconds from now.
        private static func postKey(
            _ characters: String, code: UInt16, flags: NSEvent.ModifierFlags, after delay: Double
        ) {
            // When it's time.
            later(delay) {
                // The window with the keyboard.
                guard let window = NSApp.keyWindow else {
                    // Say why nothing was typed.
                    Log.app.notice("debug pointer: no window has the keyboard")
                    // Nothing to do.
                    return
                }
                // Down, then up.
                for kind in [NSEvent.EventType.keyDown, .keyUp] {
                    // The event.
                    let event = NSEvent.keyEvent(
                        with: kind, location: .zero, modifierFlags: flags,
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil,
                        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
                    )
                    // Queue it.
                    if let event { NSApp.postEvent(event, atStart: false) }
                }
            }
        }

        /// Runs work on the main actor after a delay.
        /// - Parameters:
        ///   - delay: Seconds from now.
        ///   - work: What to run.
        private static func later(_ delay: Double, _ work: @escaping @MainActor () -> Void) {
            // A task on the main actor.
            Task {
                // Wait.
                try? await Task.sleep(for: .seconds(delay))
                // Run.
                work()
            }
        }

        /// The main display's height, which turns top-left points into AppKit's bottom-left ones.
        private static var mainHeight: CGFloat {
            // The first screen is the one with the menu bar.
            NSScreen.screens.first?.frame.height ?? 0
        }

        /// Turns a point over, in either direction.
        /// - Parameter point: The point.
        private static func flipped(_ point: CGPoint) -> CGPoint {
            // Only the height changes.
            CGPoint(x: point.x, y: mainHeight - point.y)
        }

        /// Turns a window's frame over.
        /// - Parameter rect: The frame from the bottom left.
        private static func flipped(_ rect: CGRect) -> CGRect {
            // Its top edge becomes its origin.
            CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
        }
    }
#endif
