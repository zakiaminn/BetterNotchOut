// Foundation provides Date.
import Foundation
// NotchKit provides the Feature protocol, Home cards and HTTPFetching.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the card's view.
import SwiftUI

/// The weather where the user chose (CAL-11): conditions, highs and lows, five days ahead, sunrise
/// and sunset, and air quality, from Open-Meteo, on a Home card over a sky that matches. Off by
/// default.
///
/// Nothing leaves the Mac until the feature is on and a city is picked, and then only while the
/// card is on screen with data older than 30 minutes: there is no background timer.
@MainActor
final class WeatherFeature: Feature {
    /// Stable key; also names its on/off setting `feature.weather.enabled`.
    static let id: FeatureID = "weather"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Weather", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Conditions, forecast and air quality for a city you choose, on a Home card.", bundle: .texts)
    }

    /// The Home card's ID.
    static let cardID = "weather.card"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the card shows.
    let model = WeatherModel()
    /// Talks to Open-Meteo.
    private let client: OpenMeteoClient
    /// The request under way, if any.
    private var fetchToken: ResourceLedger.Token?
    /// How many copies of the card are on screen (one per display showing Home).
    private var visibleCards = 0

    /// Creates the feature with the real network.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The ephemeral session.
        self.init(context: context, fetcher: URLSessionFetcher())
    }

    /// Creates the feature with a chosen fetcher; tests pass recorded fixtures.
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - fetcher: Sends the requests.
    init(context: FeatureContext, fetcher: any HTTPFetching) {
        // Keep the context.
        self.context = context
        // The client over the fetcher.
        self.client = OpenMeteoClient(fetcher: fetcher)
    }

    /// Adds the card and watches the place setting. Sends nothing.
    func start() async throws {
        // Fresh state for each start.
        model.reset()
        // Nobody is looking yet.
        visibleCards = 0
        // The model and settings, captured by the card.
        let model = model
        // Typed preferences.
        let settings = context.settings
        // The card, on Home by default once the feature is on; removed automatically on stop.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "Weather", bundle: .texts), systemImage: "cloud.sun",
                order: 20, showsByDefault: true, defaultSpan: .wide, minimumSpan: .small,
                maximumSpan: HomeCardSpan(columns: 4, rows: 3)
            ) { [weak self] span in
                // The content for the card's size.
                WeatherCardView(model: model, settings: settings, span: span) { isVisible in
                    // Count it on and off screen.
                    self?.cardVisibilityChanged(isVisible)
                }
            })
        // A new place: forget the old weather and fetch again if the card is showing.
        context.onSettingChange(WeatherSettings.place) { [weak self] _ in
            // Start over.
            self?.placeChanged()
        }
        // Note the start.
        context.logger.info("weather started")
        // The lock screen and the desktop widgets can show the weather. A widget counts as a card: the
        // report is fetched while somebody looks, and again when it gets old.
        context.offerGlance(
            \.weather,
            GlanceSource(
                read: { [settings] in
                    // The place and the unit from the settings.
                    model.glance(
                        place: WeatherPlace.decode(settings[WeatherSettings.place]),
                        unit: settings[WeatherSettings.unit].resolved())
                },
                onVisibility: { [weak self] in self?.cardVisibilityChanged($0) },
                refresh: { [weak self] in self?.refreshIfNeeded() }))
    }

    /// Removes the card and cancels any request.
    func stop() async {
        // The card, the observer and the request.
        context.resources.releaseAll()
        // The request went with them.
        fetchToken = nil
        // Nobody is looking.
        visibleCards = 0
        // Not loading any more.
        model.isLoading = false
        // Note the stop.
        context.logger.info("weather stopped")
    }

    /// A copy of the card came on screen or went away.
    /// - Parameter isVisible: True when it appeared.
    func cardVisibilityChanged(_ isVisible: Bool) {
        // Count copies, never below zero.
        visibleCards = max(0, visibleCards + (isVisible ? 1 : -1))
        // Coming on screen may need fresh data.
        if isVisible { refreshIfNeeded() }
    }

    /// The saved place, if any.
    private var place: WeatherPlace? {
        // Decode the setting.
        WeatherPlace.decode(context.settings[WeatherSettings.place])
    }

    /// Forgets the old place's weather and fetches the new one's if the card is showing.
    private func placeChanged() {
        // Drop a request for the old place.
        cancelFetch()
        // Nothing shown for the new place yet.
        model.reset()
        // Fetch if someone is looking.
        refreshIfNeeded()
    }

    /// Fetches when the refresh policy says so.
    /// - Parameter now: The moment to judge at.
    func refreshIfNeeded(now: Date = Date()) {
        // The place to ask about.
        let place = place
        // Ask the policy.
        let go = WeatherRefreshPolicy.shouldFetch(
            hasPlace: place != nil, isVisible: visibleCards > 0, isLoading: fetchToken != nil,
            fetched: model.report?.fetched, attempted: model.attempted, now: now)
        // Not now.
        guard go, let place else { return }
        // Remember the try.
        model.attempted = now
        // Show the spinner when there's nothing yet.
        model.isLoading = true
        // The client, captured by the task.
        let client = client
        // A task owned by the ledger, cancelled on stop.
        fetchToken = context.resources.task { [weak self] in
            // The outcome.
            let result: Result<WeatherReport, any Error>
            // Ask Open-Meteo.
            do {
                // The forecast and air quality.
                result = .success(try await client.report(for: place, now: Date()))
            } catch {
                // Kept to log it.
                result = .failure(error)
            }
            // Stopped or replaced meanwhile.
            guard !Task.isCancelled else { return }
            // Show it.
            self?.finished(result, for: place)
        }
    }

    /// Stores a finished request's outcome, if it's still for the saved place.
    /// - Parameters:
    ///   - result: The report or the error.
    ///   - requested: The place it was for.
    private func finished(_ result: Result<WeatherReport, any Error>, for requested: WeatherPlace) {
        // The task is ending; its entry leaves the ledger by itself.
        fetchToken = nil
        // Not loading any more.
        model.isLoading = false
        // The user picked another place meanwhile: ignore it.
        guard requested == place else { return }
        // Show it or note the failure.
        switch result {
        case .success(let report):
            // The new weather.
            model.report = report
            // No error to show.
            model.failed = false
        case .failure(let error):
            // Keep any older report; flag the failure.
            model.failed = true
            // Logged privately: a network error's text can carry the URL, and with it the coordinates.
            context.logger.error("weather request failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Cancels the request under way, if any.
    private func cancelFetch() {
        // Releasing cancels the task.
        if let fetchToken { context.resources.release(fetchToken) }
        // Forget it.
        fetchToken = nil
    }
}

/// What the Weather card shows.
@MainActor
@Observable
final class WeatherModel {
    /// The latest report, if any.
    var report: WeatherReport?
    /// Whether a request is under way.
    var isLoading = false
    /// Whether the last request failed.
    var failed = false
    /// When the last request started.
    var attempted: Date?

    /// Forgets everything, as for a new place.
    func reset() {
        // No report.
        report = nil
        // Not loading.
        isLoading = false
        // No failure.
        failed = false
        // No tries.
        attempted = nil
    }
}
