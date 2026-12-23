// Foundation provides property lists and files.
import Foundation
// HelperInterface provides the commands.
import HelperInterface
// Swift Testing.
import Testing

// SystemBridge is under test.
@testable import SystemBridge

/// The helper's commands and its installation. Nothing is installed, and nothing runs as root.
struct PrivilegedHelperTests {
    /// Only numbers that make sense get through.
    @Test func commandsAreChecked() {
        /// Whether a plan is taken.
        /// - Parameters:
        ///   - stop: Where charging stops.
        ///   - resume: Where it starts again.
        func takes(_ stop: Int, _ resume: Int) -> Bool {
            // As a command.
            HelperCommand.limitCharge(ChargePlan(stopAt: stop, resumeAt: resume, discharges: false)).isValid
        }
        // Usual plans.
        #expect(takes(80, 79) && takes(80, 60) && takes(50, 20) && takes(100, 95))
        // Too low, too high, the wrong way round, too far apart.
        #expect(!takes(49, 40) && !takes(101, 90) && !takes(80, 80) && !takes(80, 49) && !takes(80, -10))
        // A fan that can exist.
        #expect(HelperCommand.holdFan(index: 1, speed: 3000).isValid && HelperCommand.releaseFan(index: 0).isValid)
        // Ones that can't.
        #expect(!HelperCommand.holdFan(index: -1, speed: 3000).isValid && !HelperCommand.releaseFan(index: 8).isValid)
        // Speeds that can't.
        #expect(!HelperCommand.holdFan(index: 0, speed: -1).isValid)
        // Too fast.
        #expect(!HelperCommand.holdFan(index: 0, speed: 50_000).isValid)
    }

    /// The job starts the helper for this app only, and again after a crash.
    @Test func job() throws {
        // Made for a pretend app.
        let data = try HelperInstaller.job(clientRequirement: "identifier \"app\"", app: "app.dev")
        // Read back.
        let job = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        // The helper's own path, then whom to listen to.
        #expect(
            job["ProgramArguments"] as? [String] == [
                "/Library/PrivilegedHelperTools/io.github.zakiaminn.betternotchout.helper", "--client-requirement",
                "identifier \"app\"",
            ])
        // Listed under the app that installed it.
        #expect(job["AssociatedBundleIdentifiers"] as? [String] == ["app.dev"])
        // Again after a crash, not after ending by itself.
        #expect(job["KeepAlive"] as? [String: Bool] == ["SuccessfulExit": false])
    }

    /// Nothing in a path or a signature can act as script.
    @Test func scriptIsSafe() {
        // A path made to break out.
        let script = HelperInstaller.installScript(
            tool: "/Apps/It's; rm -rf $HOME/helper", toolRequirement: "x\"; touch /tmp/oops; \"", job: Data("job".utf8))
        // Quoted as one word.
        #expect(script.contains("'/Apps/It'\\''s; rm -rf $HOME/helper'"))
        // The signature only travels encoded.
        #expect(!script.contains("oops"))
        // Checked before it's started.
        let check = script.range(of: "codesign --verify")?.lowerBound
        // Started.
        let start = script.range(of: "launchctl bootstrap")?.lowerBound
        // In that order.
        #expect(check != nil && start != nil && check.map { first in start.map { first < $0 } ?? false } == true)
        // Removing takes away everything installing put there.
        for path in [HelperIdentity.toolPath, HelperIdentity.jobPath, HelperIdentity.stateDirectory] {
            // Named.
            #expect(HelperInstaller.removeScript().contains("'\(path)'"))
        }
        // Neither asks for more rights.
        #expect(!script.contains("sudo") && !HelperInstaller.removeScript().contains("sudo"))
    }

    /// Both scripts are proper shell; `-n` only reads them.
    @Test func scriptsParse() async {
        // Both.
        for script in [
            HelperInstaller.installScript(tool: "/a b/c", toolRequirement: "identifier x", job: Data([1, 2, 3])),
            HelperInstaller.removeScript(),
        ] {
            // Read, never run.
            #expect(await SystemTool.run("/bin/sh", ["-n", "-c", script]) == SystemTool.Result(status: 0, output: ""))
        }
    }

    /// Missing, made for another build, and just right are told apart.
    @Test func installationStates() throws {
        // A folder of its own.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("helper-\(UUID().uuidString)")
        // Made.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // A signed program every Mac has, standing in for the helper.
        let tool = URL(fileURLWithPath: "/usr/bin/true")
        // Made for this app.
        let installer = HelperInstaller(tool: tool, clientRequirement: "identifier \"app\"")
        // The job's file.
        let job = folder.appendingPathComponent("job.plist")
        // Nothing there.
        #expect(installer.installation(job: job, installed: tool) == .missing)
        // Nothing there, and an app built without one.
        let bare = HelperInstaller(tool: folder.appendingPathComponent("none"), clientRequirement: "identifier \"app\"")
        // It can't be installed from here.
        #expect(bare.installation(job: job, installed: tool) == .unavailable && bare.installScript() == nil)
        // Made for this app, with the same helper.
        try HelperInstaller.job(clientRequirement: "identifier \"app\"").write(to: job)
        // Right.
        #expect(installer.installation(job: job, installed: tool) == .installed)
        // Another helper in its place.
        #expect(installer.installation(job: job, installed: URL(fileURLWithPath: "/usr/bin/false")) == .outdated)
        // Made for another build.
        try HelperInstaller.job(clientRequirement: "identifier \"other\"").write(to: job)
        // Not for this one.
        #expect(installer.installation(job: job, installed: tool) == .outdated)
        // The helper itself is gone.
        #expect(installer.installation(job: job, installed: folder.appendingPathComponent("gone")) == .missing)
    }

    /// A signed program has a requirement; a missing one doesn't.
    @Test func codeIdentity() {
        // Every Mac's own.
        #expect(CodeIdentity.requirement(of: URL(fileURLWithPath: "/usr/bin/true"))?.contains("identifier") == true)
        // Nothing there.
        #expect(CodeIdentity.requirement(of: URL(fileURLWithPath: "/not/there")) == nil)
    }

    /// The kill switch makes the helper look missing, and commands say why they fail.
    @Test func killSwitch() async {
        // Switched off.
        let killed = PrivilegedHelper(
            defaultsSuiteName: HardwareReadingTests.killedSuite(PrivilegedHelper.killSwitch))
        // Not there.
        #expect(await killed.installation() == .missing)
        // Nothing to say.
        #expect(await killed.status() == nil)
        // Not sent.
        await #expect(throws: HelperFailure.notInstalled) { try await killed.perform(.chargeNormally) }
        // Not even looked at.
        await #expect(throws: HelperFailure.outOfRange) { try await killed.perform(.releaseFan(index: 99)) }
        // Not installed either: no prompt.
        await #expect(throws: HelperFailure.unsupported) { try await killed.install(reason: "") }
    }

    /// The double remembers commands and refuses like the real one.
    @Test func helperInMemory() async throws {
        // Not there yet.
        let helper = MemoryHelper(.missing)
        // Refused.
        await #expect(throws: HelperFailure.notInstalled) { try await helper.perform(.chargeFully) }
        // There.
        try await helper.install(reason: "")
        // Taken.
        try await helper.perform(.lowPowerMode(true))
        // Remembered.
        #expect(await helper.commands == [.lowPowerMode(true)])
        // Gone.
        try await helper.remove(reason: "")
        // Says nothing.
        #expect(await helper.status() == nil)
    }

    /// macOS's charge limit and the lock: calls are found or named as missing, never made.
    @Test func otherPrivateCalls() async {
        // The charge limit, switched off.
        let limit = SystemChargeLimitBridge(
            defaultsSuiteName: HardwareReadingTests.killedSuite(SystemChargeLimitBridge.killSwitch))
        // Says so, and reads and changes nothing.
        #expect(await limit.availability() == .killed)
        // Not supported.
        #expect(await !limit.isSupported())
        // Not set.
        #expect(await !limit.setLimit(80))
        // The lock, switched off.
        let lock = ScreenLockBridge(defaultsSuiteName: HardwareReadingTests.killedSuite(ScreenLockBridge.killSwitch))
        // Says so.
        #expect(await lock.availability() == .killed)
        // Doesn't lock.
        #expect(await !lock.lock())
        // Doesn't sleep.
        #expect(await !lock.sleepDisplay())
        // Switched on, the lock's call is there on a supported system.
        #expect(
            await ScreenLockBridge(defaultsSuiteName: "helper-tests-\(UUID().uuidString)").availability() == .available)
        // The icons, switched off.
        let icons = MenuBarIconsBridge(
            defaultsSuiteName: HardwareReadingTests.killedSuite(MenuBarIconsBridge.killSwitch))
        // Finds nothing.
        #expect(await icons.icons(of: [getpid()]).isEmpty)
    }
}
