// AppKit opens files and pages, and copies answers.
import AppKit
// Calculator works out sums.
import Calculator
// NotchKit provides the Feature protocol and context.
import NotchKit
// QuickSearch knows the search engines.
import QuickSearch
// Translate knows the languages.
import Translate

/// What the palette needs from the outside world.
struct PaletteEnvironment {
    /// Finds files.
    var files: any FileSearching
    /// The day's exchange rates.
    var rates: ExchangeRateStore
    /// Opens a page or file.
    var open: @MainActor (URL) -> Void
    /// Copies an answer.
    var copy: @MainActor (String) -> Void
    /// How long to wait after a key before searching files.
    var fileDelay: Duration
    /// The current time.
    var now: @MainActor () -> Date

    /// The real world.
    @MainActor static var live: PaletteEnvironment {
        // Spotlight, the network, the workspace and the clipboard.
        PaletteEnvironment(
            files: SpotlightSearch(),
            rates: ExchangeRateStore(
                fetcher: URLSessionFetcher(), file: FeatureDataFile(feature: PaletteFeature.id, name: "rates.json")),
            open: { NSWorkspace.shared.open($0) },
            copy: { text in
                // Replaces what's there.
                NSPasteboard.general.clearContents()
                // As text.
                NSPasteboard.general.setString(text, forType: .string)
            }, fileDelay: .milliseconds(140), now: { Date() })
    }
}

/// The command palette: everything the app can do, apps, files, saved things, sums, conversions,
/// web searches and translations from one field (INP-02, INP-03, INP-04).
///
/// Nothing is loaded until the palette opens, and everything is dropped when it closes.
@MainActor
final class PaletteFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "palette"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Command Palette", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Find actions, apps and files, do sums, convert, search and translate from one field.",
            bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "palette"
    /// ⌃⌥K opens the palette from anywhere.
    static let openShortcut = FeatureShortcut(id, "open", initial: ShortcutKeys(40, [.control, .option]))
    /// The most commands shown.
    static let commandLimit = 8
    /// The most files shown.
    static let fileLimit = 5

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: PaletteEnvironment
    /// What the tab shows.
    let model = PaletteModel()
    /// Every command by ID, while the palette is open.
    private var commands: [String: IslandCommand] = [:]
    /// Their names, ready to search.
    private var index: PaletteIndex?
    /// Lists the commands when the palette opens.
    private(set) var loading: Task<Void, Never>?
    /// Answers the query as it stands.
    private(set) var searching: Task<Void, Never>?
    /// Looks for files and rates, which arrive later.
    private(set) var gathering: Task<Void, Never>?
    /// The rows for the query so far.
    private var found = Found()

    /// The parts the rows are made of.
    private struct Found {
        /// A sum or conversion.
        var answer: [PaletteRow] = []
        /// Commands.
        var commands: [PaletteRow] = []
        /// Files.
        var files: [PaletteRow] = []
        /// A search or translation the user asked for by keyword, shown first.
        var asked: [PaletteRow] = []
        /// What can be done with any text, shown last.
        var fallbacks: [PaletteRow] = []

        /// Everything, in order.
        var rows: [PaletteRow] { answer + asked + commands + files + fallbacks }
    }

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // Real everything.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: PaletteEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
    }

    /// Adds the tab and its keys.
    func start() async throws {
        // Typing.
        model.changed = { [weak self] in self?.search() }
        // Opening and closing.
        model.visibilityChanged = { [weak self] visible in self?.visibilityChanged(visible) }
        // Return.
        model.submit = { [weak self] in self?.submit() }
        // A click.
        model.run = { [weak self] row in self?.run(row) }
        // Escape.
        model.cancel = { [weak self] in self?.cancel() }
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Command Palette", bundle: .texts), systemImage: "command",
                order: 35, preferredHeight: 290
            ) { [model] in PaletteTabView(model: model) })
        // ⌘K while the island is open.
        context.onPaletteKey { [weak self] in self?.toggle() }
        // ⌃⌥K anywhere.
        context.onShortcut(Self.openShortcut) { [weak self] in self?.toggle() }
        // Noted.
        context.logger.info("palette started")
    }

    /// Removes the tab and forgets everything loaded.
    func stop() async {
        // Nothing more arrives.
        forget()
        // The tab and keys.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("palette stopped")
    }

    // MARK: Opening and closing

    /// Opens the palette, or closes it when it's already there.
    private func toggle() {
        // There.
        if model.isVisible {
            // Away.
            context.closeIsland()
        } else {
            // With the keyboard.
            context.openTab(Self.tabID, takesTyping: true)
        }
    }

    /// Loads the commands when the tab appears, and drops them when it goes.
    /// - Parameter visible: Whether it's on screen.
    func visibilityChanged(_ visible: Bool) {
        // Kept.
        model.isVisible = visible
        // Gone.
        guard visible else { return forget() }
        // Listed once per opening.
        loading = Task { [weak self, context] in
            // Every feature's, the app's own and installed apps.
            let commands = await context.commands.commands()
            // Closed in the meantime.
            guard !Task.isCancelled else { return }
            // Ready.
            self?.take(commands)
        }
        // Until then, what can be answered without them.
        search()
    }

    /// Prepares the commands for searching.
    /// - Parameter list: Every command.
    private func take(_ list: [IslandCommand]) {
        // Not the palette itself.
        let list = list.filter { $0.id != "tab.\(Self.tabID)" }
        // By ID.
        commands = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Searchable, with what was run before.
        index = PaletteIndex(list, uses: history, at: environment.now())
        // Again with them.
        search()
    }

    /// Drops everything loaded.
    private func forget() {
        // No more listing.
        loading?.cancel()
        // No more answers.
        searching?.cancel()
        // No more files.
        gathering?.cancel()
        // The commands.
        commands = [:]
        // Their names.
        index = nil
        // The rows.
        found = Found()
        // Empty for next time.
        model.translating = nil
        // No rows.
        model.show([], resets: true)
        // Nothing typed, without searching again.
        if !model.query.isEmpty {
            // Off for a moment.
            let changed = model.changed
            // Nobody listens.
            model.changed = {}
            // Empty.
            model.query = ""
            // Listening again.
            model.changed = changed
        }
    }

    // MARK: Searching

    /// Answers the query as it stands: at once what's known, later files and rates.
    func search() {
        // The last one doesn't matter any more.
        searching?.cancel()
        // Neither do its files.
        gathering?.cancel()
        // Typing goes back to the rows.
        model.translating = nil
        // As typed, without spaces around it.
        let query = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Names are searched off the main thread.
        searching = Task { [weak self, index] in
            // Nothing typed: what was used before.
            let ids =
                query.isEmpty
                ? index?.favorites(limit: Self.commandLimit) ?? []
                : await index?.search(query, limit: Self.commandLimit) ?? []
            // Another key was pressed.
            guard !Task.isCancelled else { return }
            // Shown.
            self?.show(ids, for: query)
        }
    }

    /// Shows what's known at once and starts looking for the rest.
    /// - Parameters:
    ///   - ids: The matching commands.
    ///   - query: What was typed.
    private func show(_ ids: [String], for query: String) {
        // Built from parts.
        var parts = Found()
        // The commands.
        parts.commands = ids.compactMap { commands[$0] }.map(row(for:))
        // A sum.
        if let sum = CalculatorAnswer(query, settings: context.settings) {
            // First.
            parts.answer = [answerRow(sum, for: query)]
        }
        // "90 f to c".
        let conversion = ConversionRequest(query)
        // Units are known at once.
        if let conversion, let result = UnitConversion.convert(conversion) {
            // First.
            parts.answer = [answerRow(CalculatorAnswer(result.value, places: 4), unit: result.symbol, for: query)]
        }
        // What can be done with the text itself.
        addTextRows(for: query, to: &parts)
        // Shown, choosing the first.
        found = parts
        // On screen.
        model.show(parts.rows, resets: true)
        // The rest arrives later.
        gather(for: query, conversion: parts.answer.isEmpty ? conversion : nil)
    }

    /// Adds searching the web and translating.
    /// - Parameters:
    ///   - query: What was typed.
    ///   - parts: Where the rows go.
    private func addTextRows(for query: String, to parts: inout Found) {
        // Something typed.
        guard !query.isEmpty else { return }
        // "translate … to French".
        if TextTranslation.isAvailable {
            // Asked for by name.
            if let asked = TranslationQuery(query) {
                // First.
                parts.asked.append(
                    translationRow(TextTranslation(asked.text, into: asked.target, settings: context.settings)))
            } else if query.count > 2, parts.answer.isEmpty {
                // Any text can be.
                parts.fallbacks.append(translationRow(TextTranslation(query, settings: context.settings)))
            }
        }
        // "yt cats", or any text with the usual engine.
        if let search = WebSearch(query, settings: context.settings) {
            // The row.
            let row = PaletteRow(
                id: "palette.web", title: String(localized: "Search \(search.engine)", bundle: .texts),
                subtitle: search.query, systemImage: "magnifyingglass"
            ) { [environment] in environment.open(search.url) }
            // First when asked for, last otherwise.
            if search.usedKeyword { parts.asked.append(row) } else { parts.fallbacks.insert(row, at: 0) }
        }
    }

    /// Looks for files and exchange rates, and adds them as they arrive.
    /// - Parameters:
    ///   - query: What was typed.
    ///   - conversion: A conversion that may be between currencies.
    private func gather(for query: String, conversion: ConversionRequest?) {
        // Both are currencies.
        let currencies = conversion.flatMap { request -> (ConversionRequest, String, String)? in
            // Known codes.
            guard context.settings[PaletteSettings.convertsCurrency], let from = CurrencyNames.code(for: request.from),
                let to = CurrencyNames.code(for: request.to)
            else { return nil }
            // Ready to convert.
            return (request, from, to)
        }
        // Two letters match half the disk.
        let wantsFiles = query.count > 2 && context.settings[PaletteSettings.searchesFiles]
        // Nothing more to come.
        guard currencies != nil || wantsFiles else { return }
        // Later.
        gathering = Task { [weak self, environment] in
            // Let the typing settle.
            try? await Task.sleep(for: environment.fileDelay)
            // Another key was pressed.
            guard !Task.isCancelled else { return }
            // Money.
            if let (request, from, to) = currencies, let rates = await environment.rates.current(),
                let value = rates.convert(request.amount, from: from, to: to), !Task.isCancelled
            {
                // First.
                self?.add(value, currency: to, date: rates.date, for: query)
            }
            // No files wanted.
            guard wantsFiles, !Task.isCancelled else { return }
            // By name.
            let files = await environment.files.files(named: query, limit: Self.fileLimit)
            // Another key was pressed.
            guard !Task.isCancelled else { return }
            // After the commands.
            self?.add(files)
        }
    }

    /// Adds a converted amount of money.
    /// - Parameters:
    ///   - value: The amount.
    ///   - currency: Its currency's code.
    ///   - date: The rates' day.
    ///   - query: What was typed.
    private func add(_ value: Double, currency: String, date: String, for query: String) {
        // Whole cents, with the currency's own sign.
        let display = value.formatted(.currency(code: currency))
        // For pasting.
        let plain = CalculatorAnswer(value, places: 2).plain
        // First, choosing it unless the user already moved.
        let untouched = model.selection == model.rows.first?.id
        // The row.
        found.answer = [
            PaletteRow(
                id: "palette.answer", title: display,
                subtitle: String(localized: "\(query) · ECB rate of \(date)", bundle: .texts), systemImage: "banknote",
                hint: String(localized: "Copy", bundle: .texts)
            ) { [environment] in environment.copy(plain) }
        ]
        // Shown.
        model.show(found.rows, resets: untouched)
    }

    /// Adds the files found.
    /// - Parameter files: The files.
    private func add(_ files: [FoundFile]) {
        // After the commands.
        found.files = files.map { file in
            // Opens in its app.
            PaletteRow(
                id: "file.\(file.path)", title: file.name, subtitle: file.folder, systemImage: "doc",
                iconPath: file.path
            ) { [environment] in environment.open(URL(fileURLWithPath: file.path)) }
        }
        // The choice stays where it is.
        model.show(found.rows, resets: false)
    }

    // MARK: Rows

    /// A command's row.
    /// - Parameter command: The command.
    private func row(for command: IslandCommand) -> PaletteRow {
        // As the command describes itself.
        PaletteRow(
            id: command.id, title: command.title, subtitle: command.subtitle, systemImage: command.systemImage,
            iconPath: command.iconPath, after: command.section == .tabs ? .stays : .closes, isCommand: true,
            perform: command.perform)
    }

    /// A sum's or conversion's row; Return copies it.
    /// - Parameters:
    ///   - answer: The result.
    ///   - unit: Its unit, or empty.
    ///   - query: What was typed.
    private func answerRow(_ answer: CalculatorAnswer, unit: String = "", for query: String) -> PaletteRow {
        // The result, big; the sum under it.
        PaletteRow(
            id: "palette.answer", title: unit.isEmpty ? answer.display : "\(answer.display) \(unit)", subtitle: query,
            systemImage: unit.isEmpty ? "equal" : "arrow.left.arrow.right",
            hint: String(localized: "Copy", bundle: .texts)
        ) { [environment] in environment.copy(answer.plain) }
    }

    /// A translation's row; Return shows it in the palette.
    /// - Parameter request: What to translate.
    private func translationRow(_ request: TextTranslation) -> PaletteRow {
        // Into which language, when it isn't the usual one.
        let title =
            request.targetName.map { String(localized: "Translate to \($0)", bundle: .texts) }
            ?? String(localized: "Translate", bundle: .texts)
        // The row.
        return PaletteRow(
            id: "palette.translate", title: title, subtitle: request.text, systemImage: "character.bubble",
            after: .stays
        ) { [model] in model.translating = .running(request) }
    }

    // MARK: Running

    /// Return: copies a finished translation, or runs the chosen row once the query is answered.
    func submit() {
        // A translation is showing.
        if let translating = model.translating {
            // Done: copy it.
            guard case .done(_, let text) = translating else { return }
            // On the clipboard.
            environment.copy(text)
            // Out of the way.
            return context.closeIsland()
        }
        // Return may come before the last key's answer.
        context.resources.task { [weak self, searching] in
            // The answer.
            await searching?.value
            // The chosen row.
            guard let self, let row = model.rows.first(where: { $0.id == self.model.selection }) else { return }
            // Run.
            run(row)
        }
    }

    /// Runs a row.
    /// - Parameter row: The row.
    func run(_ row: PaletteRow) {
        // Remembered, unless turned off.
        if row.isCommand, context.settings[PaletteSettings.remembers] {
            // First next time.
            context.settings[PaletteSettings.history] = StoredList.encode(
                PaletteHistory.adding(row.id, to: history, at: environment.now()))
        }
        // Out of the way first, so the app behind is the one acted on.
        if row.after == .closes { context.closeIsland() }
        // Run.
        row.perform()
    }

    /// Escape: back from a translation, then an empty field, then closed.
    private func cancel() {
        // A translation.
        if model.translating != nil {
            // Back to the rows.
            model.translating = nil
        } else if !model.query.isEmpty {
            // Start over.
            model.query = ""
        } else {
            // Nothing to undo.
            context.closeIsland()
        }
    }

    /// What was run before.
    private var history: [PaletteUse] {
        // Newest first.
        StoredList.decode(PaletteUse.self, from: context.settings[PaletteSettings.history]) ?? []
    }
}
