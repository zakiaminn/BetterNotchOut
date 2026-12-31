import NotchKit
import SwiftUI

/// The Text tab: the three ways to read the screen, the last reading, and a question for Claude.
struct ScreenTextView: View {
    /// What to show.
    @Bindable var model: ScreenTextModel
    /// Reads the screen.
    let onRead: @MainActor (ReadingKind) -> Void
    /// Sends the question.
    let onAsk: @MainActor () -> Void
    /// Copies text.
    let onCopy: @MainActor (String) -> Void
    /// Opens a link.
    let onOpen: @MainActor (URL) -> Void
    /// Asks for Screen Recording.
    let onAllow: @MainActor () -> Void
    /// Checks the Keychain for a key when shown.
    let onAppear: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tab.
    var body: some View {
        // Top to bottom.
        VStack(alignment: .leading, spacing: 8) {
            // The three ways in.
            HStack(spacing: 8) {
                // Copy text.
                readButton(.text, title: String(localized: "Copy Text", bundle: .texts), symbol: "text.viewfinder")
                // Scan a code.
                readButton(.code, title: String(localized: "Scan Code", bundle: .texts), symbol: "qrcode.viewfinder")
                // Ask.
                readButton(
                    .ask, title: String(localized: "Ask About Area", bundle: .texts), symbol: "sparkle.magnifyingglass"
                )
            }
            // Screen Recording missing.
            if !model.allowed {
                // A note and a button.
                HStack {
                    // Why nothing works.
                    Text("Screen Recording is off for BetterNotchOut.", bundle: .texts).foregroundStyle(
                        theme.secondary)
                    // Push right.
                    Spacer()
                    // Ask.
                    Button(String(localized: "Allow", bundle: .texts), action: onAllow)
                }
                // Small.
                .font(theme.font(.caption))
            }
            // The reading.
            if let reading = model.reading {
                // Scrolls when long.
                ScrollView {
                    // Its parts.
                    VStack(alignment: .leading, spacing: 8) {
                        // Codes.
                        ForEach(reading.codes) { code in codeRow(code) }
                        // Text.
                        if !reading.text.isEmpty {
                            // Selectable.
                            Text(reading.text).textSelection(.enabled).font(theme.font(.caption)).lineLimit(8)
                        }
                        // Links, dates, numbers and addresses.
                        if !reading.details.isEmpty {
                            // In a row.
                            ScrollView(.horizontal, showsIndicators: false) {
                                // Chips.
                                HStack(spacing: 6) { ForEach(reading.details) { detail in detailChip(detail) } }
                            }
                        }
                        // Ask Claude.
                        if reading.kind == .ask { askSection }
                    }
                    // Full width.
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let problem = model.problem {
                // The last problem.
                Text(problem).font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(2)
            } else {
                // A hint.
                Text(
                    "Pick an area to copy its text, scan the codes on this screen, or ask Claude about an area.",
                    bundle: .texts
                )
                // Small and dim.
                .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            }
        }
        // The island's text style.
        .font(theme.font(.body))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Inset from the island's edges.
        .padding(.horizontal, 12)
        // Ask needs a key.
        .onAppear(perform: onAppear)
    }

    /// The question field, the answer and any problem.
    @ViewBuilder private var askSection: some View {
        // A key is saved.
        if model.hasKey {
            // The question and the button.
            HStack {
                // Typed.
                TextField(String(localized: "Ask about this area…", bundle: .texts), text: $model.question)
                    // Return sends.
                    .onSubmit(onAsk)
                    // Plain, like the rest of the island.
                    .textFieldStyle(.roundedBorder)
                // Working.
                if model.isAsking {
                    // A spinner.
                    ProgressView().controlSize(.small)
                } else {
                    // Send.
                    Button(String(localized: "Ask", bundle: .texts), action: onAsk)
                        // Needs a question.
                        .disabled(model.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            // What leaves the Mac.
            Text("Asking sends this picture and your question to Anthropic.", bundle: .texts)
                // Small and dim.
                .font(theme.font(.caption)).foregroundStyle(theme.secondary)
        } else {
            // How to turn it on.
            Text(
                "Click to add an Anthropic API key in Settings, so you can ask Claude about this area.", bundle: .texts
            )
            // Small and dim.
            .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            // There.
            .opensSettings(at: ScreenTextFeature.settingsPlace("anthropicKey"))
        }
        // The answer.
        if let answer = model.answer {
            // Markdown links and emphasis, selectable.
            Text(Self.markdown(answer)).textSelection(.enabled).font(theme.font(.caption))
            // Copy it.
            Button(String(localized: "Copy Answer", bundle: .texts)) { onCopy(answer) }.font(theme.font(.caption))
        }
        // A problem asking.
        if let problem = model.problem {
            // Said.
            Text(problem).font(theme.font(.caption)).foregroundStyle(theme.secondary)
        }
    }

    /// A start button.
    /// - Parameters:
    ///   - kind: What it reads.
    ///   - title: Its label.
    ///   - symbol: Its icon.
    private func readButton(_ kind: ReadingKind, title: String, symbol: String) -> some View {
        // Starts it.
        Button {
            // Go.
            onRead(kind)
        } label: {
            // Icon over label.
            VStack(spacing: 3) {
                // Icon.
                Image(systemName: symbol).font(.system(size: 15))
                // Label.
                Text(title).font(theme.font(.caption)).lineLimit(1)
            }
            // Equal widths.
            .frame(maxWidth: .infinity).padding(.vertical, 6)
            // The whole tile is clickable.
            .contentShape(Rectangle())
            // A faint tile.
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.primary.opacity(0.08)))
        }
        // No system chrome.
        .buttonStyle(.plain)
        // Not while reading.
        .disabled(model.isBusy)
    }

    /// A found code with Copy and, for links, Open.
    /// - Parameter code: The code.
    private func codeRow(_ code: ScreenCode) -> some View {
        // In a row.
        HStack {
            // Its kind.
            Image(systemName: "qrcode").foregroundStyle(theme.secondary)
            // What it says.
            Text(code.payload).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            // Push the buttons right.
            Spacer()
            // Copy.
            Button(String(localized: "Copy", bundle: .texts)) { onCopy(code.payload) }
            // Open, only when asked.
            if let url = code.url { Button(String(localized: "Open", bundle: .texts)) { onOpen(url) } }
        }
        // Small.
        .font(theme.font(.caption))
    }

    /// A chip for a link, date, number or address: links open, the rest copy.
    /// - Parameter detail: The detail.
    private func detailChip(_ detail: TextDetail) -> some View {
        // Acts on it.
        Button {
            // Links open; everything else is copied.
            if case .link(let url, _) = detail { onOpen(url) } else { onCopy(detail.text) }
        } label: {
            // Icon and words.
            Label(detail.text, systemImage: Self.symbol(for: detail))
                // One line.
                .lineLimit(1).font(theme.font(.caption))
                // Room inside.
                .padding(.horizontal, 8).padding(.vertical, 4)
                // A capsule.
                .background(Capsule().fill(theme.primary.opacity(0.1)))
        }
        // No system chrome.
        .buttonStyle(.plain)
    }

    /// The icon for a detail.
    /// - Parameter detail: The detail.
    static func symbol(for detail: TextDetail) -> String {
        // Each kind.
        switch detail {
        // Links.
        case .link: "link"
        // Dates.
        case .date: "calendar"
        // Phones.
        case .phone: "phone"
        // Addresses.
        case .address: "mappin.and.ellipse"
        }
    }

    /// Inline Markdown (bold, italics, code, links) as styled text; plain text if it doesn't parse.
    /// - Parameter text: The answer.
    static func markdown(_ text: String) -> AttributedString {
        // Inline only, keeping line breaks.
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
