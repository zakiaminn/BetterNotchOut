// Foundation provides string trimming.
import Foundation
// NotchKit provides settings and permissions.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// Where sending stands.
enum QuickMessagePhase: Equatable, Sendable {
    /// Writing.
    case composing
    /// Waiting for the user to confirm.
    case confirming
    /// The script is running.
    case sending
    /// The last message went to Messages.
    case sent
    /// The last send failed; the message says why.
    case failed(String)
}

/// Where looking up a typed name stands.
enum ContactLookup: Equatable, Sendable {
    /// Nothing to look up (a number, an address, or nothing typed).
    case idle
    /// Contacts access isn't allowed.
    case needsAccess
    /// Searching.
    case searching
    /// Searched; `matches` holds what was found (maybe nothing).
    case done
    /// The search failed.
    case failed(String)
}

/// A contact's handle the user picked.
struct ChosenRecipient: Equatable, Sendable {
    /// The contact's name.
    let name: String
    /// The number or address.
    let handle: ContactHandle
}

/// The quick message being written: who it goes to, the text, the service, and the confirm-then-send
/// flow (HOME-11). Nothing is sent without the user confirming in the tab.
@MainActor
@Observable
final class QuickMessageModel {
    /// What's typed in the "To" field.
    var recipientText = "" {
        // A new recipient.
        didSet {
            // Only real changes count.
            guard recipientText != oldValue else { return }
            // A picked contact no longer applies.
            chosen = nil
            // Nor do old results.
            matches = []
            // Nor an old lookup state.
            lookup = .idle
            // Back to writing.
            resetPhase()
            // Let the feature schedule a lookup a moment after typing stops.
            onRecipientChange?()
        }
    }
    /// The message.
    var message = "" {
        // Typing again.
        didSet {
            // Only real changes count.
            guard message != oldValue else { return }
            // Back to writing.
            resetPhase()
        }
    }
    /// iMessage or SMS.
    var service: MessageService {
        // A different service.
        didSet {
            // Back to writing.
            resetPhase()
        }
    }
    /// Contacts found for a typed name, best first.
    private(set) var matches: [ContactCard] = []
    /// The contact handle picked from `matches`, if any.
    private(set) var chosen: ChosenRecipient?
    /// Where looking up a name stands.
    private(set) var lookup: ContactLookup = .idle
    /// Where sending stands.
    private(set) var phase: QuickMessagePhase = .composing
    /// Whether the "Allow" button has asked macOS for Contacts since the feature started.
    private(set) var hasAskedForAccess = false

    /// Permission states and requests.
    @ObservationIgnored private let permissions: PermissionsCenter
    /// Finds contacts by name.
    @ObservationIgnored private let finder: any ContactFinding
    /// Runs the Messages script.
    @ObservationIgnored private let runner: any AppleScriptRunning
    /// Runs after the "To" text changes, so the feature can look the name up a moment later.
    @ObservationIgnored var onRecipientChange: (@MainActor () -> Void)?

    /// Creates the model.
    /// - Parameters:
    ///   - service: The service to start on.
    ///   - permissions: Permission states and requests.
    ///   - finder: Finds contacts by name.
    ///   - runner: Runs the Messages script.
    init(
        service: MessageService, permissions: PermissionsCenter, finder: any ContactFinding,
        runner: any AppleScriptRunning
    ) {
        // The starting service.
        self.service = service
        // Keep the permissions.
        self.permissions = permissions
        // Keep the finder.
        self.finder = finder
        // Keep the runner.
        self.runner = runner
    }

    /// What the "To" field reads as.
    var parsedRecipient: Recipient? {
        // Parse it.
        Recipient.parse(recipientText)
    }

    /// The number or address the message would go to: the picked contact's, or the typed one.
    var handle: String? {
        // A picked contact wins.
        if let chosen {
            // Phone numbers lose their punctuation; addresses stay as they are.
            return chosen.handle.isPhone
                ? Recipient.normalizedPhone(chosen.handle.value) ?? chosen.handle.value : chosen.handle.value
        }
        // Otherwise the typed number or address.
        return parsedRecipient?.handle
    }

    /// Who it goes to, for the confirmation: "Anna Smith (+15550109999)" or just the handle.
    var recipientDescription: String {
        // Nothing to describe yet.
        guard let handle else { return "" }
        // A contact's name with the handle.
        if let chosen { return "\(chosen.name) (\(handle))" }
        // The typed handle.
        return handle
    }

    /// Why the message can't go as set up, or nil when it can.
    var problem: String? {
        // Only SMS has a restriction.
        guard service == .sms else { return nil }
        // Whether the recipient is an email address.
        let isEmail: Bool
        // A picked contact's address.
        if let chosen {
            // Not a phone number.
            isEmail = !chosen.handle.isPhone
        } else if case .email = parsedRecipient {
            // A typed address.
            isEmail = true
        } else {
            // A number, a name or nothing.
            isEmail = false
        }
        // SMS needs a phone number.
        return isEmail ? String(localized: "Text messages need a phone number.", bundle: .module) : nil
    }

    /// Whether Send can be pressed: a recipient, some text, no problem, nothing in flight.
    var canSend: Bool {
        // All four.
        handle != nil && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && problem == nil
            && phase != .sending
    }

    /// Looks a typed name up in Contacts, or asks for access first.
    func lookUp() async {
        // Only names are looked up, and only until one is picked.
        guard case .name(let name) = parsedRecipient, chosen == nil else { return }
        // The state may be unchecked; checking only reads it, it never prompts.
        if permissions.state(of: .contacts) != .granted { await permissions.refresh() }
        // Without access, offer the button.
        guard permissions.state(of: .contacts) == .granted else {
            // Ask.
            lookup = .needsAccess
            // Done.
            return
        }
        // Searching.
        lookup = .searching
        // Search off the main thread.
        do {
            // The address book's matches, best first.
            let found = ContactMatching.rank(try await finder.contacts(matching: name), for: name)
            // The text changed while searching: these results are stale.
            guard parsedRecipient == .name(name) else { return }
            // Keep them.
            matches = found
            // Done.
            lookup = .done
        } catch {
            // Say why.
            lookup = .failed(error.localizedDescription)
        }
    }

    /// Picks one of a contact's numbers or addresses.
    /// - Parameters:
    ///   - card: The contact.
    ///   - handle: The number or address.
    func choose(_ card: ContactCard, handle: ContactHandle) {
        // Remember the pick.
        chosen = ChosenRecipient(name: card.name, handle: handle)
        // Phone numbers can go either way; an address can only go by iMessage.
        if !handle.isPhone { service = .iMessage }
        // Back to writing.
        resetPhase()
    }

    /// Asks macOS for Contacts access, then looks the name up again.
    func requestContactsAccess() async {
        // From now on a refusal sends the user to System Settings instead.
        hasAskedForAccess = true
        // macOS's own prompt (only shown if the user hasn't answered before).
        await permissions.request(.contacts)
        // Try again.
        await lookUp()
    }

    /// Whether macOS still says no after asking, so the button should open System Settings.
    var accessWasDenied: Bool {
        // Asked here, and still not allowed.
        hasAskedForAccess && permissions.state(of: .contacts) != .granted
    }

    /// Opens Privacy & Security → Contacts.
    func openPrivacySettings() {
        // Deep link.
        permissions.openSystemSettings(for: .contacts)
    }

    /// Shows the confirmation; nothing is sent yet.
    func askToSend() {
        // Only when everything is in place.
        guard canSend else { return }
        // Ask.
        phase = .confirming
    }

    /// Backs out of the confirmation.
    func cancelSend() {
        // Only from the confirmation.
        guard phase == .confirming else { return }
        // Back to writing.
        phase = .composing
    }

    /// The script that would send the message now, or nil when it can't go.
    func script() -> String? {
        // A recipient and something to say.
        guard let handle, canSend else { return nil }
        // Build it.
        return MessagesScript.make(text: message, handle: handle, service: service)
    }

    /// Sends the message after the user confirmed; runs the script off the main thread. The first
    /// time, macOS asks the user to let BetterNotchOut control Messages.
    func confirmSend() async {
        // Only after confirming.
        guard phase == .confirming, let script = script() else { return }
        // Sending.
        phase = .sending
        // Run it.
        do {
            // Off the main thread.
            try await runner.run(script)
            // Clear the text for the next one, keeping the recipient.
            message = ""
            // Say so.
            phase = .sent
        } catch {
            // Keep everything and say why.
            phase = .failed(error.localizedDescription)
        }
    }

    /// Drops a finished or failed state when the user changes something.
    private func resetPhase() {
        // A send in flight keeps its state.
        guard phase != .sending else { return }
        // Back to writing.
        phase = .composing
    }
}
