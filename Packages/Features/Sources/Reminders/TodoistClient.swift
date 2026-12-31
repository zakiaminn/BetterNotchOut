// Foundation provides URLRequest, JSON coding and dates.
import Foundation
// NotchKit provides HTTPFetching.
import NotchKit

/// A Todoist task, as the API sends it (only the fields we use).
struct TodoistTask: Decodable, Equatable, Identifiable, Sendable {
    /// The task's ID.
    let id: String
    /// Its title.
    let content: String
    /// The project it's in.
    let projectId: String
    /// When it's due, or nil.
    let due: TodoistDue?
}

/// A Todoist due date. `date` is "2026-12-11" for a whole day, "2026-12-11T17:00:00" for a
/// floating local time, or "2026-12-11T16:00:00Z" (UTC) for a time fixed to a time zone.
struct TodoistDue: Decodable, Equatable, Sendable {
    /// The date, in one of the three forms above.
    let date: String
    /// The words the user typed in Todoist, like "every monday".
    let string: String?
    /// Whether it repeats.
    let isRecurring: Bool?

    /// The due moment and whether it has a time of day; nil when the text can't be read.
    /// - Parameter calendar: The calendar for whole-day and floating dates.
    func resolved(in calendar: Calendar) -> (date: Date, hasTime: Bool)? {
        // The digits of "yyyy-MM-dd" and, when present, "THH:mm:ss".
        let parts = date.split(whereSeparator: { "-T:.Z".contains($0) }).map { Int($0) }
        // At least a year, month and day, all numbers.
        guard parts.count >= 3, let year = parts[0], let month = parts[1], let day = parts[2] else { return nil }
        // A "T" means a time of day.
        let hasTime = date.contains("T")
        // The calendar to build the date in: UTC for "Z" times, the user's otherwise.
        var resolver = calendar
        // Fixed-zone times are sent in UTC.
        if date.hasSuffix("Z") { resolver.timeZone = TimeZone(identifier: "UTC") ?? .gmt }
        // The date's parts.
        var components = DateComponents(year: year, month: month, day: day)
        // And the time, when there is one.
        if hasTime, parts.count >= 6, let hour = parts[3], let minute = parts[4], let second = parts[5] {
            // Hour.
            components.hour = hour
            // Minute.
            components.minute = minute
            // Second.
            components.second = second
        }
        // Build the moment.
        guard let resolved = resolver.date(from: components) else { return nil }
        // Hand it back.
        return (resolved, hasTime)
    }
}

/// A Todoist project, as the API sends it (only the fields we use).
struct TodoistProject: Decodable, Equatable, Identifiable, Sendable {
    /// The project's ID.
    let id: String
    /// Its name.
    let name: String
    /// Whether it's the Inbox, where tasks go when no project is chosen.
    let inboxProject: Bool?
    /// Whether it's archived.
    let isArchived: Bool?
}

/// One page of a list answer.
struct TodoistPage<Item: Decodable & Sendable>: Decodable, Sendable {
    /// The items on this page.
    let results: [Item]
    /// The cursor for the next page, or nil on the last page.
    let nextCursor: String?
}

/// Why a Todoist request failed, in words the tab can show.
enum TodoistError: Error, Equatable, LocalizedError {
    /// Todoist turned the token down.
    case unauthorized
    /// A task ID contained characters that can't be part of a path.
    case badTaskID
    /// The request couldn't be built.
    case badRequest

    /// A short, user-facing description.
    var errorDescription: String? {
        // One line per case.
        switch self {
        // Wrong or revoked token.
        case .unauthorized:
            String(
                localized: "Todoist didn't accept the API token. Check it in Settings → Calendar & Time → Reminders.",
                bundle: .texts)
        // Odd ID.
        case .badTaskID: String(localized: "That Todoist task can't be changed from here.", bundle: .texts)
        // Shouldn't happen.
        case .badRequest: String(localized: "The Todoist request couldn't be made.", bundle: .texts)
        }
    }
}

/// Todoist's official API (v1, https://developer.todoist.com/api/v1/), with the user's personal
/// API token. Only used when the user picked Todoist and saved a token.
struct TodoistClient: Sendable {
    /// The API's host.
    static let host = "api.todoist.com"
    /// The path every endpoint starts with.
    static let basePath = "/api/v1"
    /// The filter for the list: today's and overdue tasks.
    static let dueFilter = "today | overdue"
    /// The most items per page the API allows.
    static let pageSize = 200
    /// The most pages read for one list, so a huge account can't keep the tab busy.
    static let maximumPages = 5

    /// Sends the requests; tests pass a `FixtureFetcher`.
    let fetcher: any HTTPFetching

    /// Today's and overdue tasks, soonest first.
    /// - Parameter token: The personal API token.
    func dueTasks(token: String) async throws -> [TodoistTask] {
        // Every page of the filter.
        try await pages(
            path: "/tasks/filter", query: [URLQueryItem(name: "query", value: Self.dueFilter)], token: token,
            of: TodoistTask.self)
    }

    /// The user's active projects.
    /// - Parameter token: The personal API token.
    func projects(token: String) async throws -> [TodoistProject] {
        // Every page, without archived projects.
        try await pages(path: "/projects", query: [], token: token, of: TodoistProject.self).filter {
            // Keep live projects.
            $0.isArchived != true
        }
    }

    /// Adds a task.
    /// - Parameters:
    ///   - draft: The title and optional due date.
    ///   - projectID: The project, or nil for the Inbox.
    ///   - token: The personal API token.
    ///   - calendar: The calendar for day-only due dates.
    /// - Returns: The new task.
    @discardableResult
    func addTask(
        _ draft: QuickAddDraft, projectID: String?, token: String, calendar: Calendar = .current
    ) async throws -> TodoistTask {
        // The request.
        var request = try makeRequest(path: "/tasks", query: [], token: token)
        // Creating is a POST.
        request.httpMethod = "POST"
        // With a JSON body.
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The body.
        request.httpBody = try JSONEncoder().encode(Self.newTaskBody(draft, projectID: projectID, calendar: calendar))
        // Send it and read the new task.
        return try await send(request, as: TodoistTask.self)
    }

    /// Completes a task.
    /// - Parameters:
    ///   - id: The task's ID.
    ///   - token: The personal API token.
    func closeTask(id: String, token: String) async throws {
        // IDs are letters, digits, dashes and underscores; anything else could change the path.
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            // Refuse.
            throw TodoistError.badTaskID
        }
        // The request.
        var request = try makeRequest(path: "/tasks/\(id)/close", query: [], token: token)
        // Closing is a POST with no body.
        request.httpMethod = "POST"
        // Send it; the answer is empty.
        _ = try await data(for: request)
    }

    /// The JSON body for a new task: the title, the project and the due date in the form Todoist
    /// expects (a day as `due_date`, a moment as `due_datetime` in UTC).
    /// - Parameters:
    ///   - draft: The title and optional due date.
    ///   - projectID: The project, or nil for the Inbox.
    ///   - calendar: The calendar for day-only due dates.
    static func newTaskBody(_ draft: QuickAddDraft, projectID: String?, calendar: Calendar) -> [String: String] {
        // The title is always sent.
        var body = ["content": draft.title]
        // The project, when one was chosen.
        if let projectID, !projectID.isEmpty { body["project_id"] = projectID }
        // The due date, when one was typed.
        if let due = draft.due {
            // Timed: an exact UTC moment.
            if draft.hasTime {
                // e.g. "2026-12-11T16:00:00Z".
                body["due_datetime"] = due.formatted(.iso8601)
            } else {
                // The day in the user's own calendar.
                let day = calendar.dateComponents([.year, .month, .day], from: due)
                // e.g. "2026-12-11".
                body["due_date"] = String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
            }
        }
        // Hand it back.
        return body
    }

    /// Reads every page of a list endpoint, up to `maximumPages`.
    /// - Parameters:
    ///   - path: The endpoint, after the base path.
    ///   - query: Its query items, besides the cursor and page size.
    ///   - token: The personal API token.
    ///   - type: The item type.
    private func pages<Item: Decodable & Sendable>(
        path: String, query: [URLQueryItem], token: String, of type: Item.Type
    ) async throws -> [Item] {
        // Items so far.
        var items: [Item] = []
        // The next page's cursor; nil for the first.
        var cursor: String?
        // One request per page.
        for _ in 0..<Self.maximumPages {
            // The page size, plus the cursor after the first page.
            var pageQuery = query + [URLQueryItem(name: "limit", value: String(Self.pageSize))]
            // Ask for the next page.
            if let cursor { pageQuery.append(URLQueryItem(name: "cursor", value: cursor)) }
            // The request.
            let request = try makeRequest(path: path, query: pageQuery, token: token)
            // Send it.
            let page = try await send(request, as: TodoistPage<Item>.self)
            // Keep its items.
            items += page.results
            // The last page ends the loop.
            guard let next = page.nextCursor, !next.isEmpty else { break }
            // Move on.
            cursor = next
        }
        // Everything read.
        return items
    }

    /// Builds an authorized request for an endpoint.
    /// - Parameters:
    ///   - path: The endpoint, after the base path.
    ///   - query: Its query items.
    ///   - token: The personal API token.
    private func makeRequest(path: String, query: [URLQueryItem], token: String) throws -> URLRequest {
        // Assemble the URL from parts, so the query is encoded properly.
        var components = URLComponents()
        // Always HTTPS.
        components.scheme = "https"
        // Todoist's API host.
        components.host = Self.host
        // The versioned path.
        components.path = Self.basePath + path
        // The query, if any.
        components.queryItems = query.isEmpty ? nil : query
        // A URL, or a failure that never happens with these parts.
        guard let url = components.url else { throw TodoistError.badRequest }
        // The request.
        var request = URLRequest(url: url)
        // The token as a bearer credential; never logged.
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        // Hand it back.
        return request
    }

    /// Sends a request and decodes its answer.
    /// - Parameters:
    ///   - request: The request.
    ///   - type: What to decode.
    private func send<Value: Decodable>(_ request: URLRequest, as type: Value.Type) async throws -> Value {
        // The body.
        let data = try await data(for: request)
        // snake_case fields become camelCase properties.
        let decoder = JSONDecoder()
        // Map the API's naming.
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // Decode, turning decoder errors into a readable message.
        do {
            // Decode.
            return try decoder.decode(type, from: data)
        } catch {
            // Wrap the decoder's message.
            throw HTTPError.unreadable(String(describing: error))
        }
    }

    /// Sends a request, turning a refused token into `TodoistError.unauthorized`.
    /// - Parameter request: The request.
    private func data(for request: URLRequest) async throws -> Data {
        // Send it.
        do {
            // Only success statuses pass.
            return try await fetcher.successfulData(for: request)
        } catch HTTPError.status(let code) where code == 401 || code == 403 {
            // Wrong or revoked token.
            throw TodoistError.unauthorized
        }
    }
}
