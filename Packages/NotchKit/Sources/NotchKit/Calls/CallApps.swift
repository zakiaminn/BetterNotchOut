/// Which apps people call and meet in, by bundle ID.
public enum CallApps {
    /// Apple's own: calls run in the background, so any of them can be the one that records.
    public static let apple: Set<String> = [
        // FaceTime, which also shows calls from an iPhone.
        "com.apple.FaceTime",
        // Phone (macOS 26).
        "com.apple.mobilephone",
        // What records for them.
        "com.apple.avconferenced", "com.apple.TelephonyUtilities", "com.apple.CallKit.CallUI",
    ]

    /// Apps made for meetings: when they record, there is one.
    public static let meetings: Set<String> = [
        // Zoom.
        "us.zoom.xos",
        // Microsoft Teams (new and classic).
        "com.microsoft.teams2", "com.microsoft.teams",
        // Webex.
        "Cisco-Systems.Spark", "com.webex.meetingmanager",
    ]

    /// Apps for messages that can call too.
    public static let messengers: Set<String> = [
        // Slack.
        "com.tinyspeck.slackmacgap",
        // Discord.
        "com.hnc.Discord",
        // Skype.
        "com.skype.skype",
        // WhatsApp.
        "net.whatsapp.WhatsApp", "desktop.WhatsApp",
        // Telegram, both of them.
        "ru.keepcoder.Telegram", "com.tdesktop.Telegram",
        // Signal.
        "org.whispersystems.signal-desktop",
        // Viber.
        "com.viber.osx",
        // Messenger.
        "com.facebook.archon",
        // LINE.
        "jp.naver.line.mac",
        // WeChat.
        "com.tencent.xinWeChat",
    ]

    /// Every app that can call.
    public static let all = apple.union(meetings).union(messengers)

    /// What the usual meeting apps are called, for lists that name one that isn't installed.
    static let names = [
        // Zoom.
        "us.zoom.xos": "Zoom",
        // Teams.
        "com.microsoft.teams2": "Microsoft Teams",
        // Slack.
        "com.tinyspeck.slackmacgap": "Slack",
        // Discord.
        "com.hnc.Discord": "Discord",
        // Webex.
        "Cisco-Systems.Spark": "Webex",
    ]

    /// Web browsers, where meetings run in a page.
    public static let browsers: Set<String> = [
        // Safari and its web content processes.
        "com.apple.Safari", "com.apple.WebKit.GPU",
        // Chrome.
        "com.google.Chrome",
        // Firefox.
        "org.mozilla.firefox",
        // Edge.
        "com.microsoft.edgemac",
        // Arc.
        "company.thebrowser.Browser",
        // Dia.
        "company.thebrowser.dia",
        // Brave.
        "com.brave.Browser",
        // Vivaldi.
        "com.vivaldi.Vivaldi",
        // Opera.
        "com.operasoftware.Opera",
        // Orion.
        "com.kagi.kagimacOS",
        // Zen.
        "app.zen-browser.zen",
    ]
}
