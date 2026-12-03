import EventKit
import Foundation

/// `EventStore` backed by the real calendar database.
///
/// A fresh `EKEventStore` is built per operation. Apple does not document one as safe
/// to share across tasks, and this server answers a handful of human-paced calls a
/// minute — correctness is worth more than the setup it saves.
public struct SystemEventStore: EventStore {
    public init() {}

    // MARK: Authorisation

    public func authorization() -> CalendarAuthorization {
        switch EKEventStore.authorizationStatus(for: .event) {
        // `.authorized`, the deprecated spelling of full access, has the same raw value and
        // lands here too.
        case .fullAccess: return .fullAccess
        case .writeOnly: return .writeOnly
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    public func requestAccess() async throws -> CalendarAuthorization {
        // The Bool it returns says only whether access was granted; `authorization()` says
        // which of the states it is, write-only included.
        _ = try await EKEventStore().requestFullAccessToEvents()
        return authorization()
    }

    // MARK: Calendars

    public func calendars() async throws -> [CalendarInfo] {
        let store = EKEventStore()
        let defaultIdentifier = store.defaultCalendarForNewEvents?.calendarIdentifier
        return store.calendars(for: .event).map { calendar in
            CalendarInfo(
                title: calendar.title,
                sourceName: Self.account(of: calendar),
                isWritable: calendar.allowsContentModifications,
                isDefaultForNewEvents: calendar.calendarIdentifier == defaultIdentifier)
        }
    }

    private static func account(of calendar: EKCalendar?) -> String {
        calendar?.source?.title ?? "unknown"
    }

    /// The calendar that a title and an account name, which the tool layer has proved unique.
    /// Matching on both, not the title alone, is what keeps a write out of a calendar of
    /// the same name in another account.
    private static func locateCalendar(_ name: CalendarName, in store: EKEventStore) throws
        -> EKCalendar
    {
        let calendars = store.calendars(for: .event)
        guard let calendar = calendars.first(where: { $0.title == name.title && account(of: $0) == name.account })
        else {
            throw ToolError.calendarNotFound(
                title: name.title,
                available: calendars.filter(\.allowsContentModifications).map(\.title),
                writableOnly: true)
        }
        guard calendar.allowsContentModifications else {
            throw ToolError.calendarReadOnly(title: name.title)
        }
        return calendar
    }

    // MARK: Reads

    public func search(from: Date, to: Date) async throws -> [EventSummary] {
        let store = EKEventStore()
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: predicate).map(summary(from:))
    }

    public func fetch(id: EventID) async throws -> EventDetail? {
        let store = EKEventStore()
        guard let event = locate(id, in: store) else { return nil }
        return detail(from: event)
    }

    /// Resolving an occurrence needs a window search, not a lookup.
    ///
    /// `event(withIdentifier:)` returns *an* event for the series — in practice the next
    /// or first occurrence — so it cannot answer "the one on 14 August". Searching a
    /// narrow window around the recorded start and matching on both identifier and start
    /// date is the only way to land on the intended occurrence.
    private func locate(_ id: EventID, in store: EKEventStore) -> EKEvent? {
        guard let occurrenceStart = id.occurrenceStart else {
            return store.event(withIdentifier: id.seriesIdentifier)
        }
        let predicate = store.predicateForEvents(
            withStart: occurrenceStart.addingTimeInterval(-1),
            end: occurrenceStart.addingTimeInterval(1),
            calendars: nil)
        return store.events(matching: predicate).first {
            $0.eventIdentifier == id.seriesIdentifier
                && abs(($0.startDate ?? .distantPast).timeIntervalSince(occurrenceStart)) < 1
        }
    }

    // MARK: All-day ends

    /// EventKit's documentation does not say which instant ends an all-day event: the last
    /// second of its last day or the midnight after it. Read, the last day is the day of
    /// the instant one second before the end, which is the same day under either, and the
    /// end becomes the midnight after it, the exclusive form the tools take and print. An
    /// end no later than the start is read as a one-day event.
    private static func end(of event: EKEvent) -> Date {
        let end = event.endDate ?? .distantPast
        guard event.isAllDay else { return end }
        let calendar = Calendar.current
        let start = event.startDate ?? end
        let lastDay = calendar.startOfDay(for: max(end.addingTimeInterval(-1), start))
        return calendar.date(byAdding: .day, value: 1, to: lastDay) ?? end
    }

    /// Written, an all-day event ends on the last second of its last day, an instant that
    /// lies inside that day under either reading.
    private static func storedEnd(_ end: Date, isAllDay: Bool) -> Date {
        isAllDay ? end.addingTimeInterval(-1) : end
    }

    /// EventKit stores alarm offsets in seconds. Converting in one place keeps `create`
    /// and `update` from ever disagreeing about the unit.
    private static func alarms(_ offsetsInMinutes: [Int]) -> [EKAlarm] {
        offsetsInMinutes.map { EKAlarm(relativeOffset: TimeInterval($0 * 60)) }
    }

    // MARK: Writes

    public func create(_ draft: EventDraft) async throws -> EventDetail {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.calendar = try Self.locateCalendar(draft.calendar, in: store)
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = Self.storedEnd(draft.end, isAllDay: draft.isAllDay)
        event.isAllDay = draft.isAllDay
        event.location = draft.location
        event.notes = draft.notes
        event.url = draft.url.flatMap(URL.init(string:))
        Self.alarms(draft.alarmOffsetsMinutes).forEach(event.addAlarm)

        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw ToolError.storeFailure(error.localizedDescription)
        }
        return detail(from: event)
    }

    public func update(id: EventID, changes: EventChanges, span: EventSpan) async throws
        -> EventDetail
    {
        let store = EKEventStore()
        guard let event = locate(id, in: store) else { throw ToolError.notFound(id: id.encoded) }

        if case .set(let value) = changes.title { event.title = value }
        if case .set(let value) = changes.start { event.startDate = value }
        if case .set(let value) = changes.end {
            event.endDate = Self.storedEnd(value, isAllDay: event.isAllDay)
        }

        // The tool layer has already refused a repeating event, an unknown calendar and a
        // read-only one; these guards hold for an event or a calendar that changed since.
        if let calendar = changes.calendar {
            guard !event.hasRecurrenceRules else {
                throw ToolError.cannotMoveRecurringEvent(title: event.title ?? "(no title)")
            }
            event.calendar = try Self.locateCalendar(calendar, in: store)
        }

        switch changes.location {
        case .unchanged: break
        case .cleared: event.location = nil
        case .set(let value): event.location = value
        }
        switch changes.notes {
        case .unchanged: break
        case .cleared: event.notes = nil
        case .set(let value): event.notes = value
        }
        switch changes.url {
        case .unchanged: break
        case .cleared: event.url = nil
        case .set(let value): event.url = URL(string: value)
        }
        switch changes.alarmOffsetsMinutes {
        case .unchanged: break
        case .cleared: event.alarms?.forEach(event.removeAlarm)
        case .set(let offsets):
            event.alarms?.forEach(event.removeAlarm)
            Self.alarms(offsets).forEach(event.addAlarm)
        }

        do {
            try store.save(event, span: span.ekSpan, commit: true)
        } catch {
            throw ToolError.storeFailure(error.localizedDescription)
        }
        return detail(from: event)
    }

    public func delete(id: EventID, span: EventSpan) async throws -> EventDetail {
        let store = EKEventStore()
        guard let event = locate(id, in: store) else { throw ToolError.notFound(id: id.encoded) }

        // Snapshot before removal: afterwards there is nothing left to describe, and a
        // delete that cannot say what it removed is not auditable.
        let snapshot = detail(from: event)
        do {
            try store.remove(event, span: span.ekSpan, commit: true)
        } catch {
            throw ToolError.storeFailure(error.localizedDescription)
        }
        return snapshot
    }

    // MARK: Conversion

    private func identifier(for event: EKEvent) -> EventID {
        let series = event.eventIdentifier ?? ""
        // Only a recurring event needs the occurrence suffix; adding it everywhere would
        // make one-off ids needlessly brittle to a clock change.
        guard event.hasRecurrenceRules, let start = event.startDate else {
            return EventID(seriesIdentifier: series)
        }
        return EventID(seriesIdentifier: series, occurrenceStart: start)
    }

    private func summary(from event: EKEvent) -> EventSummary {
        EventSummary(
            id: identifier(for: event),
            title: event.title ?? "(no title)",
            start: event.startDate ?? .distantPast,
            end: Self.end(of: event),
            isAllDay: event.isAllDay,
            calendarTitle: event.calendar?.title ?? "unknown",
            location: event.location,
            notes: event.notes,
            isRecurring: event.hasRecurrenceRules)
    }

    /// EventKit alarms are either relative to the start or pinned to an instant. Both
    /// are reported as minutes from the start so the output has one vocabulary.
    private func alarmOffsets(_ event: EKEvent) -> [Int] {
        guard let alarms = event.alarms else { return [] }
        let start = event.startDate
        return alarms.compactMap { alarm -> Int? in
            if let absolute = alarm.absoluteDate, let start {
                return Int(absolute.timeIntervalSince(start) / 60)
            }
            return Int(alarm.relativeOffset / 60)
        }
    }

    private func recurrenceSummary(_ event: EKEvent) -> String? {
        guard let rule = event.recurrenceRules?.first else { return nil }
        let unit: String
        switch rule.frequency {
        case .daily: unit = "day"
        case .weekly: unit = "week"
        case .monthly: unit = "month"
        case .yearly: unit = "year"
        @unknown default: unit = "period"
        }
        var text = rule.interval <= 1 ? "every \(unit)" : "every \(rule.interval) \(unit)s"
        if let end = rule.recurrenceEnd {
            if let until = end.endDate {
                text += " until "
                    + DateParsing.roundTrip(until, isAllDay: true, calendar: .current)
            } else if end.occurrenceCount > 0 {
                text += ", \(end.occurrenceCount) times"
            }
        }
        return text
    }

    private func detail(from event: EKEvent) -> EventDetail {
        EventDetail(
            id: identifier(for: event),
            title: event.title ?? "(no title)",
            start: event.startDate ?? .distantPast,
            end: Self.end(of: event),
            isAllDay: event.isAllDay,
            calendarTitle: event.calendar?.title ?? "unknown",
            calendarAccount: Self.account(of: event.calendar),
            calendarIsWritable: event.calendar?.allowsContentModifications ?? false,
            location: event.location,
            notes: event.notes,
            url: event.url?.absoluteString,
            alarmOffsetsMinutes: alarmOffsets(event),
            isRecurring: event.hasRecurrenceRules,
            recurrenceSummary: recurrenceSummary(event),
            attendees: (event.attendees ?? []).map {
                Attendee(name: $0.name ?? "(unnamed)", status: $0.participantStatus.label)
            },
            timeZoneIdentifier: event.timeZone?.identifier)
    }
}

extension EventSpan {
    var ekSpan: EKSpan { self == .this ? .thisEvent : .futureEvents }
}

extension EKParticipantStatus {
    var label: String {
        switch self {
        case .accepted: return "accepted"
        case .declined: return "declined"
        case .tentative: return "tentative"
        case .pending: return "no reply"
        case .delegated: return "delegated"
        case .completed: return "completed"
        case .inProcess: return "in process"
        case .unknown: return "unknown"
        @unknown default: return "unknown"
        }
    }
}
