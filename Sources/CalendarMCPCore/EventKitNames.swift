import Foundation

public enum EventKitNames {
    public static let availability = ["busy", "free", "tentative", "unavailable"]
    public static let availabilityNotSupported = "notSupported"

    public static let eventStatus = ["none", "confirmed", "tentative", "canceled"]

    public static let recurrenceFrequency = ["daily", "weekly", "monthly", "yearly"]

    public static let weekday = [
        "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
    ]

    public static let alarmProximity = ["none", "enter", "leave"]

    public static let alarmType = ["display", "audio", "procedure", "email"]

    public static let participantStatus = [
        "unknown", "pending", "accepted", "declined", "tentative", "delegated", "completed",
        "inProcess",
    ]

    public static let participantRole = ["unknown", "required", "optional", "chair", "nonParticipant"]

    public static let participantType = ["unknown", "person", "room", "resource", "group"]

    public static let calendarType = ["local", "calDAV", "exchange", "subscription", "birthday"]

    public static let sourceType = ["local", "exchange", "calDAV", "mobileMe", "subscribed", "birthdays"]

    public static let entityType = ["event", "reminder"]

    public static let span = ["thisEvent", "futureEvents"]

    static func name(_ names: [String], at index: Int) -> String {
        names.indices.contains(index) ? names[index] : "unknown"
    }
}

public enum EventSpan: String, Sendable, Equatable {
    case thisEvent
    case futureEvents
}
