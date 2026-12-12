// NotchUI provides the island's notes.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the settings row.
import SwiftUI
// SystemBridge provides the helper.
import SystemBridge

/// The privileged helper as features and Settings share it: whether it's installed, what it says
/// it's doing, and the last problem.
///
/// Features that change charging, fans, Low Power Mode or the lid go through the one `shared`
/// controller, so installing the helper on one page shows on every other.
@MainActor
@Observable
public final class HelperController {
    /// The one the app shares.
    public static let shared = HelperController(helper: PrivilegedHelper.shared)

    /// Whether the helper is there.
    public private(set) var installation: HelperInstallation = .missing
    /// What it last said it's doing; nil when it isn't there or doesn't answer.
    public private(set) var status: HelperStatus?
    /// Whether macOS is asking for the password, or the script is running.
    public private(set) var isWorking = false
    /// Why the last installation or removal didn't happen, in words.
    public private(set) var problem: String?

    /// The helper.
    @ObservationIgnored private let helper: any PrivilegedHelping
    /// Who wants to hear that the helper let go of everything.
    @ObservationIgnored private var lossHandlers: [UUID: @MainActor () -> Void] = [:]
    /// Who wants to hear that the helper was installed.
    @ObservationIgnored private var installHandlers: [UUID: @MainActor () -> Void] = [:]
    /// Listens for losses, while anyone wants to hear.
    @ObservationIgnored private var lossTask: Task<Void, Never>?

    /// Creates a controller.
    /// - Parameter helper: The helper; tests pass a double.
    public init(helper: any PrivilegedHelping) {
        // Kept.
        self.helper = helper
    }

    /// Whether commands can be sent.
    public var isInstalled: Bool {
        // Only one made for this build listens to it.
        installation == .installed
    }

    /// Looks again: is it there, and what is it doing?
    public func refresh() async {
        // Where its files are.
        installation = await helper.installation()
        // Ask only one that listens.
        status = isInstalled ? await helper.status() : nil
        // One from an older app that still listens, but may not understand everything.
        if let version = status?.version, version != HelperIdentity.version {
            // To be replaced.
            (installation, status) = (.outdated, nil)
        }
    }

    /// Installs the helper, or updates it. macOS asks for an administrator's password.
    public func install() async {
        // With the prompt's reason.
        await change { [helper] in
            // The password prompt is macOS's own.
            try await helper.install(
                reason: String(
                    localized:
                        "BetterNotchOut wants to install its helper, which sets the charge limit, fans and Low Power Mode.",
                    bundle: .module))
        }
        // It didn't happen, or the prompt was closed.
        guard isInstalled, problem == nil else { return }
        // Everyone who waited for it.
        for handler in installHandlers.values { handler() }
    }

    /// Runs `handler` each time the helper was installed or updated, so settings made before can be
    /// sent to it.
    /// - Parameter handler: What to do then.
    /// - Returns: Cancel it to stop listening.
    public func onInstall(perform handler: @escaping @MainActor () -> Void) -> ChangeSubscription {
        // A key for this listener.
        let id = UUID()
        // Added.
        installHandlers[id] = handler
        // Cancelling removes it.
        return ChangeSubscription { [weak self] in self?.installHandlers[id] = nil }
    }

    /// Removes the helper and puts back everything it changed. macOS asks for the password.
    public func remove() async {
        // With the prompt's reason.
        await change { [helper] in
            // The password prompt is macOS's own.
            try await helper.remove(
                reason: String(
                    localized: "BetterNotchOut wants to remove its helper and undo everything it changed.",
                    bundle: .module))
        }
    }

    /// Sends a command and looks at the result.
    /// - Parameter command: The command.
    /// - Returns: Why it didn't work, or nil when it did.
    @discardableResult
    public func perform(_ command: HelperCommand) async -> HelperFailure? {
        // Why it failed, if it did.
        var failure: HelperFailure?
        // Ask.
        do {
            // Done when this returns.
            try await helper.perform(command)
        } catch let reason as HelperFailure {
            // The helper's own reason.
            failure = reason
        } catch {
            // Anything else means no answer.
            failure = .unreachable
        }
        // How things are now.
        await refresh()
        // The reason, or nil.
        return failure
    }

    /// Runs `handler` each time the helper went away while it held a fan or the lid.
    /// - Parameter handler: What to do then.
    /// - Returns: Cancel it to stop listening.
    public func onLoss(perform handler: @escaping @MainActor () -> Void) -> ChangeSubscription {
        // A key for this listener.
        let id = UUID()
        // Added.
        lossHandlers[id] = handler
        // Listen, if nobody did before.
        if lossTask == nil {
            // The helper's news.
            let losses = helper.losses()
            // Until cancelled.
            lossTask = Task { @MainActor [weak self] in
                // Each loss.
                for await _ in losses {
                    // Everyone who wants to hear.
                    for handler in (self?.lossHandlers ?? [:]).values { handler() }
                }
            }
        }
        // Cancelling removes it.
        return ChangeSubscription { [weak self] in
            // Gone.
            self?.lossHandlers[id] = nil
            // The last one out stops listening.
            if self?.lossHandlers.isEmpty == true {
                // Stopped.
                self?.lossTask?.cancel()
                // Forgotten.
                self?.lossTask = nil
            }
        }
    }

    /// Why a command didn't work, for people.
    /// - Parameter failure: The reason.
    public static func text(for failure: HelperFailure) -> String {
        // One sentence each.
        switch failure {
        // A bug, or an odd setting.
        case .outOfRange: String(localized: "That value isn't allowed.", bundle: .module)
        // No such hardware.
        case .unsupported: String(localized: "This Mac can't do that.", bundle: .module)
        // The hardware refused.
        case .refused: String(localized: "macOS didn't allow the change.", bundle: .module)
        // Not there.
        case .notInstalled: String(localized: "The helper isn't installed.", bundle: .module)
        // There, but silent.
        case .unreachable:
            String(localized: "The helper doesn't answer. Installing it again usually helps.", bundle: .module)
        }
    }

    /// Installs or removes, one at a time, and says what went wrong.
    /// - Parameter work: The installation or removal.
    private func change(_ work: @escaping @Sendable () async throws -> Void) async {
        // One prompt at a time.
        guard !isWorking else { return }
        // Busy.
        isWorking = true
        // A fresh start.
        problem = nil
        // Try.
        do {
            // Done when this returns.
            try await work()
        } catch is CancellationError {
            // The prompt was closed: nothing to say.
            problem = nil
        } catch let failure as HelperFailure {
            // The reason.
            problem = Self.text(for: failure)
        } catch {
            // Anything else.
            problem = error.localizedDescription
        }
        // Done.
        isWorking = false
        // How things are now.
        await refresh()
    }
}

extension FeatureSettingsContext {
    /// The row that installs, updates and removes the privileged helper, with what it's for.
    /// - Parameters:
    ///   - section: The group heading.
    ///   - controller: The helper; tests pass their own.
    public func helperRow(section: String, controller: HelperController = .shared) -> SettingsRow {
        // Findable by what people would look for.
        SettingsRow(
            id: "helper", title: String(localized: "Helper", bundle: .module), section: section,
            keywords: ["helper", "admin", "administrator", "password", "install", "remove", "uninstall"]
        ) {
            // State and buttons.
            HelperRow(controller: controller)
        }
    }
}

/// What a feature's tab shows while the helper isn't there: what's missing, and a button for it.
public struct HelperNotice: View {
    /// The helper.
    private let controller: HelperController

    /// Creates the notice.
    /// - Parameter controller: The helper.
    public init(controller: HelperController) {
        // Kept.
        self.controller = controller
    }

    /// The words and the button.
    public var body: some View {
        // Under each other.
        VStack(alignment: .leading, spacing: 8) {
            // Nothing to install.
            if controller.installation == .unavailable {
                // Why it never will.
                IslandNote(Text(HelperRow.unavailableText))
            } else {
                // Why nothing works yet.
                IslandNote(
                    Text(
                        "This needs the helper, a small program that runs as administrator. You can remove it in Settings at any time.",
                        bundle: .module))
                // Side by side.
                HStack(spacing: 8) {
                    // macOS asks for the password next.
                    Button(HelperRow.installTitle(for: controller.installation)) { Task { await controller.install() } }
                        // Compact.
                        .controlSize(.small).disabled(controller.isWorking)
                    // Waiting for the password.
                    if controller.isWorking { ProgressView().controlSize(.small) }
                }
            }
            // What went wrong.
            if let problem = controller.problem { IslandNote(Text(problem)) }
        }
    }
}

/// The helper's state, why it's needed, and its buttons.
struct HelperRow: View {
    /// The helper.
    let controller: HelperController
    /// Whether the removal is waiting for a yes.
    @State private var confirmsRemoval = false

    /// The state on the left, the buttons on the right.
    var body: some View {
        // Label and buttons.
        LabeledContent {
            // The buttons.
            HStack {
                // Waiting for the password.
                if controller.isWorking { ProgressView().controlSize(.small) }
                // Install or update, where this copy of the app carries a helper.
                if controller.installation == .missing || controller.installation == .outdated {
                    // macOS asks for the password next.
                    Button(Self.installTitle(for: controller.installation)) { Task { await controller.install() } }
                }
                // Remove.
                if controller.installation == .installed || controller.installation == .outdated {
                    // Asks first.
                    Button(String(localized: "Remove…", bundle: .module)) { confirmsRemoval = true }
                }
            }
            // One at a time.
            .disabled(controller.isWorking)
        } label: {
            // Its state.
            Text(stateText)
            // Why.
            if controller.installation == .unavailable {
                // It can't be had here.
                Text(Self.unavailableText)
            } else {
                // What it's for.
                Text(
                    "Charge limits, fan speeds, Low Power Mode and staying awake with the lid closed need a small helper that runs as administrator. It takes only those few commands, only from this app. Removing it puts everything back.",
                    bundle: .module)
            }
            // What went wrong.
            if let problem = controller.problem { Text(problem).foregroundStyle(.red) }
        }
        // Up to date whenever it's shown.
        .task { await controller.refresh() }
        // The question before removing.
        .confirmationDialog(
            Text("Remove the helper?", bundle: .module), isPresented: $confirmsRemoval
        ) {
            // Yes.
            Button(String(localized: "Remove", bundle: .module), role: .destructive) {
                // macOS asks for the password next.
                Task { await controller.remove() }
            }
        } message: {
            // What happens.
            Text(
                "Charging, fans and sleep go back to how macOS handles them. The features that need the helper stop working until you install it again.",
                bundle: .module)
        }
    }

    /// What a copy of the app without a helper says.
    static var unavailableText: String {
        // What doesn't work, and why.
        String(
            localized:
                "This copy of BetterNotchOut was built without its helper. It can't change fan speeds, Low Power Mode or staying awake with the lid closed, and sets only the charge limits macOS offers itself.",
            bundle: .module)
    }

    /// Install, or update one from another build.
    /// - Parameter installation: What's there.
    static func installTitle(for installation: HelperInstallation) -> String {
        // By state.
        installation == .outdated
            ? String(localized: "Update…", bundle: .module) : String(localized: "Install…", bundle: .module)
    }

    /// Whether it's there, in words.
    private var stateText: String {
        // By state.
        switch controller.installation {
        // Not there, and not to be had.
        case .unavailable: String(localized: "Helper not included", bundle: .module)
        // Not there.
        case .missing: String(localized: "Helper not installed", bundle: .module)
        // From another build.
        case .outdated: String(localized: "Helper needs an update", bundle: .module)
        // There; silent is worth saying.
        case .installed:
            controller.status == nil
                ? String(localized: "Helper installed, not answering", bundle: .module)
                : String(localized: "Helper installed", bundle: .module)
        }
    }
}
