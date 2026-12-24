// CoreGraphics provides rectangles.
import CoreGraphics
// Foundation provides dates.
import Foundation

/// Where widgets go. All rectangles are measured from the top left corner of a display.
enum DesktopWidgetsLayout {
    /// How far widgets stay away from the edges.
    static let margin: CGFloat = 20
    /// How close an edge has to come to another to jump to it.
    static let reach: CGFloat = 14

    /// The first free place for a new widget: down the left side, then the next column.
    /// - Parameters:
    ///   - size: The widget's size.
    ///   - taken: The widgets that are there.
    ///   - area: The part of the display without the menu bar and the Dock.
    static func freePlace(for size: CGSize, among taken: [CGRect], in area: CGRect) -> CGPoint {
        // From cell to cell.
        let step = DesktopWidgetSize.cell + DesktopWidgetSize.gap
        // Every column that fits.
        for x in stride(
            from: area.minX + margin, through: max(area.minX + margin, area.maxX - margin - size.width), by: step)
        {
            // Every row that fits.
            for y in stride(
                from: area.minY + margin, through: max(area.minY + margin, area.maxY - margin - size.height), by: step)
            {
                // Here.
                let place = CGRect(origin: CGPoint(x: x, y: y), size: size)
                // Nobody's there.
                if !taken.contains(where: { $0.intersects(place) }) { return place.origin }
            }
        }
        // The desktop is full: a little further with each one, so none hides another completely.
        let shift = CGFloat(taken.count % 8) * 24
        // Inside.
        return clamp(
            CGRect(origin: CGPoint(x: area.minX + margin + shift, y: area.minY + margin + shift), size: size), to: area
        ).origin
    }

    /// Lets a widget that was moved jump to the edges close to it, so widgets line up without effort.
    /// - Parameters:
    ///   - frame: Where it was put.
    ///   - others: The other widgets on that display.
    ///   - area: The part of the display without the menu bar and the Dock.
    static func snap(_ frame: CGRect, to others: [CGRect], in area: CGRect) -> CGPoint {
        // The gap between two.
        let gap = DesktopWidgetSize.gap
        // The edges of the desktop.
        var lefts = [area.minX + margin, area.maxX - margin - frame.width]
        // Up and down.
        var tops = [area.minY + margin, area.maxY - margin - frame.height]
        // The edges of the others.
        for other in others {
            // Only those next to it, so nothing jumps to a widget far away.
            let near = other.insetBy(dx: -(gap + reach), dy: -(gap + reach)).intersects(frame)
            // Same left edge, same right edge, or side by side.
            if near {
                // Four places.
                lefts += [other.minX, other.maxX - frame.width, other.maxX + gap, other.minX - gap - frame.width]
                // And four.
                tops += [other.minY, other.maxY - frame.height, other.maxY + gap, other.minY - gap - frame.height]
            }
        }
        // The closest one, if it's close enough.
        func closest(_ value: CGFloat, _ choices: [CGFloat]) -> CGFloat {
            // By distance.
            guard let best = choices.min(by: { abs($0 - value) < abs($1 - value) }), abs(best - value) <= reach else {
                // None.
                return value
            }
            // There.
            return best
        }
        // Both ways.
        let origin = CGPoint(x: closest(frame.minX, lefts), y: closest(frame.minY, tops))
        // Never outside.
        return clamp(CGRect(origin: origin, size: frame.size), to: area).origin
    }

    /// Keeps a widget inside the desktop, as after a change of resolution.
    /// - Parameters:
    ///   - frame: Where it would be.
    ///   - area: The part of the display without the menu bar and the Dock.
    static func clamp(_ frame: CGRect, to area: CGRect) -> CGRect {
        // The top left corner wins if it doesn't fit at all.
        CGRect(
            x: max(area.minX, min(frame.minX, area.maxX - frame.width)),
            y: max(area.minY, min(frame.minY, area.maxY - frame.height)), width: frame.width, height: frame.height)
    }

    /// Turns a rectangle around: AppKit measures from the bottom of the main display, this file from the top
    /// left corner of the widget's own.
    /// - Parameters:
    ///   - frame: The rectangle.
    ///   - screen: The display's frame.
    static func flip(_ frame: CGRect, in screen: CGRect) -> CGRect {
        // Both directions are the same calculation, except for where the display is.
        CGRect(x: frame.minX, y: screen.height - frame.maxY, width: frame.width, height: frame.height)
    }

    /// From AppKit's rectangle to ours.
    static func local(_ frame: CGRect, on screen: CGRect) -> CGRect {
        // Moved to the display's corner, then turned around.
        flip(frame.offsetBy(dx: -screen.minX, dy: -screen.minY), in: screen)
    }

    /// From our rectangle to AppKit's.
    static func global(_ frame: CGRect, on screen: CGRect) -> CGRect {
        // Turned around, then moved to where the display is.
        flip(frame, in: screen).offsetBy(dx: screen.minX, dy: screen.minY)
    }
}

/// The part of the day or the night that's over.
struct SunArc: Equatable {
    /// Whether the sun is up.
    let isDay: Bool
    /// When this part began.
    let start: Date
    /// When it ends.
    let end: Date

    /// Finds the part of the day that a moment is in.
    /// - Parameters:
    ///   - rises: The sunrises that are known.
    ///   - sets: The sunsets that are known.
    ///   - now: The moment.
    init?(rises: [Date], sets: [Date], now: Date) {
        // Both kinds in order.
        let events = (rises.map { ($0, true) } + sets.map { ($0, false) }).sorted { $0.0 < $1.0 }
        // The next one has to be known.
        guard let next = events.first(where: { $0.0 > now }) else { return nil }
        // The sun is up if it sets next.
        isDay = !next.1
        // Until then.
        end = next.0
        // The one before may be missing in the early morning: then half a day is close enough.
        start = events.last { $0.0 <= now && $0.1 == !next.1 }?.0 ?? next.0.addingTimeInterval(-43_200)
    }

    /// How much of it is over, from 0 to 1.
    /// - Parameter now: The moment.
    func progress(_ now: Date) -> Double {
        // Safe for any input.
        min(max(now.timeIntervalSince(start) / max(end.timeIntervalSince(start), 1), 0), 1)
    }
}

/// The days of a month in weeks, the way a calendar on the wall shows them.
struct MonthGrid: Equatable {
    /// The names of the days, starting with the first day of the week.
    let weekdays: [String]
    /// The days in rows of seven; nil for places before the first and after the last.
    let weeks: [[Int?]]
    /// Today.
    let today: Int

    /// Lays out the month of a date.
    /// - Parameters:
    ///   - date: Any moment in the month.
    ///   - calendar: The user's calendar.
    init(date: Date, calendar: Calendar) {
        // Today's number.
        today = calendar.component(.day, from: date)
        // The first of the month.
        let first = calendar.dateInterval(of: .month, for: date)?.start ?? date
        // How many places are empty before it.
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        // How many days there are.
        let count = calendar.range(of: .day, in: .month, for: date)?.count ?? 30
        // All places.
        var places = [Int?](repeating: nil, count: lead) + (1...count).map { Optional($0) }
        // Full rows.
        while places.count % 7 != 0 { places.append(nil) }
        // Row by row.
        weeks = stride(from: 0, to: places.count, by: 7).map { Array(places[$0..<$0 + 7]) }
        // One letter each, turned so the first day comes first.
        let names = calendar.veryShortStandaloneWeekdaySymbols
        // Where to begin.
        let shift = min(max(calendar.firstWeekday - 1, 0), max(names.count - 1, 0))
        // Around the corner.
        weekdays = Array(names[shift...] + names[..<shift])
    }
}
