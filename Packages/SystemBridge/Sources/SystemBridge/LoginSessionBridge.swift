// CoreGraphics provides the login session's state.
import CoreGraphics
// Darwin provides process paths.
import Darwin
// Foundation provides NSNumber.
import Foundation
// os provides the test double's lock.
import os

/// The login session as the window server sees it.
public struct LoginSessionState: Equatable, Sendable {
    /// Whether the screen is locked.
    public var isLocked: Bool
    /// Whether this session is the one on the display (not switched away with fast user switching).
    public var isOnConsole: Bool
    /// Whether the system's own lock screen has the keyboard to itself, as it does for a password.
    public var lockScreenHasKeyboard: Bool

    /// Describes a session.
    /// - Parameters:
    ///   - isLocked: Whether the screen is locked.
    ///   - isOnConsole: Whether the session is on the display.
    ///   - lockScreenHasKeyboard: Whether the lock screen holds the keyboard.
    public init(isLocked: Bool, isOnConsole: Bool = true, lockScreenHasKeyboard: Bool = false) {
        // Locked or not.
        self.isLocked = isLocked
        // Here or switched away.
        self.isOnConsole = isOnConsole
        // Who has the keyboard.
        self.lockScreenHasKeyboard = lockScreenHasKeyboard
    }

    /// Whether keys typed now go to the real lock screen and nowhere else. All three have to be true: a
    /// window that only looks like the lock screen fails the last one.
    public var takesPassword: Bool {
        // Locked, here, and the keyboard belongs to the lock screen.
        isLocked && isOnConsole && lockScreenHasKeyboard
    }
}

/// Reads the login session.
public protocol LoginSessionReading: Sendable {
    /// The session now.
    func state() -> LoginSessionState
}

/// Reads the session from the window server, and who holds secure keyboard input from the same place.
/// It takes no permission and changes nothing.
///
/// Secure input is what macOS turns on for password fields: while one process holds it, key presses
/// reach only that process, and no other app's monitors see them. While the Mac is locked the holder is
/// `loginwindow`, which draws the lock screen; the kernel says which program a process runs, so another
/// app can't pass for it.
public struct LoginSessionBridge: LoginSessionReading {
    /// The program that draws the lock screen.
    static let loginWindowPath = "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"

    /// Creates a reader.
    public init() {}

    /// The session now; with no window server, one that's neither locked nor here.
    public func state() -> LoginSessionState {
        // Everything the window server says.
        let entries = CGSessionCopyCurrentDictionary() as? [String: Any]
        // Read.
        return Self.parse(entries ?? [:], pathOfProcess: Self.path(of:))
    }

    /// Reads the window server's entries. Pure, so it's unit-tested.
    /// - Parameters:
    ///   - entries: The entries.
    ///   - pathOfProcess: The program a process runs.
    static func parse(_ entries: [String: Any], pathOfProcess: (pid_t) -> String?) -> LoginSessionState {
        // The process with secure input, if any.
        let holder = (entries["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value
        // A missing entry means no.
        return LoginSessionState(
            isLocked: (entries["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false,
            isOnConsole: (entries["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue ?? false,
            lockScreenHasKeyboard: holder.flatMap(pathOfProcess) == loginWindowPath)
    }

    /// The program a process runs, as the kernel knows it.
    /// - Parameter process: The process.
    static func path(of process: pid_t) -> String? {
        // Room for the longest path.
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        // Asked.
        let length = proc_pidpath(process, &buffer, UInt32(buffer.count))
        // Gone, or not ours to ask about.
        guard length > 0 else { return nil }
        // As text.
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// A session that says what it's told, for tests.
public final class MemoryLoginSession: LoginSessionReading {
    /// The state, guarded by a lock.
    private let current: OSAllocatedUnfairLock<LoginSessionState>

    /// Creates the double.
    /// - Parameter state: The session at first.
    public init(_ state: LoginSessionState = LoginSessionState(isLocked: false)) {
        // Kept.
        current = OSAllocatedUnfairLock(initialState: state)
    }

    /// The session now.
    public func state() -> LoginSessionState {
        // Read safely.
        current.withLock { $0 }
    }

    /// Changes the session.
    /// - Parameter state: The new one.
    public func set(_ state: LoginSessionState) {
        // Written safely.
        current.withLock { $0 = state }
    }
}
