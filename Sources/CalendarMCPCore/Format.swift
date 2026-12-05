import Foundation

/// Renders every tool result as JSON whose keys are EventKit's property names and whose
/// values are EventKit's values: enumerations by their Swift case names, dates in ISO 8601
/// with the offset of the machine's time zone, colours as sRGB components. A property
/// EventKit holds as nil is `null`, never left out, so a reader can tell "none" from
/// "not asked". Pure: it is handed finished values and reads nothing from the calendar.
public struct Format: Sendable {
    let calendar: Calendar

    public init(calendar: Calendar) {
        self.calendar = calendar
    }

    // MARK: JSON

    /// Keys sorted, so the same record always reads the same.
    static func json(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    /// `2026-08-12T09:00:00-04:00`. Computed, not stored: `ISO8601DateFormatter` is not
    /// Sendable.
    func date(_ date: Date) -> Value {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = calendar.timeZone
        return .string(formatter.string(from: date))
    }

    func date(_ date: Date?) -> Value { date.map(self.date) ?? .null }

    static func text(_ text: String?) -> Value { text.map(Value.string) ?? .null }

    static func numbers(_ values: [Int]?) -> Value { values.map { .array($0.map(Value.int)) } ?? .null }

    // MARK: Records

    static func value(_ source: SourceRecord) -> Value {
        [
            "sourceIdentifier": .string(source.sourceIdentifier), "title": .string(source.title),
            "sourceType": .string(source.sourceType), "isDelegate": .bool(source.isDelegate),
        ]
    }

    static func value(_ color: ColorComponents?) -> Value {
        guard let color else { return .null }
        return [
            "red": .double(color.red), "green": .double(color.green), "blue": .double(color.blue),
            "alpha": .double(color.alpha),
        ]
    }

    static func value(_ calendar: CalendarRecord) -> Value {
        [
            "calendarIdentifier": .string(calendar.calendarIdentifier), "title": .string(calendar.title),
            "type": .string(calendar.type), "color": value(calendar.color),
            "allowsContentModifications": .bool(calendar.allowsContentModifications),
            "isSubscribed": .bool(calendar.isSubscribed), "isImmutable": .bool(calendar.isImmutable),
            "allowedEntityTypes": .array(calendar.allowedEntityTypes.map(Value.string)),
            "supportedEventAvailabilities": .array(calendar.supportedEventAvailabilities.map(Value.string)),
            "source": value(calendar.source),
        ]
    }

    static func value(_ calendar: CalendarReference) -> Value {
        [
            "calendarIdentifier": .string(calendar.calendarIdentifier), "title": .string(calendar.title),
            "allowsContentModifications": .bool(calendar.allowsContentModifications),
        ]
    }

    static func value(_ location: StructuredLocation?) -> Value {
        guard let location else { return .null }
        let geoLocation: Value =
            if let latitude = location.latitude, let longitude = location.longitude {
                ["latitude": .double(latitude), "longitude": .double(longitude)]
            } else { .null }
        return ["title": text(location.title), "geoLocation": geoLocation, "radius": .double(location.radius)]
    }

    static func value(_ participant: Participant?) -> Value {
        guard let participant else { return .null }
        return [
            "name": text(participant.name), "url": .string(participant.url),
            "participantStatus": .string(participant.participantStatus),
            "participantRole": .string(participant.participantRole),
            "participantType": .string(participant.participantType),
            "isCurrentUser": .bool(participant.isCurrentUser),
        ]
    }

    func value(_ alarm: Alarm) -> Value {
        [
            "relativeOffset": alarm.relativeOffset.map(Value.double) ?? .null,
            "absoluteDate": date(alarm.absoluteDate), "type": .string(alarm.type),
            "soundName": Self.text(alarm.soundName), "emailAddress": Self.text(alarm.emailAddress),
            "proximity": .string(alarm.proximity), "structuredLocation": Self.value(alarm.structuredLocation),
        ]
    }

    func value(_ rule: RecurrenceRule) -> Value {
        let end: Value =
            switch rule.recurrenceEnd {
            case .endDate(let endDate)?: ["endDate": date(endDate), "occurrenceCount": 0]
            case .occurrenceCount(let count)?: ["endDate": .null, "occurrenceCount": .int(count)]
            case nil: .null
            }
        let days: Value =
            rule.daysOfTheWeek.map { days in
                .array(days.map { ["dayOfTheWeek": .string($0.dayOfTheWeek), "weekNumber": .int($0.weekNumber)] })
            } ?? .null
        return [
            "frequency": .string(rule.frequency), "interval": .int(rule.interval),
            "firstDayOfTheWeek": .int(rule.firstDayOfTheWeek), "daysOfTheWeek": days,
            "daysOfTheMonth": Self.numbers(rule.daysOfTheMonth), "daysOfTheYear": Self.numbers(rule.daysOfTheYear),
            "weeksOfTheYear": Self.numbers(rule.weeksOfTheYear),
            "monthsOfTheYear": Self.numbers(rule.monthsOfTheYear),
            "setPositions": Self.numbers(rule.setPositions), "recurrenceEnd": end,
        ]
    }

    /// The fields that identify an event to every other tool.
    func identity(_ id: EventID) -> [String: Value] {
        ["eventIdentifier": .string(id.eventIdentifier), "occurrenceDate": date(id.occurrenceDate)]
    }

    /// The whole event. `attendees` is the page of them to list.
    func value(_ event: EventRecord, attendees: [Participant]) -> Value {
        var fields = identity(event.id)
        fields.merge([
            "calendarItemIdentifier": .string(event.calendarItemIdentifier),
            "calendarItemExternalIdentifier": Self.text(event.calendarItemExternalIdentifier),
            "isDetached": .bool(event.isDetached), "title": .string(event.title),
            "startDate": date(event.startDate), "endDate": date(event.endDate),
            "isAllDay": .bool(event.isAllDay), "timeZone": Self.text(event.timeZone),
            "calendar": Self.value(event.calendar), "location": Self.text(event.location),
            "structuredLocation": Self.value(event.structuredLocation), "url": Self.text(event.url),
            "notes": Self.text(event.notes), "availability": .string(event.availability),
            "status": .string(event.status), "creationDate": date(event.creationDate),
            "lastModifiedDate": date(event.lastModifiedDate), "organizer": Self.value(event.organizer),
            "attendees": .array(attendees.map { Self.value($0) }),
            "alarms": .array(event.alarms.map(value)),
            "recurrenceRules": .array(event.recurrenceRules.map(value)),
            "hasRecurrenceRules": .bool(event.hasRecurrenceRules),
            "birthdayContactIdentifier": Self.text(event.birthdayContactIdentifier),
        ]) { _, new in new }
        return .object(fields)
    }

    // MARK: Rows

    /// `text` with at most `Configuration.rowFieldWidth` characters. When that shortens it,
    /// `field` joins `clipped`, so the result can say which fields it cut.
    static func brief(_ text: String, _ field: String, _ clipped: inout [String]) -> String {
        guard text.count > Configuration.rowFieldWidth else { return text }
        if !clipped.contains(field) { clipped.append(field) }
        return String(text.prefix(Configuration.rowFieldWidth)) + "…"
    }

    /// The sentence for each field `brief` shortened, naming the tool that has the rest.
    static func clipNotices(_ fields: [String], tool: String) -> [String] {
        fields.map { Notice.clipped(field: $0, width: Configuration.rowFieldWidth, tool: tool) }
    }

    /// One search row: the properties that identify and place an event. `notes` is left to
    /// `calendar_get_event`.
    func row(_ event: EventSummary, clipped: inout [String]) -> Value {
        var fields = identity(event.id)
        fields.merge([
            "title": .string(Self.brief(event.title, "title", &clipped)),
            "startDate": date(event.startDate), "endDate": date(event.endDate),
            "isAllDay": .bool(event.isAllDay),
            "calendar": [
                "calendarIdentifier": .string(event.calendar.calendarIdentifier),
                "title": .string(Self.brief(event.calendar.title, "calendar.title", &clipped)),
            ],
            "location": event.location.map { .string(Self.brief($0, "location", &clipped)) } ?? .null,
            "hasRecurrenceRules": .bool(event.hasRecurrenceRules), "status": .string(event.status),
            "availability": .string(event.availability),
        ]) { _, new in new }
        return .object(fields)
    }

    /// What a write answers with: the fields that find the event again and say where it now
    /// sits, never the whole record. An update can move an occurrence, so the id is always
    /// the stored one.
    func receipt(_ event: EventRecord, changed: [String]? = nil) -> (text: String, clipped: [String]) {
        var clipped: [String] = []
        var fields = identity(event.id)
        fields.merge([
            "title": .string(Self.brief(event.title, "title", &clipped)),
            "startDate": date(event.startDate), "endDate": date(event.endDate),
            "isAllDay": .bool(event.isAllDay), "timeZone": Self.text(event.timeZone),
            "calendar": [
                "calendarIdentifier": .string(event.calendar.calendarIdentifier),
                "title": .string(Self.brief(event.calendar.title, "calendar.title", &clipped)),
            ],
            "hasRecurrenceRules": .bool(event.hasRecurrenceRules),
        ]) { _, new in new }
        if let changed { fields["changedFields"] = .array(changed.map(Value.string)) }
        return (Self.json(.object(fields)), clipped)
    }
}
