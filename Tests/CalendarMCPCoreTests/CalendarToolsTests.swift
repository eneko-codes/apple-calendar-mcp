import Foundation
import Synchronization
import Testing

@testable import CalendarMCPCore

@Suite("Tool dispatch")
struct CalendarToolsTests {
    private static let readTools = [
        "calendar_status", "calendar_list_sources", "calendar_list_calendars",
        "calendar_search_events", "calendar_get_event",
    ]
    private static let destructiveTools = [
        "calendar_delete_event", "calendar_delete_calendar", "calendar_update_event", "calendar_update_calendar",
    ]

    @Test("Catalogue tools are well-formed and consistently classified")
    func catalogueIsWellFormedAndClassified() {
        let names = ToolCatalog.all().map(\.name)
        #expect(names.count == Set(names).count)
        #expect(names.count == 13)
        for tool in ToolCatalog.all() {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
            #expect(tool.annotations.readOnlyHint == Self.readTools.contains(tool.name), "\(tool.name)")
            #expect(tool.annotations.destructiveHint == Self.destructiveTools.contains(tool.name), "\(tool.name)")
            #expect(tool.name.hasPrefix("calendar_"), "\(tool.name)")
        }
    }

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

    @Test("A denied permission names the switch and where to find it")
    func deniedPermission() async {
        let result = await call(ToolCatalog.listCalendarsName, store: FakeEventStore(status: .denied))
        #expect(result.isError)
        #expect(result.text.contains("Privacy & Security → Calendars"))
    }

    @Test("Write-only access is refused with an explanation")
    func writeOnlyRefused() async {
        let result = await call(
            ToolCatalog.searchName, ["startDate": "2026-08-01", "endDate": "2026-09-01"],
            store: FakeEventStore(status: .writeOnly))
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
        #expect(result.json["changedFields"] as? [String] == ["title"])
        #expect((result.json["calendar"] as? [String: Any])?["title"] as? String == "Invented office")
        #expect(result.objects == [TouchedObject(name: "Invented office", identifier: "cal-work")])
        let nothing = await call(ToolCatalog.updateCalendarName, ["calendarIdentifier": "cal-work"], store: store)
        #expect(nothing.isError)
    }

    @Test("Deleting a calendar needs confirm=true, and then removes it with its events")
    func calendarIsDeleted() async {
        let store = FakeEventStore()
        let refused = await call(
            ToolCatalog.deleteCalendarName, ["calendarIdentifier": "cal-work", "expected_name": "Work"], store: store)
        #expect(refused.isError)
        #expect(refused.text.contains("requires confirm=true"))
        #expect(store.removedCalendars.isEmpty)

        let result = await call(
            ToolCatalog.deleteCalendarName,
            ["calendarIdentifier": "cal-work", "expected_name": " WORK ", "confirm": true], store: store)
        #expect(!result.isError)
        #expect((result.json["removed"] as? [String: Any])?["title"] as? String == "Work")
        #expect(store.removedCalendars == ["cal-work"])
        #expect(!store.records.contains { $0.calendar.calendarIdentifier == "cal-work" })
        #expect(result.notices.isEmpty)
        #expect(result.objects == [TouchedObject(name: "Work", identifier: "cal-work")])
    }

    @Test("A calendar is not deleted when its title is not the one expected, and both titles are named")
    func calendarNameMismatch() async {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.deleteCalendarName,
            ["calendarIdentifier": "cal-work", "expected_name": "Personal", "confirm": true], store: store)
        #expect(result.isError)
        #expect(result.text.contains("'Work'") && result.text.contains("'Personal'"))
        #expect(result.failure == "ToolError.nameMismatch")
        #expect(result.objects == [TouchedObject(name: "Work", identifier: "cal-work")])
        #expect(store.removedCalendars.isEmpty)
        #expect(store.records.contains { $0.calendar.calendarIdentifier == "cal-work" })
    }

    @Test("Deleting a mixed calendar says that EventKit keeps it for its reminders")
    func mixedCalendarIsKept() async {
        var mixed = Fixtures.calendar("cal-mixed", "Mixed")
        mixed.allowedEntityTypes = ["event", "reminder"]
        let store = FakeEventStore(calendars: Fixtures.calendars + [mixed], events: [])
        let result = await call(
            ToolCatalog.deleteCalendarName,
            ["calendarIdentifier": "cal-mixed", "expected_name": "Mixed", "confirm": true], store: store)
        #expect(!result.isError)
        #expect(result.notices.contains("Only its events were removed"))
    }

    @Test("A calendar that does not exist is refused by update and delete, and nothing is removed")
    func unknownCalendar() async {
        let store = FakeEventStore()
        let update = await call(
            ToolCatalog.updateCalendarName, ["calendarIdentifier": "cal-none", "title": "X"], store: store)
        #expect(update.isError)
        #expect(update.text.contains("cal-none"))
        let delete = await call(
            ToolCatalog.deleteCalendarName,
            ["calendarIdentifier": "cal-none", "expected_name": "None", "confirm": true], store: store)
        #expect(delete.isError)
        #expect(delete.text.contains("calendar_list_calendars"))
        #expect(store.removedCalendars.isEmpty)
    }

    @Test("Calendars are listed for the sources named, and an unknown source is refused")
    func calendarsBySource() async {
        let store = FakeEventStore()
        let result = await call(ToolCatalog.listCalendarsName, ["sourceIdentifiers": ["src-subscribed"]], store: store)
        let calendars = result.json["calendars"] as? [[String: Any]] ?? []
        #expect(calendars.map { $0["calendarIdentifier"] as? String } == ["cal-holidays"])
        #expect(store.calendarQueries == [["src-subscribed"]])

        let unknown = await call(ToolCatalog.listCalendarsName, ["sourceIdentifiers": ["src-none"]])
        #expect(unknown.isError)
        let empty = await call(ToolCatalog.listCalendarsName, ["sourceIdentifiers": []])
        #expect(empty.isError)
    }

    @Test("Refreshing sources asks EventKit once")
    func sourcesAreRefreshed() async {
        let store = FakeEventStore()
        let result = await call(ToolCatalog.refreshSourcesName, store: store)
        #expect(result.json["refreshSourcesIfNecessary"] as? String == "requested")
        #expect((result.json["sources"] as? [[String: Any]])?.map { $0["title"] as? String } == ["iCloud", "Subscribed Calendars"])
        #expect(result.objects.map(\.name) == ["iCloud", "Subscribed Calendars"])
        #expect(store.refreshes == 1)
    }

    @Test("Refreshing names at most one page of sources, and says how many there are")
    func refreshNamesAPageOfSources() async {
        let many = (1...(Configuration.defaultSourceLimit + 5)).map {
            SourceRecord(sourceIdentifier: "src-\($0)", title: "Account \(String(format: "%03d", $0))", sourceType: "calDAV")
        }
        let result = await call(ToolCatalog.refreshSourcesName, store: FakeEventStore(sources: many))
        #expect(result.notices == "\(Configuration.defaultSourceLimit) of \(many.count) sources are named here. calendar_list_sources lists every source.")
        #expect((result.json["sources"] as? [Any])?.count == Configuration.defaultSourceLimit)
        #expect(result.objects.count == Configuration.defaultSourceLimit)
    }

    @Test("Search echoes the range and time zone it used, and rows carry EventKit's properties")
    func searchRows() async {
        let result = await call(ToolCatalog.searchName, ["startDate": "2026-08-01", "endDate": "2026-09-01"])
        #expect(result.json["startDate"] as? String == "2026-08-01T00:00:00-04:00")
        #expect(result.json["endDate"] as? String == "2026-09-01T00:00:00-04:00")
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
        #expect(dentist["calendarItemIdentifier"] as? String == "item-ev-future")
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

    @Test("Search needs both dates, and refuses an argument it does not take")
    func searchNeedsBothDates() async {
        let onlyStart = await call(ToolCatalog.searchName, ["startDate": "2026-08-01"])
        #expect(onlyStart.isError)
        let onlyEnd = await call(ToolCatalog.searchName, ["endDate": "2026-08-01"])
        #expect(onlyEnd.isError)
        let stray = await call(
            ToolCatalog.searchName, ["startDate": "2026-08-01", "endDate": "2026-09-01", "text": "dentist"])
        #expect(stray.isError)
    }

    private static func ids(_ result: ToolResult) -> [String] {
        (result.json["events"] as? [[String: Any]] ?? []).compactMap { $0["eventIdentifier"] as? String }
    }

    @Test("query matches the title, location, notes and url, ignoring case and diacritics")
    func queryFields() async {
        let store = FakeEventStore(events: [
            Fixtures.event(id: "by-title", title: "Reunión de equipo", start: Fixtures.date(2026, 8, 3, 9), end: Fixtures.date(2026, 8, 3, 10)),
            Fixtures.event(id: "by-location", title: "A", start: Fixtures.date(2026, 8, 4, 9), end: Fixtures.date(2026, 8, 4, 10), location: "Sala Ejemplo"),
            Fixtures.event(id: "by-notes", title: "B", start: Fixtures.date(2026, 8, 5, 9), end: Fixtures.date(2026, 8, 5, 10), notes: "Bring the Budget sheet"),
            Fixtures.event(id: "by-url", title: "C", start: Fixtures.date(2026, 8, 6, 9), end: Fixtures.date(2026, 8, 6, 10), url: "https://example.com/zebra"),
        ])
        let range: [String: Value] = ["startDate": "2026-08-01", "endDate": "2026-09-01"]
        for (query, expected) in [
            ("REUNION", "by-title"), ("ejemplo", "by-location"), ("budget", "by-notes"), ("zebra", "by-url"),
        ] {
            let result = await call(
                ToolCatalog.searchName, range.merging(["query": .string(query)]) { _, new in new }, store: store)
            #expect(Self.ids(result) == [expected], "\(query)")
        }
        let none = await call(
            ToolCatalog.searchName, range.merging(["query": "nothing here"]) { _, new in new }, store: store)
        #expect(!none.isError)
        #expect(Self.ids(none).isEmpty)
        #expect(none.notices.hasPrefix("No event whose title, location, notes or url contain the query overlaps "))
        #expect(none.notices.contains("does not show that none exists outside that range or in other calendars"))
        #expect(none.json["query"] as? String == "nothing here")
    }

    @Test("A title longer than the clip is said to be cut, with the tool that gives it whole")
    func longTitleMismatchSaysSo() async {
        let title = String(repeating: "T", count: 200)
        let event = Fixtures.event(
            id: "ev-long", title: title, start: Fixtures.date(2026, 8, 10, 9, 0), end: Fixtures.date(2026, 8, 10, 10, 0))
        let store = FakeEventStore(events: [event])
        let result = await call(
            ToolCatalog.deleteName, ["eventIdentifier": "ev-long", "expected_name": "Short", "confirm": true], store: store)
        #expect(result.isError)
        #expect(result.text.contains("calendar_get_event gives it whole"))
        let whole = await call(
            ToolCatalog.deleteName, ["eventIdentifier": "ev-long", "expected_name": .string(title), "confirm": true],
            store: store)
        #expect(!whole.isError)
    }

    @Test("Paging and totals count the matches, not the events EventKit returned")
    func queryPaging() async {
        let events = (0..<10).map { index in
            Fixtures.event(
                id: "ev-\(index)", title: index % 2 == 0 ? "Match \(index)" : "Other \(index)",
                start: Fixtures.date(2026, 8, 3 + index, 9), end: Fixtures.date(2026, 8, 3 + index, 10))
        }
        let store = FakeEventStore(events: events)
        let range: [String: Value] = ["startDate": "2026-08-01", "endDate": "2026-09-01", "query": "match", "limit": 2]
        let first = await call(ToolCatalog.searchName, range, store: store)
        #expect(Self.ids(first) == ["ev-0", "ev-2"])
        #expect(first.notices.contains("Showing 1–2 of 5 events"))
        let second = await call(
            ToolCatalog.searchName, range.merging(["offset": 4]) { _, new in new }, store: store)
        #expect(Self.ids(second) == ["ev-8"])
        #expect(second.notices.contains("Showing 5–5 of 5 events"))
    }

    @Test("When the reach ends before the range does, a query says where the scan stopped")
    func queryCeiling() async {
        let from = Fixtures.date(2026, 8, 1)
        let reach = Fixtures.calendar.date(byAdding: .day, value: Configuration.longestScanDays, to: from)!
        let store = FakeEventStore(events: [
            Fixtures.event(id: "near", title: "Match", start: Fixtures.date(2026, 9, 1, 9), end: Fixtures.date(2026, 9, 1, 10)),
            Fixtures.event(id: "skipped", title: "Other", start: Fixtures.date(2026, 9, 2, 9), end: Fixtures.date(2026, 9, 2, 10)),
        ])
        let end = Fixtures.calendar.date(byAdding: .day, value: 90, to: reach)!
        let result = await call(
            ToolCatalog.searchName,
            ["startDate": "2026-08-01", "endDate": .string(Format(calendar: Fixtures.calendar).date(end).stringValue ?? ""), "query": "match"],
            store: store)
        #expect(Self.ids(result) == ["near"])
        #expect(result.notices.contains("The scan stopped after 2 events; more may exist."))
        #expect(result.notices.contains("startDate="))
    }

    @Test("An empty query is the same as none")
    func emptyQuery() async {
        let result = await call(
            ToolCatalog.searchName, ["startDate": "2026-08-01", "endDate": "2026-09-01", "query": " "])
        #expect(Self.ids(result).count == 5)
    }

    @Test("A page filled by exactly the matches there are claims no more, because the scan went on to the end")
    func queryFillingThePageExactly() async {
        let store = FakeEventStore(events: [
            Fixtures.event(id: "one", title: "Match", start: Fixtures.date(2026, 2, 1, 9), end: Fixtures.date(2026, 2, 1, 10)),
            Fixtures.event(id: "two", title: "Match", start: Fixtures.date(2026, 2, 2, 9), end: Fixtures.date(2026, 2, 2, 10)),
            Fixtures.event(id: "other", title: "Other", start: Fixtures.date(2027, 8, 1, 9), end: Fixtures.date(2027, 8, 1, 10)),
        ])
        let result = await call(
            ToolCatalog.searchName,
            ["startDate": "2026-01-01", "endDate": "2028-12-30", "query": "match", "limit": 2], store: store)
        #expect(Self.ids(result) == ["one", "two"])
        #expect(result.notices.isEmpty)
        #expect(store.searches.count == 3)
    }

    @Test("A query is trimmed before it is used and echoed as used, and must be text")
    func queryIsTrimmedAndTyped() async {
        let store = FakeEventStore(events: [
            Fixtures.event(id: "ev-1", title: "Dentist", start: Fixtures.date(2026, 8, 3, 9), end: Fixtures.date(2026, 8, 3, 10)),
            Fixtures.event(id: "ev-2", title: "Standup", start: Fixtures.date(2026, 8, 4, 9), end: Fixtures.date(2026, 8, 4, 10)),
        ])
        let range: [String: Value] = ["startDate": "2026-08-01", "endDate": "2026-09-01"]
        let padded = await call(
            ToolCatalog.searchName, range.merging(["query": "  dentist \n"]) { _, new in new }, store: store)
        #expect(Self.ids(padded) == ["ev-1"])
        #expect(padded.json["query"] as? String == "dentist")
        let withoutQuery = await call(ToolCatalog.searchName, range, store: store)
        #expect(withoutQuery.json["query"] is NSNull)
        let number = await call(ToolCatalog.searchName, range.merging(["query": 7]) { _, new in new }, store: store)
        #expect(number.isError)
        #expect(number.text.contains("text was expected"))
    }

    @Test("A query combines with calendarIdentifiers: the calendar narrows what the text then filters")
    func queryWithCalendars() async {
        let store = FakeEventStore(events: [
            Fixtures.event(id: "work-match", title: "Match", start: Fixtures.date(2026, 8, 3, 9), end: Fixtures.date(2026, 8, 3, 10)),
            Fixtures.event(
                id: "personal-match", title: "Match", start: Fixtures.date(2026, 8, 4, 9), end: Fixtures.date(2026, 8, 4, 10),
                calendar: Fixtures.personal),
            Fixtures.event(
                id: "personal-other", title: "Other", start: Fixtures.date(2026, 8, 5, 9), end: Fixtures.date(2026, 8, 5, 10),
                calendar: Fixtures.personal),
        ])
        let result = await call(
            ToolCatalog.searchName,
            ["startDate": "2026-08-01", "endDate": "2026-09-01", "query": "match", "calendarIdentifiers": ["cal-personal"]],
            store: store)
        #expect(Self.ids(result) == ["personal-match"])
        #expect(store.searches.first?.calendars == ["cal-personal"])
    }

    @Test("A query over several pieces of the range finds a match in each, an event across a boundary once, and counts exactly")
    func queryAcrossPieces() async {
        let from = Fixtures.date(2026, 1, 1)
        let boundary = Fixtures.calendar.date(byAdding: .day, value: Configuration.scanChunkDays, to: from)!
        let later = Fixtures.calendar.date(byAdding: .day, value: Configuration.scanChunkDays, to: boundary)!
        func day(_ offset: Int, of date: Date) -> Date { Fixtures.calendar.date(byAdding: .day, value: offset, to: date)! }
        let store = FakeEventStore(events: [
            Fixtures.event(id: "first", title: "Match one", start: day(10, of: from), end: day(10, of: from).addingTimeInterval(3600)),
            Fixtures.event(id: "across", title: "Match across", start: day(-3, of: boundary), end: day(3, of: boundary)),
            Fixtures.event(id: "skipped", title: "Nothing", start: day(1, of: boundary), end: day(1, of: boundary).addingTimeInterval(3600)),
            Fixtures.event(id: "second", title: "Match two", start: day(20, of: later), end: day(20, of: later).addingTimeInterval(3600)),
        ])
        let end = Fixtures.calendar.date(byAdding: .day, value: Configuration.scanChunkDays, to: later)!
        let result = await call(
            ToolCatalog.searchName,
            ["startDate": "2026-01-01", "endDate": .string(Format(calendar: Fixtures.calendar).date(end).stringValue ?? ""), "query": "match"],
            store: store)
        #expect(Self.ids(result) == ["first", "across", "second"])
        #expect(result.notices.isEmpty)
        #expect(store.searches.count == 3)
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

        let unknown = await call(
            ToolCatalog.searchName,
            ["startDate": "2026-08-01", "endDate": "2026-09-01", "calendarIdentifiers": ["cal-personal", "cal-none"]])
        #expect(unknown.isError)
        #expect(unknown.text.contains("cal-none"))
    }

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

    @Test("A recurrence rule carries its calendarIdentifier, null when EventKit has none")
    func ruleCalendarIdentifier() async {
        var event = Fixtures.event(
            id: "ev-rule", title: "Rule", start: Fixtures.date(2026, 8, 1), end: Fixtures.date(2026, 8, 2), recurring: true)
        event.recurrenceRules = [
            RecurrenceRule(frequency: "weekly", calendarIdentifier: "rule-1"), RecurrenceRule(frequency: "daily"),
        ]
        let result = await call(
            ToolCatalog.getName,
            ["eventIdentifier": "ev-rule", "occurrenceDate": "2026-08-01T00:00:00-04:00"],
            store: FakeEventStore(events: [event]))
        let rules = result.json["recurrenceRules"] as? [[String: Any]] ?? []
        #expect(rules.first?["calendarIdentifier"] as? String == "rule-1")
        #expect(rules.last?["calendarIdentifier"] is NSNull)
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

    @Test("An event is read by calendarItemIdentifier, and the call names exactly one identifier")
    func calendarItemIdentifier() async {
        let found = await call(ToolCatalog.getName, ["calendarItemIdentifier": "item-ev-future"])
        #expect(found.json["eventIdentifier"] as? String == "ev-future")
        let missing = await call(ToolCatalog.getName, ["calendarItemIdentifier": "item-none"])
        #expect(missing.isError)
        #expect(missing.text.contains("calendarItemIdentifier"))
        let none = await call(ToolCatalog.getName, [:])
        #expect(none.isError)
        let withOccurrence = await call(
            ToolCatalog.getName, ["calendarItemIdentifier": "item-ev-series", "occurrenceDate": "2026-08-14T10:00:00-04:00"])
        #expect(withOccurrence.isError)
    }

    @Test("An unknown tool name is refused")
    func unknownTool() async {
        let result = await call("calendar_frobnicate")
        #expect(result.isError)
    }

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
                "isAllDay": false, "timeZone": "Europe/Paris", "notes": "Invented agenda", "url": "https://example.com/plan",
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
        #expect(changes.timeZone == .set("Europe/Paris"))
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
        #expect(result.json["timeZone"] as? String == "Europe/Paris")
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
            ToolCatalog.moveName,
            ["eventIdentifier": "ev-past", "calendarIdentifier": "cal-personal", "expected_name": "Quarterly review"],
            store: store)
        #expect((moved.json["calendar"] as? [String: Any])?["title"] as? String == "Personal")
        let intoReadOnly = await call(
            ToolCatalog.moveName,
            ["eventIdentifier": "ev-past", "calendarIdentifier": "cal-holidays", "expected_name": "Quarterly review"],
            store: store)
        #expect(intoReadOnly.isError)
        let fromReadOnly = await call(ToolCatalog.updateName, ["eventIdentifier": "ev-holiday", "title": "X"], store: store)
        #expect(fromReadOnly.isError)
    }

    @Test("An event is not moved without expected_name, nor when its title is not the one expected")
    func movesNeedTheName() async {
        let store = FakeEventStore()
        let move: [String: Value] = ["eventIdentifier": "ev-past", "calendarIdentifier": "cal-personal"]
        let missing = await call(ToolCatalog.moveName, move, store: store)
        #expect(missing.isError)
        #expect(missing.failure == "ToolError.missingArgument")
        let wrong = await call(
            ToolCatalog.moveName, move.merging(["expected_name": "Dentist"]) { _, new in new }, store: store)
        #expect(wrong.isError)
        #expect(wrong.failure == "ToolError.nameMismatch")
        #expect(wrong.text.contains("'Quarterly review'") && wrong.text.contains("'Dentist'"))
        #expect(wrong.objects == [TouchedObject(name: "Quarterly review", identifier: "ev-past")])
        #expect(store.updated.isEmpty)
    }

    @Test("An update refuses a calendar and names the tool that moves an event")
    func updateDoesNotMove() async {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.updateName, ["eventIdentifier": "ev-past", "calendarIdentifier": "cal-personal"], store: store)
        #expect(result.isError)
        #expect(result.text.contains(ToolCatalog.moveName))
        #expect(store.updated.isEmpty)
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
            (ToolCatalog.deleteName, ["confirm": true, "expected_name": "Nothing"]),
        ] as [(String, [String: Value])] {
            let result = await call(tool, ["eventIdentifier": "ev-none"].merging(extra) { _, new in new }, store: store)
            #expect(result.isError, "\(tool)")
            #expect(result.text.contains("calendar_search_events"), "\(tool)")
        }
        #expect(store.updated.isEmpty)
        #expect(store.deleted.isEmpty)
    }

    @Test("Delete without confirm=true changes nothing")
    func deleteNeedsConfirm() async {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.deleteName, ["eventIdentifier": "ev-past", "expected_name": "Quarterly review"], store: store)
        #expect(result.isError)
        #expect(result.text.contains("requires confirm=true"))
        #expect(store.deleted.isEmpty)
    }

    @Test("Delete without expected_name, or with another title, changes nothing and names both titles")
    func deleteNeedsTheName() async {
        let store = FakeEventStore()
        let missing = await call(ToolCatalog.deleteName, ["eventIdentifier": "ev-past", "confirm": true], store: store)
        #expect(missing.isError)
        #expect(missing.text.contains("expected_name"))
        let wrong = await call(
            ToolCatalog.deleteName, ["eventIdentifier": "ev-past", "expected_name": "Dentist", "confirm": true],
            store: store)
        #expect(wrong.isError)
        #expect(wrong.failure == "ToolError.nameMismatch")
        #expect(wrong.text.contains("'Quarterly review'") && wrong.text.contains("'Dentist'"))
        #expect(wrong.objects == [TouchedObject(name: "Quarterly review", identifier: "ev-past")])
        #expect(store.deleted.isEmpty)
        #expect(store.records.contains { $0.id.eventIdentifier == "ev-past" })
    }

    @Test("An occurrence of a repeating event is named with its title and date, and expected_name is the title")
    func occurrenceIsNamedWithItsDate() async {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.deleteName,
            [
                "eventIdentifier": "ev-series", "occurrenceDate": "2026-08-14T10:00:00-04:00",
                "expected_name": "weekly sync", "confirm": true,
            ], store: store)
        #expect(!result.isError, "\(result.text)")
        #expect(result.objects == [TouchedObject(name: "Weekly sync (2026-08-14)", identifier: "ev-series")])
        #expect(store.deleted.map(\.span) == [.thisEvent])
    }

    @Test("Delete returns the removed event as calendar_get_event reads it")
    func deleteReturnsTheRecord() async {
        let store = FakeEventStore()
        let result = await call(
            ToolCatalog.deleteName, ["eventIdentifier": "ev-past", "expected_name": "Quarterly review", "confirm": true],
            store: store)
        let removed = result.json["removed"] as? [String: Any]
        #expect(removed?["title"] as? String == "Quarterly review")
        #expect(removed?["notes"] as? String == "Prepare Q2 figures.")
        #expect((removed?["attendees"] as? [Any])?.count == 1)
        #expect(store.deleted.map(\.id.eventIdentifier) == ["ev-past"])
    }

    @Test("A call refused for its arguments never asks macOS for access")
    func refusalsComeBeforeAccess() async {
        let store = FakeEventStore(status: .notDetermined)
        let calls: [(String, [String: Value])] = [
            (ToolCatalog.deleteName, ["eventIdentifier": "ev-past", "expected_name": "Quarterly review"]),
            (ToolCatalog.deleteName, ["eventIdentifier": "ev-past", "confirm": true]),
            (ToolCatalog.deleteCalendarName, ["calendarIdentifier": "cal-work", "expected_name": "Work"]),
            (ToolCatalog.updateName, ["eventIdentifier": "ev-past", "calendarIdentifier": "cal-work"]),
            (ToolCatalog.searchName, ["startDate": "2026-08-01"]),
            (ToolCatalog.listCalendarsName, ["from_date": "2026-08-01"]),
        ]
        for (tool, arguments) in calls {
            let result = await call(tool, arguments, store: store)
            #expect(result.isError, "\(tool) \(arguments)")
        }
        #expect(store.accessRequests == 0)
        #expect(store.deleted.isEmpty && store.removedCalendars.isEmpty && store.updated.isEmpty)
    }

    @Test("Every result names what it shows or touched, with its identifier")
    func resultsNameTheirObjects() async {
        let status = await call(ToolCatalog.statusName)
        #expect(status.objects.isEmpty)
        let sources = await call(ToolCatalog.listSourcesName)
        #expect(sources.objects.map(\.name) == ["iCloud", "Subscribed Calendars"])
        let calendars = await call(ToolCatalog.listCalendarsName)
        #expect(calendars.objects.contains(TouchedObject(name: "Work", identifier: "cal-work")))
        let search = await call(ToolCatalog.searchName, ["startDate": "2026-08-01", "endDate": "2026-09-01"])
        #expect(search.objects.contains(TouchedObject(name: "Dentist", identifier: "ev-future")))
        #expect(search.objects.contains(TouchedObject(name: "Weekly sync (2026-08-14)", identifier: "ev-series")))
        let read = await call(ToolCatalog.getName, ["eventIdentifier": "ev-future"])
        #expect(read.objects == [TouchedObject(name: "Dentist", identifier: "ev-future")])
        let created = await call(
            ToolCatalog.createName, ["title": "Invented talk", "startDate": "2026-08-20T09:00", "endDate": "2026-08-20T10:00"])
        #expect(created.objects.map(\.name) == ["Invented talk"])
        let made = await call(ToolCatalog.createCalendarName, ["title": "Invented", "sourceIdentifier": "src-icloud"])
        #expect(made.objects.map(\.name) == ["Invented"])
    }

    @Test("The log of a deletion names the event before and after, and never its text")
    func deletionIsLogged() async throws {
        let lines = Mutex<[String]>([])
        let tools = CalendarTools(store: FakeEventStore(), calendar: Fixtures.calendar)
        let handler = CalendarMCPServer.handler(tools: tools, log: { line in lines.withLock { $0.append(line) } })
        _ = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"calendar_delete_event","arguments":{"eventIdentifier":"ev-past","expected_name":"Quarterly review","confirm":true}}}"#)
        let written = lines.withLock { $0 }
        #expect(written.count == 2)
        let first = try #require(written.first)
        let last = try #require(written.last)
        let begin = try #require(try JSONDecoder().decode(Value.self, from: Data(first.utf8)).objectValue)
        let end = try #require(try JSONDecoder().decode(Value.self, from: Data(last.utf8)).objectValue)
        #expect(begin["phase"] == "begin" && end["phase"] == "end")
        #expect(begin["objects"] == [["name": "Quarterly review"]])
        #expect(end["objects"] == [["name": "Quarterly review", "identifier": "ev-past"]])
        #expect(end["effect"] == "delete" && end["object"] == "event" && end["outcome"] == "done")
        #expect(!written.joined().contains("Prepare Q2 figures"))
    }
}
