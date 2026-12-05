import Foundation

/// The names this server reads and writes for EventKit's enumerations: the Swift case
/// names EventKit imports, in the order of their raw values (`EKTypes.h`, `EKEvent.h`).
///
/// Kept apart from `SystemEventStore` so the tool layer can validate an argument and the
/// schemas can list the allowed values without importing EventKit, and so the tests reach
/// them. `SystemEventStore` maps each name to the EventKit value and back.
public enum EventKitNames {

    /// `EKEventAvailability`, without `notSupported`, which is only ever read.
    public static let availability = ["busy", "free", "tentative", "unavailable"]
    /// What `availability` reads as when the event's calendar does not support it.
    public static let availabilityNotSupported = "notSupported"

    /// `EKEventStatus`. Read only: EventKit documents no setter.
    public static let eventStatus = ["none", "confirmed", "tentative", "canceled"]

    /// `EKRecurrenceFrequency`.
    public static let recurrenceFrequency = ["daily", "weekly", "monthly", "yearly"]

    /// `EKWeekday`, Sunday first, raw values 1 to 7.
    public static let weekday = [
        "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
    ]

    /// `EKAlarmProximity`.
    public static let alarmProximity = ["none", "enter", "leave"]

    /// `EKAlarmType`. Read only: the type follows from `soundName` and `emailAddress`.
    public static let alarmType = ["display", "audio", "procedure", "email"]

    /// `EKParticipantStatus`.
    public static let participantStatus = [
        "unknown", "pending", "accepted", "declined", "tentative", "delegated", "completed",
        "inProcess",
    ]

    /// `EKParticipantRole`.
    public static let participantRole = ["unknown", "required", "optional", "chair", "nonParticipant"]

    /// `EKParticipantType`.
    public static let participantType = ["unknown", "person", "room", "resource", "group"]

    /// `EKCalendarType`.
    public static let calendarType = ["local", "calDAV", "exchange", "subscription", "birthday"]

    /// `EKSourceType`.
    public static let sourceType = ["local", "exchange", "calDAV", "mobileMe", "subscribed", "birthdays"]

    /// `EKEntityType`, as `allowedEntityTypes` lists it.
    public static let entityType = ["event", "reminder"]

    /// `EKSpan`.
    public static let span = ["thisEvent", "futureEvents"]

    /// The name at `index` of `names`, or `"unknown"` for a value this SDK does not name.
    static func name(_ names: [String], at index: Int) -> String {
        names.indices.contains(index) ? names[index] : "unknown"
    }
}

/// Which part of a repeating series a write applies to. Mirrors `EKSpan`.
public enum EventSpan: String, Sendable, Equatable {
    case thisEvent
    case futureEvents
}
