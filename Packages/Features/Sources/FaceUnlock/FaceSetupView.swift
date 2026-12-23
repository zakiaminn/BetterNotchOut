// AppKit provides the window.
import AppKit
// NotchKit provides permissions.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

/// The setup's window: an ordinary one, so the password is typed into an ordinary password field, which
/// macOS protects from other apps.
@MainActor
final class FaceSetupWindow: NSObject, NSWindowDelegate {
    /// The window.
    private let window: NSWindow
    /// Runs when the user closes it.
    private let onClose: @MainActor () -> Void

    /// Creates the window. It isn't shown yet.
    /// - Parameters:
    ///   - model: The setup.
    ///   - onClose: Runs when the user closes it.
    init(model: FaceSetupModel, onClose: @escaping @MainActor () -> Void) {
        // Kept.
        self.onClose = onClose
        // Fixed in size.
        window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 440, height: 520), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        // Set up.
        super.init()
        // Its name.
        window.title = FaceUnlockFeature.displayName
        // Its content.
        window.contentView = NSHostingView(rootView: FaceSetupView(model: model, close: onClose))
        // We keep it.
        window.isReleasedWhenClosed = false
        // Never in a screenshot or a shared screen.
        window.sharingType = .none
        // Told when it closes.
        window.delegate = self
    }

    /// Brings it to the front.
    func show() {
        // In the middle.
        window.center()
        // This app has no Dock icon, so it has to ask for the front.
        NSApp.activate()
        // Ready for typing.
        window.makeKeyAndOrderFront(nil)
    }

    /// Closes it without telling anybody.
    func close() {
        // Nobody listens.
        window.delegate = nil
        // Gone.
        window.close()
    }

    /// The user closed it.
    func windowWillClose(_ notification: Notification) {
        // Everything ends.
        onClose()
    }
}

/// The steps of the setup, one at a time.
struct FaceSetupView: View {
    /// The setup.
    @Bindable var model: FaceSetupModel
    /// Closes the window.
    let close: @MainActor () -> Void
    /// What's in the password field. Emptied as soon as it's checked.
    @State private var password = ""

    /// The step that's on.
    var body: some View {
        // Always the same place for everything.
        VStack(spacing: 16) {
            // Each step.
            switch model.step {
            // What it is.
            case .welcome: welcome
            // The password.
            case .password: passwordStep
            // The permissions.
            case .permissions: permissions
            // The face.
            case .scan: scan
            // Touch ID.
            case .confirm: confirm
            // It worked.
            case .done:
                // Said.
                page(
                    "checkmark.circle", Text("Face Unlock is ready", bundle: .module),
                    Text(
                        "Lock your Mac and wake it with a key. Look at the camera and blink. Your password still works, and macOS asks for it after a restart.",
                        bundle: .module))
                // Room.
                Spacer()
                // Finished.
                button(Text("Done", bundle: .module)) { close() }
            // It didn't.
            case .failed:
                // Said.
                page(
                    "exclamationmark.triangle", Text("The Keychain didn't store it", bundle: .module),
                    Text("Nothing was kept. Close this window and start again.", bundle: .module))
                // Room.
                Spacer()
                // Finished.
                button(Text("Close", bundle: .module)) { close() }
            }
        }
        // Away from the edges.
        .padding(28).frame(width: 440, height: 520)
    }

    /// What it is and what it isn't. The setup can't go on before the box is ticked.
    @ViewBuilder private var welcome: some View {
        // The warning, in the title.
        page(
            "exclamationmark.shield", Text("A convenience, not security", bundle: .module),
            Text(
                "A Mac's camera can't see depth. Face Unlock looks for a blink or a turning head, but a good photo or a video of you might still pass, and so might somebody who looks a lot like you. If your Mac holds things that must stay secret, use Touch ID or your password instead.",
                bundle: .module))
        // What happens with the data.
        VStack(alignment: .leading, spacing: 8) {
            // The password.
            Label {
                // Where it is.
                Text(
                    "Your Mac's password is kept in the Keychain, encrypted so that only this Mac can read it, and typed into the lock screen for you.",
                    bundle: .module)
            } icon: {
                // A key.
                Image(systemName: "key")
            }
            // The face.
            Label {
                // Where it is.
                Text("Your face stays on this Mac, as numbers and not as pictures.", bundle: .module)
            } icon: {
                // A face.
                Image(systemName: "person.crop.circle")
            }
            // The camera.
            Label {
                // When it's on.
                Text(
                    "The camera is on for a few seconds when the locked Mac wakes up, and after a single key press there.",
                    bundle: .module)
            } icon: {
                // A camera.
                Image(systemName: "camera")
            }
        }
        // Smaller.
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        // Room.
        Spacer()
        // Read and understood.
        Toggle(isOn: $model.understands) {
            // In the user's words.
            Text("I understand that Face Unlock can be fooled", bundle: .module)
        }
        // A box.
        .toggleStyle(.checkbox)
        // On.
        button(Text("Continue", bundle: .module)) { model.accept() }.disabled(!model.understands)
    }

    /// The Mac's password.
    @ViewBuilder private var passwordStep: some View {
        // What for.
        page(
            "key", Text("Your Mac's password", bundle: .module),
            Text(
                "It's checked by macOS and then kept in the Keychain, encrypted with a key that never leaves this Mac's Secure Enclave. A backup has it only in that form.",
                bundle: .module))
        // The field. macOS keeps other apps from reading what's typed here.
        SecureField(text: $password) { Text("Password", bundle: .module) }
            // Return checks it.
            .textFieldStyle(.roundedBorder).frame(width: 260).onSubmit(checkPassword)
            // Not after too many tries.
            .disabled(model.isBusy || model.problem == .tooManyTries)
        // What went wrong.
        problem
        // Room.
        Spacer()
        // Check.
        button(Text("Check", bundle: .module), action: checkPassword)
            // Something to check.
            .disabled(password.isEmpty || model.isBusy || model.problem == .tooManyTries)
    }

    /// Hands the password over and empties the field.
    private func checkPassword() {
        // Taken.
        let typed = password
        // Emptied.
        password = ""
        // Checked.
        Task { await model.check(typed) }
    }

    /// The two permissions.
    @ViewBuilder private var permissions: some View {
        // What for.
        page(
            "hand.raised", Text("Two permissions", bundle: .module),
            Text(
                "The camera is needed to see you, and Accessibility to type your password into the lock screen.",
                bundle: .module))
        // Both.
        if let center = model.permissions {
            // The camera.
            permission(.camera, Text("Camera", bundle: .module), center)
            // Typing.
            permission(.accessibility, Text("Accessibility", bundle: .module), center)
        }
        // Room.
        Spacer()
        // On.
        button(Text("Continue", bundle: .module)) { model.permissionsGranted() }.disabled(!model.isAllowed)
    }

    /// One permission with its button.
    /// - Parameters:
    ///   - permission: Which.
    ///   - name: Its name.
    ///   - center: The app's permissions.
    private func permission(_ permission: Permission, _ name: Text, _ center: PermissionsCenter) -> some View {
        // Its state and a way to change it.
        HStack {
            // The name.
            name
            // To the right.
            Spacer()
            // Granted, or a button.
            if center.state(of: permission) == .granted {
                // Done.
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    // For VoiceOver.
                    .accessibilityLabel(Text("Allowed", bundle: .module))
            } else {
                // Asks.
                Button(String(localized: "Allow…", bundle: .module)) {
                    // macOS asks, or System Settings opens.
                    Task { await center.request(permission) }
                }
            }
        }
        // As wide as the text.
        .frame(width: 300)
    }

    /// The camera's picture in a circle, with what to do.
    @ViewBuilder private var scan: some View {
        // The picture in a ring that fills up.
        ZStack {
            // What the camera sees, or a dark circle.
            CameraCircle(layer: model.preview).clipShape(Circle())
            // How far it is.
            Circle().stroke(.quaternary, lineWidth: 6)
            // The filled part.
            Circle().trim(from: 0, to: model.enrollment.progress)
                // From the top.
                .stroke(.green, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                // Smoothly.
                .animation(.smooth, value: model.enrollment.progress)
        }
        // Large.
        .frame(width: 230, height: 230)
        // What to do.
        Text(verbatim: FaceSetupText.instruction(model.enrollment.pose)).font(.title3.weight(.semibold))
            // Centered.
            .multilineTextAlignment(.center)
        // What's in the way.
        Text(verbatim: model.enrollment.hint.map(FaceSetupText.hint) ?? " ").foregroundStyle(.secondary)
            // Centered.
            .multilineTextAlignment(.center)
        // Which camera it is, once that's known.
        if let name = model.cameraName {
            // Its own name.
            Text("Camera: \(name)", bundle: .module).font(.callout).foregroundStyle(.secondary)
        }
        // What went wrong.
        problem
        // Room.
        Spacer()
        // Only when there was a problem.
        if model.problem != nil { button(Text("Try again", bundle: .module)) { model.startScan() } }
    }

    /// Touch ID.
    @ViewBuilder private var confirm: some View {
        // What for.
        page(
            "touchid", Text("Confirm that it's you", bundle: .module),
            Text(
                "Touch ID, or your password on a Mac without it. Face Unlock asks for this again every few days and after each start of the app.",
                bundle: .module))
        // What went wrong.
        problem
        // Room.
        Spacer()
        // Ask.
        button(Text("Confirm", bundle: .module)) { Task { await model.confirm() } }.disabled(model.isBusy)
    }

    /// What went wrong, in words.
    @ViewBuilder private var problem: some View {
        // Something did.
        if let problem = model.problem {
            // In red.
            Text(verbatim: FaceSetupText.problem(problem)).foregroundStyle(.red).multilineTextAlignment(.center)
                // As many lines as it takes.
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A symbol, a title and an explanation.
    /// - Parameters:
    ///   - symbol: The symbol.
    ///   - title: The title.
    ///   - text: The explanation.
    private func page(_ symbol: String, _ title: Text, _ text: Text) -> some View {
        // From the top.
        VStack(spacing: 12) {
            // Large.
            Image(systemName: symbol).font(.system(size: 42, weight: .light)).foregroundStyle(.tint)
                // The title says it.
                .accessibilityHidden(true)
            // What it's about.
            title.font(.title2.weight(.semibold))
            // In more words.
            text.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The button at the bottom.
    /// - Parameters:
    ///   - title: What it says.
    ///   - action: What it does.
    private func button(_ title: Text, action: @escaping @MainActor () -> Void) -> some View {
        // Return presses it.
        Button(action: action) { title.frame(minWidth: 120) }.keyboardShortcut(.defaultAction).controlSize(.large)
    }
}

/// The words of the setup.
enum FaceSetupText {
    /// What to do in a pose. Which side comes first doesn't matter, so it isn't said.
    /// - Parameter pose: The pose; nil when everything is done.
    static func instruction(_ pose: FaceEnrollment.Pose?) -> String {
        // One each.
        switch pose {
        // The front.
        case .front: String(localized: "Look at the camera", bundle: .module)
        // A side.
        case .side: String(localized: "Slowly turn your head to one side", bundle: .module)
        // The other.
        case .otherSide: String(localized: "Now to the other side", bundle: .module)
        // Up or down.
        case .chin: String(localized: "Lift or lower your chin", bundle: .module)
        // The other way.
        case .otherChin: String(localized: "Now the other way", bundle: .module)
        // The last one.
        case .blink: String(localized: "Look at the camera and blink", bundle: .module)
        // Done.
        case nil: String(localized: "Done", bundle: .module)
        }
    }

    /// What's in the way of a good picture.
    /// - Parameter hint: What.
    static func hint(_ hint: FaceEnrollment.Hint) -> String {
        // One each.
        switch hint {
        // Nobody.
        case .noFace: String(localized: "No face to be seen", bundle: .module)
        // Two.
        case .several: String(localized: "Only one person, please", bundle: .module)
        // Too small.
        case .tooFar: String(localized: "Come a little closer", bundle: .module)
        // Too dark.
        case .tooDark: String(localized: "It's too dark here", bundle: .module)
        // Moved.
        case .blurry: String(localized: "Hold still for a moment", bundle: .module)
        // Another one.
        case .otherFace: String(localized: "That's a different face", bundle: .module)
        // A phone.
        case .picture: String(localized: "That looks like a picture", bundle: .module)
        // Not far enough.
        case .pose: String(localized: "A little more", bundle: .module)
        }
    }

    /// What went wrong.
    /// - Parameter problem: What.
    static func problem(_ problem: FaceSetupModel.Problem) -> String {
        // One each.
        switch problem {
        // Not the password.
        case .wrongPassword: String(localized: "That isn't your Mac's password.", bundle: .module)
        // Too often.
        case .tooManyTries:
            String(localized: "That's enough tries for now. Close this window and start again later.", bundle: .module)
        // Nobody knows.
        case .cannotCheck: String(localized: "macOS couldn't check the password.", bundle: .module)
        // No camera.
        case .noCamera: String(localized: "The camera can't be used right now.", bundle: .module)
        // No finger.
        case .notConfirmed: String(localized: "That wasn't confirmed.", bundle: .module)
        // Nobody finished it.
        case .tookTooLong: String(localized: "That took too long, so it starts over here.", bundle: .module)
        }
    }
}

/// Shows the camera's layer.
private struct CameraCircle: NSViewRepresentable {
    /// What the camera sees; nil while it's off.
    let layer: CALayer?

    /// A view that carries the layer.
    func makeNSView(context: Context) -> CameraCircleView {
        // Empty.
        CameraCircleView()
    }

    /// Follows the camera.
    func updateNSView(_ view: CameraCircleView, context: Context) {
        // Another layer, or none.
        view.show(layer)
    }
}

/// A dark view with the camera's picture in it, turned around like a mirror.
private final class CameraCircleView: NSView {
    /// The camera's layer.
    private var picture: CALayer?

    /// Creates it.
    override init(frame: NSRect) {
        // As usual.
        super.init(frame: frame)
        // With a layer of its own.
        wantsLayer = true
        // Dark until the camera is on.
        layer?.backgroundColor = NSColor.black.cgColor
    }

    /// Not made from a file.
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        // Never.
        nil
    }

    /// Shows another layer.
    /// - Parameter layer: The layer; nil for none.
    func show(_ layer: CALayer?) {
        // Nothing new.
        guard layer !== picture else { return }
        // The old one goes.
        picture?.removeFromSuperlayer()
        // Remembered.
        picture = layer
        // The new one.
        if let layer { self.layer?.addSublayer(layer) }
        // As large as the view.
        needsLayout = true
    }

    /// Keeps the picture as large as the view.
    override func layout() {
        // As usual.
        super.layout()
        // Without an animation.
        CATransaction.begin()
        // Off.
        CATransaction.setDisableActions(true)
        // The whole view.
        picture?.frame = bounds
        // Done.
        CATransaction.commit()
    }
}
