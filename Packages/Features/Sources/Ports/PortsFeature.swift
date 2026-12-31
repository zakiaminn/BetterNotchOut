// AppKit provides opening a page in the browser.
import AppKit
// NotchKit provides the feature protocol, tabs and commands.
import NotchKit
// NotchUI provides the island's look and controls.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the tab's view.
import SwiftUI
// SystemBridge provides the listening ports.
import SystemBridge

/// The Ports feature's settings.
enum PortsSettings {
    /// Also list macOS's own services.
    static let showsSystem = SettingKey<Bool>("ports.showsSystem", default: false)
}

/// What the Ports tab shows.
@MainActor
@Observable
final class PortsModel {
    /// Who listens, by port.
    var listeners: [ListeningPort] = []
    /// Programs that were asked to stop.
    var stopping: Set<pid_t> = []
    /// Programs that were asked and kept going: the next click makes them stop.
    var stubborn: Set<pid_t> = []
    /// Whether the ports were read at all.
    var wasRead = false
}

/// The programs waiting for TCP connections on this Mac, with a button to stop each one (SYS-09).
/// It reads only while the tab is open.
@MainActor
final class PortsFeature: Feature {
    /// Stable key; also names its settings (`ports.*`).
    static let id: FeatureID = "ports"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Open Ports", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "See which programs listen on a network port, and stop them in one click.", bundle: .texts)
    }
    /// How long a program gets to stop by itself.
    static let patience: Duration = .seconds(3)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Lists and stops.
    private let reader: any ListeningPortReading
    /// How long a program gets to stop by itself; tests use less.
    private let patience: Duration
    /// What the tab shows.
    let model = PortsModel()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The Mac's programs.
        self.init(context: context, reader: ListeningPortsBridge())
    }

    /// Creates the feature with its reader (tests pass a double).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - reader: Lists and stops.
    ///   - patience: How long a program gets to stop by itself.
    init(context: FeatureContext, reader: any ListeningPortReading, patience: Duration = PortsFeature.patience) {
        // Kept.
        self.context = context
        // Kept.
        self.reader = reader
        // Kept.
        self.patience = patience
    }

    /// Adds the tab and the stop commands. Nothing is read until one is used.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: "ports", title: String(localized: "Ports", bundle: .texts), systemImage: "network", order: 76,
                preferredHeight: 200
            ) { [weak self, model] in
                // The list, read again while it's open.
                PortsTab(
                    model: model, onUpdate: { await self?.update() }, onOpen: { Self.open($0) },
                    onStop: { self?.stop($0) })
            })
        // Stop from the palette.
        context.addCommands { [weak self] in
            // Who listens now.
            await self?.update()
            // One each.
            return (self?.model.listeners ?? []).map { listener in
                // Stops it.
                IslandCommand(
                    id: "ports.stop.\(listener.id)",
                    title: String(localized: "Stop \(listener.name) on port \(String(listener.port))", bundle: .texts),
                    systemImage: "network.slash", keywords: ["port", "kill", "listener", "server"]
                ) { self?.stop(listener) }
            }
        }
        // Note the start.
        context.logger.info("ports started")
    }

    /// Removes the tab and the commands.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("ports stopped")
    }

    /// Reads who listens.
    func update() async {
        // Off the main thread.
        let all = await reader.listeners()
        // Without macOS's own, unless asked.
        let shown = context.settings[PortsSettings.showsSystem] ? all : all.filter { !Self.isSystem($0) }
        // Only real changes reach the view.
        if model.listeners != shown { model.listeners = shown }
        // Who's still there.
        let alive = Set(all.map(\.processID))
        // Forget the ones that stopped.
        model.stopping.formIntersection(alive)
        // Here too.
        model.stubborn.formIntersection(alive)
        // Read once.
        model.wasRead = true
    }

    /// Asks a program to stop; one that was asked before and kept going is made to.
    /// - Parameter listener: The program and its port.
    func stop(_ listener: ListeningPort) {
        // Whose turn it is.
        let id = listener.processID
        // It ignored the first request.
        let force = model.stubborn.contains(id)
        // Asked just now.
        guard force || !model.stopping.contains(id) else { return }
        // Waiting.
        model.stopping.insert(id)
        // In the background.
        context.resources.task { [weak self, reader, patience] in
            // Asked, or made.
            let asked = await reader.stop(listener, force: force)
            // Time to finish what it's doing.
            if asked { try? await Task.sleep(for: patience) }
            // How it is now.
            await self?.update()
            // Gone.
            guard self?.model.stopping.contains(id) == true else { return }
            // Still there: the button now makes it.
            self?.model.stopping.remove(id)
            // Remembered.
            self?.model.stubborn.insert(id)
        }
    }

    /// Whether a program is part of macOS.
    /// - Parameter listener: The program.
    static func isSystem(_ listener: ListeningPort) -> Bool {
        // Where macOS keeps its services. Tools people start themselves (ssh, ruby) live elsewhere.
        ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/"].contains {
            // Runs from there.
            listener.path.hasPrefix($0)
        }
    }

    /// Opens what a port serves in the browser.
    /// - Parameter listener: The port.
    static func open(_ listener: ListeningPort) {
        // On this Mac.
        guard let url = URL(string: "http://localhost:\(listener.port)") else { return }
        // In the user's browser.
        NSWorkspace.shared.open(url)
    }

    /// The page: the switch and macOS's own services.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "network",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // macOS's own.
                SettingsRow(
                    id: "showsSystem", title: String(localized: "Show macOS services", bundle: .texts),
                    section: String(localized: "Options", bundle: .texts),
                    keywords: ["system", "services", "daemons"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: PortsSettings.showsSystem,
                        title: String(localized: "Show macOS services", bundle: .texts),
                        detail: String(
                            localized:
                                "Lists AirPlay, sharing and other parts of macOS too. Programs of other users are never listed.",
                            bundle: .texts))
                },
            ])
    }
}

/// The Ports tab: a row per port with its program and a stop button.
struct PortsTab: View {
    /// The ports.
    let model: PortsModel
    /// Reads them again.
    let onUpdate: @MainActor () async -> Void
    /// Opens one in the browser.
    let onOpen: @MainActor (ListeningPort) -> Void
    /// Stops one's program.
    let onStop: @MainActor (ListeningPort) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The list, or a note when nothing listens.
    var body: some View {
        // One or the other.
        Group {
            // Nothing to show.
            if model.listeners.isEmpty, model.wasRead {
                // Say so.
                IslandNote(Text("No program of yours is listening on a port.", bundle: .texts))
            } else {
                // Any number of them.
                ScrollView {
                    // Under each other.
                    VStack(spacing: 5) {
                        // Each port.
                        ForEach(model.listeners) { row($0) }
                    }
                }
            }
        }
        // As every tab.
        .islandTabLayout()
        // Live while it's open.
        .whileVisible(every: .seconds(2)) { await onUpdate() }
    }

    /// One port's row.
    /// - Parameter listener: The port.
    private func row(_ listener: ListeningPort) -> some View {
        // Port, program, reach, stop.
        HStack(spacing: 8) {
            // The port opens what it serves.
            Button {
                // In the browser.
                onOpen(listener)
            } label: {
                // Without a thousands separator.
                Text(verbatim: ":\(listener.port)").monospacedDigit().frame(width: 52, alignment: .leading)
            }
            // Bare.
            .buttonStyle(.plain)
            // What a click does.
            .help(Text("Open in the browser", bundle: .texts))
            // The program.
            Text(listener.name).lineLimit(1)
            // Its number, to tell two apart.
            Text(verbatim: "\(listener.processID)").foregroundStyle(theme.secondary).monospacedDigit()
            // Reachable from other devices.
            if listener.isExposed {
                // A globe.
                Image(systemName: "globe").foregroundStyle(theme.secondary)
                    // What it means.
                    .help(Text("Other devices on your network can reach it", bundle: .texts))
                    // For VoiceOver.
                    .accessibilityLabel(Text("Reachable from your network", bundle: .texts))
            }
            // Apart.
            Spacer(minLength: 4)
            // Stops the program.
            Button(title(for: listener)) { onStop(listener) }
                // A pill.
                .buttonStyle(IslandPillButtonStyle())
                // Once at a time.
                .disabled(model.stopping.contains(listener.processID))
        }
        // Small.
        .font(theme.font(.caption))
        // The island's text color.
        .foregroundStyle(theme.primary)
    }

    /// What the stop button says.
    /// - Parameter listener: The port.
    private func title(for listener: ListeningPort) -> String {
        // Asked a moment ago.
        if model.stopping.contains(listener.processID) { return String(localized: "Stopping…", bundle: .texts) }
        // It ignored the first request.
        return model.stubborn.contains(listener.processID)
            ? String(localized: "Force Stop", bundle: .texts) : String(localized: "Stop", bundle: .texts)
    }
}
