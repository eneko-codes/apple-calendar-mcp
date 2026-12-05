import Foundation

/// The seam between the tool layer and EventKit.
///
/// Everything above this protocol is exercised by the tests against an in-memory
/// double; everything below it can only be verified against a real calendar. Keeping
/// the boundary this thin is what makes the untested surface small enough to check by
/// hand, and it is what lets the suite run without ever opening the owner's calendar.
/// Each requirement is one `EKEventStore` call or one save, named after it.
public protocol EventStore: Sendable {
    func authorization() -> CalendarAuthorization

    /// Raises the consent dialog when macOS has not asked yet, and returns the state after
    /// it. Throws when the request itself fails, so the reason reaches the caller.
    func requestAccess() async throws -> CalendarAuthorization

    /// `sources` followed by `delegateSources`, in no particular order.
    func sources() async throws -> [SourceRecord]

    /// `calendars(for: .event)` and `defaultCalendarForNewEvents`.
    func calendars() async throws -> CalendarList

    /// `saveCalendar(_:commit:)` of a new event calendar in the source named.
    func createCalendar(title: String, sourceIdentifier: String, color: ColorComponents?) async throws
        -> CalendarRecord

    /// `saveCalendar(_:commit:)` of an existing calendar.
    func updateCalendar(calendarIdentifier: String, changes: CalendarChanges) async throws -> CalendarRecord

    /// `removeCalendar(_:commit:)`. Returns the calendar as it was just before.
    func deleteCalendar(calendarIdentifier: String) async throws -> CalendarRecord

    /// `refreshSourcesIfNecessary()`.
    func refreshSources() async throws

    /// `events(matching: predicateForEvents(withStart:end:calendars:))`: every event that
    /// overlaps `startDate`–`endDate`, in no particular order. `calendarIdentifiers` nil
    /// means every calendar. The caller keeps the span within `Configuration.scanChunkDays`
    /// and orders and pages the events: EventKit has no cursor and no order of its own.
    func events(startDate: Date, endDate: Date, calendarIdentifiers: [String]?) async throws
        -> [EventSummary]

    /// The event, or the occurrence of a series, that `id` names.
    func event(_ id: EventID) async throws -> EventRecord?

    /// `calendarItems(withExternalIdentifier:)`, events only.
    func events(externalIdentifier: String) async throws -> [EventRecord]

    /// `save(_:span:commit:)` of a new event with `changes` applied.
    func createEvent(_ changes: EventChanges) async throws -> EventRecord

    /// `save(_:span:commit:)` of the event `id` names with `changes` applied.
    func updateEvent(_ id: EventID, changes: EventChanges, span: EventSpan) async throws -> EventRecord

    /// `remove(_:span:commit:)`. Returns the event as it was immediately before.
    func deleteEvent(_ id: EventID, span: EventSpan) async throws -> EventRecord
}
