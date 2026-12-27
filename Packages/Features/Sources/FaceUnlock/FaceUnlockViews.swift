// NotchUI provides the theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The scan's symbol in the island: a face in a circle whose ring turns while the camera looks. Our own
/// drawing, since Apple's symbol stands for Apple's Face ID.
struct FaceUnlockSymbol: View {
    /// What the scan is doing.
    let model: FaceUnlockModel
    /// Whether movement is unwelcome.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the ring has started to turn.
    @State private var isTurning = false

    /// The color for each phase.
    private var tint: Color {
        // One each.
        switch model.phase {
        // Neutral, as long as it isn't decided.
        case .looking, .unlocking: .white
        // Yes, and only once the Mac is unlocked.
        case .unlocked: .green
        // No, or not without the user.
        case .unsure, .needsClick, .stillLocked: .orange
        }
    }

    /// Whether the ring is open and turns: something is going on, and the user can wait.
    private var isBusy: Bool {
        // Looking or typing.
        model.phase == .looking || model.phase == .unlocking
    }

    /// The face's mood, from -1 to 1.
    private var mood: Double {
        // One each.
        switch model.phase {
        // It worked.
        case .unlocked: 1
        // It didn't.
        case .unsure, .stillLocked: -0.4
        // Not decided.
        case .looking, .unlocking, .needsClick: 0.35
        }
    }

    /// The ring and what's in it.
    var body: some View {
        // Two layers.
        ZStack {
            // The ring, open while it looks.
            Circle().trim(from: 0, to: isBusy ? 0.7 : 1)
                // Thin.
                .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                // Around and around. A scan takes seconds, so this never runs for long.
                .rotationEffect(.degrees(isTurning && isBusy ? 360 : 0))
                // Evenly.
                .animation(
                    isTurning && isBusy
                        ? .linear(duration: 1.2).repeatForever(autoreverses: false) : .default, value: isTurning)
            // The face: smiling, thinking or a check.
            FaceShape(mood: mood)
                // As thin as the ring.
                .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                // Inside.
                .padding(4.5)
        }
        // As large as other symbols.
        .frame(width: 19, height: 19)
        // Changes gently.
        .animation(.smooth(duration: 0.25), value: model.phase)
        // Not when movement is unwelcome.
        .onAppear { isTurning = !reduceMotion }
        // The word says it.
        .accessibilityHidden(true)
    }
}

/// Two eyes and a mouth that smiles or frowns.
struct FaceShape: Shape {
    /// From -1 (frown) to 1 (smile).
    var mood: Double

    /// Lets the mouth move.
    var animatableData: Double {
        // The mood.
        get { mood }
        // Between two of them.
        set { mood = newValue }
    }

    /// The lines.
    func path(in rect: CGRect) -> Path {
        // Drawn.
        Path { path in
            // Both eyes, as short lines.
            for x in [0.22, 0.78] {
                // From here.
                path.move(to: CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * 0.14))
                // To there.
                path.addLine(to: CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * 0.34))
            }
            // The corners of the mouth.
            let y = rect.minY + rect.height * 0.74
            // The left one.
            path.move(to: CGPoint(x: rect.minX + rect.width * 0.16, y: y))
            // Down for a smile, up for a frown.
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + rect.width * 0.84, y: y),
                control: CGPoint(x: rect.midX, y: y + rect.height * 0.42 * mood))
        }
    }
}

/// The scan's word in the island.
struct FaceUnlockWord: View {
    /// What the scan is doing.
    let model: FaceUnlockModel

    /// One or two words.
    var body: some View {
        // Each phase.
        Group {
            // One each.
            switch model.phase {
            // The camera is on.
            case .looking: Text("Looking…", bundle: .texts)
            // It's the user, but the Mac is still locked.
            case .unlocking: Text("Unlocking…", bundle: .texts)
            // The sentence below says where.
            case .needsClick: Text("One click", bundle: .texts)
            // It's unlocked.
            case .unlocked: Text("Hello", bundle: .texts)
            // It isn't.
            case .stillLocked: Text("Still locked", bundle: .texts)
            // It isn't, or not surely.
            case .unsure: Text("Not sure", bundle: .texts)
            }
        }
        // As the padlock's word.
        .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white)
        // Changes gently.
        .contentTransition(.opacity).animation(.smooth(duration: 0.25), value: model.phase)
    }
}

extension FaceUnlockModel.Phase {
    /// What the user can do now, in a sentence; nil when there's nothing to do.
    var hint: String? {
        // Only for the two that need somebody.
        switch self {
        // The password field is gone, and a click brings it back.
        case .needsClick: String(localized: "Click the lock screen to unlock", bundle: .texts)
        // It didn't work.
        case .stillLocked: String(localized: "Enter your password to unlock", bundle: .texts)
        // Nothing.
        case .looking, .unlocking, .unlocked, .unsure: nil
        }
    }
}

/// What the user can do, in a strip under the notch. The word beside the notch isn't there when the padlock
/// shares the island, so the sentence has a place of its own.
struct FaceUnlockHint: View {
    /// The strip's height.
    static let height: CGFloat = 24
    /// What the scan is doing.
    let model: FaceUnlockModel

    /// One line.
    var body: some View {
        // Empty when there's nothing to say.
        Text(verbatim: model.phase.hint ?? "")
            // As the word beside the notch.
            .font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            // Longer in some languages.
            .lineLimit(1).minimumScaleFactor(0.7)
            // Clear of the round corners.
            .padding(.horizontal, 16).padding(.bottom, 6)
            // In the middle.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What Face Unlock can't go on without, and asks the user for on the island.
enum FaceUnlockNeed: CaseIterable {
    /// Touch ID, because the window is closed.
    case touchID
    /// The right password.
    case password
    /// A new scan of the face.
    case face
    /// Everything, because nothing that's stored can be used.
    case setup

    /// What's missing in a state; nil when there's nothing the user could do on the island.
    /// - Parameter state: The state.
    init?(_ state: FaceUnlockState) {
        // One each.
        switch state {
        // The window is closed.
        case .needsConfirmation: self = .touchID
        // The password didn't work.
        case .needsPassword: self = .password
        // The face is of no use.
        case .needsFace: self = .face
        // Nothing can be read.
        case .needsSetup: self = .setup
        // Nothing is missing, or Settings says it.
        case .notSetUp, .unsupported, .needsPermission, .ready: return nil
        }
    }

    /// The message's strong line, also the popup's title.
    var title: String {
        // Localized, one each.
        switch self {
        // Touch ID.
        case .touchID: String(localized: "Face Unlock is waiting for Touch ID", bundle: .texts)
        // The password.
        case .password: String(localized: "Face Unlock needs your password again", bundle: .texts)
        // The face.
        case .face: String(localized: "Face Unlock has to scan your face again", bundle: .texts)
        // Everything.
        case .setup: String(localized: "Face Unlock has to be set up again", bundle: .texts)
        }
    }

    /// The quiet lines below it. Settings has the same sentences, except for the password: that one is too long here.
    var detail: String {
        // Localized, one each.
        switch self {
        // What it's good for.
        case .touchID:
            String(localized: "Confirm that it's you, and Face Unlock works at the next lock.", bundle: .texts)
        // Why, and what else the setup wants.
        case .password:
            String(localized: "The stored one may be out of date. Your face is scanned again as well.", bundle: .texts)
        // Why.
        case .face: String(localized: "This version of macOS describes faces in another way.", bundle: .texts)
        // Why.
        case .setup:
            String(localized: "What's stored in the Keychain can't be read, or something changed it.", bundle: .texts)
        }
    }

    /// The button's word, the same as in Settings.
    var action: String {
        // Localized, one each.
        switch self {
        // macOS's dialog.
        case .touchID: String(localized: "Confirm…", bundle: .texts)
        // The setup, without the beginning.
        case .password: String(localized: "New Password…", bundle: .texts)
        // Only the face.
        case .face: String(localized: "Scan Again…", bundle: .texts)
        // The whole setup.
        case .setup: String(localized: "Set Up…", bundle: .texts)
        }
    }
}

/// The message that something is missing, with a button for it (FACE-02). It never shows on the lock screen.
struct FaceUnlockCard: View {
    /// The card's size.
    static let size = CGSize(width: 440, height: 76)

    /// What's missing.
    let need: FaceUnlockNeed
    /// Does what the button in Settings does.
    let act: @MainActor () -> Void
    /// Puts the card away.
    let close: @MainActor () -> Void
    /// Runs once the card is on screen. It may have waited until then.
    let shown: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The words and two buttons.
    var body: some View {
        // Side by side.
        HStack(spacing: 12) {
            // The words.
            VStack(alignment: .leading, spacing: 2) {
                // Strong.
                Text(verbatim: need.title).font(theme.font(.body)).foregroundStyle(theme.primary).lineLimit(1)
                    // Longer in some languages.
                    .minimumScaleFactor(0.8)
                // Quiet: why, or what for.
                Text(verbatim: need.detail)
                    // Small.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(2)
                    // Both lines.
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Between them.
            Spacer(minLength: 0)
            // To what's missing.
            Button(action: act) { Text(verbatim: need.action) }
                // The one thing to do.
                .buttonStyle(IslandPillButtonStyle(isProminent: true))
                // Its word is never cut.
                .fixedSize()
            // Not now.
            Button(action: close) {
                // A small cross.
                Image(systemName: "xmark").font(.system(size: 10 * theme.layoutScale, weight: .bold))
                    // Quiet.
                    .foregroundStyle(theme.secondary)
                    // A comfortable target.
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            // No button look.
            .buttonStyle(.plain)
            // For VoiceOver.
            .accessibilityLabel(Text("Close", bundle: .texts))
        }
        // Off the edges; the cross has room of its own.
        .padding(.leading, 18).padding(.trailing, 12).padding(.bottom, 6)
        // In the middle of the card.
        .frame(maxHeight: .infinity)
        // Now somebody can read it.
        .onAppear(perform: shown)
    }
}

/// Lights up a face in the dark: a wide bright frame along the edges of the screen, with the middle clear.
struct FaceLightView: View {
    /// The frame.
    var body: some View {
        // In proportion to the screen.
        GeometryReader { proxy in
            // How wide.
            let width = min(proxy.size.width, proxy.size.height) * 0.16
            // Bright at the edge, soft towards the middle.
            Rectangle().strokeBorder(Color(red: 1, green: 0.97, blue: 0.92), lineWidth: width)
                // Soft.
                .blur(radius: width * 0.3)
        }
        // Up to the very edge.
        .ignoresSafeArea()
        // Only light.
        .accessibilityHidden(true)
    }
}
