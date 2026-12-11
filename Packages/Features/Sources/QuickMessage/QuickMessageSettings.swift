// NotchKit provides SettingKey.
import NotchKit

/// The Quick Message settings (HOME-11). Recipients and messages are never saved.
enum QuickMessageSettings {
    /// The service the tab starts on.
    static let service = SettingKey<MessageService>("quickmessage.service", default: .iMessage)
}
