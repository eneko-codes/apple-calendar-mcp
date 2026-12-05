import Foundation
import Testing

@testable import CalendarMCPCore

/// Drives the tool layer end to end against `FakeEventStore`. No test in this file
/// touches EventKit, so the suite runs with no permissions and no calendar, which is
/// the point. Every calendar, event, person and place in here is invented.
@Suite("Tool dispatch")
struct CalendarToolsTests {

    private static let readTools = [
        "calendar_status", "calendar_list_sources", "calendar_list_calendars", "calendar_refresh_sources",
        "calendar_search_events", "calendar_get_event",
    ]
    private static let destructiveTools = ["calendar_delete_event", "calendar_delete_calendar"]

    // MARK: Catalogue

    @Test("Catalogue tools are well-formed and consistently classified")
    func catalogueIsWellFormedAndClassified() {
        let names = ToolCatalog.all().map(\.name)
        #expect(names.count == Set(names).count)
        #expect(names.count == 12)
        for tool in ToolCatalog.all() {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
            #expect(tool.annotations.readOnlyHint == Self.readTools.contains(tool.name), "\(tool.name)")
            #expect(tool.annotations.destructiveHint == Self.destructiveTools.contains(tool.name), "\(tool.name)")
            #expect(tool.name.hasPrefix("calendar_"), "\(tool.name)")
        }
    }

    /// Claude Desktop's schema sanitiser drops a property whose `type` is a union such
    /// as `["array", "null"]`, replacing the whole subtree with `{}`. The model then
    /// serialises an array or object argument to a string and `Arguments` rejects it.
    @Test("No property declares its type as a union, at any depth")
    func schemasDeclareScalarTypes() {
        func walk(_ value: Value, path: String) {
            guard let node = value.objectValue else { return }
            if let declared = node["type"] {
                #expect(declared.stringValue != nil, "\(path): type must be a single string, not a union")
            }
            for (key, child) in node["properties"]?.objectValue ?? [:] { walk(child, path: "\(path).\(key)") }
            if let items = node["items"] { walk(items, path: "\(path)[]") }
        }
        for tool in ToolCatalog.all() { walk(tool.inputSchema, path: tool.name) }
    }

    /// The enumerations a schema offers are EventKit's case names, from one list, so a
    /// schema and the parser cannot disagree.
    @Test("Every enumeration a schema offers is EventKit's list of case names")
    func schemaEnumerationsAreEventKitNames() {
        let lists = [
            EventKitNames.availability, EventKitNames.recurrenceFrequency, EventKitNames.weekday,
            EventKitNames.alarmProximity, EventKitNames.span,
        ]
        func walk(_ value: Value) {
            guard let node = value.objectValue else { return }
            if let values = node["enum"]?.arrayValue?.compactMap(\.stringValue) {
                #expect(lists.contains(values), "\(values)")
            }
            for child in (node["properties"]?.objectValue ?? [:]).values { walk(child) }
            if let items = node["items"] { walk(items) }
        }
        for tool in ToolCatalog.all() { walk(tool.inputSchema) }
    }

    // MARK: Dates

    @Test("The three ISO 8601 forms parse, and nothing else does")
    func dateFormsParse() throws {
        let calendar = Fixtures.calendar
        #expect(try DateParsing.parse("2026-08-12", argument: "startDate", calendar: calendar) == Fixtures.date(2026, 8, 12))
        #expect(
            try DateParsing.parse("2026-08-12T09:00", argument: "startDate", calendar: calendar)
                == Fixtures.date(2026, 8, 12, 9, 0))
        #expect(
            try DateParsing.parse("2026-08-12T09:00:00-04:00", argument: "startDate", calendar: calendar)
                == Fixtures.date(2026, 8, 12, 9, 0))
        for bad in ["12/08/2026", "2026-13-01", "2026-08-12 09:00"] {
            #expect(throws: ToolError.self) { try DateParsing.parse(bad, argument: "startDate", calendar: calendar) }
        }
    }

    @Test("Dates come back in ISO 8601 with the offset of the time zone")
    func datesRenderInISO8601() async {
        let result = await call(ToolCatalog.getName, ["eventIdentifier": "ev-future"])
        #expect(result.json["startDate"] as? String == "2026-08-12T16:00:00-04:00")
        #expect(result.json["endDate"] as? String == "2026-08-12T16:30:00-04:00")
    }

    // MARK: Permissions

    @Test("A denied permission names the switch and where to find it")
    func deniedPermission() async {
        let result = await call(ToolCatalog.listCalendarsName, store: FakeEventStore(status: .denied))
        #expect(result.isError)
        #expect(result.text.contains("Privacy & Security → Calendars"))
    }

    @Test("Write-only access is refused with an explanation")
    func writeOnlyRefused() async {
        let result = await call(ToolCatalog.searchName, store: FakeEventStore(status: .writeOnly))
        #expect(result.isError)
        #expect(result.text.contains("write-only"))
    }

    @Test("calendar_status reports EKAuthorizationStatus without asking for access")
    func statusReportsWithoutAsking() async {
        let store = FakeEventStore(status: .notDetermined)
        let result = await call(ToolCatalog.statusName, store: store)
        #expect(!result.isError)
        #expect(result.json["authorizationStatus"] as? String == "notDetermined")
        #expect(store.accessRequests == 0)
        #expect(result.text.contains("consent dialog"))
    }

    @Test("calendar_status with access granted reports it, the binary and the sizes, and no remedy")
    func statusGranted() async {
        let result = await call(ToolCatalog.statusName)
        #expect(result.json["authorizationStatus"] as? String == "fullAccess")
        #expect(result.json["binary"] is String)
        let limits = result.json["limits"] as? [String: Any]
        #expect(limits?["eventsPerPage"] as? Int == Configuration.defaultSearchLimit)
        #expect(!result.text.contains("System Settings"))
    }

    @Test("The first call that needs data asks for access, and goes on once it is granted")
    func firstCallAsks() async {
        let store = FakeEventStore(status: .notDetermined)
        let result = await call(ToolCatalog.listCalendarsName, store: store)
        #expect(!result.isError)
        #expect(store.accessRequests == 1)
    }

    @Test("A consent request that fails is reported with its reason, not as a missing grant")
    func failedConsentRequest() async {
        struct Refusal: LocalizedError { var errorDescription: String? { "invented refusal" } }
        let store = FakeEventStore(status: .notDetermined)
        store.requestAccessError = Refusal()
        let result = await call(ToolCatalog.listCalendarsName, store: store)
        #expect(result.isError)
        #expect(result.text.contains("invented refusal"))
    }

    // MARK: Sources and calendars

    @Test("Sources come with EKSource's properties, ordered by title")
    func sourcesAreListed() async {
        let result = await call(ToolCatalog.listSourcesName)
        let sources = result.json["sources"] as? [[String: Any]] ?? []
        #expect(sources.map { $0["title"] as? String } == ["iCloud", "Subscribed Calendars"])
        #expect(sources.first?["sourceIdentifier"] as? String == "src-icloud")
        #expect(sources.first?["sourceType"] as? String == "calDAV")
        #expect(sources.first?["isDelegate"] as? Bool == false)
    }

    @Test("Calendars come with EKCalendar's properties and the default for new events")
    func calendarsAreListed() async {
        let result = await call(ToolCatalog.listCalendarsName)
        #expect(result.json["defaultCalendarForNewEvents"] as? String == "cal-personal")
        let calendars = result.json["calendars"] as? [[String: Any]] ?? []
        #expect(calendars.map { $0["title"] as? String } == ["Holidays", "Personal", "Work"])
        let holidays = calendars.first ?? [:]
        #expect(holidays["allowsContentModifications"] as? Bool == false)
        #expect(holidays["isSubscribed"] as? Bool == true)
        #expect(holidays["type"] as? String == "subscription")
        #expect((holidays["source"] as? [String: Any])?["sourceIdentifier"] as? String == "src-subscribed")
        let color = calendars[1]["color"] as? [String: Any]
        #expect(color?["blue"] as? Double == 0.8)
        #expect(calendars[1]["supportedEventAvailabilities"] as? [String] == ["busy", "free"])
    }

    @Test("A calendar is created in a source, with its color")
    func calendarIsCreated() async {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.createCalendarName,
            ["title": "Invented trips", "sourceIdentifier": "src-icloud", "color": ["red": 1, "green": 0.5, "blue": 0]],
            store: store)
        #expect(!result.isError, "\(result.text)")
        #expect(result.json["title"] as? String == "Invented trips")
        #expect(store.calendarList.calendars.last?.color == ColorComponents(red: 1, green: 0.5, blue: 0))
    }

    @Test("A calendar cannot be created in a source that does not exist, nor with a color outside 0–1")
    func calendarCreationRefusals() async {
        let missing = await call(ToolCatalog.createCalendarName, ["title": "X", "sourceIdentifier": "src-none"])
        #expect(missing.isError)
        #expect(missing.text.contains("calendar_list_sources"))
        let color = await call(
            ToolCatalog.createCalendarName,
            ["title": "X", "sourceIdentifier": "src-icloud", "color": ["red": 2, "green": 0, "blue": 0]])
        #expect(color.isError)
        #expect(color.text.contains("color.red"))
    }

    @Test("A calendar is renamed, and an update with nothing to change is refused")
    func calendarIsUpdated() async {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.updateCalendarName, ["calendarIdentifier": "cal-work", "title": "Invented office"], store: store)
        #expect(result.json["title"] as? String == "Invented office")
        let nothing = await call(ToolCatalog.updateCalendarName, ["calendarIdentifier": "cal-work"], store: store)
        #expect(nothing.isError)
    }

    @Test("Deleting a calendar needs confirm=true, and then removes it with its events")
    func calendarIsDeleted() async {
        let store = FakeEventStore()
        let refused = await call(ToolCatalog.deleteCalendarName, ["calendarIdentifier": "cal-work"], store: store)
        #expect(refused.isError)
        #expect(store.removedCalendars.isEmpty)

        let result = await call(
            ToolCatalog.deleteCalendarName, ["calendarIdentifier": "cal-work", "confirm": true], store: store)
        #expect(!result.isError)
        #expect((result.json["removed"] as? [String: Any])?["title"] as? String == "Work")
        #expect(store.removedCalendars == ["cal-work"])
        #expect(!store.records.contains { $0.calendar.calendarIdentifier == "cal-work" })
    }

    @Test("Refreshing sources asks EventKit once")
    func sourcesAreRefreshed() async {
        let store = FakeEventStore()
        let result = await call(ToolCatalog.refreshSourcesName, store: store)
        #expect(result.json["refreshSourcesIfNecessary"] as? String == "requested")
        #expect(store.refreshes == 1)
    }

    // MARK: Search

    @Test("Search echoes the range and time zone it used, and rows carry EventKit's properties")
    func searchRows() async {
        let result = await call(ToolCatalog.searchName, ["startDate": "2026-08-01", "endDate": "2026-09-01"])
        #expect(result.json["startDate"] as? String == "2026-08-01T00:00:00-04:00")
        #expect(result.json["endDate"] as? String == "2026-09-02T00:00:00-04:00")
        #expect(result.json["timeZone"] as? String == "America/New_York")
        let events = result.json["events"] as? [[String: Any]] ?? []
        #expect(events.map { $0["eventIdentifier"] as? String } == [
            "ev-past", "ev-running", "ev-future", "ev-series", "ev-holiday",
        ])
        let dentist = events[2]
        #expect(dentist["title"] as? String == "Dentist")
        #expect(dentist["isAllDay"] as? Bool == false)
        #expect((dentist["calendar"] as? [String: Any])?["calendarIdentifier"] as? String == "cal-personal")
        #expect(dentist["availability"] as? String == "busy")
        #expect(dentist["notes"] == nil)
        #expect(dentist["occurrenceDate"] is NSNull)
    }

    @Test("An occurrence of a repeating event carries its occurrenceDate")
    func occurrenceRows() async {
        let result = await call(ToolCatalog.searchName, ["startDate": "2026-08-14", "endDate": "2026-08-15"])
        let row = (result.json["events"] as? [[String: Any]])?.first
        #expect(row?["hasRecurrenceRules"] as? Bool == true)
        #expect(row?["occurrenceDate"] as? String == "2026-08-14T10:00:00-04:00")
    }

    @Test("A range that runs backwards is refused")
    func backwardsRange() async {
        let result = await call(ToolCatalog.searchName, ["startDate": "2026-08-31", "endDate": "2026-08-01"])
        #expect(result.isError)
        #expect(result.text.contains("'endDate' is not after 'startDate'"))
    }

    @Test("query matches the title, the location and the notes, whatever the case")
    func queryMatches() async {
        let range: [String: Value] = ["startDate": "2026-08-01", "endDate": "2026-09-01"]
        for (query, expected) in [("dentist", "ev-future"), ("CLINIC", "ev-future"), ("q2 figures", "ev-past")] {
            let result = await call(ToolCatalog.searchName, range.merging(["query": .string(query)]) { _, new in new })
            let events = result.json["events"] as? [[String: Any]] ?? []
            #expect(events.map { $0["eventIdentifier"] as? String } == [expected], "\(query)")
        }
    }

    @Test("calendarIdentifiers reach EventKit's predicate, and an unknown one is refused")
    func calendarIdentifiersFilter() async {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.searchName,
            ["startDate": "2026-08-01", "endDate": "2026-09-01", "calendarIdentifiers": ["cal-personal"]], store: store)
        let events = result.json["events"] as? [[String: Any]] ?? []
        #expect(events.map { $0["eventIdentifier"] as? String } == ["ev-future"])
        #expect(store.searches.first?.calendars == ["cal-personal"])

        let unknown = await call(ToolCatalog.searchName, ["calendarIdentifiers": ["cal-personal", "cal-none"]])
        #expect(unknown.isError)
        #expect(unknown.text.contains("cal-none"))
    }

    // MARK: Get

    @Test("An event's record holds every property EventKit gives")
    func recordHoldsEveryProperty() async {
        let result = await call(ToolCatalog.getName, ["eventIdentifier": "ev-past"])
        let keys = Set(result.json.keys)
        let expected: Set<String> = [
            "eventIdentifier", "occurrenceDate", "calendarItemIdentifier", "calendarItemExternalIdentifier",
            "isDetached", "title", "startDate", "endDate", "isAllDay", "timeZone", "calendar", "location",
            "structuredLocation", "url", "notes", "availability", "status", "creationDate", "lastModifiedDate",
            "organizer", "attendees", "alarms", "recurrenceRules", "hasRecurrenceRules", "birthdayContactIdentifier",
        ]
        #expect(keys == expected)
        let attendee = (result.json["attendees"] as? [[String: Any]])?.first
        #expect(attendee?["url"] as? String == "mailto:aurora@example.com")
        #expect(attendee?["participantStatus"] as? String == "accepted")
        #expect(result.json["notes"] as? String == "Prepare Q2 figures.")
    }

    @Test("An occurrence is read by eventIdentifier and occurrenceDate")
    func occurrenceIsRead() async {
        let found = await call(
            ToolCatalog.getName, ["eventIdentifier": "ev-series", "occurrenceDate": "2026-08-14T10:00:00-04:00"])
        #expect(found.json["title"] as? String == "Weekly sync")
        let rule = (found.json["recurrenceRules"] as? [[String: Any]])?.first
        #expect(rule?["frequency"] as? String == "weekly")
        #expect(rule?["interval"] as? Int == 1)

        let wrong = await call(
            ToolCatalog.getName, ["eventIdentifier": "ev-series", "occurrenceDate": "2026-08-21T10:00:00-04:00"])
        #expect(wrong.isError)
    }

    @Test("An event is read by calendarItemExternalIdentifier; one shared by two is refused with both")
    func externalIdentifier() async {
        let found = await call(ToolCatalog.getName, ["calendarItemExternalIdentifier": "ext-ev-future"])
        #expect(found.json["eventIdentifier"] as? String == "ev-future")

        let twins = FakeEventStore(events: [
            Fixtures.event(id: "a", title: "One", start: Fixtures.date(2026, 8, 1), end: Fixtures.date(2026, 8, 2), externalIdentifier: "shared"),
            Fixtures.event(id: "b", title: "Two", start: Fixtures.date(2026, 8, 1), end: Fixtures.date(2026, 8, 2), externalIdentifier: "shared"),
        ])
        let shared = await call(ToolCatalog.getName, ["calendarItemExternalIdentifier": "shared"], store: twins)
        #expect(shared.isError)
        #expect(shared.text.contains("2 events share it"))

        let both = await call(ToolCatalog.getName, ["eventIdentifier": "ev-future", "calendarItemExternalIdentifier": "x"])
        #expect(both.isError)
    }

    @Test("An unknown tool name is refused")
    func unknownTool() async {
        let result = await call("calendar_frobnicate")
        #expect(result.isError)
    }

    // MARK: Create

    private static let meeting: [String: Value] = [
        "title": "Invented planning", "startDate": "2026-08-20T09:00", "endDate": "2026-08-20T10:00",
    ]

    private static func with(_ extra: [String: Value]) -> [String: Value] {
        meeting.merging(extra) { _, new in new }
    }

    @Test("Creating without a calendar uses defaultCalendarForNewEvents, and answers with a receipt")
    func createInDefaultCalendar() async {
        let store = FakeEventStore()
        let result = await call(ToolCatalog.createName, Self.meeting, store: store)
        #expect(!result.isError, "\(result.text)")
        #expect((result.json["calendar"] as? [String: Any])?["calendarIdentifier"] as? String == "cal-personal")
        #expect(result.json["startDate"] as? String == "2026-08-20T09:00:00-04:00")
        #expect(result.json["notes"] == nil)
    }

    @Test("Creating into a read-only or unknown calendar is refused before EventKit is asked")
    func createRefusesCalendars() async {
        let store = FakeEventStore()
        let readOnly = await call(ToolCatalog.createName, Self.with(["calendarIdentifier": "cal-holidays"]), store: store)
        #expect(readOnly.isError)
        #expect(readOnly.text.contains("allowsContentModifications false"))
        let unknown = await call(ToolCatalog.createName, Self.with(["calendarIdentifier": "cal-none"]), store: store)
        #expect(unknown.isError)
        #expect(store.created.isEmpty)
    }

    @Test("Every writable EKEvent property reaches the store")
    func createSetsEveryProperty() async throws {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.createName,
            Self.with([
                "isAllDay": false, "timeZone": "Europe/Madrid", "notes": "Invented agenda", "url": "https://example.com/plan",
                "availability": "free",
                "structuredLocation": ["title": "Example Hall", "geoLocation": ["latitude": 43.3, "longitude": -1.98], "radius": 50],
                "alarms": [["relativeOffset": -900], ["absoluteDate": "2026-08-19T18:00", "soundName": "Glass"]],
                "recurrenceRules": [[
                    "frequency": "weekly", "interval": 2,
                    "daysOfTheWeek": [["dayOfTheWeek": "monday"], ["dayOfTheWeek": "thursday"]],
                    "recurrenceEnd": ["occurrenceCount": 6],
                ]],
            ]), store: store)
        #expect(!result.isError, "\(result.text)")
        let changes = try #require(store.created.first)
        #expect(changes.timeZone == .set("Europe/Madrid"))
        #expect(changes.availability == .set("free"))
        #expect(changes.structuredLocation == .set(StructuredLocation(title: "Example Hall", latitude: 43.3, longitude: -1.98, radius: 50)))
        #expect(changes.alarms == .set([
            Alarm(relativeOffset: -900),
            Alarm(absoluteDate: Fixtures.date(2026, 8, 19, 18, 0), type: "audio", soundName: "Glass"),
        ]))
        #expect(changes.recurrenceRules == .set([
            RecurrenceRule(
                frequency: "weekly", interval: 2,
                daysOfTheWeek: [RecurrenceDayOfWeek(dayOfTheWeek: "monday"), RecurrenceDayOfWeek(dayOfTheWeek: "thursday")],
                recurrenceEnd: .occurrenceCount(6)),
        ]))
        #expect(result.json["hasRecurrenceRules"] as? Bool == true)
        #expect(result.json["timeZone"] as? String == "Europe/Madrid")
    }

    @Test("A timeZone of \"\" makes the event floating")
    func floatingEvent() async throws {
        let store = FakeEventStore()
        let result = await call(ToolCatalog.createName, Self.with(["timeZone": ""]), store: store)
        #expect(result.json["timeZone"] is NSNull)
        #expect(store.created.first?.timeZone == .cleared)
    }

    @Test("A missing title, startDate or endDate is refused")
    func createNeedsTheEssentials() async {
        for missing in ["title", "startDate", "endDate"] {
            var arguments = Self.meeting
            arguments[missing] = nil
            let result = await call(ToolCatalog.createName, arguments)
            #expect(result.isError, "\(missing)")
            #expect(result.text.contains("'\(missing)'"), "\(missing)")
        }
    }

    @Test("Values EventKit would answer with an exception are refused before they reach it")
    func recurrenceValuesThatWouldRaise() async {
        let cases: [(Value, String)] = [
            (["frequency": "weekly", "interval": 0], "interval"),
            (["frequency": "weekly", "recurrenceEnd": ["occurrenceCount": 0]], "occurrenceCount"),
            (["frequency": "weekly", "daysOfTheWeek": [["dayOfTheWeek": "monday", "weekNumber": 1]]], "weekNumber"),
            (["frequency": "monthly", "daysOfTheWeek": [["dayOfTheWeek": "monday", "weekNumber": 6]]], "weekNumber"),
            (["frequency": "daily", "daysOfTheWeek": [["dayOfTheWeek": "monday"]]], "daysOfTheWeek"),
            (["frequency": "weekly", "daysOfTheMonth": [1]], "daysOfTheMonth"),
            (["frequency": "monthly", "daysOfTheMonth": [0]], "daysOfTheMonth"),
            (["frequency": "yearly", "monthsOfTheYear": [13]], "monthsOfTheYear"),
            (["frequency": "monthly", "setPositions": [-1]], "setPositions"),
            (["frequency": "hourly"], "frequency"),
            (["frequency": "weekly", "recurrenceEnd": ["endDate": "2026-12-31", "occurrenceCount": 3]], "recurrenceEnd"),
        ]
        for (rule, field) in cases {
            let store = FakeEventStore()
            let result = await call(ToolCatalog.createName, Self.with(["recurrenceRules": [rule]]), store: store)
            #expect(result.isError, "\(rule)")
            #expect(result.text.contains(field), "\(rule): \(result.text)")
            #expect(store.created.isEmpty)
        }
        let lastFriday = await call(
            ToolCatalog.createName,
            Self.with(["recurrenceRules": [[
                "frequency": "monthly", "daysOfTheWeek": [["dayOfTheWeek": "friday", "weekNumber": -1]],
            ]]]))
        #expect(!lastFriday.isError, "\(lastFriday.text)")
    }

    @Test("An alarm follows Apple's rules: one trigger, at or before the start, sound or email")
    func alarmRules() async {
        let cases: [(Value, String)] = [
            (["relativeOffset": 60], "after the start"),
            (["relativeOffset": -60, "absoluteDate": "2026-08-20T08:00"], "exactly one"),
            ([:], "exactly one"),
            (["relativeOffset": 0, "soundName": "Glass", "emailAddress": "someone@example.com"], "not both"),
            (["relativeOffset": 0, "proximity": "enter"], "structuredLocation"),
            (["relativeOffset": 0, "snooze": true], "snooze"),
        ]
        for (alarm, reason) in cases {
            let result = await call(ToolCatalog.createName, Self.with(["alarms": [alarm]]))
            #expect(result.isError, "\(alarm)")
            #expect(result.text.contains(reason), "\(alarm): \(result.text)")
        }
    }

    @Test("A URL or a time zone that cannot be read is refused, never dropped")
    func unreadableValues() async {
        let url = await call(ToolCatalog.createName, Self.with(["url": "ht tp://bad url"]))
        #expect(url.isError)
        let zone = await call(ToolCatalog.createName, Self.with(["timeZone": "Mars/Olympus"]))
        #expect(zone.isError)
        #expect(zone.text.contains("time zone"))
        let availability = await call(ToolCatalog.createName, Self.with(["availability": "notSupported"]))
        #expect(availability.isError)
    }

    // MARK: Update

    @Test("An update names the properties it changed, and empties text with \"\"")
    func updateChangesAndEmpties() async {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.updateName,
            ["eventIdentifier": "ev-past", "location": "", "notes": "", "alarms": [], "isAllDay": true], store: store)
        #expect(!result.isError, "\(result.text)")
        #expect(result.json["changedFields"] as? [String] == ["isAllDay", "location", "notes", "alarms"])
        let record = store.records.first { $0.id.eventIdentifier == "ev-past" }
        #expect(record?.location == nil)
        #expect(record?.notes == nil)
        #expect(record?.isAllDay == true)
    }

    @Test("An update with no property to change, or one that empties the title, is refused")
    func updateRefusals() async {
        let nothing = await call(ToolCatalog.updateName, ["eventIdentifier": "ev-past"])
        #expect(nothing.isError)
        let title = await call(ToolCatalog.updateName, ["eventIdentifier": "ev-past", "title": ""])
        #expect(title.isError)
        let start = await call(ToolCatalog.updateName, ["eventIdentifier": "ev-past", "startDate": .null])
        #expect(start.isError)
    }

    @Test("span defaults to thisEvent, futureEvents is passed through, and anything else is refused")
    func spans() async {
        let store = FakeEventStore()
        let occurrence: [String: Value] = [
            "eventIdentifier": "ev-series", "occurrenceDate": "2026-08-14T10:00:00-04:00", "title": "Renamed sync",
        ]
        _ = await call(ToolCatalog.updateName, occurrence, store: store)
        _ = await call(ToolCatalog.updateName, occurrence.merging(["span": "futureEvents"]) { _, new in new }, store: store)
        #expect(store.updated.map(\.span) == [.thisEvent, .futureEvents])
        let bad = await call(ToolCatalog.updateName, occurrence.merging(["span": "future"]) { _, new in new }, store: store)
        #expect(bad.isError)
        #expect(bad.text.contains("thisEvent, futureEvents"))
    }

    @Test("An event moves to another calendar; a read-only one, as source or target, is refused")
    func moves() async {
        let store = FakeEventStore()
        let moved = await call(
            ToolCatalog.updateName, ["eventIdentifier": "ev-past", "calendarIdentifier": "cal-personal"], store: store)
        #expect((moved.json["calendar"] as? [String: Any])?["title"] as? String == "Personal")
        let intoReadOnly = await call(
            ToolCatalog.updateName, ["eventIdentifier": "ev-past", "calendarIdentifier": "cal-holidays"], store: store)
        #expect(intoReadOnly.isError)
        let fromReadOnly = await call(ToolCatalog.updateName, ["eventIdentifier": "ev-holiday", "title": "X"], store: store)
        #expect(fromReadOnly.isError)
    }

    @Test("Recurrence is replaced by an update, and [] makes the event a single one")
    func recurrenceIsReplaced() async {
        let store = FakeEventStore()
        let occurrence: [String: Value] = ["eventIdentifier": "ev-series", "occurrenceDate": "2026-08-14T10:00:00-04:00"]
        let result = await call(
            ToolCatalog.updateName, occurrence.merging(["recurrenceRules": [], "span": "futureEvents"]) { _, new in new },
            store: store)
        #expect(!result.isError, "\(result.text)")
        #expect(store.updated.first?.changes.recurrenceRules == .cleared)
    }

    @Test("An id that names no event is refused by every tool that takes one, and nothing is written")
    func unknownEvent() async {
        let store = FakeEventStore()
        for (tool, extra) in [
            (ToolCatalog.getName, [:]), (ToolCatalog.updateName, ["title": "X"]),
            (ToolCatalog.deleteName, ["confirm": true]),
        ] as [(String, [String: Value])] {
            let result = await call(tool, ["eventIdentifier": "ev-none"].merging(extra) { _, new in new }, store: store)
            #expect(result.isError, "\(tool)")
            #expect(result.text.contains("calendar_search_events"), "\(tool)")
        }
        #expect(store.updated.isEmpty)
        #expect(store.deleted.isEmpty)
    }

    // MARK: Delete

    @Test("Delete without confirm=true changes nothing")
    func deleteNeedsConfirm() async {
        let store = FakeEventStore()
        let result = await call(ToolCatalog.deleteName, ["eventIdentifier": "ev-past"], store: store)
        #expect(result.isError)
        #expect(store.deleted.isEmpty)
    }

    @Test("Delete returns the removed event as calendar_get_event reads it")
    func deleteReturnsTheRecord() async {
        let store = FakeEventStore()
        let result = await call(ToolCatalog.deleteName, ["eventIdentifier": "ev-past", "confirm": true], store: store)
        let removed = result.json["removed"] as? [String: Any]
        #expect(removed?["title"] as? String == "Quarterly review")
        #expect(removed?["notes"] as? String == "Prepare Q2 figures.")
        #expect((removed?["attendees"] as? [Any])?.count == 1)
        #expect(store.deleted.map(\.id.eventIdentifier) == ["ev-past"])
    }
}
