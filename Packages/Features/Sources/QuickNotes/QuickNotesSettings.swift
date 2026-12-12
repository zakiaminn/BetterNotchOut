// NotchKit provides SettingKey.
import NotchKit

/// The Quick Notes settings (CAL-09).
enum QuickNotesSettings {
    /// The note being written, kept until it's saved to Notes.
    static let draft = SettingKey<String>("quicknotes.draft", default: "")
    /// The Notes folder new notes go to; made if it doesn't exist.
    static let folder = SettingKey<String>("quicknotes.folder", default: NotesScript.defaultFolder)
}
