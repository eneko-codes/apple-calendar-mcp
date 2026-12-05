import Foundation

/// Parsing of the three ISO 8601 forms this server accepts.
///
/// Deliberately strict. A lenient parser that guesses at `10/08/2026` will one day read
/// it as 8 October for a caller who meant 10 August, and a calendar server that silently
/// moves an appointment by two months is worse than one that refuses the input.
public enum DateParsing {

    public static let acceptedForms = """
        - 2026-08-12T09:00:00+02:00   with an offset (or Z)
        - 2026-08-12T09:00            local time of this Mac
        - 2026-08-12                  local midnight starting that day
        """

    public static func parse(_ raw: String, argument: String, calendar: Calendar) throws -> Date {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if let components = dayComponents(text) {
            guard let day = calendar.date(from: components),
                exists(components, [.year, .month, .day], as: day, in: calendar)
            else { throw ToolError.nonexistentDate(argument: argument, value: text) }
            return calendar.startOfDay(for: day)
        }

        if let components = localComponents(text) {
            guard let moment = calendar.date(from: components),
                exists(components, [.year, .month, .day, .hour, .minute, .second], as: moment, in: calendar)
            else { throw ToolError.nonexistentDate(argument: argument, value: text) }
            return moment
        }

        // Only reached for a string carrying its own offset or Z suffix, where the
        // machine's time zone is irrelevant.
        let optionSets: [ISO8601DateFormatter.Options] = [
            [.withInternetDateTime],
            [.withInternetDateTime, .withFractionalSeconds],
        ]
        for options in optionSets {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let moment = formatter.date(from: text) {
                // The day is checked apart from the formatter, which is not documented to
                // refuse a day its month does not have.
                guard let day = dayComponents(String(text.prefix(10))), dayExists(day) else {
                    throw ToolError.nonexistentDate(argument: argument, value: text)
                }
                return moment
            }
        }

        throw ToolError.badDate(argument: argument, value: text)
    }

    /// Whether `date` is what `components` asked for. `Calendar.date(from:)` does not refuse
    /// 30 February or a local time the clocks skip: it rolls forward to a moment that does
    /// exist, and an appointment would move without a word.
    private static func exists(
        _ components: DateComponents, _ fields: Set<Calendar.Component>, as date: Date,
        in calendar: Calendar
    ) -> Bool {
        let actual = calendar.dateComponents(fields, from: date)
        return fields.allSatisfy { actual.value(for: $0) == (components.value(for: $0) ?? 0) }
    }

    /// Whether the proleptic Gregorian calendar has this day at all, in any time zone.
    private static func dayExists(_ components: DateComponents) -> Bool {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(secondsFromGMT: 0) ?? gregorian.timeZone
        guard let day = gregorian.date(from: components) else { return false }
        return exists(components, [.year, .month, .day], as: day, in: gregorian)
    }

    /// Whether `text` is a plain day, `2026-08-12`, rather than a moment.
    public static func isDay(_ text: String) -> Bool {
        dayComponents(text.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
    }

    /// `YYYY-MM-DD` and nothing else.
    private static func dayComponents(_ text: String) -> DateComponents? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
            let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
            (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        return DateComponents(year: year, month: month, day: day)
    }

    /// `YYYY-MM-DDTHH:MM` or `YYYY-MM-DDTHH:MM:SS`, with no offset suffix.
    private static func localComponents(_ text: String) -> DateComponents? {
        let halves = text.split(separator: "T", omittingEmptySubsequences: false)
        guard halves.count == 2, var day = dayComponents(String(halves[0])) else { return nil }

        let time = halves[1]
        // A trailing Z or offset means the string is absolute; that is the ISO path.
        guard !time.contains("Z"), !time.contains("+"), time.filter({ $0 == "-" }).isEmpty
        else { return nil }

        let pieces = time.split(separator: ":")
        guard (2...3).contains(pieces.count), pieces.allSatisfy({ $0.count == 2 }),
            let hour = Int(pieces[0]), let minute = Int(pieces[1]),
            (0...23).contains(hour), (0...59).contains(minute)
        else { return nil }
        let second = pieces.count == 3 ? Int(pieces[2]) : 0
        guard let second, (0...59).contains(second) else { return nil }

        day.hour = hour
        day.minute = minute
        day.second = second
        return day
    }
}
