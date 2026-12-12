import Foundation

/// Capture options shared by screenshots and screen recordings.
public enum CaptureSettings {
    /// The folder captures are saved to; empty means the system's screenshot folder.
    public static let folder = SettingKey<String>("capture.folder", default: "")
    /// The screenshot file-name pattern.
    public static let screenshotPattern = SettingKey<String>(
        "capture.screenshotPattern", default: "Screenshot {date} at {time}")
    /// The recording file-name pattern.
    public static let recordingPattern = SettingKey<String>(
        "capture.recordingPattern", default: "Recording {date} at {time}")
    /// Where the preview appears after a screenshot: `corner`, `notch` or `none`.
    public static let preview = SettingKey<String>("capture.preview", default: CapturePreviewPlacement.corner.rawValue)
    /// Which corner the preview uses: `bottomTrailing` or `bottomLeading`.
    public static let previewCorner = SettingKey<String>("capture.previewCorner", default: "bottomTrailing")
    /// Seconds the corner preview stays before the screenshot is saved on its own.
    public static let previewSeconds = SettingKey<Double>("capture.previewSeconds", default: 6)
    /// Whether screenshots are also copied to the clipboard.
    public static let copyToClipboard = SettingKey<Bool>("capture.copyToClipboard", default: false)
}

/// Where a screenshot's preview appears.
public enum CapturePreviewPlacement: String, CaseIterable, Sendable {
    /// A thumbnail in a corner, with buttons, saved when it goes away.
    case corner
    /// A popup from the notch; saved at once.
    case notch
    /// Nothing; saved at once.
    case none
}

/// Folders and file names for captures.
public enum CaptureFiles {
    /// The folder a capture goes to.
    /// - Parameter setting: The chosen folder's path, or empty for the system's screenshot folder.
    public static func folder(setting: String) -> URL {
        // A chosen folder that still exists.
        if !setting.isEmpty {
            // Its URL.
            let chosen = URL(fileURLWithPath: (setting as NSString).expandingTildeInPath, isDirectory: true)
            // Only if it's still there.
            if FileManager.default.fileExists(atPath: chosen.path) { return chosen }
        }
        // The folder set in the Screenshot app's options.
        if let location = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
            !location.isEmpty
        {
            // Its URL.
            let system = URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true)
            // Only if it's still there.
            if FileManager.default.fileExists(atPath: system.path) { return system }
        }
        // The system's default: the Desktop.
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    /// Fills a file-name pattern. `{date}` is 2026-12-11, `{time}` is 20.15.04, `{app}` is the app in
    /// front and `{n}` a counter; characters a file name can't hold are replaced.
    /// - Parameters:
    ///   - pattern: The pattern.
    ///   - date: When the capture was taken.
    ///   - app: The app in front.
    ///   - counter: The capture's number.
    ///   - timeZone: The time zone for the date and time.
    public static func name(
        pattern: String, date: Date, app: String, counter: Int, timeZone: TimeZone = .current
    ) -> String {
        // The date part.
        let dayFormat = Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()
        // The time part, as hours, minutes and seconds.
        var calendar = Calendar(identifier: .gregorian)
        // In the chosen zone.
        calendar.timeZone = timeZone
        // The time's pieces.
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        // Like the system's own names, with dots (colons can't be in Finder names).
        let time = String(format: "%02d.%02d.%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        // Fill each token.
        var name = pattern.replacingOccurrences(of: "{date}", with: date.formatted(dayFormat))
        // The time.
        name = name.replacingOccurrences(of: "{time}", with: time)
        // The app.
        name = name.replacingOccurrences(of: "{app}", with: app)
        // The counter.
        name = name.replacingOccurrences(of: "{n}", with: String(counter))
        // Slashes and colons would make folders or odd names.
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        // No leading dot (a hidden file) and no stray spaces.
        name = name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        // Never empty.
        return name.isEmpty ? "Capture" : name
    }

    /// A URL in the folder that doesn't exist yet: the name, or the name with " 2", " 3"… added.
    /// - Parameters:
    ///   - name: The file name without extension.
    ///   - fileExtension: The extension.
    ///   - folder: The folder.
    ///   - exists: Whether a path is taken (the file system by default).
    public static func unusedURL(
        name: String, fileExtension: String, in folder: URL,
        exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        // The plain name first.
        var candidate = folder.appendingPathComponent(name).appendingPathExtension(fileExtension)
        // The next number to try.
        var number = 2
        // Until one is free (bounded, in case the check always says taken).
        while exists(candidate) && number < 10_000 {
            // The numbered name.
            candidate = folder.appendingPathComponent("\(name) \(number)").appendingPathExtension(fileExtension)
            // Next.
            number += 1
        }
        // The free one.
        return candidate
    }
}
