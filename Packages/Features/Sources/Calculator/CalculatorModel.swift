// AppKit provides NSPasteboard.
import AppKit
// NotchKit provides the settings store.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// The calculator tab's state: the field, its live result and the history (HOME-08).
@MainActor
@Observable
final class CalculatorModel {
    /// What's in the field.
    var input = "" {
        // Editing clears the error from the last Return.
        didSet { if input != oldValue { submitError = nil } }
    }
    /// The saved results, newest first.
    private(set) var history: [CalculatorHistoryEntry] = []
    /// Why the last Return didn't add anything, shown until the field changes.
    private(set) var submitError: CalculatorError?

    /// Where the angle unit, decimals and history live.
    @ObservationIgnored let settings: SettingsStore
    /// Puts text on the clipboard; tests swap it for a recorder.
    @ObservationIgnored var copyText: @MainActor (String) -> Void = { text in
        // Replace what's on the general pasteboard.
        NSPasteboard.general.clearContents()
        // As plain text.
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Creates the model.
    /// - Parameter settings: Where the calculator's settings live.
    init(settings: SettingsStore) {
        // Keep the store.
        self.settings = settings
    }

    /// The value of `ans`: the newest result, if any.
    var previousResult: Double? {
        // The top of the history.
        history.first?.result
    }

    /// The field worked out as it stands; nil while it's empty.
    var preview: Result<Double, CalculatorError>? {
        // Nothing typed, nothing to show.
        guard !input.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        // Work it out with the current settings.
        do {
            // The value.
            return .success(
                try CalculatorEvaluator.evaluate(
                    input, angleUnit: settings[CalculatorSettings.angleUnit], previousResult: previousResult))
        } catch {
            // Why not.
            return .failure(error)
        }
    }

    /// The live result as text, or nil while there's none.
    var previewText: String? {
        // Only successful results show while typing; half-typed sums stay quiet.
        guard case .success(let value) = preview else { return nil }
        // Rounded and grouped.
        return format(value)
    }

    /// A result rounded and grouped for reading.
    /// - Parameter value: The result.
    func format(_ value: Double) -> String {
        // With the chosen number of decimals.
        CalculatorFormat.display(value, places: settings[CalculatorSettings.decimalPlaces])
    }

    /// Reloads the history from settings (at start, and after Settings clears it).
    func reloadHistory() {
        // Decode the stored JSON.
        let stored = CalculatorHistory.decode(settings[CalculatorSettings.history])
        // Only write real changes, so views don't redraw for nothing.
        if stored != history { history = stored }
    }

    /// Return: adds the field's result to the history and empties the field, or explains why not.
    func submit() {
        // Work it out.
        switch preview {
        // Nothing typed: nothing to do.
        case nil:
            // Done.
            return
        // A result.
        case .success(let value):
            // Trimmed, so stray spaces don't make near-duplicates.
            let expression = input.trimmingCharacters(in: .whitespaces)
            // Add it at the top.
            history = CalculatorHistory.adding(
                CalculatorHistoryEntry(expression: expression, result: value), to: history)
            // Save it.
            saveHistory()
            // Ready for the next sum.
            input = ""
        // A problem.
        case .failure(let error):
            // Show it until the field changes.
            submitError = error
        }
    }

    /// Puts an entry's sum back in the field to edit or work out again.
    /// - Parameter entry: The history entry.
    func reuse(_ entry: CalculatorHistoryEntry) {
        // Its expression.
        input = entry.expression
    }

    /// Puts an entry's result in the field, to carry on from it.
    /// - Parameter entry: The history entry.
    func useResult(_ entry: CalculatorHistoryEntry) {
        // Its result, in a form the parser reads.
        input = CalculatorFormat.plain(entry.result, places: settings[CalculatorSettings.decimalPlaces])
    }

    /// The text the copy button copies: the live result, or else the newest saved result.
    var copyableResult: String? {
        // The live result first.
        if case .success(let value) = preview {
            // Plain, so it pastes into other apps as a number.
            return CalculatorFormat.plain(value, places: settings[CalculatorSettings.decimalPlaces])
        }
        // An empty field copies the newest result.
        if input.trimmingCharacters(in: .whitespaces).isEmpty, let previousResult {
            // Plain as well.
            return CalculatorFormat.plain(previousResult, places: settings[CalculatorSettings.decimalPlaces])
        }
        // Nothing to copy.
        return nil
    }

    /// Copies the live or newest result.
    func copyResult() {
        // Only when there is one.
        guard let text = copyableResult else { return }
        // Onto the clipboard.
        copyText(text)
    }

    /// Copies one entry's result.
    /// - Parameter entry: The history entry.
    func copy(_ entry: CalculatorHistoryEntry) {
        // Plain, with the chosen decimals.
        copyText(CalculatorFormat.plain(entry.result, places: settings[CalculatorSettings.decimalPlaces]))
    }

    /// Empties the history (and so `ans`).
    func clearHistory() {
        // Forget every entry.
        history = []
        // Save the empty list.
        saveHistory()
    }

    /// Writes the history to settings.
    private func saveHistory() {
        // As JSON.
        settings[CalculatorSettings.history] = CalculatorHistory.encode(history)
    }
}
