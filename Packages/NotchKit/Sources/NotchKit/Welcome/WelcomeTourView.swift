// KeyboardShortcuts knows the keys that open the island.
import KeyboardShortcuts
// NotchUI provides the island's outline.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// Measures the tour and What's New share.
enum WelcomeLayout {
    /// The window's size.
    static let size = CGSize(width: 560, height: 560)
}

/// The pages of the tour, in order.
enum WelcomeStep: Int, CaseIterable {
    /// What the app is.
    case hello
    /// How to open, close and use the island.
    case basics
    /// Which tools to turn on.
    case tools
    /// What macOS has to allow for them.
    case permissions
    /// Login, updates and tips.
    case finish
}

/// The tour for new users: what the island is, how it's used, and a few choices (APP-03).
struct WelcomeTourView: View {
    /// Tools many people want, from all over the app. Those that a build doesn't have are left out.
    static let suggestions: [FeatureID] = [
        "nowPlaying", "calendar", "timer", "clipboard", "shelf", "huds", "weather", "windowSnapping", "screenshots",
        "battery", "systemMonitor", "reminders", "notifications", "wifi",
    ]
    /// Small extras offered at the end.
    static let extras: [FeatureID] = ["tips", "greeting"]

    /// What the tour reads and changes.
    let services: WelcomeServices
    /// Closes the window.
    let close: @MainActor () -> Void
    /// The page.
    @State var step = WelcomeStep.hello

    /// A page over a row of buttons.
    var body: some View {
        // Never moves when the page changes.
        VStack(spacing: 0) {
            // The page.
            page
                // The same size for all.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // A new page fades in.
                .id(step)
                // Softly.
                .transition(.opacity)
            // Between the page and the buttons.
            Divider()
            // Back, where we are, and on.
            footer
        }
        // The window's size.
        .frame(width: WelcomeLayout.size.width, height: WelcomeLayout.size.height)
        // Up to the window's top edge, behind its close button.
        .ignoresSafeArea()
        // Permissions may have been given in System Settings meanwhile.
        .task(id: step) { await services.permissions.refresh() }
    }

    /// The page that's showing.
    @ViewBuilder private var page: some View {
        // Each of them.
        switch step {
        // The picture.
        case .hello: WelcomeHelloPage()
        // Keys and gestures.
        case .basics: WelcomeBasicsPage(settings: services.settings)
        // Switches.
        case .tools: toolsPage
        // One row per permission.
        case .permissions: permissionsPage
        // The last switches.
        case .finish: finishPage
        }
    }

    /// Back, dots and continue.
    private var footer: some View {
        // The dots stay in the middle.
        ZStack {
            // One dot per page.
            HStack(spacing: 7) {
                // Each page.
                ForEach(WelcomeStep.allCases, id: \.self) { other in
                    // Filled where we are.
                    Circle()
                        // Strong or faint.
                        .fill(other == step ? Color.primary : Color.primary.opacity(0.2))
                        // Small.
                        .frame(width: 6, height: 6)
                }
            }
            // One sentence instead of five dots.
            .accessibilityElement()
            // Where we are.
            .accessibilityLabel(
                Text("Page \(step.rawValue + 1) of \(WelcomeStep.allCases.count)", bundle: .module))
            // The buttons at the edges.
            HStack {
                // On the first page there's nothing to go back to.
                if let previous = WelcomeStep(rawValue: step.rawValue - 1) {
                    // Back.
                    Button {
                        go(to: previous)
                    } label: {
                        Text("Back", bundle: .module)
                    }
                } else {
                    // Leave right away.
                    Button {
                        close()
                    } label: {
                        Text("Skip Tour", bundle: .module)
                    }
                }
                // Between them.
                Spacer()
                // On, or done.
                if let next = WelcomeStep(rawValue: step.rawValue + 1) {
                    // The next page.
                    Button {
                        go(to: next)
                    } label: {
                        Text("Continue", bundle: .module)
                    }
                    // Return does it.
                    .keyboardShortcut(.defaultAction)
                } else {
                    // The end.
                    Button {
                        close()
                    } label: {
                        Text("Start Using It", bundle: .module)
                    }
                    // Return does it.
                    .keyboardShortcut(.defaultAction)
                }
            }
            // Easy to hit.
            .controlSize(.large)
        }
        // Off the edges.
        .padding(.horizontal, 20)
        // The same on every page.
        .padding(.vertical, 14)
    }

    /// Switches for tools many people want.
    private var toolsPage: some View {
        // Heading over a form.
        WelcomeFormPage(
            title: Text("Choose your tools", bundle: .module),
            detail: Text(
                "Only what you turn on runs. You'll find these and all the others in Settings → Features.",
                bundle: .module)
        ) {
            // Those this build has, in our order.
            ForEach(types(Self.suggestions), id: \.name) { item in
                // The same switch as in Settings.
                FeatureToggleRow(type: item.type, registry: services.features)
            }
        }
    }

    /// What macOS has to allow for the tools that are on.
    private var permissionsPage: some View {
        // Heading over a form.
        WelcomeFormPage(
            title: Text("What macOS asks you to allow", bundle: .module),
            detail: Text(
                "Without Accessibility, the island works, but it can't move windows or act in other apps. You can decide later in Settings → Permissions.",
                bundle: .module)
        ) {
            // Only when nothing else helps.
            if AppCopy.current.place == .translocated { MoveToApplicationsNote() }
            // Accessibility, and what the chosen tools can't run without.
            ForEach(neededPermissions) { descriptor in
                // The same row as in Settings.
                PermissionRow(descriptor: descriptor, center: services.permissions)
            }
        }
    }

    /// The last switches and the way to the guide.
    private var finishPage: some View {
        // Heading over a form.
        WelcomeFormPage(
            title: Text("Nearly done", bundle: .module),
            detail: Text("You can change all of this later in Settings.", bundle: .module)
        ) {
            // With the Mac.
            LoginItemRow(loginItem: services.loginItem)
            // Only where updates are set up.
            if services.updates.isSetUp {
                // Off until the user wants it, because it goes to the network.
                SettingToggleRow(
                    settings: services.settings, key: UpdateSettings.checksDaily,
                    title: String(localized: "Look for updates every day", bundle: .module),
                    detail: String(
                        localized: "Reads a list of versions from GitHub. Nothing about you or your Mac is sent.",
                        bundle: .module))
            }
            // Tips and the greeting.
            ForEach(types(Self.extras), id: \.name) { item in
                // Their switches.
                FeatureToggleRow(type: item.type, registry: services.features)
            }
            // Where to look things up.
            LabeledContent {
                // Leaves the tour.
                Button {
                    // First this one.
                    close()
                    // Then the page.
                    services.openSettings(CorePageID.guide)
                } label: {
                    Text("Open Guide", bundle: .module)
                }
            } label: {
                // What it is.
                Text("Settings guide", bundle: .module)
                // What it's for.
                Text("Takes you from “I want to…” to the right setting.", bundle: .module)
            }
        }
    }

    /// Goes to another page.
    /// - Parameter other: The page.
    private func go(to other: WelcomeStep) {
        // A short fade, which Reduce Motion allows too.
        withAnimation(.easeInOut(duration: 0.18)) { step = other }
    }

    /// The features with some IDs, in the order of the IDs.
    /// - Parameter ids: The IDs.
    private func types(_ ids: [FeatureID]) -> [(name: String, type: any Feature.Type)] {
        // Those this build has.
        ids.compactMap { id in
            // With its ID, to tell them apart.
            services.features.featureTypes.first { $0.id == id }.map { (id.rawValue, $0) }
        }
    }

    /// Accessibility, then whatever the features that are on can't run without.
    private var neededPermissions: [PermissionDescriptor] {
        // Of all that are on.
        let needed = services.features.featureTypes.filter { services.features.isEnabled($0) }
            // Together.
            .reduce(into: Set([Permission.accessibility])) { $0.formUnion($1.requiredPermissions) }
        // In the order of the permissions page.
        return services.permissions.descriptors.filter { needed.contains($0.permission) }
    }
}

/// A page of the tour with a heading over a form.
private struct WelcomeFormPage<Rows: View>: View {
    /// The heading.
    let title: Text
    /// A sentence below it.
    let detail: Text
    /// The form's rows.
    @ViewBuilder let rows: Rows

    /// Heading over rows.
    var body: some View {
        // Close together.
        VStack(spacing: 0) {
            // What this page is about.
            WelcomeHeading(title: title, detail: detail)
            // Like Settings.
            Form { Section { rows } }
                // Grouped.
                .formStyle(.grouped)
                // The window's own background.
                .scrollContentBackground(.hidden)
        }
    }
}

/// The heading of a page.
struct WelcomeHeading: View {
    /// The heading.
    let title: Text
    /// A sentence below it.
    let detail: Text

    /// Two texts in the middle.
    var body: some View {
        // Close together.
        VStack(spacing: 6) {
            // Large.
            title.font(.title.weight(.semibold))
                // Found by VoiceOver's rotor.
                .accessibilityAddTraits(.isHeader)
            // Quiet.
            detail.foregroundStyle(.secondary)
        }
        // Several lines stay in the middle.
        .multilineTextAlignment(.center)
        // As many as they need.
        .fixedSize(horizontal: false, vertical: true)
        // A comfortable line length.
        .frame(maxWidth: 440)
        // Below the window's close button.
        .padding(.top, 40)
        // Off the edges and the rows.
        .padding([.horizontal, .bottom], 12)
    }
}

/// The first page: a picture of what the app does.
private struct WelcomeHelloPage: View {
    /// The picture over the words.
    var body: some View {
        // The picture gets most of the room.
        VStack(spacing: 0) {
            // A screen whose notch opens and closes.
            IslandDemoView()
                // Up to the window's edge.
                .frame(height: 280)
            // What it is.
            WelcomeHeading(
                title: Text("Welcome to BetterNotchOut", bundle: .module),
                detail: Text(
                    "It turns the notch into an island with the tools you use all day: music, calendar, timers, files and many more. It's free and open source, without an account or tracking.",
                    bundle: .module)
            )
            // The picture has room of its own.
            .padding(.top, -16)
            // At the top.
            Spacer(minLength: 0)
        }
    }
}

/// A small screen whose notch opens and closes, drawn and not recorded.
struct IslandDemoView: View {
    /// Whether the island is open.
    @State private var isOpen = false
    /// Whether the user wants less motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The screen, the menu bar and the island.
    var body: some View {
        // Everything hangs from the top edge.
        ZStack(alignment: .top) {
            // The desktop picture.
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.24, blue: 0.5), Color(red: 0.45, green: 0.33, blue: 0.62)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            // The menu bar.
            Rectangle()
                // Barely there.
                .fill(.white.opacity(0.14))
                // As high as the notch.
                .frame(height: 30)
            // The island.
            island
        }
        // Decoration.
        .accessibilityHidden(true)
        // Opens and closes while the page is up.
        .task {
            // Still, but open, so it shows what it's about.
            guard !reduceMotion else {
                isOpen = true
                return
            }
            // Until the page goes.
            while !Task.isCancelled {
                // Closed for a moment, open for longer.
                try? await Task.sleep(for: .seconds(isOpen ? 3.4 : 1.3))
                // The page went meanwhile.
                guard !Task.isCancelled else { return }
                // The island's own kind of movement.
                withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { isOpen.toggle() }
            }
        }
    }

    /// The notch, or the open island with a few tools in it.
    private var island: some View {
        // Black, like the notch.
        IslandShape(topCornerRadius: isOpen ? 12 : 6, bottomCornerRadius: isOpen ? 26 : 9)
            // The notch's own color.
            .fill(.black)
            // Wide and high, or like the notch.
            .frame(width: isOpen ? 372 : 176, height: isOpen ? 158 : 30)
            // What's inside.
            .overlay(alignment: .top) {
                // Only while it's open.
                if isOpen { content.transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top))) }
            }
    }

    /// A song, a few tools and a meeting.
    private var content: some View {
        // Two rows.
        VStack(spacing: 14) {
            // The tools beside the notch.
            HStack(spacing: 14) {
                // On the left.
                ForEach(["house.fill", "music.note", "calendar"], id: \.self) { Image(systemName: $0) }
                // The notch.
                Spacer()
                // On the right.
                ForEach(["timer", "tray.full", "gearshape"], id: \.self) { Image(systemName: $0) }
            }
            // Small and quiet.
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            // Two cards side by side.
            HStack(spacing: 14) {
                // A cover.
                RoundedRectangle(cornerRadius: 10)
                    // Made up.
                    .fill(
                        LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    // Square.
                    .frame(width: 72, height: 72)
                    // A song.
                    .overlay { Image(systemName: "music.note").font(.title2).foregroundStyle(.white) }
                // Title, artist and the time as lines, so there's nothing to translate.
                VStack(alignment: .leading, spacing: 9) {
                    // The title.
                    Capsule().fill(.white.opacity(0.85)).frame(width: 118, height: 8)
                    // The artist.
                    Capsule().fill(.white.opacity(0.35)).frame(width: 78, height: 7)
                    // How far it is.
                    Capsule().fill(.white.opacity(0.18)).frame(width: 150, height: 4)
                        // The part that's played.
                        .overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.8)).frame(width: 58) }
                }
                // The buttons.
                Image(systemName: "pause.fill").font(.title3).foregroundStyle(.white)
            }
        }
        // Inside the island.
        .padding(.horizontal, 28)
        // On the notch's row.
        .padding(.top, 9)
    }
}

/// The second page: how the island is used.
private struct WelcomeBasicsPage: View {
    /// Typed preferences, since the answer depends on them.
    let settings: SettingsStore

    /// A heading over a few rows.
    var body: some View {
        // From the top.
        VStack(spacing: 0) {
            // What this page is about.
            WelcomeHeading(
                title: Text("How it works", bundle: .module),
                detail: Text("Try it while this window is open.", bundle: .module))
            // One row per way.
            VStack(alignment: .leading, spacing: 20) {
                // Opening, the way it's set.
                if settings[CoreSettings.openOnHover] {
                    // The pointer is enough.
                    WelcomeTip(
                        systemImage: "cursorarrow.motionlines", title: Text("Point at the notch", bundle: .module),
                        detail: Text("The island opens. Move away, and it closes again.", bundle: .module))
                } else {
                    // A click.
                    WelcomeTip(
                        systemImage: "cursorarrow.click", title: Text("Click the notch", bundle: .module),
                        detail: Text("The island opens. Click anywhere else, and it closes again.", bundle: .module))
                }
                // Keys.
                if let keys = KeyboardShortcuts.getShortcut(for: .toggleIsland) {
                    // From anywhere.
                    WelcomeTip(
                        systemImage: "keyboard", title: Text("Press \(keys.description)", bundle: .module),
                        detail: Text(
                            "Opens and closes it from any app. ⌘1 to ⌘9 and the arrows change tabs.", bundle: .module))
                }
                // The trackpad.
                WelcomeTip(
                    systemImage: "hand.draw", title: Text("Swipe with two fingers", bundle: .module),
                    detail: Text(
                        "Down opens the island, up closes it, and sideways goes to the next tab.", bundle: .module))
                // Files.
                WelcomeTip(
                    systemImage: "tray.and.arrow.down", title: Text("Drop files on it", bundle: .module),
                    detail: Text("They wait on the shelf until you need them somewhere else.", bundle: .module))
                // Out of the way.
                if let keys = KeyboardShortcuts.getShortcut(for: .hideIsland) {
                    // And back.
                    WelcomeTip(
                        systemImage: "eye.slash", title: Text("Press \(keys.description) to hide it", bundle: .module),
                        detail: Text("Press it again to bring the island back.", bundle: .module))
                }
            }
            // A comfortable line length.
            .frame(maxWidth: 420, alignment: .leading)
            // Off the heading.
            .padding(.top, 22)
            // At the top.
            Spacer(minLength: 0)
        }
    }
}

/// A symbol with a heading and a sentence.
private struct WelcomeTip: View {
    /// The symbol.
    let systemImage: String
    /// The heading.
    let title: Text
    /// The sentence.
    let detail: Text

    /// The symbol beside the words.
    var body: some View {
        // The symbol is in the middle of both lines.
        HStack(spacing: 16) {
            // Large and in the accent color.
            Image(systemName: systemImage)
                // As in Apple's own welcome windows.
                .font(.title)
                // The user's color.
                .foregroundStyle(.tint)
                // Lined up with the others.
                .frame(width: 40)
                // The words say it all.
                .accessibilityHidden(true)
            // The words.
            VStack(alignment: .leading, spacing: 2) {
                // Strong.
                title.font(.headline)
                // Quiet.
                detail.foregroundStyle(.secondary)
                    // As many lines as it needs.
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Read as one.
        .accessibilityElement(children: .combine)
    }
}
