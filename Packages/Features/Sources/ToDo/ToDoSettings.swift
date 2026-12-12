// NotchKit provides SettingKey.
import NotchKit

/// The To-Do checklist's settings (CAL-08).
enum ToDoSettings {
    /// The checklist, as JSON (`ToDoList.json`).
    static let items = SettingKey<String>("todo.items", default: "")
    /// When ticked items clear by themselves.
    static let clearing = SettingKey<ToDoClearing>("todo.clearing", default: .nextDay)
}
