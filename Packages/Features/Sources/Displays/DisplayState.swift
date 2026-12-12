// CoreGraphics provides display IDs.
import CoreGraphics
// Foundation provides rounding and text.
import Foundation
// SystemBridge provides what monitors can do.
import SystemBridge

/// What changes a display's brightness.
enum BrightnessMethod: Equatable, Sendable {
    /// macOS itself: built-in screens and Apple's monitors.
    case system
    /// The monitor, over its cable (DDC/CI).
    case monitor
    /// Nobody answers: the picture is darkened instead.
    case software
}

/// The inputs monitors have, by the numbers the standard gives them.
enum MonitorInput: Int, CaseIterable, Sendable {
    /// DisplayPort.
    case displayPort1 = 15
    /// The second one.
    case displayPort2 = 16
    /// HDMI.
    case hdmi1 = 17
    /// The second one.
    case hdmi2 = 18
    /// USB-C.
    case usbC = 27

    /// Its name, the same in every language.
    var name: String {
        // As printed beside the sockets.
        switch self {
        // DisplayPort.
        case .displayPort1: "DisplayPort 1"
        // DisplayPort.
        case .displayPort2: "DisplayPort 2"
        // HDMI.
        case .hdmi1: "HDMI 1"
        // HDMI.
        case .hdmi2: "HDMI 2"
        // USB-C.
        case .usbC: "USB-C"
        }
    }
}

/// The white points monitors offer, by the numbers the standard gives them (DISP-05).
enum ColorTemperature: Int, CaseIterable, Sendable {
    /// 5000 K, warm.
    case k5000 = 4
    /// 6500 K, daylight.
    case k6500 = 5
    /// 7500 K.
    case k7500 = 6
    /// 8200 K.
    case k8200 = 7
    /// 9300 K, cool.
    case k9300 = 8

    /// How it's written.
    var name: String {
        // In kelvin.
        switch self {
        // Warm.
        case .k5000: "5000 K"
        // Daylight.
        case .k6500: "6500 K"
        // Cooler.
        case .k7500: "7500 K"
        // Cooler.
        case .k8200: "8200 K"
        // Cool.
        case .k9300: "9300 K"
        }
    }
}

/// One display and everything that can be changed about it.
struct DisplayState: Equatable, Identifiable, Sendable {
    /// The darkest the picture gets when nobody but the Mac can darken it.
    static let softwareFloor = 0.15
    /// The darkest extra dimming gets.
    static let dimFloor = 0.2

    /// Its ID, as long as it's connected.
    let id: CGDirectDisplayID
    /// Its name.
    var name: String
    /// Whether it's the Mac's own screen.
    var isBuiltIn: Bool
    /// What changes its brightness.
    var method: BrightnessMethod
    /// Its brightness, 0…1.
    var brightness: Double
    /// How much darker than that the picture is made, 0…1.
    var dim = 0.0
    /// Its contrast, or nil when it doesn't say.
    var contrast: MonitorLevel?
    /// Its brightness in its own steps, for monitors.
    var brightnessSteps = 100
    /// The input it shows, or nil when it doesn't say.
    var input: Int?
    /// Its white point's number, or nil when it doesn't say.
    var colorPreset: Int?
    /// The refresh rates at this resolution.
    var rates: [Double] = []
    /// The current one.
    var rate: Double?

    /// What the picture is multiplied by: extra dimming, and brightness where nobody else does it.
    var pictureFactor: Double {
        // From 1 down to the floor.
        let dimmed = 1 - dim + dim * Self.dimFloor
        // Only when the picture stands in for the backlight.
        let light = method == .software ? Self.softwareFloor + brightness * (1 - Self.softwareFloor) : 1
        // Both.
        return dimmed * light
    }

    /// A refresh rate in words.
    /// - Parameter rate: The rate.
    static func text(for rate: Double) -> String {
        // "60 Hz", "59.94 Hz".
        "\(rate.formatted(.number.precision(.fractionLength(0...2)))) Hz"
    }
}

/// Where displays and their settings are read and changed.
struct DisplayHardware: Sendable {
    /// Built-in screens and Apple's monitors.
    var system: any DisplayBrightnessControlling = DisplayBrightnessBridge.shared
    /// Other monitors.
    var monitors: any MonitorControlling = MonitorControlBridge.shared
    /// The picture.
    var gamma: any GammaControlling = GammaBridge.shared
    /// The refresh rates.
    var modes: any DisplayModeControlling = DisplayModesBridge.shared

    /// Reads every display, off the main thread. Monitors take a moment to answer.
    /// - Parameters:
    ///   - names: The displays' names.
    ///   - known: What was known before; dimming and software brightness only live here.
    func read(names: [CGDirectDisplayID: String], known: [DisplayState]) async -> [DisplayState] {
        // What was known, by display.
        let known = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // The displays.
        var states: [DisplayState] = []
        // Each one in turn: monitors share one wire each, and two questions at once confuse them.
        for display in await modes.displays() {
            // As before, or new.
            let before = known[display.id]
            // Filled in below.
            var state = DisplayState(
                id: display.id, name: names[display.id] ?? "", isBuiltIn: display.isBuiltIn, method: .software,
                brightness: before?.method == .software ? before?.brightness ?? 1 : 1, dim: before?.dim ?? 0,
                rates: display.rates, rate: display.currentRate)
            // macOS can change it.
            if await system.canChange(display.id), let level = await system.brightness(of: display.id) {
                // By itself.
                (state.method, state.brightness) = (.system, Double(level))
            } else if !display.isBuiltIn, let level = await monitors.level(of: .brightness, on: display.id),
                level.maximum > 0
            {
                // The monitor answers.
                (state.method, state.brightness, state.brightnessSteps) = (.monitor, level.share, level.maximum)
                // What else it says.
                state.contrast = await monitors.level(of: .contrast, on: display.id)
                // The input; only the low byte counts.
                state.input = await monitors.level(of: .input, on: display.id).map { $0.current & 0xFF }
                // The white point.
                state.colorPreset = await monitors.level(of: .colorPreset, on: display.id)?.current
            }
            // Done.
            states.append(state)
        }
        // All of them.
        return states
    }

    /// Changes a display's brightness the way it can be changed.
    /// - Parameter state: The display as it should be.
    func applyBrightness(_ state: DisplayState) async {
        // By method.
        switch state.method {
        // macOS.
        case .system: await system.setBrightness(Float(state.brightness), of: state.id)
        // The monitor, in its own steps.
        case .monitor:
            // Sent.
            await monitors.set(
                Int((state.brightness * Double(state.brightnessSteps)).rounded()), for: .brightness, on: state.id)
        // The picture.
        case .software: await applyPicture(state)
        }
    }

    /// Darkens a display's picture, or puts it back.
    /// - Parameter state: The display as it should be.
    func applyPicture(_ state: DisplayState) async {
        // One factor for everything this feature does.
        await gamma.setFactor(state.pictureFactor, owner: DisplaysFeature.id.rawValue, of: state.id)
    }
}
