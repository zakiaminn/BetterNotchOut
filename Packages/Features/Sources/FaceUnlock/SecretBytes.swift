// Darwin provides memset_s and mlock.
import Darwin
// Foundation provides Data and NSLock.
import Foundation

/// A password in memory that can be wiped.
///
/// A Swift `String` can't be: copies of it stay in memory until something else happens to be written
/// there. This holds the password in memory pages of its own that are kept out of the swap file, and fills
/// them with zeros as soon as the password has been used, or when the object goes away.
///
/// The system's own functions (the password field, OpenDirectory, the keyboard events) make copies that
/// nobody but macOS can wipe. The security notes say so.
final class SecretBytes: @unchecked Sendable {
    /// The password as UTF-8. Only read and written under the lock.
    private let bytes: UnsafeMutableRawBufferPointer
    /// How many of them are the password; zero once it's wiped.
    private var count: Int
    /// Whether macOS keeps the memory out of the swap file. If it doesn't, the swap file is at least always
    /// encrypted.
    private let isPinned: Bool
    /// Guards the memory and the count, since typing happens away from the main thread.
    private let lock = NSLock()

    /// Whether there's nothing in it, or nothing any more.
    var isEmpty: Bool {
        // Read safely.
        lock.withLock { count == 0 }
    }

    /// Makes room, with nothing in it yet.
    /// - Parameter length: How many bytes will fit.
    private init(room length: Int) {
        // The size of a memory page.
        let page = Int(getpagesize())
        // Whole pages, so nobody else's memory shares them: they're locked and unlocked as a whole.
        bytes = .allocate(byteCount: (length / page + 1) * page, alignment: page)
        // Nothing left over from before.
        memset_s(bytes.baseAddress, bytes.count, 0, bytes.count)
        // Kept out of the swap file.
        isPinned = mlock(bytes.baseAddress, bytes.count) == 0
        // Empty.
        count = 0
    }

    /// Copies bytes into memory of its own.
    /// - Parameter data: The password as UTF-8.
    convenience init(_ data: some Collection<UInt8>) {
        // Enough for all of it.
        self.init(room: data.count)
        // The password.
        bytes.copyBytes(from: data)
        // Its length.
        count = data.count
    }

    /// Copies what somebody typed.
    /// - Parameter text: The password.
    convenience init(typed text: String) {
        // Changeable, which `withUTF8` asks for. Swift may make a copy of its own there, which is as
        // short-lived as the text itself and can't be wiped either.
        var text = text
        // Enough for all of it.
        self.init(room: text.utf8.count)
        // Read where the letters are, without an array in between that nobody would wipe.
        text.withUTF8 { letters in
            // The password.
            bytes.copyMemory(from: UnsafeRawBufferPointer(letters))
            // Its length.
            count = letters.count
        }
    }

    /// Wiped and given back.
    deinit {
        // Zeros.
        memset_s(bytes.baseAddress, bytes.count, 0, bytes.count)
        // May be swapped again.
        if isPinned { munlock(bytes.baseAddress, bytes.count) }
        // Given back.
        bytes.deallocate()
    }

    /// Fills the memory with zeros. After this there's no password.
    func wipe() {
        // Safely.
        lock.withLock {
            // `memset_s` isn't left out by the optimizer.
            memset_s(bytes.baseAddress, bytes.count, 0, bytes.count)
            // Nothing left.
            count = 0
        }
    }

    /// Lends the password as UTF-8. The bytes must not be kept.
    /// - Parameter body: What to do with them.
    func withBytes<Result>(_ body: (UnsafeRawBufferPointer) throws -> Result) rethrows -> Result {
        // Nobody wipes them meanwhile.
        try lock.withLock { try body(UnsafeRawBufferPointer(rebasing: bytes[0..<count])) }
    }

    /// Lends the password piece by piece as UTF-16, the way keyboard events carry text. The memory for
    /// the pieces is wiped afterwards.
    /// - Parameters:
    ///   - limit: The most units in one piece.
    ///   - body: What to do with a piece; returning false ends it.
    /// - Returns: Whether every piece was used.
    func forEachPiece(limit: Int, _ body: (UnsafeBufferPointer<UInt16>) -> Bool) -> Bool {
        // Nobody wipes the password meanwhile.
        lock.withLock {
            // Nothing to use.
            guard count > 0 else { return false }
            // One piece, reused for all of them. A character outside the basic plane takes two units.
            let piece = UnsafeMutableBufferPointer<UInt16>.allocate(capacity: max(limit, 2))
            // Wiped and given back at the end, however that comes about.
            defer {
                // Zeros.
                memset_s(piece.baseAddress, piece.count * 2, 0, piece.count * 2)
                // Given back.
                piece.deallocate()
            }
            // How much is in it.
            var filled = 0
            // The bytes, one after another.
            var source = bytes[0..<count].makeIterator()
            // Reads characters from them.
            var decoder = UTF8()
            // Until the end.
            while true {
                // The next character.
                switch decoder.decode(&source) {
                // One more.
                case .scalarValue(let scalar):
                    // Its units.
                    let units = UTF16.width(scalar)
                    // It doesn't fit any more: use what's there first.
                    if filled + units > piece.count {
                        // Used.
                        guard body(UnsafeBufferPointer(rebasing: piece[0..<filled])) else { return false }
                        // Empty again.
                        filled = 0
                    }
                    // Added.
                    for unit in String(scalar).utf16 {
                        // One unit.
                        piece[filled] = unit
                        // Counted.
                        filled += 1
                    }
                // The end.
                case .emptyInput:
                    // The rest.
                    return filled == 0 || body(UnsafeBufferPointer(rebasing: piece[0..<filled]))
                // Not text. Nothing we stored, so nothing we type.
                case .error: return false
                }
            }
        }
    }
}
