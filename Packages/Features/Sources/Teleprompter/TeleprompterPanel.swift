import AppKit
import NotchKit
import SwiftUI

/// How the strip looks, from settings.
struct PrompterStyle: Equatable {
    /// Text size in points.
    var fontSize: CGFloat
    /// Lines visible at once.
    var lines: Int
    /// The strip's width in points.
    var width: CGFloat
    /// Centered or leading text.
    var centered: Bool

    /// The strip's height for its lines.
    var height: CGFloat {
        // Line height plus a margin.
        CGFloat(lines) * fontSize * 1.4 + 20
    }
}

/// The strip under the camera. It's left out of screenshots, recordings and screen shares
/// (`sharingType = .none`), never takes focus from the app being presented, and scrolls with the wheel.
@MainActor
final class TeleprompterPanel: NSPanel {
    /// Called with points to scroll (positive moves down the script).
    var onScroll: ((CGFloat) -> Void)?

    /// Creates the panel.
    init() {
        // Borderless, never activating the app.
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Hidden from captures and screen shares.
        sharingType = .none
        // Just under the island.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        // On every space, and over full-screen apps.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // The view draws its own background.
        backgroundColor = .clear
        // See-through corners.
        isOpaque = false
        // A soft shadow.
        hasShadow = true
        // Never in the window menu.
        isExcludedFromWindowsMenu = true
        // Stays when another app is active.
        hidesOnDeactivate = false
    }

    /// Never the key window, so typing stays in the presented app.
    override var canBecomeKey: Bool { false }
    /// Never the main window.
    override var canBecomeMain: Bool { false }

    /// The wheel and trackpad scroll the script.
    /// - Parameter event: The scroll.
    override func scrollWheel(with event: NSEvent) {
        // Trackpads give points; wheels give lines.
        let points = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12
        // Natural direction already applied by the system: content follows the fingers.
        onScroll?(-points)
    }

    /// Puts the strip under the notch (or the top middle of a screen without one).
    /// - Parameter style: The strip's size.
    func place(_ style: PrompterStyle) {
        // The screen with a notch, else the main one.
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        // Below the notch or menu bar.
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY) - 6
        // Centered under the camera.
        let frame = CGRect(
            x: screen.frame.midX - style.width / 2, y: top - style.height, width: style.width, height: style.height)
        // Moved there.
        setFrame(frame, display: true)
    }
}

/// The strip's content: the script scrolling past a reading line, with controls on hover.
struct TeleprompterStripView: View {
    /// The scrolling.
    let engine: TeleprompterEngine
    /// The script.
    let script: TeleprompterScript
    /// The look.
    let style: PrompterStyle
    /// Whether the voice is being followed.
    let isFollowing: Bool
    /// Play or pause.
    let onPlayPause: () -> Void
    /// Back to the top.
    let onRestart: () -> Void
    /// Slower or faster by a step.
    let onSpeed: (Double) -> Void
    /// Hides the strip.
    let onClose: () -> Void
    /// Whether the pointer is over the strip.
    @State private var hovering = false

    /// The strip.
    var body: some View {
        // Script, reading line and controls.
        GeometryReader { proxy in
            // Layered.
            ZStack(alignment: .topLeading) {
                // The script, offset by the scroll.
                scriptColumn(viewport: proxy.size.height)
                    // Moved up as it scrolls.
                    .offset(y: -engine.offset)
                // The reading line's marker.
                Image(systemName: "arrowtriangle.right.fill")
                    // Small.
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
                    // At the reading line.
                    .offset(x: 6, y: proxy.size.height * TeleprompterEngine.readingLine + style.fontSize * 0.25)
            }
            // The strip's size.
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            // Nothing outside it.
            .clipped()
            // Fades at the top and bottom edges.
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                        .init(color: .black, location: 0.85), .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            )
            // The strip's height, for scrolling limits.
            .onAppear { engine.viewportHeight = proxy.size.height }
            // Kept current.
            .onChange(of: proxy.size.height) { _, height in engine.viewportHeight = height }
        }
        // A dark rounded strip.
        .background(RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.88)))
        // Controls on hover.
        .overlay(alignment: .bottomTrailing) { if hovering { controls } }
        // Hover tracking.
        .onHover { hovering = $0 }
        // White text.
        .foregroundStyle(.white)
    }

    /// The script laid out, with room above and below so every line can reach the reading line.
    /// - Parameter viewport: The strip's height.
    private func scriptColumn(viewport: CGFloat) -> some View {
        // Blocks top to bottom.
        VStack(alignment: style.centered ? .center : .leading, spacing: style.fontSize * 0.6) {
            // Each block.
            ForEach(script.paragraphs) { paragraph in
                // Its text.
                block(paragraph)
                    // Full width.
                    .frame(maxWidth: .infinity, alignment: style.centered ? .center : .leading)
                    // Its place, for following the voice.
                    .background(
                        GeometryReader { geometry in
                            // Reported.
                            Color.clear.preference(
                                key: ParagraphFrames.self, value: [paragraph.id: geometry.frame(in: .named("script"))])
                        })
            }
        }
        // Centered text wraps centered.
        .multilineTextAlignment(style.centered ? .center : .leading)
        // Room for the reading line above, and for the last line below.
        .padding(.top, viewport * TeleprompterEngine.readingLine)
        // Below.
        .padding(.bottom, viewport * (1 - TeleprompterEngine.readingLine))
        // Side margins.
        .padding(.horizontal, 22)
        // Measured from here.
        .coordinateSpace(name: "script")
        // The total height.
        .background(
            GeometryReader { geometry in Color.clear.preference(key: ScriptHeight.self, value: geometry.size.height) }
        )
        // Positions to the engine.
        .onPreferenceChange(ParagraphFrames.self) { frames in engine.paragraphFrames = frames }
        // Height to the engine.
        .onPreferenceChange(ScriptHeight.self) { height in engine.contentHeight = height }
        // Its natural height, not the strip's.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One block's text.
    /// - Parameter paragraph: The block.
    @ViewBuilder private func block(_ paragraph: ScriptParagraph) -> some View {
        // Inline Markdown.
        let text = Self.markdown(paragraph.markdown)
        // By kind.
        switch paragraph.kind {
        // Headings: bold and dimmer, as cues.
        case .heading:
            Text(text).font(.system(size: style.fontSize * 0.8, weight: .bold)).foregroundStyle(.white.opacity(0.6))
        // Bullets.
        case .bullet: Text(verbatim: "• ") + Text(text)
        // Running text.
        case .text: Text(text)
        }
    }

    /// The hover controls.
    private var controls: some View {
        // In a row.
        HStack(spacing: 10) {
            // Slower.
            Button {
                onSpeed(-10)
            } label: {
                Image(systemName: "tortoise")
            }
            // Play or pause (following a voice drives the scroll instead).
            Button(action: onPlayPause) { Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill") }.disabled(
                isFollowing)
            // Faster.
            Button {
                onSpeed(10)
            } label: {
                Image(systemName: "hare")
            }
            // Top.
            Button(action: onRestart) { Image(systemName: "backward.end.fill") }
            // Hide.
            Button(action: onClose) { Image(systemName: "xmark") }
        }
        // Plain icons.
        .buttonStyle(.plain)
        // Small.
        .font(.system(size: 12))
        // Room around.
        .padding(.horizontal, 10).padding(.vertical, 6)
        // A dark pill.
        .background(Capsule().fill(.black.opacity(0.7)))
        // Off the corner.
        .padding(8)
    }

    /// Inline Markdown as styled text, or plain text if it doesn't parse.
    /// - Parameter text: The Markdown.
    static func markdown(_ text: String) -> AttributedString {
        // Inline only.
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// Each block's frame in the laid-out script.
private struct ParagraphFrames: PreferenceKey {
    /// None yet.
    static let defaultValue: [Int: CGRect] = [:]
    /// Merged from every block.
    /// - Parameters:
    ///   - value: So far.
    ///   - nextValue: The next block's.
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        // Merged.
        value.merge(nextValue()) { _, new in new }
    }
}

/// The laid-out script's height.
private struct ScriptHeight: PreferenceKey {
    /// None yet.
    static let defaultValue: CGFloat = 0
    /// The largest reported.
    /// - Parameters:
    ///   - value: So far.
    ///   - nextValue: The next.
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        // The larger.
        value = max(value, nextValue())
    }
}
