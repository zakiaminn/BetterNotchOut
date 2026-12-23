// CoreGraphics provides CGSize.
import CoreGraphics
// SwiftUI provides AnyView.
import SwiftUI

/// How much a popup matters. While popups are held during a Focus, only notices wait.
public enum PopupImportance: String, Sendable, CaseIterable {
    /// An answer to something the user just did (a volume key, a button); useless later.
    case response
    /// News nobody asked for just now (a sale, a finished download); it can wait.
    case notice
    /// Something that can't wait (a call, a timer that rings).
    case urgent
}

/// What a piece of news is about, so each kind can have its own sound (NOTI-07).
public enum AlertKind: String, Sendable, CaseIterable {
    /// Someone calls.
    case calls
    /// A message came in.
    case messages
    /// A break is due.
    case breaks
    /// An accessory's battery is low or full.
    case battery
    /// A download finished, or a file arrived.
    case files
    /// Something was plugged in or pulled out.
    case devices
    /// Updates are there.
    case updates
    /// A sale, or a stock price.
    case money
    /// A camera turned on.
    case camera
    /// A link, a Shortcut or a program on this Mac has something to say.
    case links
    /// A coding agent waits, is done or is about to run out.
    case agents
    /// A command or a build has finished.
    case builds
    /// Everything else.
    case other

    /// How much news of this kind matters.
    var importance: PopupImportance {
        // Someone waits, or watches; the rest can wait.
        switch self {
        // Now.
        case .calls, .camera: .urgent
        // Later is fine.
        default: .notice
        }
    }
}

/// A popup's own view: a notification with its text and buttons, a message with a reply field.
///
/// It hangs under the notch row like a plain popup but brings its own size and content. While the
/// pointer is on it, or its text field has the keyboard, it stays up; clicks go to its buttons
/// instead of opening the island.
public struct IslandPopupCard: Sendable {
    /// The body's width and the height below the notch row, before the minimal layout's scale.
    public let size: CGSize
    /// Starts as a plain popup and shows the card once the pointer reaches it.
    public let expandsOnHover: Bool
    /// Whether it has a text field, so the island's window may take the keyboard when it's clicked.
    public let takesTyping: Bool
    /// The view on the left wing beside the notch, in place of the popup's symbol; nil for the symbol.
    public let leading: (@MainActor @Sendable () -> AnyView)?
    /// The card's view, below the notch row.
    public let content: @MainActor @Sendable () -> AnyView

    /// Creates a card.
    /// - Parameters:
    ///   - size: The body's width and the height below the notch row.
    ///   - expandsOnHover: Starts as a plain popup.
    ///   - takesTyping: Whether it has a text field.
    ///   - leading: The view beside the notch, e.g. an app's icon.
    ///   - content: The card's view.
    public init(
        size: CGSize, expandsOnHover: Bool = false, takesTyping: Bool = false,
        leading: (@MainActor @Sendable () -> AnyView)? = nil,
        content: @escaping @MainActor @Sendable () -> some View
    ) {
        // The size.
        self.size = size
        // Small first, or not.
        self.expandsOnHover = expandsOnHover
        // The keyboard.
        self.takesTyping = takesTyping
        // The wing.
        self.leading = leading
        // Erase the view's type.
        self.content = { AnyView(content()) }
    }
}
