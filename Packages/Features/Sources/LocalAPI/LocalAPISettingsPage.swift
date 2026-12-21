// AppKit provides the pasteboard.
import AppKit
// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Local API page in Settings.
extension LocalAPIFeature {
    /// The page: whether it listens, the token, the port and an example.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The heading.
        let connection = String(localized: "Connection", bundle: .module)
        // The rows' names.
        let state = String(localized: "Status", bundle: .module)
        // The secret.
        let token = String(localized: "Token", bundle: .module)
        // The number.
        let port = String(localized: "Port", bundle: .module)
        // How to.
        let example = String(localized: "Example", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "terminal",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Whether it listens.
                SettingsRow(id: "status", title: state, section: connection, keywords: ["api", "tcp", "listening"]) {
                    // In words.
                    LabeledContent(state) { LocalAPIStatusText(status: .shared) }
                },
                // The token.
                SettingsRow(
                    id: "token", title: token, section: connection, keywords: ["token", "secret", "password", "key"]
                ) { LocalAPITokenRow(settings: settings, secrets: KeychainStore(), title: token) },
                // The port.
                SettingsRow(id: "port", title: port, section: connection, keywords: ["port", "tcp", "number"]) {
                    // A number.
                    LocalAPIPortRow(settings: settings, title: port)
                },
                // An example.
                SettingsRow(
                    id: "example", title: example, section: String(localized: "How to use it", bundle: .module),
                    keywords: ["script", "terminal", "json", "example"]
                ) { LocalAPIExampleRow(settings: settings, title: example) },
            ])
    }
}

/// What the local API is doing, in words.
struct LocalAPIStatusText: View {
    /// What it's doing.
    let status: LocalAPIStatus

    /// One line.
    var body: some View {
        // Each state.
        switch status.state {
        // Off.
        case .off: Text("Off", bundle: .module)
        // Nothing to check requests with.
        case .noToken: Text("Create a token first", bundle: .module)
        // Where.
        case .listening(let port): Text(verbatim: "127.0.0.1:\(port)").textSelection(.enabled)
        // Taken.
        case .failed: Text("Can't listen on this port. Try another one.", bundle: .module)
        }
    }
}

/// Makes, copies and replaces the token. It's never on screen.
struct LocalAPITokenRow: View {
    /// Where its date is kept.
    let settings: SettingsStore
    /// Where it's kept.
    let secrets: any SecretStore
    /// The row's name.
    let title: String
    /// Whether to ask before replacing it.
    @State private var asksToReplace = false
    /// Whether the Keychain refused it.
    @State private var didFail = false

    /// Its date, its buttons, and what it's for.
    var body: some View {
        // When it was made.
        let date = settings[LocalAPISettings.tokenDate]
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // Name and buttons.
            LabeledContent(title) {
                // In a row.
                HStack {
                    // There is one.
                    if date > 0 {
                        // Since when.
                        Text(Date(timeIntervalSince1970: date), format: .dateTime.day().month().year())
                            // Dim.
                            .foregroundStyle(.secondary)
                        // For a script.
                        Button {
                            // From the Keychain.
                            copy()
                        } label: {
                            // To the clipboard.
                            Text("Copy", bundle: .module)
                        }
                        // In case it got out.
                        Button {
                            // Scripts have to change too, so ask.
                            asksToReplace = true
                        } label: {
                            // A new one.
                            Text("New token…", bundle: .module)
                        }
                    } else {
                        // The first one.
                        Button {
                            // Into the Keychain.
                            renew()
                        } label: {
                            // Then it listens.
                            Text("Create token", bundle: .module)
                        }
                    }
                }
            }
            // What it's for, or what went wrong.
            Group {
                // Refused.
                if didFail {
                    // Said.
                    Text("The Keychain didn't take the token.", bundle: .module)
                } else {
                    // The rule.
                    Text(
                        "Every request needs it. It's kept in the Keychain. Only programs that have it can show messages, and that's all they can do.",
                        bundle: .module)
                }
            }
            // Small and dim.
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        // Before replacing it.
        .confirmationDialog(Text("Replace the token?", bundle: .module), isPresented: $asksToReplace) {
            // Go on.
            Button(role: .destructive) {
                // The old one stops working.
                renew()
            } label: {
                // What it does.
                Text("Replace", bundle: .module)
            }
        } message: {
            // What that means.
            Text("Scripts that use the old one stop working until you change them.", bundle: .module)
        }
    }

    /// Makes a new token.
    private func renew() {
        // Said if it didn't work.
        didFail = !LocalAPIToken.renew(in: secrets, settings: settings)
    }

    /// Copies the token.
    private func copy() {
        // Gone from the Keychain.
        guard let token = secrets.secret(for: LocalAPIToken.account) else {
            // So nothing can use it.
            settings[LocalAPISettings.tokenDate] = 0
            // Done.
            return
        }
        // The one everyone uses.
        let pasteboard = NSPasteboard.general
        // Emptied.
        pasteboard.clearContents()
        // Clipboard managers, ours too, leave secrets out.
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        // The token.
        pasteboard.setString(token, forType: .string)
    }
}

/// The port as a number.
struct LocalAPIPortRow: View {
    /// Where it's kept.
    let settings: SettingsStore
    /// The row's name.
    let title: String
    /// What's typed.
    @State private var text = ""

    /// A field that takes a port once it's one.
    var body: some View {
        // With its name.
        TextField(title, text: $text)
            // As stored.
            .onAppear { text = String(settings[LocalAPISettings.port]) }
            // On Return.
            .onSubmit {
                // A port from the range.
                if let port = Int(text), LocalAPISettings.ports.contains(port) {
                    // The server moves there.
                    settings[LocalAPISettings.port] = port
                } else {
                    // Back to the one that works.
                    text = String(settings[LocalAPISettings.port])
                }
            }
    }
}

/// A line for Terminal.
struct LocalAPIExampleRow: View {
    /// Where the port is.
    let settings: SettingsStore
    /// The row's name.
    let title: String

    /// The command: the token comes from a variable, so it isn't in it.
    /// - Parameter port: The port.
    static func command(port: Int) -> String {
        // One line of JSON, and a second to read the answer.
        #"printf '{"token":"%s","command":"show","title":"Build finished"}\n' "$TOKEN" | nc -w 1 127.0.0.1 "#
            + String(port)
    }

    /// The command and the rules.
    var body: some View {
        // With the port of now.
        let command = Self.command(port: settings[LocalAPISettings.port])
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // Its name.
            Text(verbatim: title)
            // To copy.
            Text(verbatim: command).font(.caption.monospaced()).textSelection(.enabled)
            // What else there is.
            Text(
                "One JSON object per line. Commands: status, show (title, message, symbol, seconds, progress, id) and hide (id).",
                bundle: .module
            )
            // Small and dim.
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
