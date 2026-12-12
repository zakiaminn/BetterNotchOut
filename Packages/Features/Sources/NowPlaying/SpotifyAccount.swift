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
    static let shared: SpotifyAccount = {
        // The sign-in window.
        let window = SpotifySignInWindow()
        // The account, with the window's two actions.
        return SpotifyAccount(
            client: SpotifyClient(), present: { await window.present($0) }, cancelPresenting: { window.cancel() })
    }()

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
    /// Shows the sign-in page and returns Spotify's answer; a stub in tests.
    @ObservationIgnored private let present: @MainActor (URL) async -> Result<URL, SpotifyAuthError>
    /// Closes the sign-in page.
    @ObservationIgnored private let cancelPresenting: @MainActor () -> Void

    /// Creates an account around a client.
    /// - Parameters:
    ///   - client: The API client.
    ///   - present: Shows the sign-in page and returns Spotify's answer.
    ///   - cancelPresenting: Closes the sign-in page.
    init(
        client: SpotifyClient, present: @escaping @MainActor (URL) async -> Result<URL, SpotifyAuthError>,
        cancelPresenting: @escaping @MainActor () -> Void = {}
    ) {
        // Keep it.
        self.client = client
        // Keep the window's actions.
        self.present = present
        // And its close.
        self.cancelPresenting = cancelPresenting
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
        // A second click got here first.
        guard status != .signingIn else { return }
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
        let result = await present(url)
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
        if status == .connected {
            // Asked.
            let user = await client.me()
            // Their name.
            userName = user?.name
            // Signed in but not answered: say what to check.
            if user == nil {
                // In Settings.
                lastError = String(
                    localized:
                        "Signed in, but Spotify didn't answer. If the buttons don't appear, check that Web API is turned on for your Spotify app.",
                    bundle: .module)
            }
        }
        // Tell the feature.
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Closes the sign-in page, as if the user had.
    func cancelSignIn() {
        // Only while it's up.
        if status == .signingIn { cancelPresenting() }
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
        case .windowFailed:
            // No window.
            String(localized: "The Spotify sign-in page couldn't open. Try again.", bundle: .module)
        case .tokenExchange(let reason):
            // The exchange failed.
            String(localized: "Spotify didn't finish the sign-in (\(reason)). Try again.", bundle: .module)
        }
    }
}

/// The system's sign-in window, which catches the app's own scheme, so the scheme isn't
/// registered with macOS.
@MainActor
final class SpotifySignInWindow: NSObject, ASWebAuthenticationPresentationContextProviding {
    /// The window while it's up.
    private var session: ASWebAuthenticationSession?
    /// The caller waiting for the answer.
    private var waiting: CheckedContinuation<Result<URL, SpotifyAuthError>, Never>?
    /// Counts the windows shown, so a closed one's late answer isn't taken for the next one's.
    private var count = 0

    /// Shows the sign-in page and waits for Spotify's answer.
    /// - Parameter url: The sign-in page.
    /// - Returns: The URL Spotify sent the user back to, or why there's none.
    func present(_ url: URL) async -> Result<URL, SpotifyAuthError> {
        // One at a time.
        cancel()
        // This window.
        count += 1
        // Its number.
        let number = count
        // Waits for finish(_:).
        return await withCheckedContinuation { continuation in
            // Kept until there's an answer.
            waiting = continuation
            // The answer may come on any thread, so the handler hops to the main one.
            let session = ASWebAuthenticationSession(
                url: url, callbackURLScheme: SpotifyAuth.callbackScheme,
                completionHandler: { @Sendable callback, error in
                    // What happened.
                    let result = Self.result(callback: callback, error: error)
                    // On the main actor.
                    Task { @MainActor [weak self] in
                        // Only while this window is the current one.
                        if self?.count == number { self?.finish(result) }
                    }
                })
            // Attached to a window of ours.
            session.presentationContextProvider = self
            // Uses the browser's Spotify login when there is one.
            session.prefersEphemeralWebBrowserSession = false
            // Kept while it's up.
            self.session = session
            // Shown; if it can't be, give up.
            if !session.start() { finish(.failure(.windowFailed)) }
        }
    }

    /// Closes the window, if it's up.
    func cancel() {
        // Close it.
        session?.cancel()
        // Answer the caller; the window may not.
        finish(.failure(.cancelled))
    }

    /// Answers the caller once; later answers are ignored.
    /// - Parameter result: The answer.
    private func finish(_ result: Result<URL, SpotifyAuthError>) {
        // Gone.
        session = nil
        // Whoever waits.
        let waiting = waiting
        // Nobody any more.
        self.waiting = nil
        // The answer.
        waiting?.resume(returning: result)
    }

    /// Reads the window's answer.
    /// - Parameters:
    ///   - callback: The URL Spotify sent the user back to.
    ///   - error: Why there's none.
    nonisolated static func result(callback: URL?, error: (any Error)?) -> Result<URL, SpotifyAuthError> {
        // The answer.
        if let callback { return .success(callback) }
        // Closed by the user.
        if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { return .failure(.cancelled) }
        // Anything else.
        return .failure(.windowFailed)
    }

    /// The window to attach to: the frontmost of ours (Settings, where the button is).
    /// - Parameter session: The sign-in.
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // The key window, else any visible one, else a new one.
        NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeKey } ?? NSWindow()
    }
}
