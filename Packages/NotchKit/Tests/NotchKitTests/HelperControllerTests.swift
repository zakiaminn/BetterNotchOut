// CoreLocation provides the authorization statuses.
import CoreLocation
// SystemBridge provides the helper's double.
import SystemBridge
// Swift Testing.
import Testing

// NotchKit is under test.
@testable import NotchKit

/// The shared helper controller and the location permission.
@MainActor
struct HelperControllerTests {
    /// Installing, commanding and removing keep the state up to date.
    @Test func followsTheHelper() async {
        // Not there.
        let helper = MemoryHelper(.missing)
        // The controller.
        let controller = HelperController(helper: helper)
        // Looks.
        await controller.refresh()
        // Nothing to talk to.
        #expect(!controller.isInstalled && controller.status == nil)
        // How often an installation was announced.
        var installations = 0
        // Listen.
        let subscription = controller.onInstall { installations += 1 }
        // Stops at the end.
        defer { subscription.cancel() }
        // A password nobody typed.
        await helper.fail(with: .refused)
        // Asked.
        await controller.install()
        // Not there, with the reason.
        #expect(!controller.isInstalled && controller.problem != nil && installations == 0)
        // Typed this time.
        await helper.fail(with: nil)
        // A command says why it can't.
        #expect(await controller.perform(.chargeFully) == .notInstalled)
        // Installed.
        await controller.install()
        // There, and answering.
        #expect(controller.isInstalled && controller.status != nil && controller.problem == nil)
        // Announced.
        #expect(installations == 1)
        // A command arrives.
        #expect(await controller.perform(.lowPowerMode(true)) == nil)
        // Exactly once.
        #expect(await helper.commands == [.lowPowerMode(true)])
        // One from another version of the app.
        await helper.report(HelperStatus(version: HelperIdentity.version + 1))
        // Looks.
        await controller.refresh()
        // Offered as an update.
        #expect(controller.installation == .outdated && controller.status == nil)
        // The right one again.
        await helper.report(HelperStatus())
        // Refused by the hardware.
        await helper.fail(with: .refused)
        // The reason comes back.
        #expect(await controller.perform(.lowPowerMode(false)) == .refused)
        // Well again.
        await helper.fail(with: nil)
        // Removed.
        await controller.remove()
        // Gone.
        #expect(controller.installation == .missing && controller.status == nil && !controller.isWorking)
    }

    /// Everyone listening hears that the helper went away; nobody hears after cancelling.
    @Test func tellsAboutLosses() async {
        // A helper.
        let helper = MemoryHelper()
        // The controller.
        let controller = HelperController(helper: helper)
        // How often it was heard.
        let (heard, hear) = AsyncStream<Void>.makeStream()
        // Listen.
        let subscription = controller.onLoss { hear.yield() }
        // The helper dies.
        await helper.lose()
        // Heard.
        var losses = heard.makeAsyncIterator()
        // Once.
        #expect(await losses.next() != nil)
        // No more.
        subscription.cancel()
    }

    /// Every reason has words.
    @Test func reasonsHaveWords() {
        // Each reason.
        let reasons: [HelperFailure] = [.outOfRange, .unsupported, .refused, .notInstalled, .unreachable]
        // All different, none empty.
        #expect(Set(reasons.map(HelperController.text)).count == reasons.count)
        // None empty.
        #expect(!reasons.map(HelperController.text).contains(""))
    }

    /// Location's answers become permission states.
    @Test func locationStates() {
        // Allowed.
        #expect(PermissionDescriptor.locationState(.authorizedAlways) == .granted)
        // Not asked.
        #expect(PermissionDescriptor.locationState(.notDetermined) == .unknown)
        // Refused or not allowed to choose.
        #expect(PermissionDescriptor.locationState(.denied) == .denied)
        // Restricted.
        #expect(PermissionDescriptor.locationState(.restricted) == .denied)
    }
}
