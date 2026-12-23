// ApplicationServices provides the Accessibility (AX) C API.
import ApplicationServices
// Foundation provides UserDefaults.
import Foundation

/// Uses the buttons of an app that's in a call.
public protocol CallControlling: Sendable {
    /// Presses the app's button that ends the call.
    /// - Parameter processID: The app.
    /// - Returns: Whether a button was found and pressed.
    func hangUp(_ processID: pid_t) async -> Bool
}

/// Presses call buttons through Accessibility (NOTI-03): no app offers another way to end its call.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.CallControl.disabled -bool YES`.
public actor CallControlBridge: CallControlling {
    /// The shared instance.
    public static let shared = CallControlBridge()
    /// The bridge's kill switch (`SystemBridge.CallControl.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "CallControl")
    /// How many elements to look at before giving up; a call window has far fewer.
    private static let searchLimit = 1_500

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Presses the app's button that ends the call.
    /// - Parameter processID: The app.
    public func hangUp(_ processID: pid_t) -> Bool {
        // Switched off, not allowed, or ourselves.
        guard !Self.killSwitch.isEngaged(in: defaults), AXIsProcessTrusted(), processID != getpid() else {
            return false
        }
        // The app.
        let app = AXUIElementCreateApplication(processID)
        // It can't hold us up for long.
        AXUIElementSetMessagingTimeout(app, AccessibilityBridge.messagingTimeout)
        // Level by level, so the call window's own buttons come before anything deep inside.
        var queue = Self.elements(app, "AXWindows")
        // How many were looked at.
        var looked = 0
        // Until the queue is empty or it's enough.
        while looked < queue.count, looked < Self.searchLimit {
            // The next.
            let element = queue[looked]
            // Counted.
            looked += 1
            // A button whose name says it ends a call.
            if Self.string(element, "AXRole") == "AXButton", Self.names(element).contains(where: CallWords.endsCall) {
                // Pressed.
                return AXUIElementPerformAction(element, "AXPress" as CFString) == .success
            }
            // What's inside it, for later.
            queue.append(contentsOf: Self.elements(element, "AXChildren"))
        }
        // None.
        return false
    }

    /// Everything that may name a button.
    /// - Parameter element: The button.
    private static func names(_ element: AXUIElement) -> [String] {
        // Its title, description and tooltip.
        ["AXTitle", "AXDescription", "AXHelp"].compactMap { string(element, $0) }
    }

    /// An attribute that holds elements.
    /// - Parameters:
    ///   - element: The element.
    ///   - attribute: The attribute's name.
    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        // The raw value.
        var value: CFTypeRef?
        // Ask for it.
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
        // As elements.
        return value as? [AXUIElement] ?? []
    }

    /// A text attribute.
    /// - Parameters:
    ///   - element: The element.
    ///   - attribute: The attribute's name.
    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        // The raw value.
        var value: CFTypeRef?
        // Ask for it.
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        // As text.
        return value as? String
    }
}

/// What call buttons are called, in the languages macOS is used in most.
public enum CallWords {
    /// Buttons that take a call.
    private static let accepting: Set<String> = [
        "accept", "answer", "join", "annehmen", "antworten", "beitreten", "accepter", "répondre", "rejoindre",
        "aceptar", "contestar", "responder", "unirse", "accetta", "rispondi", "partecipa", "aceitar", "atender",
        "entrar", "accepteer", "neem op", "opnemen", "deelnemen", "acceptera", "svara", "gå med", "acceptér", "besvar",
        "deltag", "godta", "svar", "bli med", "hyväksy", "vastaa", "liity", "odbierz", "akceptuj", "dołącz", "принять",
        "ответить", "присоединиться", "kabul et", "yanıtla", "katıl", "応答", "承諾", "参加", "接受", "接听", "加入", "接聽",
        "수락", "응답", "참여",
    ]
    /// Buttons that turn a call down.
    private static let declining: Set<String> = [
        "decline", "reject", "dismiss", "ignore", "ablehnen", "ignorieren", "refuser", "ignorer", "rechazar", "ignorar",
        "rifiuta", "ignora", "recusar", "weiger", "negeer", "avvisa", "neka", "ignorera", "afvis", "avslå", "hylkää",
        "odrzuć", "отклонить", "reddet", "拒否", "拒绝", "拒絕", "거절",
    ]
    /// Buttons that end a call.
    private static let ending: Set<String> = [
        "end", "end call", "hang up", "leave", "leave call", "leave meeting", "disconnect", "beenden", "auflegen",
        "anruf beenden", "verlassen", "raccrocher", "terminer", "quitter", "mettre fin à l’appel", "finalizar",
        "colgar",
        "terminar", "salir", "termina", "riaggancia", "fine", "abbandona", "encerrar", "desligar", "sair", "beëindig",
        "ophangen", "verlaat", "avsluta", "lägg på", "lämna", "afslut", "læg på", "forlad", "avslutt", "legg på",
        "forlat", "lopeta", "poistu", "zakończ", "rozłącz", "opuść", "завершить", "положить трубку", "покинуть",
        "bitir", "kapat", "ayrıl", "終了", "通話を終了", "退出", "结束", "结束通话", "挂断", "离开", "結束", "掛斷", "離開", "종료",
        "통화 종료", "나가기",
    ]

    /// Whether a button takes a call.
    /// - Parameter title: What it's called.
    public static func takesCall(_ title: String) -> Bool {
        // The whole name, or its first word ("Accept Video").
        matches(title, accepting)
    }

    /// Whether a button turns a call down.
    /// - Parameter title: What it's called.
    public static func declinesCall(_ title: String) -> Bool {
        // The whole name, or its first word ("Decline with Message").
        matches(title, declining)
    }

    /// Whether a button ends a call. Only by its whole name: "Leave a comment" must never be pressed.
    /// - Parameter title: What it's called.
    public static func endsCall(_ title: String) -> Bool {
        // Without capitals, spaces around it and a shortcut like "Leave call (⌘D)".
        ending.contains(plain(title.split(separator: "(").first.map(String.init) ?? title))
    }

    /// Whether a name is in a list, whole or by its first word.
    private static func matches(_ title: String, _ words: Set<String>) -> Bool {
        // Without capitals.
        let title = plain(title)
        // Whole, or up to the first space.
        return words.contains(title) || words.contains(title.split(separator: " ").first.map(String.init) ?? "")
    }

    /// A name without capitals and spaces around it.
    private static func plain(_ title: String) -> String {
        // Both.
        title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Call buttons a test presses.
public actor MemoryCallControl: CallControlling {
    /// The apps whose call was ended.
    public private(set) var ended: [pid_t] = []
    /// Whether there is a button.
    private let works: Bool

    /// Creates the double.
    /// - Parameter works: Whether there is a button.
    public init(works: Bool = true) {
        // Kept.
        self.works = works
    }

    /// Records it.
    /// - Parameter processID: The app.
    public func hangUp(_ processID: pid_t) -> Bool {
        // Noted.
        ended.append(processID)
        // The answer.
        return works
    }
}
