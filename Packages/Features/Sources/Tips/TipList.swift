// Foundation provides localized strings.
import Foundation

/// Every tip, the most useful first. A test checks that each one leads to a setting that exists.
extension Tip {
    /// The list, made when it's needed.
    static var all: [Tip] {
        // About what the user is doing, then about the island itself.
        inApps + anywhere
    }

    /// Tips that come up in one app.
    private static var inApps: [Tip] {
        // Each one names its apps.
        [
            // Builds.
            .feature(
                "xcodeBuilds", systemImage: "hammer.fill", title: String(localized: "Xcode Builds", bundle: .texts),
                detail: String(localized: "See at the notch how a build is going, in any app.", bundle: .texts),
                apps: ["com.apple.dt.Xcode"]),
            // Terminals.
            .feature(
                "longCommands", systemImage: "terminal.fill",
                title: String(localized: "Long Commands", bundle: .texts),
                detail: String(
                    localized: "Hear about it when a command that takes a while is done.", bundle: .texts),
                apps: [
                    "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
                    "net.kovidgoyal.kitty",
                ]),
            // Meetings.
            .feature(
                "meetingCalls", systemImage: "video.fill",
                title: String(localized: "Meeting Calls", bundle: .texts),
                detail: String(
                    localized: "Mute or leave a meeting from the notch, whatever window is in front.",
                    bundle: .texts),
                apps: ["us.zoom.xos", "com.microsoft.teams2", "Cisco-Systems.Spark"]),
            // Messages.
            .feature(
                "messageReply", systemImage: "message.fill",
                title: String(localized: "Message Replies", bundle: .texts),
                detail: String(
                    localized: "Answer a new message at the notch, without leaving your app.", bundle: .texts),
                apps: ["com.apple.MobileSMS"]),
            // Slideshows.
            .feature(
                "teleprompter", systemImage: "text.aligncenter",
                title: String(localized: "Teleprompter", bundle: .texts),
                detail: String(
                    localized: "Your notes scroll right below the camera while you present.", bundle: .texts),
                apps: ["com.apple.iWork.Keynote", "com.microsoft.Powerpoint"]),
            // What's slow.
            .feature(
                "systemMonitor", systemImage: "gauge.with.dots.needle.50percent",
                title: String(localized: "System Monitor", bundle: .texts),
                detail: String(localized: "Processor, memory and network at a glance in the notch.", bundle: .texts),
                apps: ["com.apple.ActivityMonitor"]),
            // Colors.
            .feature(
                "colorPicker", systemImage: "eyedropper", title: String(localized: "Color Picker", bundle: .texts),
                detail: String(localized: "Pick any color on the screen and copy its code.", bundle: .texts),
                apps: ["com.apple.DigitalColorMeter", "com.figma.Desktop", "com.bohemiancoding.sketch3"]),
            // Reminders.
            .feature(
                "reminders", systemImage: "checklist", title: String(localized: "Reminders", bundle: .texts),
                detail: String(localized: "Add and check off reminders without opening the app.", bundle: .texts),
                apps: ["com.apple.reminders"]),
            // Weather.
            .feature(
                "weather", systemImage: "cloud.sun.fill", title: String(localized: "Weather", bundle: .texts),
                detail: String(localized: "See the weather and the forecast in the notch.", bundle: .texts),
                apps: ["com.apple.weather"]),
            // Prices.
            .feature(
                "stocks", systemImage: "chart.line.uptrend.xyaxis",
                title: String(localized: "Stocks", bundle: .texts),
                detail: String(
                    localized: "Follow a few prices beside the notch, with the alerts you set.", bundle: .texts),
                apps: ["com.apple.stocks"]),
            // Shortcuts.
            .feature(
                "shortcuts", systemImage: "square.2.layers.3d.fill",
                title: String(localized: "Shortcuts", bundle: .texts),
                detail: String(localized: "Run your shortcuts from the notch.", bundle: .texts),
                apps: ["com.apple.shortcuts"]),
            // Notes.
            .feature(
                "obsidian", systemImage: "note.text", title: String(localized: "Obsidian", bundle: .texts),
                detail: String(localized: "Keep the checkboxes of one note on the Home tab.", bundle: .texts),
                apps: ["md.obsidian"]),
        ]
    }

    /// Tips that fit any time.
    private static var anywhere: [Tip] {
        // From common to rare.
        [
            // Several displays.
            Tip(
                id: "displays", systemImage: "display.2",
                title: String(localized: "One island per display", bundle: .texts),
                detail: String(localized: "Choose which of your displays have an island.", bundle: .texts),
                place: "island#displays", displays: 2),
            // Everything by keyboard.
            .feature(
                "palette", systemImage: "command", title: String(localized: "Command Palette", bundle: .texts),
                detail: String(
                    localized: "Open apps, do sums and run commands by typing a few letters.", bundle: .texts)),
            // Windows.
            .feature(
                "windowSnapping", systemImage: "rectangle.split.2x1.fill",
                title: String(localized: "Window Snapping", bundle: .texts),
                detail: String(
                    localized: "Drag a window to the notch to snap it to a part of the screen.", bundle: .texts)),
            // Tabs.
            Tip(
                id: "tabOrder", systemImage: "rectangle.3.group.fill",
                title: String(localized: "Your tabs, your order", bundle: .texts),
                detail: String(
                    localized: "Move tabs, hide them, or give each one its own keys.", bundle: .texts),
                place: "tabs#tabList"),
            // Volume and brightness.
            .feature(
                "huds", systemImage: "speaker.wave.2.fill",
                title: String(localized: "Volume at the notch", bundle: .texts),
                detail: String(
                    localized: "Volume and brightness show beside the notch instead of in the corner.",
                    bundle: .texts)),
            // Looks.
            Tip(
                id: "fill", systemImage: "paintpalette.fill",
                title: String(localized: "It doesn't have to be black", bundle: .texts),
                detail: String(localized: "Give the island a color, a gradient or glass.", bundle: .texts),
                place: "appearance#fillStyle"),
            // The guide.
            Tip(
                id: "guide", systemImage: "signpost.right.fill",
                title: String(localized: "Looking for a setting?", bundle: .texts),
                detail: String(
                    localized: "The guide takes you from what you want to the right switch.", bundle: .texts),
                place: "guide"),
        ]
    }
}
