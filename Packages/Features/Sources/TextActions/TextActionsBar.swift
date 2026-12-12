// AppKit provides the panel.
import AppKit
// NotchKit maps the screens.
import NotchKit
// SwiftUI draws the bar.
import SwiftUI
// Translate runs the translation.
import Translate

/// Shows the bar near some text.
@MainActor
protocol TextBarPresenting: AnyObject {
    /// Where the bar is, in global top-left points; nil while hidden.
    var frame: CGRect? { get }
    /// Shows the bar.
    /// - Parameters:
    ///   - model: What's on it.
    ///   - selection: Where the text is, if known.
    ///   - pointer: The pointer.
    func show(_ model: TextActionsModel, for selection: CGRect?, pointer: CGPoint)
    /// Takes it away.
    func hide()
}

/// The bar in a small floating panel. It takes clicks but never the keyboard, so the app behind
/// keeps its selection.
@MainActor
final class TextBarPanel: TextBarPresenting {
    /// The panel, while shown.
    private var panel: NSPanel?

    /// Creates a hidden bar.
    init() {}

    /// Where the bar is.
    var frame: CGRect? {
        // As other apps' coordinates go.
        panel.map { ScreenMap.flip($0.frame, primaryHeight: ScreenMap.primaryHeight) }
    }

    /// Shows the bar.
    /// - Parameters:
    ///   - model: What's on it.
    ///   - selection: Where the text is, if known.
    ///   - pointer: The pointer.
    func show(_ model: TextActionsModel, for selection: CGRect?, pointer: CGPoint) {
        // Never two.
        hide()
        // Not a window to switch to.
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Over the app's own windows.
        panel.level = .popUpMenu
        // On every desktop, over full-screen apps.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        // Only the bar shows.
        panel.backgroundColor = .clear
        // See-through.
        panel.isOpaque = false
        // Off the page.
        panel.hasShadow = true
        // Clicks go to the buttons, the keyboard stays where it is.
        panel.becomesKeyOnlyIfNeeded = true
        // The app is never in front.
        panel.hidesOnDeactivate = false
        // Freed by us.
        panel.isReleasedWhenClosed = false
        // The bar.
        let view = NSHostingView(rootView: TextActionsBarView(model: model))
        // In the panel.
        panel.contentView = view
        // Kept.
        self.panel = panel
        // Its place, now and whenever its size changes.
        let place: @MainActor () -> Void = { [weak panel, weak view] in
            // Still shown.
            guard let panel, let view else { return }
            // The screen with the text.
            let screen =
                ScreenMap.area(at: pointer, in: ScreenMap.current())?.visibleFrame
                ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            // As big as it needs to be.
            let frame = BarPlacement.frame(for: view.fittingSize, selection: selection, pointer: pointer, in: screen)
            // There.
            panel.setFrame(ScreenMap.flip(frame, primaryHeight: ScreenMap.primaryHeight), display: true)
        }
        // After SwiftUI has laid the change out.
        model.resized = { Task { @MainActor in place() } }
        // Now.
        place()
        // Shown without taking the keyboard.
        panel.orderFrontRegardless()
    }

    /// Takes it away.
    func hide() {
        // Off the screen.
        panel?.orderOut(nil)
        // Freed.
        panel = nil
    }
}

/// The bar: one button per action, and a translation under them.
struct TextActionsBarView: View {
    /// What's on it.
    let model: TextActionsModel

    /// The buttons over the translation.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // The buttons.
            HStack(spacing: 2) {
                // Each action.
                ForEach(model.actions) { action in
                    // Its button.
                    TextActionButton(action: action) { model.perform(action) }
                }
            }
            // The translation.
            if let translating = model.translating {
                // Its text.
                translation(translating)
                    // Like the buttons.
                    .padding(.horizontal, 6)
                    // Room under it.
                    .padding(.bottom, 4)
            }
        }
        // Around the buttons.
        .padding(4)
        // Dark like the island.
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.black.opacity(0.92)))
        // A thin edge, so it's seen on black.
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.14)))
        // White on black, whatever the system's look.
        .environment(\.colorScheme, .dark)
        // Runs the translation.
        .translating(model.translating?.request) { result in
            // Still wanted.
            guard let request = model.translating?.request else { return }
            // Done or not.
            switch result {
            // The translation.
            case .success(let text): model.translating = .done(request, text)
            // Why not.
            case .failure(let problem): model.translating = .failed(request, problem.message)
            }
        }
        // Keeps it there.
        .onHover { model.isHovered = $0 }
        // As big as it needs to be.
        .fixedSize()
    }

    /// The translation, a spinner or the reason there's none.
    /// - Parameter translating: What's happening.
    @ViewBuilder
    private func translation(_ translating: TextActionsModel.Translating) -> some View {
        // By state.
        switch translating {
        // Waiting.
        case .running: ProgressView().controlSize(.small)
        // Done: a click copies it.
        case .done(_, let text):
            // The whole text is the button.
            Button {
                // On the clipboard.
                model.copyTranslation()
            } label: {
                // The translation.
                Text(verbatim: text)
                    // Readable.
                    .font(.system(size: 13))
                    // Bright.
                    .foregroundStyle(.white)
                    // Not a whole page.
                    .lineLimit(10)
                    // As wide as a paragraph reads well.
                    .frame(maxWidth: 320, alignment: .leading)
                    // As tall as it needs.
                    .fixedSize(horizontal: false, vertical: true)
            }
            // No button chrome.
            .buttonStyle(.plain)
            // What a click does.
            .help(Text("Copy translation", bundle: .module))
            // Also for VoiceOver.
            .accessibilityHint(Text("Copy translation", bundle: .module))
        // It failed.
        case .failed(_, let message):
            // Why.
            Text(verbatim: message)
                // Small.
                .font(.system(size: 11))
                // Noticeable.
                .foregroundStyle(.orange)
                // Like a translation.
                .frame(maxWidth: 320, alignment: .leading)
                // As tall as it needs.
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One action's button: its symbol, and its name as a tooltip.
struct TextActionButton: View {
    /// The action.
    let action: TextAction
    /// Does it.
    let perform: @MainActor () -> Void
    /// Whether the pointer is over it.
    @State private var isHovered = false

    /// The button.
    var body: some View {
        // Does it.
        Button(action: perform) {
            // Symbol and name.
            HStack(spacing: 4) {
                // Its symbol.
                Image(systemName: action.systemImage)
                // Its name.
                Text(verbatim: action.title)
            }
            // Small.
            .font(.system(size: 12, weight: .medium))
            // Bright.
            .foregroundStyle(.white)
            // Room around it.
            .padding(.horizontal, 8)
            // A comfortable height.
            .frame(height: 26)
            // Lit when pointed at.
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(isHovered ? 0.18 : 0))
            )
            // All of it is clickable.
            .contentShape(Rectangle())
        }
        // No button chrome.
        .buttonStyle(.plain)
        // Lights it.
        .onHover { isHovered = $0 }
    }
}
