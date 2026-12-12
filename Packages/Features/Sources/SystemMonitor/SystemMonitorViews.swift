// AppKit provides program icons.
import AppKit
// NotchKit provides card sizes and reading texts.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the memory reading.
import SystemBridge

/// The System tab: processor, graphics, memory, network and temperatures beside the busiest
/// programs (SYS-01, SYS-03, SYS-04).
struct SystemMonitorTab: View {
    /// The readings.
    let model: SystemMonitorModel
    /// The settings.
    let settings: SettingsStore
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The numbers beside the programs.
    var body: some View {
        // Side by side.
        HStack(alignment: .top, spacing: 16) {
            // The numbers.
            SystemNumbers(model: model, span: nil)
                // Half each.
                .frame(maxWidth: .infinity)
            // The programs.
            processes
                // Half each.
                .frame(maxWidth: .infinity)
        }
        // As every tab.
        .islandTabLayout()
        // Only while open.
        .whileVisible(every: .seconds(settings[SystemMonitorSettings.interval])) { await model.update() }
    }

    /// The busiest programs and what they're sorted by.
    private var processes: some View {
        // Whether energy counts.
        let byEnergy = settings[SystemMonitorSettings.sortsByEnergy]
        // Under each other.
        return VStack(alignment: .leading, spacing: 5) {
            // What they're sorted by.
            Picker(selection: settings.binding(SystemMonitorSettings.sortsByEnergy)) {
                // Processor use.
                Text("CPU", bundle: .module).tag(false)
                // Power.
                Text("Energy", bundle: .module).tag(true)
            } label: {
                // For VoiceOver.
                Text("Sort by", bundle: .module)
            }
            // Two halves of one control.
            .pickerStyle(.segmented)
            // It says enough by itself.
            .labelsHidden()
            // Each program.
            ForEach(model.reading?.top(6, byEnergy: byEnergy) ?? []) { process in
                // Icon, name, amount.
                HStack(spacing: 6) {
                    // Its icon.
                    Image(nsImage: Self.icon(for: process)).resizable().frame(width: 14, height: 14)
                    // Its name.
                    Text(process.name).lineLimit(1)
                    // Apart.
                    Spacer(minLength: 4)
                    // What it uses.
                    Text(Self.amount(process, byEnergy: byEnergy)).monospacedDigit().foregroundStyle(theme.secondary)
                }
                // Read as one line.
                .accessibilityElement(children: .combine)
            }
        }
        // Small.
        .font(theme.font(.caption))
        // The island's text color.
        .foregroundStyle(theme.primary)
    }

    /// A program's use as text.
    /// - Parameters:
    ///   - process: The program.
    ///   - byEnergy: Whether energy is what's shown.
    static func amount(_ process: TopProcess, byEnergy: Bool) -> String {
        // Power, where the Mac counts it.
        byEnergy && process.watts > 0
            ? Measurement(value: process.watts, unit: UnitPower.watts)
                .formatted(
                    .measurement(
                        width: .abbreviated, usage: .asProvided,
                        numberFormatStyle: .number.precision(.fractionLength(1))))
            : ReadingText.percent(process.load)
    }

    /// A program's icon: its app's, or the general one for tools.
    /// - Parameter process: The program.
    static func icon(for process: TopProcess) -> NSImage {
        // The app's own, else whatever its file shows.
        NSRunningApplication(processIdentifier: process.id)?.icon ?? NSWorkspace.shared.icon(for: .unixExecutable)
    }
}

/// The Home card: the same numbers without the programs.
struct SystemMonitorCard: View {
    /// The readings.
    let model: SystemMonitorModel
    /// The settings.
    let settings: SettingsStore
    /// The card's size.
    let span: HomeCardSpan

    /// The numbers.
    var body: some View {
        // As many as fit.
        SystemNumbers(model: model, span: span)
            // Only while open.
            .whileVisible(every: .seconds(settings[SystemMonitorSettings.interval])) { await model.update() }
    }
}

/// Processor, graphics, memory, network and temperatures.
struct SystemNumbers: View {
    /// The readings.
    let model: SystemMonitorModel
    /// The card's size, or nil in the tab, where everything fits.
    let span: HomeCardSpan?

    /// Whether to draw the little charts.
    private var showsCharts: Bool { span.map { $0.rows > 2 } ?? true }
    /// Whether there's only room for short values.
    private var isNarrow: Bool { span?.columns == 1 }
    /// Whether there's only room for the first three numbers.
    private var isLow: Bool { span?.rows == 1 }

    /// A row per number.
    var body: some View {
        // Until the first reading.
        if let reading = model.reading {
            // Under each other.
            VStack(alignment: .leading, spacing: isLow ? 3 : 4) {
                // The processor.
                IslandValueRow(
                    String(localized: "CPU", bundle: .module), value: ReadingText.percent(reading.processor))
                // Its chart.
                if showsCharts { chart(model.processorHistory) }
                // The graphics, where the Mac says.
                if let graphics = reading.graphics {
                    // How busy.
                    IslandValueRow(String(localized: "GPU", bundle: .module), value: ReadingText.percent(graphics))
                    // Its chart.
                    if showsCharts { chart(model.graphicsHistory) }
                }
                // The memory.
                if let memory = reading.memory {
                    // Used of all, or just how full.
                    IslandValueRow(
                        String(localized: "Memory", bundle: .module),
                        value: isNarrow ? ReadingText.percent(memory.usedShare) : Self.text(for: memory))
                    // How full.
                    if !isLow { IslandMeter(level: memory.usedShare) }
                }
                // The rest needs a second row of card height.
                if !isLow {
                    // The network.
                    network(reading)
                    // The temperatures, or only the first one that answers.
                    if let text = Self.text(for: reading.temperatures, limit: isNarrow ? 1 : 3) {
                        // The chip, battery and storage.
                        IslandValueRow(String(localized: "Temperature", bundle: .module), value: text)
                    }
                }
            }
        } else {
            // A moment.
            ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        }
    }

    /// The network, in one line or a line per direction.
    /// - Parameter reading: The readings.
    @ViewBuilder
    private func network(_ reading: SystemReading) -> some View {
        // What comes in.
        let download = ReadingText.speed(reading.download)
        // What goes out.
        let upload = ReadingText.speed(reading.upload)
        // Both don't fit beside their name.
        if isNarrow {
            // In.
            IslandValueRow(String(localized: "Download", bundle: .module), value: download)
            // Out.
            IslandValueRow(String(localized: "Upload", bundle: .module), value: upload)
        } else {
            // Together.
            IslandValueRow(String(localized: "Network", bundle: .module), value: "↓ \(download)  ↑ \(upload)")
        }
    }

    /// A little chart.
    /// - Parameter values: The readings.
    private func chart(_ values: [Double]) -> some View {
        // As many as the model keeps.
        IslandSparkline(values, capacity: SystemMonitorModel.historyLength).frame(height: 18)
    }

    /// Memory as text: "9.4 of 16 GB", with what went to disk.
    /// - Parameter memory: The memory.
    static func text(for memory: MemoryUsage) -> String {
        // Used and all of it.
        let used = String(
            localized: "\(ReadingText.memory(memory.used)) of \(ReadingText.memory(memory.total))", bundle: .module)
        // What didn't fit.
        return memory.swap == 0
            ? used : String(localized: "\(used), \(ReadingText.memory(memory.swap)) swapped", bundle: .module)
    }

    /// The temperatures as text, or nil when no sensor answers.
    /// - Parameters:
    ///   - temperatures: The temperatures.
    ///   - limit: How many to name.
    static func text(for temperatures: TemperatureSummary, limit: Int = 3) -> String? {
        // Each part that has a sensor.
        let parts = [
            temperatures.chip.map { String(localized: "Chip \(ReadingText.temperature($0))", bundle: .module) },
            temperatures.battery.map { String(localized: "Battery \(ReadingText.temperature($0))", bundle: .module) },
            temperatures.storage.map { String(localized: "SSD \(ReadingText.temperature($0))", bundle: .module) },
        ].compactMap { $0 }
        // One line, or nothing.
        return parts.isEmpty ? nil : parts.prefix(limit).joined(separator: " · ")
    }
}
