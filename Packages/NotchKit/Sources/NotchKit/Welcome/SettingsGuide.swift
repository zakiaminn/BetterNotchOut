// SwiftUI provides the views.
import SwiftUI

/// The settings guide: things people want, each with the way to its setting (APP-03).
@MainActor
struct SettingsGuide {
    /// One thing somebody wants.
    struct Goal: Identifiable {
        /// The page and the row, like "island#openOnHover".
        let place: String
        /// What they want, in their words.
        let title: String
        /// Other words for it, for the search.
        var keywords: [String] = []

        /// The place says which one it is.
        var id: String { place }
    }

    /// Goals with something in common.
    struct Group {
        /// The heading.
        let title: String
        /// The goals.
        let goals: [Goal]
    }

    /// Every goal. A test checks that each place exists.
    static var groups: [Group] {
        // In the order people meet them.
        [
            // The island itself.
            Group(
                title: String(localized: "Opening and closing", bundle: .texts),
                goals: [
                    Goal(
                        place: "island#openOnHover",
                        title: String(localized: "Open the island only when I click it", bundle: .texts)),
                    Goal(
                        place: "island#pointerExitCloseDelay",
                        title: String(localized: "Keep it open longer", bundle: .texts)),
                    Goal(
                        place: "shortcuts#toggleIsland",
                        title: String(localized: "Open it with other keys", bundle: .texts)),
                    Goal(
                        place: "tabs#defaultTab", title: String(localized: "Choose what it opens with", bundle: .texts)
                    ),
                    Goal(
                        place: "tabs#tabList", title: String(localized: "Change the order of the tabs", bundle: .texts)
                    ),
                ]),
            // How it looks.
            Group(
                title: String(localized: "Looks", bundle: .texts),
                goals: [
                    Goal(
                        place: "appearance#pillScale",
                        title: String(localized: "Make the island smaller or bigger", bundle: .texts)),
                    Goal(
                        place: "appearance#fillStyle",
                        title: String(localized: "Give it a color or make it see-through", bundle: .texts)),
                    Goal(
                        place: "appearance#clockEnabled",
                        title: String(localized: "Show the time beside the notch", bundle: .texts)),
                    Goal(
                        place: "appearance#textSize", title: String(localized: "Make the text bigger", bundle: .texts)),
                    Goal(
                        place: "appearance#motionStyle",
                        title: String(localized: "Calm the animations down", bundle: .texts)),
                ]),
            // When it's in the way.
            Group(
                title: String(localized: "Staying out of the way", bundle: .texts),
                goals: [
                    Goal(
                        place: "island#fullScreen", title: String(localized: "Hide it in full screen", bundle: .texts)),
                    Goal(place: "island#hiddenApps", title: String(localized: "Hide it in some apps", bundle: .texts)),
                    Goal(
                        place: "island#capturePrivacy",
                        title: String(localized: "Keep it out of screenshots and shared screens", bundle: .texts)),
                    Goal(
                        place: "island#displays",
                        title: String(localized: "Show it on some displays only", bundle: .texts)),
                    Goal(
                        place: "appearance#notificationsOnly",
                        title: String(localized: "See it only when there's news", bundle: .texts)),
                ]),
            // The tools.
            Group(
                title: String(localized: "Tools", bundle: .texts),
                goals: [
                    Goal(place: "features", title: String(localized: "Turn tools on or off", bundle: .texts)),
                    Goal(
                        place: "feature.huds#enabled",
                        title: String(localized: "See volume and brightness at the notch", bundle: .texts)),
                    Goal(
                        place: "feature.notifications#enabled",
                        title: String(localized: "See notifications at the notch", bundle: .texts)),
                    Goal(
                        place: "feature.windowSnapping#enabled",
                        title: String(localized: "Arrange windows with keys or by dragging", bundle: .texts)),
                    Goal(
                        place: "tabs#headerButtons",
                        title: String(localized: "Put my own buttons beside the notch", bundle: .texts)),
                ]),
            // Looking after it.
            Group(
                title: String(localized: "Looking after it", bundle: .texts),
                goals: [
                    Goal(
                        place: "permissions",
                        title: String(localized: "Find out why something doesn't work", bundle: .texts)),
                    Goal(
                        place: CorePageID.feedback, title: String(localized: "Report a problem", bundle: .texts)),
                    Goal(place: "backup", title: String(localized: "Take my settings to another Mac", bundle: .texts)),
                    Goal(place: "general#loginItem", title: String(localized: "Start it with my Mac", bundle: .texts)),
                    Goal(place: "backup#uninstall", title: String(localized: "Remove it completely", bundle: .texts)),
                ]),
        ]
    }

    /// The page.
    /// - Parameters:
    ///   - welcome: Shows the tour and What's New.
    ///   - actions: Opens the settings at a place.
    static func page(welcome: WelcomeController, actions: IslandActions) -> SettingsPage {
        // The heading of the first group.
        let start = String(localized: "Getting to know it", bundle: .texts)
        // The tour and the news.
        var rows = [
            // Once more.
            SettingsRow(
                id: "tour", title: String(localized: "Tour", bundle: .texts), section: start,
                keywords: ["welcome", "introduction", "tutorial", "help", "onboarding"]
            ) {
                // A row with a button.
                LabeledContent {
                    // Opens the window.
                    Button {
                        welcome.showTour()
                    } label: {
                        Text("Show", bundle: .texts)
                    }
                } label: {
                    // What it is.
                    Text("Tour", bundle: .texts)
                    // What's in it.
                    Text("How the island works, and a few choices to start with.", bundle: .texts)
                }
            },
            // This version.
            SettingsRow(
                id: "whatsNew", title: String(localized: "What’s New", bundle: .texts), section: start,
                keywords: ["changes", "changelog", "version", "update"]
            ) {
                // A row with a button.
                LabeledContent {
                    // Opens the window.
                    Button {
                        welcome.showWhatsNew()
                    } label: {
                        Text("Show", bundle: .texts)
                    }
                } label: {
                    // What it is.
                    Text("What’s New", bundle: .texts)
                    // Which version.
                    Text("What changed in BetterNotchOut \(AppVersion.short).", bundle: .texts)
                }
            },
        ]
        // Every goal.
        for group in groups {
            // In its group.
            rows += group.goals.map { goal in
                // Its row, found by its words.
                SettingsRow(id: goal.id, title: goal.title, section: group.title, keywords: goal.keywords) {
                    // Takes the user there.
                    GuideRow(goal: goal) { actions.openSettings(goal.place) }
                }
            }
        }
        // Before the other pages.
        return SettingsPage(
            id: CorePageID.guide, title: String(localized: "Guide", bundle: .texts), systemImage: "signpost.right",
            order: 1, rows: rows)
    }
}

/// A goal that takes the user to its setting.
private struct GuideRow: View {
    /// The goal.
    let goal: SettingsGuide.Goal
    /// Goes there from outside the settings window.
    let open: @MainActor () -> Void
    /// Goes there inside of it, so that Back leads to the guide again.
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?

    /// The words and an arrow; all of it can be clicked.
    var body: some View {
        // The whole row.
        Button {
            // In the window it's in.
            if let navigation { navigation.follow(goal.place) } else { open() }
        } label: {
            // The arrow is at the end.
            HStack {
                // What they want.
                Text(goal.title)
                // Between them.
                Spacer()
                // It leads somewhere.
                Image(systemName: "chevron.forward").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            // The gap too.
            .contentShape(.rect)
        }
        // Looks like a row, not like a button.
        .buttonStyle(.plain)
    }
}
