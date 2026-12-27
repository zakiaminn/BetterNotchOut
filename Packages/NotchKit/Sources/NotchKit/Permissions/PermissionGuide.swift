// SwiftUI provides the views.
import SwiftUI

/// How to allow a permission, step by step (APP-02).
///
/// macOS has two kinds: for some it asks and one click is enough, for others the user has to turn on a switch
/// in a list. The second kind is where people get stuck.
struct PermissionGuide {
    /// The permissions with a list the app can be added to by hand.
    static let listed: Set<Permission> = [.accessibility, .inputMonitoring, .fullDiskAccess, .screenRecording]

    /// Which permission.
    let permission: Permission
    /// Its name in System Settings.
    let title: String
    /// Whether it may take a restart of the app.
    let needsRestart: Bool

    /// Explains one permission.
    /// - Parameters:
    ///   - descriptor: The permission.
    ///   - state: What the app knows about it right now.
    init(_ descriptor: PermissionDescriptor, state: PermissionState) {
        // Which one.
        permission = descriptor.permission
        // Its name.
        title = descriptor.title
        // For the last step.
        needsRestart = descriptor.offersRestart(in: state)
    }

    /// The steps, in order.
    var steps: [String] {
        // The last step, for some.
        let restart =
            needsRestart
            ? [String(localized: "Come back here and click Restart App, so that it takes effect.", bundle: .texts)] : []
        // One click is enough for these.
        guard Self.listed.contains(permission) else {
            // And what to do after a "Don't Allow".
            return [
                String(localized: "Click Ask macOS, then Allow.", bundle: .texts),
                String(
                    localized:
                        "No question comes up? macOS asks only once. Open System Settings and turn on BetterNotchOut under Privacy & Security → \(title).",
                    bundle: .texts),
            ] + restart
        }
        // Full Disk Access is never asked for.
        var steps =
            permission == .fullDiskAccess
            ? [
                String(
                    localized: "Click Open System Settings. It opens Privacy & Security → \(title).", bundle: .texts)
            ]
            : [
                String(
                    localized:
                        "Click Ask macOS, then Open System Settings in macOS's message. It opens Privacy & Security → \(title).",
                    bundle: .texts)
            ]
        // The switch.
        steps.append(
            String(
                localized: "Turn on the switch next to BetterNotchOut. macOS may want your password or fingerprint.",
                bundle: .texts))
        // The usual trouble.
        steps.append(
            String(
                localized:
                    "BetterNotchOut isn't in the list? Click + below the list and choose it in the Applications folder.",
                bundle: .texts))
        // The other usual trouble.
        steps.append(
            String(
                localized:
                    "The switch is on, but it still says “Not allowed” here? Select BetterNotchOut, remove it with −, and add it again with +. macOS keeps a switch for the old copy when the app was replaced by one with another signature.",
                bundle: .texts))
        // The app can do it.
        return steps + restart
    }
}

/// The steps for one permission, folded away until somebody needs them.
struct PermissionStepsView: View {
    /// The steps.
    let guide: PermissionGuide
    /// Whether they're unfolded.
    @State private var isOpen = false

    /// A line that unfolds a numbered list.
    var body: some View {
        // The standard way to fold.
        DisclosureGroup(isExpanded: $isOpen) {
            // One step below the other.
            VStack(alignment: .leading, spacing: 6) {
                // Each with its number.
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                    // The number lines up with the first line of text.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        // In the user's own digits.
                        Text(index + 1, format: .number)
                            // Digits of the same width.
                            .monospacedDigit()
                            // Quieter than the text.
                            .foregroundStyle(.secondary)
                        // What to do.
                        Text(step)
                            // As many lines as it needs.
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            // A step smaller than the row.
            .font(.callout)
            // Off the heading.
            .padding(.top, 6)
            // Copy a step, or read it aloud.
            .textSelection(.enabled)
        } label: {
            // The question it answers.
            Text("How to allow it", bundle: .texts)
                // Fits the steps.
                .font(.callout)
        }
    }
}

/// Says when the app runs from a place where macOS won't keep its permissions.
struct MoveToApplicationsNote: View {
    /// The copy that runs.
    var copy = AppCopy.current

    /// A warning, or nothing.
    var body: some View {
        // Only a problem when it's a hidden copy, which is another one after every start.
        if copy.place == .translocated {
            // Yellow, because nothing else on the page helps before that.
            Label {
                // What to do.
                Text(
                    "macOS runs a temporary copy of BetterNotchOut, and permissions won't stay with it. Quit, move BetterNotchOut into the Applications folder and open it there.",
                    bundle: .texts
                )
                // As many lines as it needs.
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                // The usual sign.
                Image(systemName: "exclamationmark.triangle.fill")
                    // The usual color.
                    .foregroundStyle(.yellow)
            }
        }
    }
}

/// The report for somebody who wants to help, to read and to copy.
struct DiagnosticsRow: View {
    /// The permission states.
    let permissions: PermissionsCenter
    /// The features.
    let features: FeatureRegistry
    /// Whether the text is unfolded.
    @State private var isOpen = false
    /// Whether it was just copied.
    @State private var isCopied = false

    /// What it's for, a button and the text itself.
    var body: some View {
        // Read again when a permission changes.
        let text = Diagnostics(permissions: permissions, features: features).text
        // The text is folded away.
        DisclosureGroup(isExpanded: $isOpen) {
            // All of it, so nobody passes on what they haven't seen.
            Text(text)
                // Lines up.
                .font(.caption.monospaced())
                // Can be copied in parts.
                .textSelection(.enabled)
                // From the left.
                .frame(maxWidth: .infinity, alignment: .leading)
                // English, whatever the app's language is.
                .environment(\.layoutDirection, .leftToRight)
                // Off the heading.
                .padding(.top, 6)
        } label: {
            // The usual row.
            LabeledContent {
                // Onto the clipboard.
                Button {
                    // Nothing else stays on it.
                    NSPasteboard.general.clearContents()
                    // As plain text.
                    NSPasteboard.general.setString(text, forType: .string)
                    // Say so.
                    isCopied = true
                } label: {
                    // Before and after.
                    if isCopied {
                        // Done.
                        Text("Copied", bundle: .texts)
                    } else {
                        // Do it.
                        Text("Copy", bundle: .texts)
                    }
                }
            } label: {
                // What it is.
                Text("Diagnostics", bundle: .texts)
                // What's in it, and what isn't.
                Text(
                    "Versions, permissions and which features are on. No names, files or accounts.", bundle: .texts)
            }
        }
        // The word changes back.
        .task(id: isCopied) {
            // Only after copying.
            guard isCopied else { return }
            // Long enough to read.
            try? await Task.sleep(for: .seconds(2))
            // As before.
            isCopied = false
        }
    }
}
