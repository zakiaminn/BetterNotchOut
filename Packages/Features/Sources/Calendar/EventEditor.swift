// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The inline editor for adding or changing a one-off event (CAL-02).
///
/// New events start from one typed line ("Lunch with Sam tomorrow at 1pm") with a live preview
/// of what was understood; "Details" opens the fields for title, times, calendar and place.
struct EventEditor: View {
    /// The model that saves.
    let model: CalendarModel
    /// The event being edited, or the new one.
    @State var draft: EventDraft
    /// Whether this is a new event.
    let isNew: Bool
    /// Closes the editor.
    let onClose: () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// The typed line, for new events.
    @State private var typed = ""
    /// Whether the detail fields show.
    @State private var showsDetails = false
    /// Whether a save is running.
    @State private var isSaving = false
    /// Puts the cursor in the line when the editor opens.
    @FocusState private var lineFocused: Bool

    /// The editor.
    var body: some View {
        // Line, preview, details, buttons.
        VStack(alignment: .leading, spacing: 6) {
            // New events start from a line.
            if isNew {
                // The typed line.
                TextField(
                    String(localized: "Lunch with Sam tomorrow at 1pm", bundle: .module), text: $typed
                )
                // Plain field on the dark island.
                .textFieldStyle(.roundedBorder)
                // Focused on open.
                .focused($lineFocused)
                // Re-read the line as it changes.
                .onChange(of: typed) { _, text in
                    // Apply what was understood.
                    apply(text)
                }
                // Return saves.
                .onSubmit { save() }
                // The preview of what was understood.
                Text(preview)
                    // Small.
                    .font(theme.font(.caption))
                    // Secondary.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
            // The detail fields.
            if showsDetails || !isNew {
                // The fields.
                details
            }
            // The error, if the last change failed.
            if let error = model.lastError {
                // In red.
                Text(error).font(theme.font(.caption)).foregroundStyle(.red).lineLimit(2)
            }
            // The buttons.
            HStack {
                // Details toggle, for new events.
                if isNew {
                    // Show or hide the fields.
                    Button(
                        showsDetails
                            ? String(localized: "Fewer Details", bundle: .module)
                            : String(localized: "Details", bundle: .module)
                    ) {
                        // Flip.
                        showsDetails.toggle()
                    }
                    // Quiet.
                    .buttonStyle(.link)
                }
                // Push the rest right.
                Spacer()
                // Cancel; Esc too.
                Button(String(localized: "Cancel", bundle: .module), action: onClose)
                    // Esc.
                    .keyboardShortcut(.cancelAction)
                // Save; Return too.
                Button(isNew ? String(localized: "Add", bundle: .module) : String(localized: "Save", bundle: .module)) {
                    // Save.
                    save()
                }
                // Return.
                .keyboardShortcut(.defaultAction)
                // Not without a title or while saving.
                .disabled(isSaving || draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            // Small controls.
            .controlSize(.small)
        }
        // Room around it.
        .padding(8)
        // A faint card.
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
        // Focus the line on open.
        .onAppear {
            // Only for new events.
            lineFocused = isNew
            // A fresh editor shows no old error.
            model.lastError = nil
        }
    }

    /// Title, all-day, start, end, calendar and place.
    private var details: some View {
        // A compact form.
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
            // Title.
            GridRow {
                // Label.
                Text("Title", bundle: .module).gridColumnAlignment(.trailing)
                // Field.
                TextField(String(localized: "Title", bundle: .module), text: $draft.title).textFieldStyle(
                    .roundedBorder)
            }
            // Start.
            GridRow {
                // Label.
                Text("Starts", bundle: .module)
                // Date and, unless all day, time.
                HStack {
                    // The picker.
                    DatePicker(
                        "", selection: startBinding,
                        displayedComponents: draft.isAllDay ? [.date] : [.date, .hourAndMinute]
                    )
                    // No label.
                    .labelsHidden()
                    // All day.
                    Toggle(String(localized: "All day", bundle: .module), isOn: $draft.isAllDay)
                }
            }
            // End.
            GridRow {
                // Label.
                Text("Ends", bundle: .module)
                // The picker.
                DatePicker(
                    "", selection: $draft.end, in: draft.start...,
                    displayedComponents: draft.isAllDay ? [.date] : [.date, .hourAndMinute]
                )
                // No label.
                .labelsHidden()
            }
            // Calendar.
            GridRow {
                // Label.
                Text("Calendar", bundle: .module)
                // The writable calendars.
                Picker("", selection: $draft.calendarID) {
                    // Each one.
                    ForEach(model.writableCalendars) { calendar in
                        // Its name.
                        Text(calendar.title).tag(calendar.id)
                    }
                }
                // No label.
                .labelsHidden()
                // Moving events between accounts is done in Calendar.
                .disabled(!isNew)
            }
            // Place.
            GridRow {
                // Label.
                Text("Location", bundle: .module)
                // Field.
                TextField(
                    String(localized: "Location", bundle: .module),
                    text: Binding(get: { draft.location ?? "" }, set: { draft.location = $0.isEmpty ? nil : $0 })
                )
                // Plain.
                .textFieldStyle(.roundedBorder)
            }
        }
        // Small labels.
        .font(theme.font(.caption))
        // Secondary labels.
        .foregroundStyle(theme.secondary)
        // Small controls.
        .controlSize(.small)
    }

    /// The start, moving the end with it so the length stays.
    private var startBinding: Binding<Date> {
        // Read and write the draft.
        Binding(
            get: { draft.start },
            set: { newStart in
                // The current length.
                let length = draft.end.timeIntervalSince(draft.start)
                // Move the start.
                draft.start = newStart
                // Keep the length.
                draft.end = newStart.addingTimeInterval(max(length, 0))
            })
    }

    /// What the typed line was understood as.
    private var preview: String {
        // Nothing typed yet.
        guard !typed.isEmpty else {
            // A hint.
            return String(localized: "Type a title with a day and time.", bundle: .module)
        }
        // The calendar's name.
        let calendar = model.writableCalendars.first { $0.id == draft.calendarID }?.title ?? ""
        // "Lunch with Sam · Fri 11 Dec, 13:00 – 14:00 · Work".
        let when =
            draft.isAllDay
            ? draft.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            : (draft.start..<draft.end).formatted(
                .interval.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
        // Joined.
        return [draft.title, when, calendar].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Applies a typed line to the draft.
    /// - Parameter text: The line.
    private func apply(_ text: String) {
        // Understood: take everything.
        if let parsed = model.parse(text) {
            // Title.
            draft.title = parsed.title
            // Start.
            draft.start = parsed.start
            // End.
            draft.end = parsed.end
            // All day.
            draft.isAllDay = parsed.isAllDay
        } else {
            // Not understood: the line is the title.
            draft.title = text.trimmingCharacters(in: .whitespaces)
        }
    }

    /// Saves and closes on success.
    private func save() {
        // Not twice.
        guard !isSaving else { return }
        // Busy.
        isSaving = true
        // Save in the background.
        Task {
            // Through the model.
            let saved = await model.save(draft)
            // Not busy.
            isSaving = false
            // Close when it worked; the error shows otherwise.
            if saved { onClose() }
        }
    }
}
