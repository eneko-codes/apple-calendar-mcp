import Foundation

/// Typed access to a `tools/call` argument bag.
///
/// A class, not a struct, so that reading a number can also record that it was moved into
/// its range without every reader having to be `mutating`. One instance serves one call and
/// never leaves it. The tool puts `notices` before the data.
///
/// For a property a write may empty, an absent key and an explicit `null` or `""` mean
/// different things: omitting `notes` leaves it alone, passing `notes: ""` empties it. The
/// empty string is there because Claude Desktop drops a schema property whose type is a
/// union such as `["string", "null"]`, so the schemas cannot offer `null` (see
/// `ToolCatalog.string`). Everywhere else `null` is the same as not given.
public final class Arguments {
    private let values: [String: Value]
    private let calendar: Calendar

    /// One sentence for each number that was moved into its range, in the order read.
    public private(set) var notices: [String] = []

    public init(_ values: [String: Value]?, calendar: Calendar) {
        self.values = values ?? [:]
        self.calendar = calendar
    }

    /// `nil` when the argument is absent or null.
    private func given(_ name: String) -> Value? {
        guard let raw = values[name], !raw.isNull else { return nil }
        return raw
    }

    private static func text(_ raw: Value, _ name: String) throws -> String {
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Scalars

    public func requiredString(_ name: String) throws -> String {
        guard let raw = given(name) else { throw ToolError.missingArgument(name) }
        let trimmed = try Self.text(raw, name)
        guard !trimmed.isEmpty else {
            throw ToolError.badArgument(name: name, reason: "it is empty")
        }
        return trimmed
    }

    public func optionalString(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        let trimmed = try Self.text(raw, name)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// `false` when the argument is absent or null.
    public func bool(_ name: String) throws -> Bool {
        guard let raw = given(name) else { return false }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name, reason: "true or false was expected")
        }
        return flag
    }

    /// A quantity: a size or a count. Outside its range it is moved to the nearest allowed
    /// value, and `notices` gains the sentence that says which value was used.
    public func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws -> Int {
        guard let raw = given(name) else { return fallback }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }

    /// The `limit` and `offset` of a listing, read the same way by every tool that pages.
    public func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int) {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: Configuration.offsetRange)
        )
    }

    /// The `character_offset` and `max_characters` of a window on one long text.
    public func window() throws -> (characterOffset: Int, maxCharacters: Int) {
        (
            try int("character_offset", default: 0, in: Configuration.offsetRange),
            try int(
                "max_characters", default: Configuration.defaultMaxCharacters,
                in: Configuration.maxCharactersRange)
        )
    }

    /// An array of text; `nil` when not given.
    public func stringArray(_ name: String) throws -> [String]? {
        guard let raw = given(name) else { return nil }
        guard let entries = raw.arrayValue, entries.allSatisfy({ $0.stringValue != nil }) else {
            throw ToolError.badArgument(name: name, reason: "an array of text was expected")
        }
        return entries.compactMap(\.stringValue)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// One of `names`, or `nil` when not given.
    public func optionalName(_ name: String, in names: [String]) throws -> String? {
        guard let text = try optionalString(name) else { return nil }
        return try Self.member(text, of: names, argument: name)
    }

    static func member(_ text: String, of names: [String], argument: String) throws -> String {
        guard names.contains(text) else {
            throw ToolError.badArgument(
                name: argument,
                reason: "\"\(ToolStandard.echo(text))\" is not one of \(names.joined(separator: ", "))")
        }
        return text
    }

    // MARK: Dates

    public func optionalDate(_ name: String) throws -> Date? {
        guard let raw = try optionalString(name) else { return nil }
        return try DateParsing.parse(raw, argument: name, calendar: calendar)
    }

    public func requiredDate(_ name: String) throws -> Date {
        try DateParsing.parse(try requiredString(name), argument: name, calendar: calendar)
    }

    /// The event an id names: `eventIdentifier`, and `occurrenceDate` for an occurrence.
    public func eventID() throws -> EventID {
        EventID(eventIdentifier: try requiredString("eventIdentifier"), occurrenceDate: try optionalDate("occurrenceDate"))
    }

    public func span() throws -> EventSpan {
        guard let raw = try optionalName("span", in: EventKitNames.span) else { return .thisEvent }
        return EventSpan(rawValue: raw) ?? .thisEvent
    }

    // MARK: Edits

    private func edit<T>(_ name: String, _ read: (Value) throws -> T) throws -> FieldEdit<T> {
        guard let raw = values[name] else { return .unchanged }
        if raw.isNull { return .cleared }
        return .set(try read(raw))
    }

    /// A text property: `""` or null empties it.
    public func stringEdit(_ name: String) throws -> FieldEdit<String> {
        guard let raw = values[name] else { return .unchanged }
        if raw.isNull { return .cleared }
        let trimmed = try Self.text(raw, name)
        return trimmed.isEmpty ? .cleared : .set(trimmed)
    }

    /// A property that cannot be emptied: null and `""` are refused.
    public func requiredEdit<T>(_ name: String, _ read: (Value) throws -> T) throws -> FieldEdit<T> {
        guard let raw = values[name] else { return .unchanged }
        if raw.isNull || raw.stringValue?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            throw ToolError.badArgument(name: name, reason: "an event always has a \(name); pass a value")
        }
        return .set(try read(raw))
    }

    public func dateValue(_ raw: Value, _ name: String) throws -> Date {
        try DateParsing.parse(try Self.text(raw, name), argument: name, calendar: calendar)
    }

    public static func boolValue(_ raw: Value, _ name: String) throws -> Bool {
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name, reason: "true or false was expected")
        }
        return flag
    }

    /// A `URL(string:)` that cannot read the text is refused, because EventKit would
    /// otherwise save the event with no URL and say nothing.
    public func urlEdit(_ name: String) throws -> FieldEdit<String> {
        let edit = try stringEdit(name)
        if case .set(let text) = edit, URL(string: text) == nil {
            throw ToolError.badArgument(name: name, reason: "\"\(ToolStandard.echo(text))\" is not a URL")
        }
        return edit
    }

    /// An IANA time zone identifier; `""` or null makes the event floating.
    public func timeZoneEdit(_ name: String) throws -> FieldEdit<String> {
        let edit = try stringEdit(name)
        if case .set(let identifier) = edit, TimeZone(identifier: identifier) == nil {
            throw ToolError.badArgument(
                name: name, reason: "\"\(ToolStandard.echo(identifier))\" is not a time zone identifier such as Europe/Madrid")
        }
        return edit
    }

    public func structuredLocationEdit(_ name: String) throws -> FieldEdit<StructuredLocation> {
        try edit(name) { try Self.structuredLocation($0, name) }
    }

    /// `[]` or null removes every alarm.
    public func alarmsEdit(_ name: String) throws -> FieldEdit<[Alarm]> {
        let edit = try edit(name) { raw in try Self.array(raw, name).enumerated().map { try alarm($1, "\(name)[\($0)]") } }
        if case .set(let alarms) = edit, alarms.isEmpty { return .cleared }
        return edit
    }

    /// `[]` or null removes the recurrence.
    public func recurrenceRulesEdit(_ name: String) throws -> FieldEdit<[RecurrenceRule]> {
        let edit = try edit(name) { raw in
            try Self.array(raw, name).enumerated().map { try recurrenceRule($1, "\(name)[\($0)]") }
        }
        if case .set(let rules) = edit, rules.isEmpty { return .cleared }
        return edit
    }

    public func color(_ name: String) throws -> ColorComponents? {
        guard let raw = given(name) else { return nil }
        let fields = try Self.object(raw, name, keys: ["red", "green", "blue", "alpha"])
        func component(_ key: String, default fallback: Double? = nil) throws -> Double {
            guard let value = fields[key]?.doubleValue ?? fallback else {
                throw ToolError.badArgument(name: "\(name).\(key)", reason: "a number from 0 to 1 was expected")
            }
            guard (0...1).contains(value) else {
                throw ToolError.badArgument(name: "\(name).\(key)", reason: "\(value) is outside 0–1")
            }
            return value
        }
        return ColorComponents(
            red: try component("red"), green: try component("green"), blue: try component("blue"),
            alpha: try component("alpha", default: 1))
    }

    // MARK: Nested values

    private static func array(_ raw: Value, _ name: String) throws -> [Value] {
        guard let items = raw.arrayValue else {
            throw ToolError.badArgument(name: name, reason: "an array was expected")
        }
        return items
    }

    /// An object whose keys are all among `keys`: a key it does not take is refused, as a
    /// tool's own unknown argument is.
    private static func object(_ raw: Value, _ name: String, keys: [String]) throws -> [String: Value] {
        guard let fields = raw.objectValue else {
            throw ToolError.badArgument(name: name, reason: "an object was expected")
        }
        if let stray = fields.keys.sorted().first(where: { !keys.contains($0) }) {
            throw ToolError.badArgument(
                name: name,
                reason: "'\(ToolStandard.echo(stray))' is not one of its keys: \(keys.joined(separator: ", "))")
        }
        return fields.filter { !$0.value.isNull }
    }

    private static func number(_ fields: [String: Value], _ key: String, _ name: String, in range: ClosedRange<Double>)
        throws -> Double?
    {
        guard let raw = fields[key] else { return nil }
        guard let value = raw.doubleValue, range.contains(value) else {
            throw ToolError.badArgument(
                name: "\(name).\(key)", reason: "a number from \(range.lowerBound) to \(range.upperBound) was expected")
        }
        return value
    }

    static func structuredLocation(_ raw: Value, _ name: String) throws -> StructuredLocation {
        let fields = try object(raw, name, keys: ["title", "geoLocation", "radius"])
        var latitude: Double?
        var longitude: Double?
        if let geo = fields["geoLocation"] {
            let coordinate = try object(geo, "\(name).geoLocation", keys: ["latitude", "longitude"])
            latitude = try number(coordinate, "latitude", "\(name).geoLocation", in: -90...90)
            longitude = try number(coordinate, "longitude", "\(name).geoLocation", in: -180...180)
            guard latitude != nil, longitude != nil else {
                throw ToolError.badArgument(name: "\(name).geoLocation", reason: "latitude and longitude are both needed")
            }
        }
        let title = try fields["title"].map { try text($0, "\(name).title") }
        return StructuredLocation(
            title: title?.isEmpty == true ? nil : title, latitude: latitude, longitude: longitude,
            radius: try number(fields, "radius", name, in: 0...Double(Int32.max)) ?? 0)
    }

    func alarm(_ raw: Value, _ name: String) throws -> Alarm {
        let fields = try Self.object(
            raw, name,
            keys: ["relativeOffset", "absoluteDate", "soundName", "emailAddress", "proximity", "structuredLocation"])
        let absoluteDate = try fields["absoluteDate"].map { try dateValue($0, "\(name).absoluteDate") }
        let relativeOffset = try fields["relativeOffset"].map { raw -> Double in
            guard let seconds = raw.doubleValue, seconds.isFinite else {
                throw ToolError.badArgument(name: "\(name).relativeOffset", reason: "a number of seconds was expected")
            }
            // "Alarms created with a relative offset must occur before or at the start date
            // of the event" (developer.apple.com/documentation/eventkit/setting-an-alarm).
            guard seconds <= 0 else {
                throw ToolError.badArgument(
                    name: "\(name).relativeOffset",
                    reason: "\(seconds) is after the start; a relative alarm fires at or before it, so pass 0 or less")
            }
            return seconds
        }
        guard (absoluteDate == nil) != (relativeOffset == nil) else {
            throw ToolError.badArgument(name: name, reason: "pass exactly one of relativeOffset and absoluteDate")
        }
        let soundName = try fields["soundName"].map { try Self.text($0, "\(name).soundName") }
        let emailAddress = try fields["emailAddress"].map { try Self.text($0, "\(name).emailAddress") }
        // Setting one clears the other (`EKAlarm.h`), so asking for both would keep one silently.
        guard soundName == nil || emailAddress == nil else {
            throw ToolError.badArgument(name: name, reason: "an alarm plays a sound or sends an email, not both")
        }
        let proximity = try fields["proximity"].map {
            try Self.member(try Self.text($0, "\(name).proximity"), of: EventKitNames.alarmProximity, argument: "\(name).proximity")
        } ?? "none"
        let location = try fields["structuredLocation"].map { try Self.structuredLocation($0, "\(name).structuredLocation") }
        if proximity != "none", location == nil {
            throw ToolError.badArgument(name: name, reason: "a proximity alarm needs a structuredLocation")
        }
        let type = soundName != nil ? "audio" : emailAddress != nil ? "email" : "display"
        return Alarm(
            relativeOffset: relativeOffset, absoluteDate: absoluteDate, type: type, soundName: soundName,
            emailAddress: emailAddress, proximity: proximity, structuredLocation: location)
    }

    /// Checks every value EventKit would answer with an exception rather than an error
    /// (`EKRecurrenceRule.h`, `EKRecurrenceEnd.h`, `EKRecurrenceDayOfWeek.h`): an exception
    /// cannot be caught in Swift and would stop the server. A list EventKit would ignore for
    /// the frequency given is refused too, so a rule is never saved as less than was asked.
    func recurrenceRule(_ raw: Value, _ name: String) throws -> RecurrenceRule {
        let fields = try Self.object(
            raw, name,
            keys: [
                "frequency", "interval", "daysOfTheWeek", "daysOfTheMonth", "monthsOfTheYear", "weeksOfTheYear",
                "daysOfTheYear", "setPositions", "recurrenceEnd",
            ])
        guard let frequencyValue = fields["frequency"] else { throw ToolError.missingArgument("\(name).frequency") }
        let frequency = try Self.member(
            try Self.text(frequencyValue, "\(name).frequency"), of: EventKitNames.recurrenceFrequency,
            argument: "\(name).frequency")
        let interval = try fields["interval"].map { raw -> Int in
            guard let value = raw.intValue, value >= 1 else {
                throw ToolError.badArgument(name: "\(name).interval", reason: "a whole number of 1 or more was expected")
            }
            return value
        } ?? 1

        func list(_ key: String, only allowed: [String], in range: ClosedRange<Int>, allowsNegative: Bool) throws -> [Int]? {
            guard let raw = fields[key] else { return nil }
            let path = "\(name).\(key)"
            guard allowed.contains(frequency) else {
                throw ToolError.badArgument(name: path, reason: "it applies only to \(allowed.joined(separator: " or ")) rules")
            }
            return try Self.array(raw, path).map { item in
                guard let value = item.intValue, value != 0, range.contains(allowsNegative ? abs(value) : value),
                    allowsNegative || value > 0
                else {
                    let bounds = allowsNegative ? "±\(range.lowerBound)–\(range.upperBound)" : "\(range.lowerBound)–\(range.upperBound)"
                    throw ToolError.badArgument(name: path, reason: "each value must be a whole number in \(bounds), not 0")
                }
                return value
            }
        }
        let daysOfTheMonth = try list("daysOfTheMonth", only: ["monthly"], in: 1...31, allowsNegative: true)
        let monthsOfTheYear = try list("monthsOfTheYear", only: ["yearly"], in: 1...12, allowsNegative: false)
        let weeksOfTheYear = try list("weeksOfTheYear", only: ["yearly"], in: 1...53, allowsNegative: true)
        let daysOfTheYear = try list("daysOfTheYear", only: ["yearly"], in: 1...366, allowsNegative: true)

        var daysOfTheWeek: [RecurrenceDayOfWeek]?
        if let raw = fields["daysOfTheWeek"] {
            let path = "\(name).daysOfTheWeek"
            guard frequency != "daily" else {
                throw ToolError.badArgument(name: path, reason: "it applies only to weekly, monthly or yearly rules")
            }
            // A week number out of bounds for the frequency raises an exception. Weekly takes
            // none; a month holds at most five of any weekday; a year has 53 weeks.
            let reach = frequency == "weekly" ? 0 : frequency == "monthly" ? 5 : 53
            daysOfTheWeek = try Self.array(raw, path).enumerated().map { index, item in
                let itemPath = "\(path)[\(index)]"
                let day = try Self.object(item, itemPath, keys: ["dayOfTheWeek", "weekNumber"])
                guard let dayValue = day["dayOfTheWeek"] else { throw ToolError.missingArgument("\(itemPath).dayOfTheWeek") }
                let weekday = try Self.member(
                    try Self.text(dayValue, "\(itemPath).dayOfTheWeek"), of: EventKitNames.weekday,
                    argument: "\(itemPath).dayOfTheWeek")
                let weekNumber = day["weekNumber"]?.intValue ?? 0
                guard day["weekNumber"] == nil || day["weekNumber"]?.intValue != nil, abs(weekNumber) <= reach else {
                    throw ToolError.badArgument(
                        name: "\(itemPath).weekNumber",
                        reason: reach == 0 ? "a weekly rule takes weekNumber 0" : "a whole number in ±1–\(reach), or 0 for every one")
                }
                return RecurrenceDayOfWeek(dayOfTheWeek: weekday, weekNumber: weekNumber)
            }
        }

        let setPositions = try list("setPositions", only: ["weekly", "monthly", "yearly"], in: 1...366, allowsNegative: true)
        if setPositions != nil,
            [daysOfTheWeek?.isEmpty, daysOfTheMonth?.isEmpty, monthsOfTheYear?.isEmpty, weeksOfTheYear?.isEmpty, daysOfTheYear?.isEmpty]
                .allSatisfy({ $0 != false })
        {
            throw ToolError.badArgument(
                name: "\(name).setPositions",
                reason: "it filters the days another list selects, so pass daysOfTheWeek, daysOfTheMonth, monthsOfTheYear, weeksOfTheYear or daysOfTheYear too")
        }

        var end: RecurrenceEnd?
        if let raw = fields["recurrenceEnd"] {
            let path = "\(name).recurrenceEnd"
            let parts = try Self.object(raw, path, keys: ["endDate", "occurrenceCount"])
            switch (parts["endDate"], parts["occurrenceCount"]) {
            case (let date?, nil):
                end = .endDate(try dateValue(date, "\(path).endDate"))
            case (nil, let count?):
                guard let value = count.intValue, value >= 1 else {
                    throw ToolError.badArgument(name: "\(path).occurrenceCount", reason: "a whole number of 1 or more was expected")
                }
                end = .occurrenceCount(value)
            default:
                throw ToolError.badArgument(name: path, reason: "pass exactly one of endDate and occurrenceCount")
            }
        }

        return RecurrenceRule(
            frequency: frequency, interval: interval, daysOfTheWeek: daysOfTheWeek, daysOfTheMonth: daysOfTheMonth,
            daysOfTheYear: daysOfTheYear, weeksOfTheYear: weeksOfTheYear, monthsOfTheYear: monthsOfTheYear,
            setPositions: setPositions, recurrenceEnd: end)
    }
}
