// EventKit provides the calendars and reminders authorization status.
import EventKit
// os provides OSAllocatedUnfairLock.
import os

/// Whether the app may read calendars and reminders, right even just after the user answers macOS's
/// prompt.
///
/// `EKEventStore.authorizationStatus(for:)` can keep saying "never asked" until the app restarts,
/// even after the user allowed access (seen on macOS 26.3). Asking again doesn't have that problem:
/// once there's an answer, macOS returns it without showing the prompt. So after this run has asked,
/// a "never asked" status is checked by asking again, at most once every few seconds: one refresh
/// checks several times, and asking could itself announce a change that starts another refresh.
public final class EventKitAccess: Sendable {
    /// The one everything uses, so a grant asked for in one place is seen everywhere.
    public static let shared = EventKitAccess()

    /// The user's answer about events or reminders.
    private struct Answer {
        /// Whether they allowed full access.
        let isAllowed: Bool
        /// When macOS gave it.
        let date: ContinuousClock.Instant
    }

    /// Reads macOS's own status; replaced in tests.
    private let readStatus: @Sendable (EKEntityType) -> EKAuthorizationStatus
    /// Asks for full access: true or false is the user's answer, nil means asking failed. Replaced in tests.
    private let ask: @Sendable (EKEntityType) async -> Bool?
    /// How long an answer is used before asking macOS again.
    private let maxAge: Duration
    /// The latest answers, for what this run has asked about.
    private let answers = OSAllocatedUnfairLock(initialState: [EKEntityType: Answer]())

    /// Creates the checker.
    /// - Parameters:
    ///   - readStatus: Reads the status; EventKit's by default.
    ///   - ask: Asks for full access; EventKit's prompt by default.
    ///   - maxAge: How long an answer is used before asking again.
    init(
        readStatus: @escaping @Sendable (EKEntityType) -> EKAuthorizationStatus = {
            // EventKit's status; this never prompts.
            EKEventStore.authorizationStatus(for: $0)
        },
        ask: @escaping @Sendable (EKEntityType) async -> Bool? = { await EventKitAccess.askMacOS(for: $0) },
        maxAge: Duration = .seconds(5)
    ) {
        // Keep the reader.
        self.readStatus = readStatus
        // Keep the question.
        self.ask = ask
        // Keep the limit.
        self.maxAge = maxAge
    }

    /// The current status. Never shows a prompt the user hasn't already answered.
    /// - Parameter entity: Events or reminders.
    /// - Returns: The status, corrected when macOS's own is out of date.
    public func status(for entity: EKEntityType) async -> EKAuthorizationStatus {
        // What macOS says.
        let reported = readStatus(entity)
        // Any real answer is right, and without having asked "never asked" is right too.
        guard reported == .notDetermined, var answer = answers.withLock({ $0[entity] }) else { return reported }
        // An old answer may have changed in System Settings: get the current one, without a prompt.
        if answer.date.duration(to: .now) >= maxAge, let latest = await question(entity) { answer = latest }
        // Refused covers add-only too, which can't read either.
        return answer.isAllowed ? .fullAccess : .denied
    }

    /// Shows macOS's prompt, or does nothing visible when the user already answered it.
    /// - Parameter entity: Events or reminders.
    public func request(_ entity: EKEntityType) async {
        // Ask; the answer is remembered for the next checks.
        _ = await question(entity)
    }

    /// Asks macOS and remembers the answer.
    /// - Parameter entity: Events or reminders.
    /// - Returns: The answer, or nil when asking failed (which isn't one, so nothing is remembered).
    private func question(_ entity: EKEntityType) async -> Answer? {
        // Wait for it.
        guard let isAllowed = await ask(entity) else { return nil }
        // Given now.
        let answer = Answer(isAllowed: isAllowed, date: .now)
        // Remember it.
        answers.withLock { $0[entity] = answer }
        // Hand it back.
        return answer
    }

    /// Asks EventKit for full access.
    /// - Parameter entity: Events or reminders.
    /// - Returns: The user's answer, or nil when asking failed.
    private static func askMacOS(for entity: EKEntityType) async -> Bool? {
        // A throwaway store is enough to ask.
        let store = EKEventStore()
        // Each kind has its own question.
        switch entity {
        // Calendars.
        case .event: return try? await store.requestFullAccessToEvents()
        // Reminders.
        case .reminder: return try? await store.requestFullAccessToReminders()
        // A kind this app doesn't use.
        @unknown default: return nil
        }
    }
}
