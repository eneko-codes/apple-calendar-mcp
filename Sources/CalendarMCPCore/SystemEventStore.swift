import CoreGraphics
import CoreLocation
import EventKit
import Foundation

public actor SystemEventStore: EventStore {
    private let queue = DispatchSerialQueue(label: "codes.eneko.apple-calendar-mcp.event-store")
    private lazy var longLivedStore = EKEventStore()

    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    public init() {}

    private func storeForActiveCall() throws -> EKEventStore {
        try Task.checkCancellation()
        return longLivedStore
    }

    private func write<Result>(_ changes: (EKEventStore) throws -> Result) throws -> Result {
        let store = try storeForActiveCall()
        do {
            return try changes(store)
        } catch {
            store.reset()
            throw error
        }
    }

    public nonisolated func authorization() -> CalendarAuthorization {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .fullAccess
        case .writeOnly: return .writeOnly
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .denied
        }
    }

    public func requestAccess() async throws -> CalendarAuthorization {
        let store = try storeForActiveCall()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            store.requestFullAccessToEvents { _, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        return authorization()
    }

    public func sources() throws -> [SourceRecord] {
        let store = try storeForActiveCall()
        return (store.sources + store.delegateSources).map(Self.record(of:))
    }

    public func calendars(sourceIdentifiers: [String]?) throws -> CalendarList {
        let store = try storeForActiveCall()
        let defaultCalendar = store.defaultCalendarForNewEvents?.calendarIdentifier
        guard let sourceIdentifiers else {
            return CalendarList(
                calendars: store.calendars(for: .event).map(Self.record(of:)),
                defaultCalendarForNewEvents: defaultCalendar)
        }
        let available = store.sources + store.delegateSources
        let sources = try sourceIdentifiers.map { identifier in
            guard let source = available.first(where: { $0.sourceIdentifier == identifier }) else {
                throw ToolError.sourceNotFound(identifier)
            }
            return source
        }
        let storeOfSources = EKEventStore(sources: sources)
        return withExtendedLifetime(storeOfSources) {
            autoreleasepool {
                CalendarList(
                    calendars: storeOfSources.calendars(for: .event).map(Self.record(of:)),
                    defaultCalendarForNewEvents: defaultCalendar)
            }
        }
    }

    public func createCalendar(title: String, sourceIdentifier: String, color: ColorComponents?) throws
        -> CalendarRecord
    {
        try write { store in
            guard let source = store.source(withIdentifier: sourceIdentifier) else {
                throw ToolError.sourceNotFound(sourceIdentifier)
            }
            let calendar = EKCalendar(for: .event, eventStore: store)
            calendar.source = source
            calendar.title = title
            if let color { calendar.cgColor = Self.cgColor(color) }
            try Self.attempt { try store.saveCalendar(calendar, commit: true) }
            return Self.record(of: calendar)
        }
    }

    public func updateCalendar(calendarIdentifier: String, changes: CalendarChanges) throws -> CalendarRecord {
        try write { store in
            let calendar = try Self.calendar(calendarIdentifier, in: store)
            if let title = changes.title { calendar.title = title }
            if let color = changes.color { calendar.cgColor = Self.cgColor(color) }
            try Self.attempt { try store.saveCalendar(calendar, commit: true) }
            return Self.record(of: calendar)
        }
    }

    public func deleteCalendar(calendarIdentifier: String) throws -> CalendarRemoval {
        try write { store in
            let calendar = try Self.calendar(calendarIdentifier, in: store)
            let snapshot = Self.record(of: calendar)
            try Self.attempt { try store.removeCalendar(calendar, commit: true) }
            return CalendarRemoval(
                calendar: snapshot, stillExists: store.calendar(withIdentifier: calendarIdentifier) != nil)
        }
    }

    public func refreshSources() throws {
        try storeForActiveCall().refreshSourcesIfNecessary()
    }

    private static func calendar(_ identifier: String, in store: EKEventStore) throws -> EKCalendar {
        guard let calendar = store.calendar(withIdentifier: identifier),
            calendar.allowedEntityTypes.contains(.event)
        else { throw ToolError.calendarNotFound(identifier) }
        return calendar
    }

    public func events(startDate: Date, endDate: Date, calendarIdentifiers: [String]?) throws -> [EventSummary] {
        let store = try storeForActiveCall()
        let calendars = try calendarIdentifiers.map { try $0.map { try Self.calendar($0, in: store) } }
        let predicate = store.predicateForEvents(withStart: startDate, end: endDate, calendars: calendars)
        return store.events(matching: predicate).map(Self.summary(of:))
    }

    public func event(_ id: EventID) throws -> EventRecord? {
        Self.locate(id, in: try storeForActiveCall()).map(Self.record(of:))
    }

    public func event(calendarItemIdentifier: String) throws -> EventRecord? {
        (try storeForActiveCall().calendarItem(withIdentifier: calendarItemIdentifier) as? EKEvent)
            .map(Self.record(of:))
    }

    public func events(externalIdentifier: String) throws -> [EventRecord] {
        try storeForActiveCall().calendarItems(withExternalIdentifier: externalIdentifier)
            .compactMap { $0 as? EKEvent }.map(Self.record(of:))
    }

    private static func locate(_ id: EventID, in store: EKEventStore) -> EKEvent? {
        let first = store.event(withIdentifier: id.eventIdentifier)
        guard let occurrenceDate = id.occurrenceDate else { return first }
        func isTheOccurrence(_ event: EKEvent) -> Bool {
            event.eventIdentifier == id.eventIdentifier
                && abs((event.occurrenceDate ?? .distantPast).timeIntervalSince(occurrenceDate)) < 1
        }
        if let first, isTheOccurrence(first) { return first }
        for days in [1, Configuration.occurrenceReachDays] {
            let reach = TimeInterval(days) * 86_400
            let predicate = store.predicateForEvents(
                withStart: occurrenceDate.addingTimeInterval(-reach),
                end: occurrenceDate.addingTimeInterval(reach), calendars: nil)
            if let match = store.events(matching: predicate).first(where: isTheOccurrence) { return match }
        }
        return nil
    }

    public func createEvent(_ changes: EventChanges) throws -> EventRecord {
        try write { store in
            let event = EKEvent(eventStore: store)
            event.calendar =
                try changes.calendarIdentifier.map { try Self.calendar($0, in: store) }
                ?? store.defaultCalendarForNewEvents
            Self.apply(changes, to: event)
            try Self.attempt { try store.save(event, span: .thisEvent, commit: true) }
            return Self.record(of: event)
        }
    }

    public func updateEvent(_ id: EventID, changes: EventChanges, span: EventSpan) throws -> EventRecord {
        try write { store in
            guard let event = Self.locate(id, in: store) else { throw ToolError.eventNotFound(id) }
            if let identifier = changes.calendarIdentifier {
                event.calendar = try Self.calendar(identifier, in: store)
            }
            Self.apply(changes, to: event)
            try Self.attempt { try store.save(event, span: span.ekSpan, commit: true) }
            return Self.record(of: event)
        }
    }

    public func deleteEvent(_ id: EventID, span: EventSpan) throws -> EventRecord {
        try write { store in
            guard let event = Self.locate(id, in: store) else { throw ToolError.eventNotFound(id) }
            let snapshot = Self.record(of: event)
            try Self.attempt { try store.remove(event, span: span.ekSpan, commit: true) }
            return snapshot
        }
    }

    private static func apply(_ changes: EventChanges, to event: EKEvent) {
        if case .set(let value) = changes.title { event.title = value }
        if case .set(let value) = changes.startDate { event.startDate = value }
        if case .set(let value) = changes.endDate { event.endDate = value }
        if case .set(let value) = changes.isAllDay { event.isAllDay = value }
        switch changes.timeZone {
        case .unchanged: break
        case .cleared: event.timeZone = nil
        case .set(let identifier): event.timeZone = TimeZone(identifier: identifier)
        }
        switch changes.location {
        case .unchanged: break
        case .cleared: event.location = nil
        case .set(let value): event.location = value
        }
        switch changes.structuredLocation {
        case .unchanged: break
        case .cleared: event.structuredLocation = nil
        case .set(let value): event.structuredLocation = structuredLocation(value)
        }
        switch changes.url {
        case .unchanged: break
        case .cleared: event.url = nil
        case .set(let value): event.url = URL(string: value)
        }
        switch changes.notes {
        case .unchanged: break
        case .cleared: event.notes = nil
        case .set(let value): event.notes = value
        }
        if case .set(let name) = changes.availability,
            let index = EventKitNames.availability.firstIndex(of: name),
            let availability = EKEventAvailability(rawValue: index)
        {
            event.availability = availability
        }
        switch changes.alarms {
        case .unchanged: break
        case .cleared: event.alarms = nil
        case .set(let alarms): event.alarms = alarms.map(alarm(_:))
        }
        switch changes.recurrenceRules {
        case .unchanged: break
        case .cleared: event.recurrenceRules = nil
        case .set(let rules): event.recurrenceRules = rules.map(recurrenceRule(_:))
        }
    }

    private static func attempt(_ work: () throws -> Void) throws {
        do { try work() } catch { throw ToolError.storeFailure(error.localizedDescription) }
    }

    private static func record(of source: EKSource) -> SourceRecord {
        SourceRecord(
            sourceIdentifier: source.sourceIdentifier, title: source.title,
            sourceType: EventKitNames.name(EventKitNames.sourceType, at: source.sourceType.rawValue),
            isDelegate: source.isDelegate)
    }

    private static func record(of calendar: EKCalendar) -> CalendarRecord {
        let entities: [(EKEntityMask, String)] = [(.event, "event"), (.reminder, "reminder")]
        let availabilities: [(EKCalendarEventAvailabilityMask, String)] = [
            (.busy, "busy"), (.free, "free"), (.tentative, "tentative"), (.unavailable, "unavailable"),
        ]
        return CalendarRecord(
            calendarIdentifier: calendar.calendarIdentifier, title: calendar.title,
            type: EventKitNames.name(EventKitNames.calendarType, at: calendar.type.rawValue),
            color: calendar.cgColor.flatMap(components(of:)),
            allowsContentModifications: calendar.allowsContentModifications,
            isSubscribed: calendar.isSubscribed, isImmutable: calendar.isImmutable,
            allowedEntityTypes: entities.filter { calendar.allowedEntityTypes.contains($0.0) }.map(\.1),
            supportedEventAvailabilities: availabilities.filter {
                calendar.supportedEventAvailabilities.contains($0.0)
            }.map(\.1),
            source: calendar.source.map(record(of:))
                ?? SourceRecord(sourceIdentifier: "", title: "", sourceType: "unknown"))
    }

    private static func reference(of calendar: EKCalendar?) -> CalendarReference {
        CalendarReference(
            calendarIdentifier: calendar?.calendarIdentifier ?? "", title: calendar?.title ?? "",
            allowsContentModifications: calendar?.allowsContentModifications ?? false)
    }

    private static func identifier(of event: EKEvent) -> EventID {
        EventID(
            eventIdentifier: event.eventIdentifier ?? "",
            occurrenceDate: event.hasRecurrenceRules || event.isDetached ? event.occurrenceDate : nil)
    }

    private static func summary(of event: EKEvent) -> EventSummary {
        EventSummary(
            id: identifier(of: event), calendarItemIdentifier: event.calendarItemIdentifier,
            title: event.title ?? "", startDate: event.startDate ?? .distantPast,
            endDate: event.endDate ?? .distantPast, isAllDay: event.isAllDay,
            calendar: reference(of: event.calendar), location: event.location,
            hasRecurrenceRules: event.hasRecurrenceRules,
            status: EventKitNames.name(EventKitNames.eventStatus, at: event.status.rawValue),
            availability: availability(of: event), notes: event.notes, url: event.url?.absoluteString)
    }

    private static func availability(of event: EKEvent) -> String {
        event.availability == .notSupported
            ? EventKitNames.availabilityNotSupported
            : EventKitNames.name(EventKitNames.availability, at: event.availability.rawValue)
    }

    private static func record(of event: EKEvent) -> EventRecord {
        EventRecord(
            id: identifier(of: event), calendarItemIdentifier: event.calendarItemIdentifier,
            calendarItemExternalIdentifier: event.calendarItemExternalIdentifier,
            isDetached: event.isDetached, title: event.title ?? "",
            startDate: event.startDate ?? .distantPast, endDate: event.endDate ?? .distantPast,
            isAllDay: event.isAllDay, timeZone: event.timeZone?.identifier,
            calendar: reference(of: event.calendar), location: event.location,
            structuredLocation: event.structuredLocation.map(record(of:)),
            url: event.url?.absoluteString, notes: event.notes, availability: availability(of: event),
            status: EventKitNames.name(EventKitNames.eventStatus, at: event.status.rawValue),
            creationDate: event.creationDate, lastModifiedDate: event.lastModifiedDate,
            organizer: event.organizer.map(record(of:)),
            attendees: (event.attendees ?? []).map(record(of:)),
            alarms: (event.alarms ?? []).map(record(of:)),
            recurrenceRules: (event.recurrenceRules ?? []).map(record(of:)),
            birthdayContactIdentifier: event.birthdayContactIdentifier)
    }

    private static func record(of participant: EKParticipant) -> Participant {
        Participant(
            name: participant.name, url: participant.url.absoluteString,
            participantStatus: EventKitNames.name(
                EventKitNames.participantStatus, at: participant.participantStatus.rawValue),
            participantRole: EventKitNames.name(
                EventKitNames.participantRole, at: participant.participantRole.rawValue),
            participantType: EventKitNames.name(
                EventKitNames.participantType, at: participant.participantType.rawValue),
            isCurrentUser: participant.isCurrentUser)
    }

    private static func record(of location: EKStructuredLocation) -> StructuredLocation {
        StructuredLocation(
            title: location.title, latitude: location.geoLocation?.coordinate.latitude,
            longitude: location.geoLocation?.coordinate.longitude, radius: location.radius)
    }

    private static func record(of alarm: EKAlarm) -> Alarm {
        Alarm(
            relativeOffset: alarm.absoluteDate == nil ? alarm.relativeOffset : nil,
            absoluteDate: alarm.absoluteDate,
            type: EventKitNames.name(EventKitNames.alarmType, at: alarm.type.rawValue),
            soundName: alarm.soundName, emailAddress: alarm.emailAddress,
            proximity: EventKitNames.name(EventKitNames.alarmProximity, at: alarm.proximity.rawValue),
            structuredLocation: alarm.structuredLocation.map(record(of:)))
    }

    static func record(of rule: EKRecurrenceRule) -> RecurrenceRule {
        func numbers(_ values: [NSNumber]?) -> [Int]? { values?.map(\.intValue) }
        let end: RecurrenceEnd? = rule.recurrenceEnd.map { end in
            end.endDate.map(RecurrenceEnd.endDate) ?? .occurrenceCount(end.occurrenceCount)
        }
        return RecurrenceRule(
            frequency: EventKitNames.name(EventKitNames.recurrenceFrequency, at: rule.frequency.rawValue),
            interval: rule.interval, firstDayOfTheWeek: rule.firstDayOfTheWeek,
            daysOfTheWeek: rule.daysOfTheWeek?.map {
                RecurrenceDayOfWeek(
                    dayOfTheWeek: EventKitNames.name(EventKitNames.weekday, at: $0.dayOfTheWeek.rawValue - 1),
                    weekNumber: $0.weekNumber)
            },
            daysOfTheMonth: numbers(rule.daysOfTheMonth), daysOfTheYear: numbers(rule.daysOfTheYear),
            weeksOfTheYear: numbers(rule.weeksOfTheYear), monthsOfTheYear: numbers(rule.monthsOfTheYear),
            setPositions: numbers(rule.setPositions), recurrenceEnd: end,
            calendarIdentifier: rule.calendarIdentifier)
    }

    private static func structuredLocation(_ value: StructuredLocation) -> EKStructuredLocation {
        let location = EKStructuredLocation(title: value.title ?? "")
        if let latitude = value.latitude, let longitude = value.longitude {
            location.geoLocation = CLLocation(latitude: latitude, longitude: longitude)
        }
        location.radius = value.radius
        return location
    }

    private static func alarm(_ value: Alarm) -> EKAlarm {
        let alarm = value.absoluteDate.map(EKAlarm.init(absoluteDate:))
            ?? EKAlarm(relativeOffset: value.relativeOffset ?? 0)
        if let soundName = value.soundName { alarm.soundName = soundName }
        if let emailAddress = value.emailAddress { alarm.emailAddress = emailAddress }
        if let index = EventKitNames.alarmProximity.firstIndex(of: value.proximity),
            let proximity = EKAlarmProximity(rawValue: index)
        {
            alarm.proximity = proximity
        }
        alarm.structuredLocation = value.structuredLocation.map(structuredLocation(_:))
        return alarm
    }

    static func recurrenceRule(_ value: RecurrenceRule) -> EKRecurrenceRule {
        func numbers(_ values: [Int]?) -> [NSNumber]? { values?.map { NSNumber(value: $0) } }
        let frequency =
            EventKitNames.recurrenceFrequency.firstIndex(of: value.frequency)
            .flatMap(EKRecurrenceFrequency.init(rawValue:)) ?? .daily
        let days = value.daysOfTheWeek?.compactMap { day -> EKRecurrenceDayOfWeek? in
            guard let index = EventKitNames.weekday.firstIndex(of: day.dayOfTheWeek),
                let weekday = EKWeekday(rawValue: index + 1)
            else { return nil }
            return EKRecurrenceDayOfWeek(weekday, weekNumber: day.weekNumber)
        }
        let end: EKRecurrenceEnd? =
            switch value.recurrenceEnd {
            case .endDate(let date)?: EKRecurrenceEnd(end: date)
            case .occurrenceCount(let count)?: EKRecurrenceEnd(occurrenceCount: count)
            case nil: nil
            }
        return EKRecurrenceRule(
            recurrenceWith: frequency, interval: value.interval, daysOfTheWeek: days,
            daysOfTheMonth: numbers(value.daysOfTheMonth), monthsOfTheYear: numbers(value.monthsOfTheYear),
            weeksOfTheYear: numbers(value.weeksOfTheYear), daysOfTheYear: numbers(value.daysOfTheYear),
            setPositions: numbers(value.setPositions), end: end)
    }

    private static func components(of color: CGColor) -> ColorComponents? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let converted = color.converted(to: space, intent: .defaultIntent, options: nil),
            let parts = converted.components, parts.count >= 3
        else { return nil }
        return ColorComponents(
            red: Double(parts[0]), green: Double(parts[1]), blue: Double(parts[2]),
            alpha: Double(converted.alpha))
    }

    private static func cgColor(_ color: ColorComponents) -> CGColor {
        CGColor(
            srgbRed: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue),
            alpha: CGFloat(color.alpha))
    }
}

extension EventSpan {
    var ekSpan: EKSpan { self == .thisEvent ? .thisEvent : .futureEvents }
}
