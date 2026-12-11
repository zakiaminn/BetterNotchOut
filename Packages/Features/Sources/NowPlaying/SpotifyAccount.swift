// AppKit provides NSApp and NSWindow for the sign-in window's anchor.
import AppKit
// AuthenticationServices provides the sign-in window.
import AuthenticationServices
// Foundation provides Notification.
import Foundation
// Observation makes the account observable by Settings.
import Observation

/// The Spotify connection, shared by Settings and the Now Playing feature (MUS-08). Settings
/// pages are built without a running feature, so the connection lives here, not in the feature.
@MainActor
@Observable
final class SpotifyAccount {
    /// Where the connection stands.
    enum Status: Equatable {
        /// Not read from the Keychain yet.
        case unknown
        /// No client ID pasted.
        case needsClientID
        /// A client ID, but not signed in.
        case signedOut
        /// The sign-in window is up, or its code is being traded for tokens.
        case signingIn
        /// Signed in.
        case connected
    }

    /// Posted when the user signs in or out, or Spotify signs them out.
    static let didChange = Notification.Name("io.github.zakiaminn.betternotchout.spotifyAccountChanged")
    /// The one account; reads the Keychain only when first asked.
    static let shared = SpotifyAccount(client: SpotifyClient())

    /// The API client.
    let client: SpotifyClient
    /// Where the connection stands.
    private(set) var status: Status = .unknown
    /// The pasted client ID, for the text field.
    private(set) var clientID = ""
    /// The signed-in user's name, when known.
    private(set) var userName: String?
    /// What went wrong with the last sign-in, if anything.
    private(set) var lastError: String?
    /// The sign-in window while it's up.
    @ObservationIgnored private var session: ASWebAuthenticationSession?
    /// Gives the sign-in window a window to attach to.
    @ObservationIgnored private let anchor = SpotifySignInAnchor()

    /// Creates an account around a client.
    /// - Parameter client: The API client.
    init(client: SpotifyClient) {
        // Keep it.
        self.client = client
        // Spotify revoking the tokens shows as signed out.
        Task { [weak self] in
            // Hop back here when it happens.
            await client.setDisconnectHandler { Task { @MainActor in await self?.reload() } }
        }
    }

    /// Whether signed in, reading the Keychain the first time.
    func isConnected() async -> Bool {
        // Read once.
        if status == .unknown { await reload() }
        // Connected.
        return status == .connected
    }

    /// Reads the client ID and whether there are tokens.
    func reload() async {
        // The pasted ID.
        let pasted = await client.pastedClientID()
        // The ID in use.
        let inUse = await client.clientID()
        // Whether there are tokens.
        let connected = await client.isConnected()
        // The text field shows the pasted one.
        clientID = pasted ?? ""
        // The status, unless a sign-in is running.
        guard status != .signingIn else { return }
        // Before.
        let before = status
        // No ID: nothing works; tokens: connected; else signed out.
        status = inUse == nil ? .needsClientID : (connected ? .connected : .signedOut)
        // No name without a connection.
        if status != .connected { userName = nil }
        // Tell the feature when it changed after the first read.
        if before != .unknown && before != status { NotificationCenter.default.post(name: Self.didChange, object: nil) }
    }

    /// Keeps a pasted client ID.
    /// - Parameter text: What was pasted.
    func setClientID(_ text: String) async {
        // Kept (a different ID signs out).
        await client.setClientID(text)
        // No old error.
        lastError = nil
        // Show the result.
        await reload()
    }

    /// Opens Spotify's sign-in page and keeps the tokens it hands back.
    func signIn() async {
        // Already going.
        guard status != .signingIn else { return }
        // No app to sign in to.
        guard let clientID = await client.clientID() else {
            // Say so.
            lastError = String(localized: "Paste your Spotify app's client ID first.", bundle: .module)
            // Done.
            return
        }
        // A new verifier.
        let verifier = SpotifyAuth.makeVerifier()
        // A new state.
        let state = SpotifyAuth.makeState()
        // The sign-in page.
        guard
            let url = SpotifyAuth.authorizeURL(
                clientID: clientID, challenge: SpotifyAuth.challenge(for: verifier), state: state)
        else { return }
        // Busy.
        status = .signingIn
        // No old error.
        lastError = nil
        // The sign-in window's answer.
        let result = await withCheckedContinuation {
            (continuation: CheckedContinuation<Result<URL, SpotifyAuthError>, Never>) in
            // The window, catching the app's scheme.
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: SpotifyAuth.callbackScheme) {
                callback, error in
                // Closed by the user, or an error, or the answer.
                if let callback {
                    // The answer.
                    continuation.resume(returning: .success(callback))
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    // Closed.
                    continuation.resume(returning: .failure(.cancelled))
                } else {
                    // Something else.
                    continuation.resume(returning: .failure(.refused(error?.localizedDescription ?? "unknown")))
                }
            }
            // Attached to a window of ours.
            session.presentationContextProvider = anchor
            // Use the browser's existing Spotify login.
            session.prefersEphemeralWebBrowserSession = false
            // Kept while it's up.
            self.session = session
            // Shown; if it can't be, give up.
            if !session.start() {
                continuation.resume(returning: .failure(.refused("couldn't open the sign-in window")))
            }
        }
        // Gone.
        session = nil
        // The code, checked against this sign-in.
        let outcome: Result<Void, SpotifyAuthError>
        // From the window's answer.
        switch result.flatMap({ SpotifyAuth.code(from: $0, state: state) }) {
        case .success(let code):
            // Traded for tokens.
            outcome = await client.signIn(code: code, verifier: verifier)
        case .failure(let error):
            // Failed before that.
            outcome = .failure(error)
        }
        // No longer busy.
        status = .unknown
        // Shown to the user, except a plain cancel.
        if case .failure(let error) = outcome, error != .cancelled { lastError = Self.describe(error) }
        // The new status (this is the first read after .unknown, so post by hand).
        await reload()
        // Who signed in.
        if status == .connected { userName = await client.me()?.name }
        // Tell the feature.
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Signs out and forgets the tokens.
    func signOut() async {
        // Forgotten.
        await client.disconnect()
        // Show it.
        await reload()
    }

    /// Asks for the signed-in user's name, for Settings.
    func loadUserName() async {
        // Only when connected.
        guard await isConnected(), userName == nil else { return }
        // Asked.
        userName = await client.me()?.name
    }

    /// Words for a sign-in failure.
    /// - Parameter error: What went wrong.
    static func describe(_ error: SpotifyAuthError) -> String {
        // By case.
        switch error {
        case .noClientID:
            // No ID.
            String(localized: "Paste your Spotify app's client ID first.", bundle: .module)
        case .cancelled:
            // Closed.
            String(localized: "Sign-in was cancelled.", bundle: .module)
        case .stateMismatch:
            // Not ours.
            String(localized: "Spotify's answer didn't match this sign-in. Try again.", bundle: .module)
        case .refused(let reason):
            // Spotify said no.
            String(
                localized:
                    "Spotify refused the sign-in (\(reason)). Check the client ID and that the redirect URI is added to your Spotify app.",
                bundle: .module)
        case .tokenExchange(let reason):
            // The exchange failed.
            String(localized: "Spotify didn't finish the sign-in (\(reason)). Try again.", bundle: .module)
        }
    }
}

/// Hands the sign-in window a window to attach to: the frontmost of ours (Settings, where the
/// button is).
final class SpotifySignInAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    /// The window for the sign-in.
    /// - Parameter session: The sign-in.
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // On the main thread, where AppKit lives.
        MainActor.assumeIsolated {
            // The key window, else any visible one, else a new one.
            NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeKey } ?? NSWindow()
        }
    }
}
