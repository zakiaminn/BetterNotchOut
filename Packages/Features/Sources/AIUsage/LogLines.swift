// Darwin provides memmem, which is as fast as memory allows.
import Darwin
// Foundation provides files.
import Foundation

/// Reads the new lines at the end of a log, a few megabytes at a time.
enum LogLines {
    /// How much is read at once.
    static let chunk = 4 * 1024 * 1024
    /// The longest line that's looked at; a line with a picture in it can be far longer and has no usage.
    static let longest = 16 * 1024 * 1024

    /// Goes through the lines that contain one of some words.
    ///
    /// Only the lines that matter are taken out, since most of a log is text and pictures. Nothing after
    /// the last line break is read: it's still being written.
    /// - Parameters:
    ///   - file: The log.
    ///   - offset: Where to begin.
    ///   - words: The words, as bytes.
    ///   - body: Gets each line. Returns false to stop.
    /// - Returns: Where to begin next time, or nil if the file can't be read.
    static func read(
        _ file: URL, from offset: UInt64, containing words: [[UInt8]], body: (UnsafeRawBufferPointer) -> Bool
    ) -> UInt64? {
        // Opened.
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        // Closed again.
        defer { try? handle.close() }
        // Where we left off.
        guard (try? handle.seek(toOffset: offset)) != nil else { return nil }
        // Up to where everything is read.
        var done = offset
        // The start of a line whose end hasn't been read yet.
        var rest = Data()
        // Piece by piece.
        while !Task.isCancelled {
            // Memory is given back after each piece.
            let more: Bool = autoreleasepool {
                // The next piece.
                guard let piece = try? handle.read(upToCount: chunk), !piece.isEmpty else { return false }
                // After what was left over.
                rest.append(piece)
                // How much of it is whole lines.
                let (used, goesOn) = rest.withUnsafeBytes { lines(in: $0, containing: words, body: body) }
                // Read.
                done += UInt64(used)
                // The start of the next line stays.
                rest = Data(rest.dropFirst(used))
                // An endless line isn't worth the memory: what's left of it later on is no JSON and skipped.
                if rest.count > longest {
                    // Left out.
                    done += UInt64(rest.count)
                    // Forgotten.
                    rest = Data()
                }
                // The next piece.
                return goesOn
            }
            // That's all.
            guard more else { break }
        }
        // Here next time.
        return done
    }

    /// Goes through the whole lines in some bytes.
    /// - Parameters:
    ///   - bytes: The bytes.
    ///   - words: The words a line must contain one of.
    ///   - body: Gets each line. Returns false to stop.
    /// - Returns: How many bytes are whole lines, and whether to go on.
    private static func lines(
        in bytes: UnsafeRawBufferPointer, containing words: [[UInt8]], body: (UnsafeRawBufferPointer) -> Bool
    ) -> (used: Int, goesOn: Bool) {
        // Nothing there, or no line break.
        guard let base = bytes.baseAddress, let last = lineBreak(in: bytes, before: bytes.count, from: 0) else {
            return (0, true)
        }
        // The bytes up to the last line break.
        let end = last + 1
        // Where to look next.
        var position = 0
        // The next place of each word; nil once there's none left.
        var places: [Int?] = words.map { find($0, in: bytes, from: 0, to: end) }
        // From one find to the next.
        while let hit = places.compactMap({ $0 }).min() {
            // Where its line starts.
            let start = lineBreak(in: bytes, before: hit, from: position).map { $0 + 1 } ?? position
            // Where it ends.
            let stop = memchr(base + hit, 10, end - hit).map { UnsafeRawPointer($0) - base } ?? end
            // The line.
            guard body(UnsafeRawBufferPointer(rebasing: bytes[start..<stop])) else { return (stop + 1, false) }
            // After it.
            position = min(stop + 1, end)
            // Words before that are used up.
            for index in words.indices {
                // Still ahead, or gone for good.
                guard let place = places[index], place < position else { continue }
                // The next one.
                places[index] = find(words[index], in: bytes, from: position, to: end)
            }
        }
        // Every whole line.
        return (end, true)
    }

    /// The last line break before a place.
    /// - Parameters:
    ///   - bytes: Where to look.
    ///   - end: Before here.
    ///   - start: Not before here.
    private static func lineBreak(in bytes: UnsafeRawBufferPointer, before end: Int, from start: Int) -> Int? {
        // Backwards; the C library's way of doing it is too new.
        var place = end - 1
        // Byte by byte.
        while place >= start {
            // There.
            if bytes[place] == 10 { return place }
            // One back.
            place -= 1
        }
        // None.
        return nil
    }

    /// Finds a word.
    /// - Parameters:
    ///   - word: The word.
    ///   - bytes: Where to look.
    ///   - start: From here.
    ///   - end: Up to here.
    /// - Returns: Where it is.
    static func find(_ word: [UInt8], in bytes: UnsafeRawBufferPointer, from start: Int, to end: Int) -> Int? {
        // Nowhere to look.
        guard let base = bytes.baseAddress, start < end else { return nil }
        // Found.
        return memmem(base + start, end - start, word, word.count).map { UnsafeRawPointer($0) - base }
    }

    /// Whether some bytes contain a word.
    /// - Parameters:
    ///   - bytes: The bytes.
    ///   - word: The word.
    static func contains(_ bytes: UnsafeRawBufferPointer, _ word: [UInt8]) -> Bool {
        // Anywhere.
        find(word, in: bytes, from: 0, to: bytes.count) != nil
    }

    /// Reads a line's JSON.
    /// - Parameters:
    ///   - type: What to read.
    ///   - line: The line.
    ///   - decoder: Reads JSON.
    static func decode<Value: Decodable>(
        _ type: Value.Type, from line: UnsafeRawBufferPointer, with decoder: JSONDecoder
    ) -> Value? {
        // Without copying: the line outlives the call.
        guard let base = line.baseAddress else { return nil }
        // As data.
        let data = Data(
            bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        // Odd lines are skipped.
        return try? decoder.decode(type, from: data)
    }

    /// A stable number for a text: the same in every run, unlike Swift's own hashes.
    /// - Parameter text: The text.
    static func fingerprint(_ text: String) -> UInt64 {
        // FNV-1a.
        text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01b3 }
    }
}
