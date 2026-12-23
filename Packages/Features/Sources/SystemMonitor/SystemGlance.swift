// NotchKit provides what widgets can show.
import NotchKit

extension SystemMonitorModel {
    /// How busy the Mac is, for the desktop widgets and the pet; nil until there's a reading.
    func glance() -> SystemGlance? {
        // The newest reading.
        guard let reading else { return nil }
        // The processor is always there.
        var meters = [
            SystemGlance.Meter(
                name: String(localized: "CPU", bundle: .module), systemImage: "cpu", level: reading.processor,
                text: ReadingText.percent(reading.processor))
        ]
        // The graphics processor, where it tells.
        if let graphics = reading.graphics {
            // Added.
            meters.append(
                SystemGlance.Meter(
                    name: String(localized: "GPU", bundle: .module), systemImage: "square.stack.3d.up", level: graphics,
                    text: ReadingText.percent(graphics)))
        }
        // The memory.
        if let memory = reading.memory {
            // Added.
            meters.append(
                SystemGlance.Meter(
                    name: String(localized: "Memory", bundle: .module), systemImage: "memorychip",
                    level: memory.usedShare, text: ReadingText.percent(memory.usedShare)))
        }
        // The chip's temperature, up to the point where it slows itself down.
        if let chip = reading.temperatures.chip {
            // Added.
            meters.append(
                SystemGlance.Meter(
                    name: String(localized: "Chip", bundle: .module), systemImage: "thermometer.medium",
                    level: min(max(chip / 105, 0), 1), text: ReadingText.temperature(chip)))
        }
        // All of them.
        return SystemGlance(meters: meters, processor: reading.processor)
    }
}
