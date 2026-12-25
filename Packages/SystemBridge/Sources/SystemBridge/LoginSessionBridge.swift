// AppKit knows which app is in front, if nobody else says so.
import AppKit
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
    /// Who has the keyboard to itself (secure input), as password fields do.
    public enum Keyboard: Equatable, Sendable {
        /// Nobody: keys go to whatever is in front, and other apps may see them.
        case nobody
        /// The system's own lock screen, for its password field.
        case lockScreen
        /// Some other app.
        case otherApp
    }

    /// Whether the screen is locked.
    public var isLocked: Bool
    /// Whether this session is the one on the display (not switched away with fast user switching).
    public var isOnConsole: Bool
    /// Who has the keyboard to itself.
    public var keyboard: Keyboard
    /// Whether the system's own lock screen is the app in front.
    public var isLockScreenInFront: Bool

    /// Describes a session.
    /// - Parameters:
    ///   - isLocked: Whether the screen is locked.
    ///   - isOnConsole: Whether the session is on the display.
    ///   - keyboard: Who has the keyboard to itself.
    ///   - isLockScreenInFront: Whether the lock screen is in front; nil for the usual: while it's locked.
    public init(
        isLocked: Bool, isOnConsole: Bool = true, keyboard: Keyboard = .nobody, isLockScreenInFront: Bool? = nil
    ) {
        // Locked or not.
        self.isLocked = isLocked
        // Here or switched away.
        self.isOnConsole = isOnConsole
        // Who has the keyboard.
        self.keyboard = keyboard
        // What's in front.
        self.isLockScreenInFront = isLockScreenInFront ?? isLocked
    }

    /// Whether keys typed now go to the real lock screen and nowhere else. All four have to be true: a
    /// window that only looks like the lock screen fails the last two.
    public var takesPassword: Bool {
        // Locked, here, and both the front and the keyboard belong to the lock screen.
        isLocked && isOnConsole && isLockScreenInFront && keyboard == .lockScreen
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
/// app can't pass for it. On macOS 26 `loginwindow` often gives it up again right after locking, though
/// it stays in front, and then nobody has it until somebody clicks the lock screen.
public struct LoginSessionBridge: LoginSessionReading {
    /// The program that draws the lock screen.
    static let loginWindowPath = "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"

    /// Creates a reader.
    public init() {}

    /// The session now; with no window server, one that's neither locked nor here.
    public func state() -> LoginSessionState {
        // Everything the window server says.
        let entries = CGSessionCopyCurrentDictionary() as? [String: Any]
        // Read, together with the app in front.
        return Self.parse(entries ?? [:], front: FrontProcess.current(), pathOfProcess: Self.path(of:))
    }

    /// Reads the window server's entries. Pure, so it's unit-tested.
    /// - Parameters:
    ///   - entries: The entries.
    ///   - front: The process in front, if any.
    ///   - pathOfProcess: The program a process runs.
    static func parse(
        _ entries: [String: Any], front: pid_t?, pathOfProcess: (pid_t) -> String?
    ) -> LoginSessionState {
        // The process with secure input. There's no entry, or a zero, when nobody has it.
        let holder = (entries["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value ?? 0
        // Nobody, the real lock screen, or anybody else.
        let keyboard: LoginSessionState.Keyboard =
            holder <= 0 ? .nobody : pathOfProcess(holder) == loginWindowPath ? .lockScreen : .otherApp
        // A missing entry means no.
        return LoginSessionState(
            isLocked: (entries["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false,
            isOnConsole: (entries["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue ?? false,
            keyboard: keyboard, isLockScreenInFront: front.flatMap(pathOfProcess) == loginWindowPath)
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

/// Asks macOS which process is in front, at this very moment and from any thread.
///
/// `NSWorkspace` only hears about a change when the app's main loop turns, so between two keys its answer can
/// be an old one. `GetFrontProcess` asks the system each time. It's public but deprecated, and Swift doesn't
/// offer it any more, so it's looked up by name.
enum FrontProcess {
    /// `GetFrontProcess`: the serial number of the process in front.
    typealias FrontFunction = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>) -> OSErr
    /// `GetProcessPID`: which process a serial number stands for.
    typealias NumberFunction =
        @convention(c) (UnsafePointer<ProcessSerialNumber>, UnsafeMutablePointer<pid_t>) -> OSStatus

    /// Finds the process in front, looked up once.
    static let front: FrontFunction? = {
        // Among everything that's loaded (RTLD_DEFAULT); nil when macOS no longer has it.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetFrontProcess")
            // Its signature is as old as the Mac.
            .map { unsafeBitCast($0, to: FrontFunction.self) }
    }()
    /// Finds a process's number, looked up once.
    static let number: NumberFunction? = {
        // The same way.
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessPID")
            // The same again.
            .map { unsafeBitCast($0, to: NumberFunction.self) }
    }()

    /// The process in front; nil when there's none.
    static func current() -> pid_t? {
        // Without the two functions, what AppKit heard last is the best there is.
        guard let front, let number else { return NSWorkspace.shared.frontmostApplication?.processIdentifier }
        // The answers go here.
        var (serial, process) = (ProcessSerialNumber(), pid_t(0))
        // Both have to work.
        guard front(&serial) == noErr, number(&serial, &process) == noErr, process > 0 else { return nil }
        // That one.
        return process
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
