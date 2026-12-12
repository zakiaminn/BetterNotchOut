// AppKit provides the menu bar item and drawing.
import AppKit
// NotchKit provides the ledger and menu items.
import NotchKit
// SystemBridge provides battery readings.
import SystemBridge

/// The battery as a little picture with its percentage inside, as on an iPhone (BAT-03).
enum BatteryIcon {
    /// The picture's size in points.
    static let size = NSSize(width: 28, height: 13)

    /// How the picture is colored.
    enum Tint: Equatable {
        /// The menu bar's own color.
        case plain
        /// Filling up.
        case charging
        /// Saving power.
        case lowPower
        /// Nearly empty.
        case low
    }

    /// The color for a reading.
    /// - Parameters:
    ///   - battery: The reading.
    ///   - isLowPower: Whether Low Power Mode is on.
    static func tint(_ battery: BatteryDetails, isLowPower: Bool) -> Tint {
        // Filling up, or kept full by the charger.
        if battery.isPluggedIn { return .charging }
        // Nearly empty matters more than saving.
        if battery.percent <= 20 { return .low }
        // As on an iPhone.
        return isLowPower ? .lowPower : .plain
    }

    /// Draws the picture.
    /// - Parameters:
    ///   - percent: The level.
    ///   - tint: How it's colored.
    static func image(percent: Int, tint: Tint) -> NSImage {
        // The filled part's color; the plain one is black and colored by the menu bar.
        let color: NSColor =
            switch tint {
            // The menu bar's own.
            case .plain: .black
            // Green.
            case .charging: .systemGreen
            // Yellow.
            case .lowPower: .systemYellow
            // Red.
            case .low: .systemRed
            }
        // Drawn whenever the menu bar needs it, sharp on any screen.
        let image = NSImage(size: size, flipped: false) { rect in
            // The body, with room for the little knob.
            let body = NSRect(x: 0.5, y: 0.5, width: rect.width - 3.5, height: rect.height - 1)
            // Its shape.
            let shape = NSBezierPath(roundedRect: body, xRadius: 4, yRadius: 4)
            // The empty part, faint.
            color.withAlphaComponent(0.35).setFill()
            // Filled.
            shape.fill()
            // The knob.
            NSBezierPath(
                roundedRect: NSRect(x: body.maxX + 1, y: rect.midY - 2, width: 1.5, height: 4), xRadius: 0.75,
                yRadius: 0.75
            ).fill()
            // Only inside the body from here on.
            NSGraphicsContext.saveGraphicsState()
            // Cut.
            shape.addClip()
            // The full part.
            color.setFill()
            // As wide as the level.
            NSRect(x: body.minX, y: body.minY, width: body.width * CGFloat(percent) / 100, height: body.height).fill()
            // Uncut.
            NSGraphicsContext.restoreGraphicsState()
            // The number, cut out of the plain picture and white on colors.
            let text = NSAttributedString(
                string: "\(percent)",
                attributes: [
                    .font: NSFont.systemFont(ofSize: percent == 100 ? 8.5 : 9.5, weight: .bold),
                    .foregroundColor: tint == .plain ? NSColor.black : .white,
                ])
            // Its size.
            let size = text.size()
            // Cut out.
            if tint == .plain { NSGraphicsContext.current?.compositingOperation = .destinationOut }
            // In the middle.
            text.draw(at: NSPoint(x: body.midX - size.width / 2, y: body.midY - size.height / 2))
            // Drawn.
            return true
        }
        // The menu bar colors the plain one.
        image.isTemplate = tint == .plain
        // Ready.
        return image
    }
}

/// The menu bar item: the battery picture, and a menu with every device's battery (BAT-03).
@MainActor
final class BatteryMenuBar: NSObject, NSMenuDelegate {
    /// What to show.
    private let model: BatteryModel
    /// Reads the accessories' batteries.
    private let readDevices: @MainActor () async -> [DeviceBattery]
    /// Opens System Settings → Battery.
    private let openSettings: @MainActor () -> Void
    /// The item, while shown.
    private var item: NSStatusItem?
    /// The accessories, read whenever the menu opens.
    private var devices: [DeviceBattery] = []
    /// What's drawn now, so an unchanged picture isn't drawn again.
    private var drawn: (percent: Int, tint: BatteryIcon.Tint)?

    /// Creates the controller; nothing shows until `install()`.
    /// - Parameters:
    ///   - model: What to show.
    ///   - readDevices: Reads the accessories' batteries.
    ///   - openSettings: Opens System Settings → Battery.
    init(
        model: BatteryModel, readDevices: @escaping @MainActor () async -> [DeviceBattery],
        openSettings: @escaping @MainActor () -> Void
    ) {
        // Kept.
        self.model = model
        // Kept.
        self.readDevices = readDevices
        // Kept.
        self.openSettings = openSettings
    }

    /// Puts the item in the menu bar.
    func install() {
        // Once, and only with a battery.
        guard item == nil, model.battery != nil else { return }
        // As wide as the picture.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Remembered by name so the user's ⌘-drag position sticks.
        item.autosaveName = "BetterNotchOut.battery"
        // The menu, filled when it opens.
        let menu = NSMenu()
        // By us.
        menu.delegate = self
        // Nothing in it is checked by macOS.
        menu.autoenablesItems = false
        // Attached.
        item.menu = menu
        // Kept.
        self.item = item
        // Drawn.
        refresh()
        // For the first opening.
        loadDevices()
    }

    /// Takes the item out of the menu bar.
    func remove() {
        // If it's there.
        if let item { NSStatusBar.system.removeStatusItem(item) }
        // Forgotten.
        (item, drawn) = (nil, nil)
    }

    /// Draws the current level.
    func refresh() {
        // Only while shown.
        guard let button = item?.button, let battery = model.battery else { return }
        // Its color.
        let tint = BatteryIcon.tint(battery, isLowPower: model.isLowPower)
        // Nothing new.
        if let drawn, drawn == (battery.percent, tint) { return }
        // Drawn.
        button.image = BatteryIcon.image(percent: battery.percent, tint: tint)
        // For VoiceOver.
        button.setAccessibilityLabel(
            String(localized: "Battery, \(battery.percent)%, \(BatteryText.state(battery))", bundle: .module))
        // Remembered.
        drawn = (battery.percent, tint)
    }

    /// Fills the menu as it opens.
    /// - Parameter menu: The menu.
    func menuNeedsUpdate(_ menu: NSMenu) {
        // Fresh.
        menu.removeAllItems()
        // Each line.
        for line in Self.lines(battery: model.battery, devices: devices) {
            // A separator.
            guard let line else {
                // Between the Mac and the rest.
                menu.addItem(.separator())
                // On.
                continue
            }
            // A line to read.
            let item = NSMenuItem(title: line.title, action: nil, keyEquivalent: "")
            // With its picture.
            item.image = NSImage(systemSymbolName: line.symbol, accessibilityDescription: nil)
            // Not to click.
            item.isEnabled = false
            // Added.
            menu.addItem(item)
        }
        // Apart.
        menu.addItem(.separator())
        // macOS's own page.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Battery Settings…", bundle: .module)) { [openSettings] in
                // Opened.
                openSettings()
            })
        // Newer levels for the next opening; reading them can take a moment.
        loadDevices()
    }

    /// Reads the accessories.
    private func loadDevices() {
        // In the background.
        Task { @MainActor [weak self, readDevices] in
            // Read.
            let devices = await readDevices()
            // Kept.
            self?.devices = devices
        }
    }

    /// The menu's lines: the Mac with its details, then each accessory. Nil is a separator.
    /// - Parameters:
    ///   - battery: The Mac's battery.
    ///   - devices: The accessories.
    static func lines(battery: BatteryDetails?, devices: [DeviceBattery]) -> [(title: String, symbol: String)?] {
        // The lines.
        var lines: [(title: String, symbol: String)?] = []
        // The Mac.
        if let battery {
            // Its level and what it's doing.
            lines.append(
                (
                    String(
                        localized:
                            "This Mac: \(battery.percent)% – \(BatteryText.time(battery) ?? BatteryText.state(battery))",
                        bundle: .module), "laptopcomputer"
                ))
        }
        // A separator before the rest.
        if !lines.isEmpty, !devices.isEmpty { lines.append(nil) }
        // Each accessory.
        for device in devices { lines.append(("\(device.name): \(device.percent)%", device.kind.symbol)) }
        // All of them.
        return lines
    }
}
