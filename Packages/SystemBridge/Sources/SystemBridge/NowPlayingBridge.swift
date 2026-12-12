// Foundation provides Process, Pipe, FileHandle and JSONSerialization.
import Foundation

/// One item's details, as MediaRemote reports them (MUS-01).
public struct NowPlayingInfo: Sendable, Equatable {
    /// The title; empty when the app gave none.
    public var title: String
    /// The artist (a channel name for web video); empty when unknown.
    public var artist: String
    /// The album; empty when unknown.
    public var album: String
    /// Length in seconds, when known.
    public var duration: TimeInterval?
    /// Position in seconds at `timestamp`, when known.
    public var elapsed: TimeInterval?
    /// When `elapsed` was measured.
    public var timestamp: Date?
    /// Playback speed: 1 is normal, 0 is paused; nil when the app doesn't say.
    public var playbackRate: Double?
    /// The app's shuffle mode number, when it has one.
    public var shuffleMode: Int?
    /// The app's repeat mode number, when it has one.
    public var repeatMode: Int?
    /// MediaRemote's media type ("MRMediaRemoteMediaTypeMusic"…), when given.
    public var mediaType: String?
    /// Whether the item is an advertisement.
    public var isAdvertisement: Bool
    /// Identifies the artwork, so it's decoded only when it changes.
    public var artworkID: String?

    /// Creates item details.
    /// - Parameters:
    ///   - title: The title.
    ///   - artist: The artist.
    ///   - album: The album.
    ///   - duration: Length in seconds.
    ///   - elapsed: Position in seconds at `timestamp`.
    ///   - timestamp: When `elapsed` was measured.
    ///   - playbackRate: Playback speed.
    ///   - shuffleMode: Shuffle mode number.
    ///   - repeatMode: Repeat mode number.
    ///   - mediaType: Media type.
    ///   - isAdvertisement: Whether it's an advertisement.
    ///   - artworkID: The artwork's identity.
    public init(
        title: String = "", artist: String = "", album: String = "", duration: TimeInterval? = nil,
        elapsed: TimeInterval? = nil, timestamp: Date? = nil, playbackRate: Double? = nil, shuffleMode: Int? = nil,
        repeatMode: Int? = nil, mediaType: String? = nil, isAdvertisement: Bool = false, artworkID: String? = nil
    ) {
        // Store the title.
        self.title = title
        // Store the artist.
        self.artist = artist
        // Store the album.
        self.album = album
        // Store the length.
        self.duration = duration
        // Store the position.
        self.elapsed = elapsed
        // Store when it was measured.
        self.timestamp = timestamp
        // Store the speed.
        self.playbackRate = playbackRate
        // Store the shuffle mode.
        self.shuffleMode = shuffleMode
        // Store the repeat mode.
        self.repeatMode = repeatMode
        // Store the media type.
        self.mediaType = mediaType
        // Store the advertisement flag.
        self.isAdvertisement = isAdvertisement
        // Store the artwork's identity.
        self.artworkID = artworkID
    }

    /// The position at `date`, worked out from the last report and the playback speed, clamped to
    /// the item's length.
    /// - Parameters:
    ///   - date: The moment to compute for.
    ///   - isPlaying: Whether the app is playing (a paused item doesn't move).
    public func position(at date: Date, isPlaying: Bool) -> TimeInterval? {
        // No position reported, nothing to compute.
        guard let elapsed else { return nil }
        // Moving only while playing, at the reported speed (1 when not reported).
        let rate = isPlaying ? (playbackRate ?? 1) : 0
        // Time since the report.
        let since = timestamp.map { date.timeIntervalSince($0) } ?? 0
        // Where it is now, never before the start.
        let position = max(0, elapsed + since * rate)
        // Never past the end.
        if let duration, duration > 0 { return min(position, duration) }
        // Unknown length: unbounded.
        return position
    }

    /// Whether two reports describe the same item (title, artist, album and length), ignoring
    /// position. Content identifiers aren't used: browsers change them on every report.
    /// - Parameters:
    ///   - other: The other report.
    ///   - trim: Seconds the lengths may differ by, for apps that report a song's full length and
    ///     then a shorter one. Zero allows only rounding.
    public func isSameItem(as other: NowPlayingInfo, trim: TimeInterval = 0) -> Bool {
        // The names.
        guard title == other.title, artist == other.artist, album == other.album else { return false }
        // The same length.
        if Self.roughlyEqual(duration, other.duration) { return true }
        // A trimmed one, when both are known.
        guard let duration, let otherDuration = other.duration else { return false }
        // Within the allowance.
        return abs(duration - otherDuration) <= trim
    }

    /// Whether two optional lengths are equal to within a second (apps round differently).
    /// - Parameters:
    ///   - lhs: One length.
    ///   - rhs: The other.
    static func roughlyEqual(_ lhs: TimeInterval?, _ rhs: TimeInterval?) -> Bool {
        // Both missing, or both present and close.
        switch (lhs, rhs) {
        // Neither has a length.
        case (nil, nil): return true
        // Both have one: within a second.
        case (let lhs?, let rhs?): return abs(lhs - rhs) < 1
        // Only one has a length.
        default: return false
        }
    }
}

/// Everything MediaRemote says about the playing app at one moment.
public struct NowPlayingState: Sendable, Equatable {
    /// Whether the app is playing (not paused).
    public var isPlaying: Bool
    /// The app's process ID, when there is one.
    public var processID: Int32?
    /// The app's bundle ID, when MediaRemote gives one.
    public var bundleID: String?
    /// The parent app's bundle ID, for web views and helper processes.
    public var parentBundleID: String?
    /// The item's details; nil when nothing is loaded.
    public var info: NowPlayingInfo?
    /// The artwork's bytes, present only when the artwork changed since the last message.
    public var artwork: Data?

    /// Creates a state.
    /// - Parameters:
    ///   - isPlaying: Whether it's playing.
    ///   - processID: The app's process ID.
    ///   - bundleID: The app's bundle ID.
    ///   - parentBundleID: The parent app's bundle ID.
    ///   - info: The item's details.
    ///   - artwork: New artwork bytes.
    public init(
        isPlaying: Bool, processID: Int32? = nil, bundleID: String? = nil, parentBundleID: String? = nil,
        info: NowPlayingInfo? = nil, artwork: Data? = nil
    ) {
        // Store the playing flag.
        self.isPlaying = isPlaying
        // Store the process ID.
        self.processID = processID
        // Store the bundle ID.
        self.bundleID = bundleID
        // Store the parent's bundle ID.
        self.parentBundleID = parentBundleID
        // Store the details.
        self.info = info
        // Store the artwork.
        self.artwork = artwork
    }
}

/// One message from the adapter.
public enum NowPlayingMessage: Sendable, Equatable {
    /// The adapter started and MediaRemote answers.
    case ready
    /// The current state.
    case state(NowPlayingState)
    /// The adapter can't work and is exiting.
    case error(String)
}

/// A transport command for the playing app (MUS-03, MUS-10).
public enum NowPlayingCommand: Sendable, Equatable {
    /// Play.
    case play
    /// Pause.
    case pause
    /// Play or pause.
    case togglePlayPause
    /// Stop.
    case stop
    /// Next track.
    case nextTrack
    /// Previous track (or back to the start).
    case previousTrack
    /// Next shuffle mode.
    case advanceShuffle
    /// Next repeat mode.
    case advanceRepeat
    /// Back 15 seconds.
    case skipBackward
    /// Forward 15 seconds.
    case skipForward
    /// Jump to a position in seconds.
    case seek(TimeInterval)
    /// Change the playback speed (MUS-11); the adapter keeps it between 0.5× and 2×.
    case rate(Double)
    /// Send the current state again even if unchanged.
    case refresh

    /// The line the adapter reads.
    public var line: String {
        // One word per command; seek adds its position.
        switch self {
        // Play.
        case .play: "play"
        // Pause.
        case .pause: "pause"
        // Play or pause.
        case .togglePlayPause: "toggle"
        // Stop.
        case .stop: "stop"
        // Next track.
        case .nextTrack: "next"
        // Previous track.
        case .previousTrack: "previous"
        // Shuffle.
        case .advanceShuffle: "shuffle"
        // Repeat.
        case .advanceRepeat: "repeat"
        // Back 15 s.
        case .skipBackward: "back15"
        // Forward 15 s.
        case .skipForward: "forward15"
        // Seek, never to a negative or non-finite position.
        case .seek(let position): "seek \(position.isFinite ? max(0, position) : 0)"
        // Speed, 1× when not a real number.
        case .rate(let rate): "rate \(rate.isFinite ? rate : 1)"
        // Refresh.
        case .refresh: "refresh"
        }
    }
}

/// Decodes the adapter's JSON lines. Pure, so every rule is unit-tested.
public enum NowPlayingProtocol {
    /// Decodes one line; nil for anything unrecognized.
    /// - Parameter line: One line of the adapter's output.
    public static func parse(_ line: some StringProtocol) -> NowPlayingMessage? {
        // JSON needs bytes.
        guard let data = String(line).data(using: .utf8),
            // An object at the top level.
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            // With a type.
            let type = object["type"] as? String
        else { return nil }
        // Pick by type.
        switch type {
        // Started.
        case "ready": return .ready
        // Failing.
        case "error": return .error(object["message"] as? String ?? "unknown error")
        // A state.
        case "state": return .state(state(from: object))
        // Unknown types are ignored, so newer adapters stay compatible.
        default: return nil
        }
    }

    /// Builds a state from a decoded "state" object.
    /// - Parameter object: The decoded JSON object.
    static func state(from object: [String: Any]) -> NowPlayingState {
        // The item's fields, when present.
        let fields = object["info"] as? [String: Any]
        // Decode them.
        let info = fields.map(info(from:))
        // The artwork, when sent.
        let artwork = (object["artwork"] as? String).flatMap { Data(base64Encoded: $0) }
        // Combine.
        return NowPlayingState(
            isPlaying: object["playing"] as? Bool ?? false,
            processID: (object["pid"] as? NSNumber).map { Int32(truncating: $0) },
            bundleID: nonEmpty(object["bundleID"]),
            parentBundleID: nonEmpty(object["parentBundleID"]),
            info: info,
            artwork: artwork)
    }

    /// Builds item details from the "info" object.
    /// - Parameter fields: The decoded fields.
    static func info(from fields: [String: Any]) -> NowPlayingInfo {
        // Each field, with a type check.
        NowPlayingInfo(
            title: fields["title"] as? String ?? "",
            artist: fields["artist"] as? String ?? "",
            album: fields["album"] as? String ?? "",
            duration: number(fields["duration"]),
            elapsed: number(fields["elapsed"]),
            timestamp: number(fields["timestamp"]).map { Date(timeIntervalSince1970: $0) },
            playbackRate: number(fields["rate"]),
            shuffleMode: number(fields["shuffle"]).map { Int($0) },
            repeatMode: number(fields["repeat"]).map { Int($0) },
            mediaType: nonEmpty(fields["mediaType"]),
            isAdvertisement: (fields["isAdvertisement"] as? NSNumber)?.boolValue ?? false,
            artworkID: nonEmpty(fields["artworkID"]))
    }

    /// A finite number from a JSON value, or nil.
    /// - Parameter value: The decoded value.
    static func number(_ value: Any?) -> Double? {
        // JSON numbers decode as NSNumber.
        guard let number = value as? NSNumber else { return nil }
        // Its value.
        let double = number.doubleValue
        // Infinite or NaN values are as good as missing.
        return double.isFinite ? double : nil
    }

    /// A non-empty string from a JSON value, or nil.
    /// - Parameter value: The decoded value.
    static func nonEmpty(_ value: Any?) -> String? {
        // Only strings.
        guard let string = value as? String, !string.isEmpty else { return nil }
        // Keep it.
        return string
    }
}

/// Runs the Now Playing adapter (docs/adr/0003-now-playing-through-system-perl.md): starts the
/// system perl with our library, streams its messages and sends it commands.
///
/// An actor, so the process and its pipes are only touched from one place. The adapter exits by
/// itself when its stdin closes, so it never outlives this object or the app.
public actor NowPlayingBridge {
    /// The bridge's kill switch (`SystemBridge.NowPlaying.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "NowPlaying")
    /// The system perl, one of the processes MediaRemote still answers.
    public static let perlPath = "/usr/bin/perl"
    /// The adapter library's file name inside the app's Frameworks folder.
    public static let adapterFileName = "libBNOMediaAdapter.dylib"

    /// The script perl runs: load the library given as the first argument and call its entry
    /// point, which never returns.
    static let script = """
        use DynaLoader;
        my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
        my $run = DynaLoader::dl_find_symbol($lib, "bno_media_adapter_run") or die "entry point missing";
        DynaLoader::dl_install_xsub("main::run", $run);
        run();
        """

    /// The running perl process, if any.
    private var process: Process?
    /// Its stdin, where commands go.
    private var input: FileHandle?
    /// Reads its stdout.
    private var reader: Task<Void, Never>?

    /// Creates an idle bridge.
    public init() {}

    /// Where the adapter library is in an app bundle.
    /// - Parameter bundle: The app's bundle.
    public static func adapterURL(in bundle: Bundle = .main) -> URL? {
        // Contents/Frameworks/libBNOMediaAdapter.dylib.
        bundle.privateFrameworksURL?.appendingPathComponent(adapterFileName)
    }

    /// Whether the bridge can run: not switched off, and both perl and the library are there.
    /// - Parameters:
    ///   - adapterURL: The library's location.
    ///   - defaults: Where the kill switch is read.
    public static func availability(adapterURL: URL?, defaults: UserDefaults = .standard) -> BridgeAvailability {
        // Switched off by the user or a maintainer.
        if killSwitch.isEngaged(in: defaults) { return .killed }
        // The system perl must exist.
        guard FileManager.default.isExecutableFile(atPath: perlPath) else { return .frameworkMissing(path: perlPath) }
        // So must our library.
        guard let adapterURL, FileManager.default.fileExists(atPath: adapterURL.path) else {
            // Name what's missing.
            return .frameworkMissing(path: adapterURL?.path ?? adapterFileName)
        }
        // Ready.
        return .available
    }

    /// Starts the adapter, stopping any previous one, and streams its messages until it exits or
    /// `stop()` is called.
    /// - Parameter adapterURL: The library's location.
    /// - Returns: The adapter's messages; the stream ends when the process does.
    public func start(adapterURL: URL) throws -> AsyncStream<NowPlayingMessage> {
        // One adapter at a time.
        stop()
        // The process.
        let process = Process()
        // The system perl.
        process.executableURL = URL(fileURLWithPath: Self.perlPath)
        // No warnings, our script, then the library's path as its argument.
        process.arguments = ["-X", "-e", Self.script, adapterURL.path]
        // Nothing from the app's environment is needed.
        process.environment = [:]
        // Commands go in here.
        let stdin = Pipe()
        // Messages come out here.
        let stdout = Pipe()
        // Attach stdin.
        process.standardInput = stdin
        // Attach stdout.
        process.standardOutput = stdout
        // perl's own complaints aren't needed; failures arrive as messages or as the stream ending.
        process.standardError = FileHandle.nullDevice
        // Launch it.
        try process.run()
        // Keep it.
        self.process = process
        // Keep its stdin.
        input = stdin.fileHandleForWriting
        // Writing after the adapter dies must fail with an error, not send SIGPIPE, whose default
        // action would end the app.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        // The stream and its feeder.
        let (stream, continuation) = AsyncStream<NowPlayingMessage>.makeStream(bufferingPolicy: .bufferingNewest(8))
        // The read end of stdout.
        let output = stdout.fileHandleForReading
        // Read lines in the background until the pipe closes.
        reader = Task.detached {
            // Each line as it arrives.
            do {
                // Lines of any length (artwork lines are long).
                for try await line in output.bytes.lines {
                    // Decode, skipping unknown lines.
                    if let message = NowPlayingProtocol.parse(line) { continuation.yield(message) }
                }
            } catch {
                // A read error ends the stream like an exit does.
            }
            // The process is gone (or stopping): end the stream.
            continuation.finish()
        }
        // Hand the stream back.
        return stream
    }

    /// Sends a command; ignored when the adapter isn't running.
    /// - Parameter command: The command.
    public func send(_ command: NowPlayingCommand) {
        // Only while running.
        guard let input, process?.isRunning == true else { return }
        // One line per command.
        let line = Data((command.line + "\n").utf8)
        // A closed pipe throws; the stream's end reports that separately.
        try? input.write(contentsOf: line)
    }

    /// Stops the adapter and ends its stream.
    public func stop() {
        // Closing stdin makes the adapter exit by itself.
        try? input?.close()
        // Forget the pipe.
        input = nil
        // A backstop in case it's stuck.
        if let process, process.isRunning { process.terminate() }
        // Forget the process.
        process = nil
        // Stop reading.
        reader?.cancel()
        // Forget the reader.
        reader = nil
    }

    /// Whether the adapter is running.
    public var isRunning: Bool {
        // Ask the process.
        process?.isRunning ?? false
    }
}
