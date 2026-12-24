// Foundation provides data and JSON.
import Foundation
// NotchKit provides the settings and popups.
import NotchKit
// Swift Testing provides @Test and #expect.
import Testing

// The features under test.
@testable import IslandMessages
@testable import LocalAPI

/// A plain socket, as any program could open.
private struct Client: Sendable {
    /// The socket, or -1.
    let socket: Int32

    /// Connects to an address, or gives up after eight seconds.
    /// - Parameters:
    ///   - address: An IPv4 address.
    ///   - port: The port.
    init?(_ address: String = "127.0.0.1", port: Int) {
        // TCP.
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        // Never wait for long.
        var patience = timeval(tv_sec: 8, tv_usec: 0)
        // For answers.
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        // For connecting.
        setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        // Writing to a closed connection is an error, not a signal.
        var on: Int32 = 1
        // Set.
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // Where to.
        var target = sockaddr_in()
        // IPv4.
        target.sin_family = sa_family_t(AF_INET)
        // The port, in network order.
        target.sin_port = UInt16(port).bigEndian
        // The address.
        inet_pton(AF_INET, address, &target.sin_addr)
        // Connected.
        let result = withUnsafePointer(to: &target) { pointer in
            // As the general kind of address.
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                // Now.
                connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        // Refused.
        guard result == 0 else {
            // Closed.
            close(socket)
            // Nobody there.
            return nil
        }
        // Kept.
        self.socket = socket
    }

    /// Sends bytes.
    /// - Parameter text: The bytes.
    func send(_ text: String) {
        // All at once.
        _ = text.withCString { Darwin.send(socket, $0, strlen($0), 0) }
    }

    /// The next line, "" when the connection was closed, or nil when nothing came.
    func line() -> String? {
        // Byte by byte: lines are short.
        var bytes: [UInt8] = []
        // Until its end.
        while true {
            // One.
            var byte: UInt8 = 0
            // Read.
            let count = recv(socket, &byte, 1, 0)
            // Closed; what was reset is closed too.
            if count == 0 || (count < 0 && errno == ECONNRESET) { return String(decoding: bytes, as: UTF8.self) }
            // Nothing came.
            if count < 0 { return nil }
            // The end.
            if byte == UInt8(ascii: "\n") { return String(decoding: bytes, as: UTF8.self) }
            // More of it.
            bytes.append(byte)
        }
    }

    /// Hangs up.
    func hangUp() {
        // Closed.
        close(socket)
    }
}

/// NOTI-09 and APP-10: programs, links and Shortcuts show messages, and can't do anything else.
/// One test at a time: a port that one gives up could otherwise be the next one's.
@MainActor
@Suite(.serialized)
struct LocalAPITests {
    /// The right one, for every test.
    private nonisolated static let key = String(repeating: "ab", count: 32)

    /// Everything a test looks at.
    @MainActor private struct Rig {
        /// The feature.
        let feature: LocalAPIFeature
        /// Its services.
        let harness: FeatureHarness
        /// The Keychain.
        let secrets: MemorySecretStore
        /// What Settings says.
        let status: LocalAPIStatus

        /// The port it listens on.
        var port: Int? {
            // Only while it does.
            if case .listening(let port) = status.state { port } else { nil }
        }
    }

    /// A started feature on a free port.
    /// - Parameters:
    ///   - hasToken: Whether the user made a token.
    ///   - limits: What a program may use up.
    private func makeRig(hasToken: Bool = true, limits: LocalAPIServer.Limits = .init()) async throws -> Rig {
        // Services.
        let harness = FeatureHarness(LocalAPIFeature.id)
        // Any free port.
        harness.settings[LocalAPISettings.port] = 0
        // The double.
        let secrets = MemorySecretStore()
        // Made.
        if hasToken {
            // In the Keychain.
            secrets.setSecret(Self.key, for: LocalAPIToken.account)
            // Known.
            harness.settings[LocalAPISettings.tokenDate] = 1
        }
        // Its own.
        let status = LocalAPIStatus()
        // The feature.
        let feature = LocalAPIFeature(context: harness.context, secrets: secrets, status: status, limits: limits)
        // Started.
        try await feature.start()
        // Ready.
        return Rig(feature: feature, harness: harness, secrets: secrets, status: status)
    }

    /// A request with the right token.
    /// - Parameter fields: The rest of the object.
    private static func request(_ fields: String) -> String {
        // One line.
        #"{"token":"\#(key)",\#(fields)}"# + "\n"
    }

    /// Sends text over a new connection and collects the answers.
    /// - Parameters:
    ///   - text: What to send.
    ///   - port: Where to.
    ///   - count: How many lines to read; "" stands for a closed connection.
    private func ask(_ text: String, port: Int, count: Int = 1) async -> [String?] {
        // Off the main actor: sockets wait.
        await Task.detached {
            // Connected.
            guard let client = Client(port: port) else { return ["refused"] }
            // Closed afterwards.
            defer { client.hangUp() }
            // Sent.
            client.send(text)
            // Answers.
            return (0..<count).map { _ in client.line() }
        }.value
    }

    /// Off by default, and without a token nothing listens, not even with the feature on.
    @Test func needsAToken() async throws {
        // Off.
        #expect(!LocalAPIFeature.isEnabledByDefault && !IslandMessagesFeature.isEnabledByDefault)
        // On, without a token.
        let rig = try await makeRig(hasToken: false)
        // Nothing listens.
        #expect(rig.status.state == .noToken)
        // The user makes one.
        #expect(LocalAPIToken.renew(in: rig.secrets, settings: rig.harness.settings))
        // It listens.
        #expect(await rig.harness.eventually { rig.port != nil })
        // 256 bits.
        let token = try #require(rig.secrets.secret(for: LocalAPIToken.account))
        // As text.
        #expect(token.count == 64 && token.allSatisfy(\.isHexDigit))
        // Only the date is in the settings.
        #expect(!rig.harness.settings.defaults.dictionaryRepresentation().values.contains { "\($0)".contains(token) })
        // Never the same twice.
        #expect(LocalAPIToken.make() != LocalAPIToken.make())
        // Stopped.
        await rig.feature.stop()
        // Nothing left.
        #expect(rig.harness.context.resources.isEmpty && rig.status.state == .off)
    }

    /// A program shows, changes and removes a message.
    @Test func showsMessages() async throws {
        // Started.
        let rig = try await makeRig()
        // Listening.
        let port = try #require(rig.port)
        // Several on one connection.
        let answers = await ask(
            Self.request(#""command":"status""#)
                + Self.request(#""command":"show","title":"Build","message":"Half","progress":0.5,"id":"b""#)
                + Self.request(#""command":"show","title":"Build","message":"Done","id":"b","seconds":2"#)
                + Self.request(#""command":"hide","id":"b""#) + Self.request(#""command":"hide","id":"b""#),
            port: port, count: 5)
        // The app says who it is, and nothing about the user.
        #expect(answers[0]?.contains(#""app":"BetterNotchOut","commands":["status","show","hide"],"ok":true"#) == true)
        // Done.
        #expect(answers[1...3].allSatisfy { $0 == #"{"ok":true}"# })
        // Gone already.
        #expect(answers[4] == #"{"error":"unknown id","ok":false}"#)
        // Two popups in one place.
        #expect(rig.harness.said == ["Build", "Build"])
        // The second takes the place of the first.
        #expect(rig.harness.popups.popups.map(\.group) == ["localAPI.b", "localAPI.b"])
        // Stopped.
        await rig.feature.stop()
        // Nobody answers any more.
        #expect(await ask(Self.request(#""command":"status""#), port: port) == ["refused"])
    }

    /// The command that Settings shows works as it is, pasted into a shell.
    @Test func runsTheExample() async throws {
        // Started.
        let rig = try await makeRig()
        // With the port of now.
        let command = LocalAPIExampleRow.command(port: try #require(rig.port))
        // What it prints.
        let answer = try await Task.detached {
            // A shell.
            let shell = Process()
            // The one every Mac has.
            shell.executableURL = URL(filePath: "/bin/zsh")
            // Without the user's own setup.
            shell.arguments = ["-f", "-c", command]
            // As the user would set it.
            shell.environment = ["TOKEN": Self.key, "PATH": "/usr/bin:/bin"]
            // Its output.
            let output = Pipe()
            // Read here.
            shell.standardOutput = output
            // Go.
            try shell.run()
            // Until it ends.
            return try output.fileHandleForReading.readToEnd().map { String(decoding: $0, as: UTF8.self) }
        }.value
        // Shown, and said so.
        #expect(answer == #"{"ok":true}"# + "\n" && rig.harness.said == ["Build finished"])
        // Stopped.
        await rig.feature.stop()
    }

    /// Without the right token there is no answer worth having, and the connection ends.
    @Test(arguments: [
        // No token, an empty one, a wrong one, half of the right one.
        #"{"command":"status"}"#, #"{"token":"","command":"status"}"#, #"{"token":"abab","command":"status"}"#,
        // The right one with something behind it, and one that isn't text.
        #"{"token":"\#(String(repeating: "ab", count: 32))0","command":"status"}"#, #"{"token":1,"command":"status"}"#,
        // What a web page can make a browser send.
        "POST / HTTP/1.1", "GET /?token= HTTP/1.1",
        // Not JSON at all.
        "", "\u{1}\u{2}", "[[[[[[",
    ]) func refusesStrangers(line: String) async throws {
        // Started.
        let rig = try await makeRig()
        // The line, then a good one behind it, as a web page would do in a body.
        let answers = await ask(
            line + "\n" + Self.request(#""command":"show","title":"Hi""#), port: try #require(rig.port), count: 2)
        // Refused, then closed: the good one is never looked at.
        #expect(answers == [#"{"error":"wrong or missing token","ok":false}"#, ""])
        // Nothing on the island.
        #expect(rig.harness.said.isEmpty)
        // Stopped.
        await rig.feature.stop()
    }

    /// Commands that don't exist don't become others, and limits hold.
    @Test func refusesRequests() async throws {
        // Started.
        let rig = try await makeRig()
        // Each one, and what's wrong with it.
        for (fields, reason) in [
            // There are no such commands.
            (#""command":"run","title":"ls""#, "unknown command or wrong field"),
            (#""command":"open","title":"/etc/passwd""#, "unknown command or wrong field"),
            (#""command":"SHOW","title":"x""#, "unknown command or wrong field"),
            // Wrong kinds.
            (#""command":"show","title":{"a":1}"#, "unknown command or wrong field"),
            // Limits.
            (#""command":"show""#, "title missing"),
            (#""command":"show","title":"\#(String(repeating: "x", count: 121))""#, "title longer than 120 characters"),
            (
                #""command":"show","title":"x","message":"\#(String(repeating: "x", count: 501))""#,
                "message longer than 500 characters"
            ), (#""command":"show","title":"x","seconds":60"#, "seconds must be 1 to 10"),
            (#""command":"show","title":"x","id":"\#(String(repeating: "x", count: 65))""#, "id too long"),
        ] {
            // Asked.
            let answers = await ask(Self.request(fields), port: try #require(rig.port))
            // Told.
            #expect(answers == [#"{"error":"\#(reason)","ok":false}"#])
        }
        // Nothing on the island.
        #expect(rig.harness.said.isEmpty)
        // Stopped.
        await rig.feature.stop()
    }

    /// Bursts, guesses, endless lines and silent or many connections are cut off.
    @Test func limitsUse() async throws {
        // Tight, except for the time: on a busy Mac everything below can take a while.
        let limits = LocalAPIServer.Limits(
            line: 400, connections: 2, silence: .seconds(60), requests: (3, 0.01), wrongTokens: (2, 0.01))
        // Started.
        let rig = try await makeRig(limits: limits)
        // Listening.
        let port = try #require(rig.port)
        // Five at once.
        let burst = await ask(String(repeating: Self.request(#""command":"status""#), count: 5), port: port, count: 5)
        // Three pass.
        #expect(burst.filter { $0?.contains(#""ok":true"#) == true }.count == 3)
        // The others are told.
        #expect(burst.last == #"{"error":"too many requests","ok":false}"#)
        // Guesses.
        var guesses: [String?] = []
        // Four.
        for _ in 0..<4 { guesses += await ask(#"{"token":"x"}"# + "\n", port: port) }
        // The third gets silence and a closed door.
        #expect(guesses.map { $0 == "" } == [false, false, true, true])
        // A line without an end.
        #expect(
            await ask(String(repeating: "x", count: 2_000), port: port) == [#"{"error":"line too long","ok":false}"#])
        // Two connections that say nothing.
        let silent = await Task.detached { [Client(port: port), Client(port: port)] }.value
        // Both open by now, and the ones before gone.
        #expect(await rig.harness.eventually { await rig.feature.server?.connectionCount == 2 })
        // The third is dropped.
        #expect(await ask(Self.request(#""command":"status""#), port: port) == [""])
        // They leave.
        for client in silent { client?.hangUp() }
        // Then there's room again.
        #expect(
            await rig.harness.eventually {
                // Answered, if only with "too many".
                await ask(Self.request(#""command":"status""#), port: port).first??.contains("too many") == true
            })
        // Stopped.
        await rig.feature.stop()
    }

    /// A connection that says nothing is closed after a while.
    @Test func closesSilentConnections() async throws {
        // A short while.
        let rig = try await makeRig(limits: LocalAPIServer.Limits(silence: .milliseconds(200)))
        // Listening.
        let port = try #require(rig.port)
        // The server hangs up, without a word.
        #expect(await Task.detached { Client(port: port)?.line() }.value == "")
        // Stopped.
        await rig.feature.stop()
    }

    /// Only this Mac's loopback address answers; the one other computers see doesn't.
    @Test func staysOnThisMac() async throws {
        // Started.
        let rig = try await makeRig()
        // Listening.
        let port = try #require(rig.port)
        // On loopback.
        #expect(await ask(Self.request(#""command":"status""#), port: port).first??.contains(#""ok":true"#) == true)
        // Every other address this Mac has.
        let addresses = Host.current().addresses.filter { $0.contains(".") && !$0.hasPrefix("127.") }
        // Each one.
        for address in addresses {
            // Nobody there.
            #expect(await Task.detached { Client(address, port: port) == nil }.value)
        }
        // Not by address alone.
        #expect(LocalAPIServer.isLocal(.hostPort(host: "127.0.0.1", port: 1)))
        // Others.
        for host in ["192.168.1.2", "10.0.0.1", "0.0.0.0", "localhost", "example.com", "::1"] {
            // Refused.
            #expect(!LocalAPIServer.isLocal(.hostPort(host: .init(host), port: 1)))
        }
        // Stopped.
        await rig.feature.stop()
    }

    /// A new token ends the old one at once, open connections included.
    @Test func replacesTheToken() async throws {
        // Started.
        let rig = try await makeRig()
        // Listening.
        let port = try #require(rig.port)
        // A program that stays connected.
        let client = try #require(await Task.detached { Client(port: port) }.value)
        // Closed afterwards.
        defer { client.hangUp() }
        // A new token.
        LocalAPIToken.renew(in: rig.secrets, settings: rig.harness.settings)
        // Its connection ends.
        #expect(await Task.detached { client.line() }.value == "")
        // Listening again.
        #expect(await rig.harness.eventually { rig.port != nil && rig.port != port })
        // The old one is wrong now.
        #expect(
            await ask(Self.request(#""command":"status""#), port: try #require(rig.port)).first??
                .contains("wrong or missing token") == true)
        // Stopped.
        await rig.feature.stop()
    }

    /// Tokens match as a whole.
    @Test func comparesTokens() {
        // The right one.
        #expect(LocalAPIToken.matches(Self.key, Self.key))
        // Others.
        for wrong in ["", "ab", Self.key.uppercased(), String(Self.key.dropLast()), Self.key + "a", " " + Self.key] {
            // Wrong.
            #expect(!LocalAPIToken.matches(wrong, Self.key))
        }
        // No token opens nothing.
        #expect(!LocalAPIToken.matches("", ""))
    }

    /// Two copies can't have one port: the second says so instead of failing silently.
    @Test func reportsATakenPort() async throws {
        // The first.
        let rig = try await makeRig()
        // Another feature on its port.
        let harness = FeatureHarness(LocalAPIFeature.id)
        // Taken, and outside the range for users too, so ask the server itself.
        let server = LocalAPIServer(port: UInt16(try #require(rig.port)), token: Self.key) { _ in .done }
        // Refused.
        await #expect(throws: (any Error).self) { try await server.start() }
        // A port that belongs to the system.
        harness.settings[LocalAPISettings.port] = 80
        // Known.
        harness.settings[LocalAPISettings.tokenDate] = 1
        // Its own.
        let status = LocalAPIStatus()
        // With the same token.
        let feature = LocalAPIFeature(context: harness.context, secrets: rig.secrets, status: status)
        // Started.
        try await feature.start()
        // Said.
        #expect(status.state == .failed)
        // Stopped.
        await feature.stop()
        // Stopped.
        await rig.feature.stop()
    }

    /// The switch in Settings is what lets links and Shortcuts through.
    @Test func allowsLinks() async throws {
        // An app that has been running for long.
        let center = IslandMessageCenter { false }
        // Services.
        let harness = FeatureHarness(IslandMessagesFeature.id)
        // The feature.
        let feature = IslandMessagesFeature(context: harness.context, center: center)
        // The example from Settings.
        let link = try #require(URL(string: ExampleLinkRow.example))
        // Off.
        center.open(link)
        // Nothing.
        #expect(harness.said.isEmpty)
        // On.
        try await feature.start()
        // Again.
        center.open(link)
        // Shown.
        #expect(harness.said == ["Hello"])
        // Off.
        await feature.stop()
        // Again.
        center.open(link)
        // Nothing more, and nothing left.
        #expect(harness.said.count == 1 && harness.context.resources.isEmpty)
    }
}
