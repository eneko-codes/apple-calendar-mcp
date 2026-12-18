import Foundation

public enum Configuration {
    public static let searchLimitRange = 1...50
    public static let defaultSearchLimit = 12

    public static let calendarLimitRange = 1...80
    public static let defaultCalendarLimit = 15

    public static let sourceLimitRange = 1...200
    public static let defaultSourceLimit = 50

    public static let attendeeLimitRange = 1...200
    public static let defaultAttendeeLimit = 50

    public static let offsetRange = 0...10_000_000

    public static let maxCharactersRange = 1...(ToolStandard.longestResult / 2)
    public static let defaultMaxCharacters = ToolStandard.usualPage

    public static let rowFieldWidth = 80

    public static let scanChunkDays = 366

    public static let longestScanDays = 4 * scanChunkDays

    public static let occurrenceReachDays = 366

    public static let scanBudget = Duration.seconds(15)

    public static let callTimeout = Duration.seconds(30)

    public static let deletedRecordCharacters = ToolStandard.longestResult - 2_000

    public static let storeFailureWidth = 500
}
