// AppKit provides the pasteboard and opens links.
import AppKit
// SwiftUI provides the view types.
import SwiftUI

/// Connects Spotify in Settings (MUS-08): how to register a Spotify app, the client ID field, and
/// connecting or disconnecting.
struct SpotifyAccountRow: View {
    /// The connection.
    let account: SpotifyAccount
    /// What's in the client ID field.
    @State private var typed = ""

    /// Where users register a Spotify app.
    static let dashboardURL = URL(string: "https://developer.spotify.com/dashboard")

    /// The field without surrounding spaces.
    private var entry: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Whether the field holds something to sign in with; empty is fine once an ID ships with the app.
    private var canConnect: Bool {
        // A pasted ID, or the shipped one.
        SpotifyAuth.isValidClientID(entry) || (entry.isEmpty && SpotifyAuth.bundledClientID != nil)
    }

    /// Explanation, steps, field and buttons, and what happened.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // What it's for.
            Text(
                "Adds a heart and an Add to playlist button while Spotify plays. Playing, pausing and skipping work without it.",
                bundle: .module
            )
            // Small print.
            .font(.callout)
            // Dimmed.
            .foregroundStyle(.secondary)
            // Wraps.
            .fixedSize(horizontal: false, vertical: true)
            // Connected, or how to.
            if account.status == .connected {
                // Who and a way out.
                connected
            } else {
                // The three steps.
                steps
                // The field and the button.
                field
            }
            // What went wrong last time.
            if let error = account.lastError {
                // With a warning sign.
                Label(error, systemImage: "exclamationmark.triangle")
                    // Small print.
                    .font(.callout)
                    // Wraps.
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Read the Keychain when the page shows.
        .task {
            // Who's signed in, if anyone.
            await account.loadUserName()
            // The saved ID in the field, unless something's typed already.
            if typed.isEmpty { typed = account.clientID }
        }
    }

    /// Who's connected, with Disconnect.
    private var connected: some View {
        // One row.
        HStack {
            // The name, when Spotify told us.
            if let name = account.userName {
                // With the name.
                Label {
                    // "Connected as …".
                    Text("Connected as \(name)", bundle: .module)
                } icon: {
                    // A checkmark.
                    Image(systemName: "checkmark.circle")
                }
            } else {
                // Without it.
                Label {
                    // "Connected".
                    Text("Connected", bundle: .module)
                } icon: {
                    // A checkmark.
                    Image(systemName: "checkmark.circle")
                }
            }
            // Push the button right.
            Spacer()
            // Forget the tokens, keep the ID.
            Button {
                // Sign out.
                Task { await account.signOut() }
            } label: {
                // Label.
                Text("Disconnect", bundle: .module)
            }
        }
    }

    /// How to get a client ID.
    private var steps: some View {
        // Three lines.
        VStack(alignment: .leading, spacing: 6) {
            // Register an app.
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                // The step.
                Text("1. Create an app on Spotify's developer site (needs Spotify Premium).", bundle: .module)
                // The site.
                if let url = Self.dashboardURL {
                    // Opens in the browser.
                    Button {
                        // Hand the link over.
                        NSWorkspace.shared.open(url)
                    } label: {
                        // Label.
                        Text("Open", bundle: .module)
                    }
                    // Looks like a link.
                    .buttonStyle(.link)
                }
            }
            // Its redirect URI.
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                // The step and the address.
                Text("2. Tick Web API and add this redirect URI: \(SpotifyAuth.redirectURI)", bundle: .module)
                    // Can be selected too.
                    .textSelection(.enabled)
                // Copies it.
                Button {
                    // Clear the clipboard.
                    NSPasteboard.general.clearContents()
                    // Put the address there.
                    NSPasteboard.general.setString(SpotifyAuth.redirectURI, forType: .string)
                } label: {
                    // Label.
                    Text("Copy", bundle: .module)
                }
                // Looks like a link.
                .buttonStyle(.link)
            }
            // Its client ID.
            Text("3. Paste the app's client ID here, then connect. The client secret isn't needed.", bundle: .module)
        }
        // Small print.
        .font(.callout)
        // Wraps.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The client ID field with Connect, or Cancel while the sign-in page is up.
    private var field: some View {
        // Field over a hint.
        VStack(alignment: .leading, spacing: 4) {
            // One row.
            HStack {
                // A client ID isn't secret, so it can be read.
                TextField(text: $typed, prompt: Text("Client ID", bundle: .module)) {
                    // The label, for VoiceOver.
                    Text("Spotify client ID", bundle: .module)
                }
                // Bordered, with the hint inside rather than as a form label.
                .textFieldStyle(.roundedBorder)
                // The hint says what the field is.
                .labelsHidden()
                // Not while signing in with it.
                .disabled(account.status == .signingIn)
                // Signing in.
                if account.status == .signingIn {
                    // Close the sign-in page.
                    Button {
                        // Like closing the window.
                        account.cancelSignIn()
                    } label: {
                        // Label.
                        Text("Cancel", bundle: .module)
                    }
                } else {
                    // Save the ID and sign in.
                    Button {
                        // What's in the field now.
                        let clientID = entry
                        // Both, in order.
                        Task {
                            // Keep the ID.
                            await account.setClientID(clientID)
                            // Open Spotify's page.
                            await account.signIn()
                        }
                    } label: {
                        // Label.
                        Text("Connect", bundle: .module)
                    }
                    // Only with something that looks like an ID.
                    .disabled(!canConnect)
                    // Forget a saved ID.
                    if !account.clientID.isEmpty {
                        // Remove it.
                        Button {
                            // An empty field.
                            typed = ""
                            // Out of the Keychain.
                            Task { await account.setClientID("") }
                        } label: {
                            // Label.
                            Text("Remove", bundle: .module)
                        }
                    }
                }
            }
            // Something else was pasted.
            if !entry.isEmpty && !SpotifyAuth.isValidClientID(entry) {
                // Say what's expected.
                Text("A client ID is 32 letters and digits.", bundle: .module)
                    // Small print.
                    .font(.callout)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
        }
    }
}
