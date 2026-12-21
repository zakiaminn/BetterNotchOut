// AppKit provides pictures.
import AppKit
// NotchUI provides the island's theme.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the views.
import SwiftUI

/// Where calls that are going on rank.
extension ActivityPriority {
    /// A call or meeting that's going on: above music, recordings and the next meeting's countdown.
    public static let ongoingCall = ActivityPriority(rawValue: 800)
}

/// A call or meeting that's going on, for the island.
@MainActor
@Observable
public final class OngoingCall {
    /// The activity of a call that rang; a meeting in the same app isn't shown beside it.
    public static let callActivityID = "calls.ongoing"

    /// Who or what: "Anna", "Google Meet".
    public let title: String
    /// Where: "FaceTime".
    public let detail: String
    /// The person's picture, or the app's icon.
    public let picture: NSImage?
    /// Whether the picture is a person's, which is drawn round.
    public let isPerson: Bool
    /// When it began.
    public let start: Date
    /// Whether the microphones are muted.
    public var isMuted = false
    /// How loud the microphone is, 0…1; nil when nobody measures it.
    public var level: Double?

    /// Mutes and unmutes.
    @ObservationIgnored public var onMute: @MainActor () -> Void = {}
    /// Ends the call.
    @ObservationIgnored public var onHangUp: @MainActor () -> Void = {}
    /// Opens the app.
    @ObservationIgnored public var onOpen: @MainActor () -> Void = {}

    /// Describes a call.
    /// - Parameters:
    ///   - title: Who or what.
    ///   - detail: Where.
    ///   - picture: The person's picture, or the app's icon.
    ///   - isPerson: Whether the picture is a person's.
    ///   - start: When it began.
    public init(title: String, detail: String, picture: NSImage? = nil, isPerson: Bool = false, start: Date) {
        // Kept.
        self.title = title
        // Kept.
        self.detail = detail
        // Kept.
        self.picture = picture
        // Kept.
        self.isPerson = isPerson
        // Kept.
        self.start = start
    }

    /// The call as an activity: how long and whether it hears you, and buttons under the pointer.
    /// - Parameter id: The activity's ID.
    public func activity(id: String) -> LiveActivity {
        // Both wings, and a view with buttons.
        LiveActivity(
            id: id, priority: .ongoingCall, wingWidth: 78, expandedSize: CGSize(width: 380, height: 64),
            leading: { CallClock(call: self) }, trailing: { CallMicrophoneMark(call: self) },
            minimal: { CallMicrophoneMark(call: self) }, expanded: { AnyView(OngoingCallView(call: self)) })
    }
}

/// A person's picture or an app's icon, or a phone when there's neither.
public struct CallPicture: View {
    /// The picture.
    let picture: NSImage?
    /// Whether it's a person's.
    let isPerson: Bool
    /// Its size.
    let size: CGFloat

    /// Creates the picture.
    /// - Parameters:
    ///   - picture: The picture.
    ///   - isPerson: Whether it's a person's, which is drawn round.
    ///   - size: Its size.
    public init(_ picture: NSImage?, isPerson: Bool, size: CGFloat) {
        // Kept.
        self.picture = picture
        // Kept.
        self.isPerson = isPerson
        // Kept.
        self.size = size
    }

    /// The picture, or a phone.
    public var body: some View {
        // One or the other.
        Group {
            // There is one.
            if let picture {
                // Filled.
                Image(nsImage: picture).resizable().scaledToFill()
            } else {
                // A phone on green.
                Image(systemName: "phone.fill").font(.system(size: size * 0.5)).foregroundStyle(.white)
                    // The whole square.
                    .frame(width: size, height: size).background(CallColors.answer)
            }
        }
        // Its size.
        .frame(width: size, height: size)
        // People and the phone are round, app icons have their own shape.
        .clipShape(RoundedRectangle(cornerRadius: isPerson || picture == nil ? size / 2 : 0))
        // The name says it.
        .accessibilityHidden(true)
    }
}

/// The colors of call buttons.
public enum CallColors {
    /// Takes a call.
    public static let answer = Color(red: 0.2, green: 0.78, blue: 0.35)
    /// Ends a call.
    public static let hangUp = Color(red: 1, green: 0.27, blue: 0.23)
}

/// A round button for a call.
public struct CallButton: View {
    /// Its symbol.
    let systemImage: String
    /// What it does, for the pointer and VoiceOver.
    let label: String
    /// Its color, or nil for a quiet one.
    let color: Color?
    /// Its size.
    let size: CGFloat
    /// What it does.
    let action: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Creates the button.
    /// - Parameters:
    ///   - systemImage: Its symbol.
    ///   - label: What it does.
    ///   - color: Its color, or nil for a quiet one.
    ///   - size: Its size.
    ///   - action: What it does.
    public init(
        _ systemImage: String, label: String, color: Color? = nil, size: CGFloat = 30,
        action: @escaping @MainActor () -> Void
    ) {
        // Kept.
        self.systemImage = systemImage
        // Kept.
        self.label = label
        // Kept.
        self.color = color
        // Kept.
        self.size = size
        // Kept.
        self.action = action
    }

    /// A symbol on a circle.
    public var body: some View {
        // The button.
        Button(action: action) {
            // Its symbol.
            Image(systemName: systemImage).font(.system(size: size * 0.44, weight: .semibold))
                // White on a color.
                .foregroundStyle(color == nil ? theme.primary : .white)
                // The circle.
                .frame(width: size, height: size).background(Circle().fill(color ?? theme.subtle))
                // All of it takes clicks.
                .contentShape(Circle())
        }
        // No button look.
        .buttonStyle(.plain)
        // What it does.
        .accessibilityLabel(Text(verbatim: label)).help(Text(verbatim: label))
    }
}

/// The left wing: a phone and how long the call has been going on.
struct CallClock: View {
    /// The call.
    let call: OngoingCall

    /// Symbol and time.
    var body: some View {
        // Side by side.
        HStack(spacing: 5) {
            // A phone.
            Image(systemName: "phone.fill").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
            // Counts by itself.
            CallDuration(call: call).font(.system(size: 12, weight: .semibold, design: .rounded))
        }
        // Green while it lasts.
        .foregroundStyle(CallColors.answer)
    }
}

/// How long a call has been going on; macOS redraws it once a second while it's on screen.
struct CallDuration: View {
    /// The call.
    let call: OngoingCall

    /// The time.
    var body: some View {
        // Counting up.
        Text(timerInterval: call.start...Date.distantFuture, countsDown: false)
            // Digits that don't jump.
            .monospacedDigit().lineLimit(1)
    }
}

/// The right wing: whether the microphone is on, and how loud it is if that's measured.
struct CallMicrophoneMark: View {
    /// The bars.
    private static let bars = 4

    /// The call.
    let call: OngoingCall

    /// Bars, or a microphone.
    var body: some View {
        // One of three.
        Group {
            // Muted.
            if call.isMuted {
                // Red.
                Image(systemName: "mic.slash.fill").foregroundStyle(CallColors.hangUp)
            } else if let level = call.level {
                // How loud.
                HStack(spacing: 2) {
                    // Each bar.
                    ForEach(0..<Self.bars, id: \.self) { bar in
                        // Lit up to the level; the first one is always lit, so it doesn't look muted.
                        Capsule()
                            .fill(
                                CallColors.answer.opacity(level > Double(bar) / Double(Self.bars) || bar == 0 ? 1 : 0.3)
                            )
                            // Higher to the right.
                            .frame(width: 3, height: 5 + CGFloat(bar) * 3)
                    }
                }
            } else {
                // On.
                Image(systemName: "mic.fill").foregroundStyle(CallColors.answer)
            }
        }
        // Small.
        .font(.system(size: 13, weight: .semibold))
        // In words.
        .accessibilityElement(children: .ignore)
        // On or off.
        .accessibilityLabel(
            call.isMuted
                ? Text("Microphone muted", bundle: .module) : Text("Microphone on", bundle: .module))
    }
}

/// Under the pointer: who, how long, and what can be done.
struct OngoingCallView: View {
    /// The call.
    let call: OngoingCall
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Picture, words, buttons.
    var body: some View {
        // In a row.
        HStack(spacing: 10) {
            // Who.
            CallPicture(call.picture, isPerson: call.isPerson, size: 34)
            // In words.
            VStack(alignment: .leading, spacing: 1) {
                // The name.
                Text(verbatim: call.title).font(theme.font(.body).weight(.semibold)).foregroundStyle(theme.primary)
                // Where and how long.
                HStack(spacing: 4) {
                    // Where.
                    Text(verbatim: call.detail)
                    // How long.
                    CallDuration(call: call)
                }
                // Small and dim.
                .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            }
            // One line each.
            .lineLimit(1)
            // Buttons to the right.
            Spacer(minLength: 8)
            // The microphone.
            CallButton(
                call.isMuted ? "mic.slash.fill" : "mic.fill",
                label: call.isMuted
                    ? String(localized: "Unmute", bundle: .module) : String(localized: "Mute", bundle: .module),
                action: call.onMute)
            // The app.
            CallButton(
                "arrow.up.forward.app", label: String(localized: "Open \(call.detail)", bundle: .module),
                action: call.onOpen)
            // The end.
            CallButton(
                "phone.down.fill", label: String(localized: "Hang up", bundle: .module), color: CallColors.hangUp,
                action: call.onHangUp)
        }
        // Away from the edges.
        .padding(.horizontal, 16)
    }
}
