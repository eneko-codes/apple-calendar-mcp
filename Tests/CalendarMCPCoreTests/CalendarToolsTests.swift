import Foundation
import Testing

@testable import CalendarMCPCore

/// Drives the tool layer end to end against `FakeEventStore`. No test in this file
/// touches EventKit, so the suite runs with no permissions and no calendar — which is
/// the point.
@Suite("Tool dispatch")
struct CalendarToolsTests {

    // MARK: Catalogue

    /// One pass over the catalogue for everything that must hold for every tool: a
    /// unique name, a real title and description, annotations that match what the tool
    /// actually does, and a name that starts with the app.
    @Test("Catalogue tools are well-formed and consistently classified")
    func catalogueIsWellFormedAndClassified() {
        let names = ToolCatalog.all().map(\.name)
        #expect(names.count == Set(names).count)

        let reads = ["calendar_status", "calendar_list_calendars", "calendar_search_events", "calendar_get_event"]
        for tool in ToolCatalog.all() {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")

            let isRead = reads.contains(tool.name)
            #expect(tool.annotations.readOnlyHint == isRead, "\(tool.name)")
            #expect(tool.annotations.destructiveHint == (tool.name == "calendar_delete_event"))

            #expect(tool.name.hasPrefix("calendar_"), "\(tool.name)")
        }
    }

    /// Claude Desktop's schema sanitiser drops a property whose `type` is a union such
    /// as `["array", "null"]`, replacing the whole subtree with `{}`. The model then
    /// serialises an array argument to a string and `Arguments` rejects it. Text fields
    /// hide the fault, because an untyped string still arrives as a string, so only an
    /// array such as `alarms` shows it. Nothing downstream of the client can catch this,
    /// so it is caught here.
    @Test("No property declares its type as a union")
    func schemasDeclareScalarTypes() {
        func walk(_ value: Value, path: String) {
            guard let node = value.objectValue else { return }
            if let declared = node["type"] {
                #expect(
                    declared.stringValue != nil,
                    "\(path): type must be a single string, not a union")
            }
            for (key, child) in node["properties"]?.objectValue ?? [:] {
                walk(child, path: "\(path).\(key)")
            }
            if let items = node["items"] { walk(items, path: "\(path)[]") }
        }
        for tool in ToolCatalog.all() { walk(tool.inputSchema, path: tool.name) }
    }

    // MARK: Identifiers

    /// The composite id is the whole reason a single occurrence can be addressed.
    @Test("An occurrence id round-trips through encode and decode")
    func occurrenceIDRoundTrips() {
        let start = Fixtures.date(2026, 8, 14, 10, 0)
        let id = EventID(seriesIdentifier: "abc-123", occurrenceStart: start)
        let decoded = EventID.decode(id.encoded)
        #expect(decoded.seriesIdentifier == "abc-123")
        #expect(decoded.occurrenceStart.map { abs($0.timeIntervalSince(start)) < 1 } == true)
    }

    /// CalDAV identifiers can contain the separator, so decoding splits on the last one
    /// and only when the tail actually parses as a timestamp.
    @Test("An identifier containing the separator is not mangled")
    func separatorInIdentifierSurvives() {
        let plain = EventID.decode("weird|identifier|not-a-date")
        #expect(plain.seriesIdentifier == "weird|identifier|not-a-date")
        #expect(plain.occurrenceStart == nil)

        let start = Fixtures.date(2026, 8, 14, 10, 0)
        let composite = EventID(seriesIdentifier: "weird|id", occurrenceStart: start)
        #expect(EventID.decode(composite.encoded).seriesIdentifier == "weird|id")
    }

    // MARK: Dates

    @Test("The three accepted date forms parse, and nothing else does")
    func dateFormsParse() throws {
        let calendar = Fixtures.calendar
        let day = try DateParsing.parse("2026-08-12", argument: "from", calendar: calendar)
        #expect(day.isDateOnly)

        let local = try DateParsing.parse("2026-08-12T09:00", argument: "from", calendar: calendar)
        #expect(!local.isDateOnly)
        #expect(local.date == Fixtures.date(2026, 8, 12, 9, 0))

        let absolute = try DateParsing.parse(
            "2026-08-12T09:00:00-04:00", argument: "from", calendar: calendar)
        #expect(absolute.date == Fixtures.date(2026, 8, 12, 9, 0))

        // Each exercises a distinct rejection branch: wrong shape entirely, an
        // in-range-looking value that fails a numeric bound, and the right shape with
        // the wrong date/time separator.
        for bad in ["12/08/2026", "2026-13-01", "2026-08-12 09:00"] {
            #expect(throws: ToolError.self) {
                try DateParsing.parse(bad, argument: "from", calendar: calendar)
            }
        }
    }

    @Test("Alarm offsets parse into signed minutes")
    func alarmOffsetsParse() throws {
        #expect(try Arguments.alarmMinutes("-15m") == -15)
        #expect(try Arguments.alarmMinutes("-1h") == -60)
        #expect(try Arguments.alarmMinutes("-1d") == -1440)
        #expect(try Arguments.alarmMinutes("0") == 0)
        #expect(throws: ToolError.self) { try Arguments.alarmMinutes("soon") }
        // A number of days no Int can hold in minutes is refused, not multiplied.
        #expect(throws: ToolError.alarmTooFar) { try Arguments.alarmMinutes("9223372036854775807d") }
        let limit = Configuration.alarmMinutesRange.upperBound
        #expect(try Arguments.alarmMinutes("\(limit)m") == limit)
        #expect(throws: ToolError.alarmTooFar) { try Arguments.alarmMinutes("\(limit + 1)m") }
        #expect(throws: ToolError.alarmTooFar) { try Arguments.alarmMinutes("-\(limit + 1)") }
    }

    // MARK: Permissions

    @Test("A denied permission names the switch and where to find it")
    func deniedPermissionExplainsItself() async {
        let store = FakeEventStore(status: .denied)
        let result = await call("calendar_list_calendars", store: store)
        #expect(result.isError)
        #expect(result.text.contains("System Settings"))
        #expect(result.text.contains("apple-calendar-mcp"))
    }

    /// Write-only is the trap macOS 14 introduced: it looks granted but cannot read.
    @Test("Write-only access is refused with an explanation")
    func writeOnlyIsNotEnough() async {
        let store = FakeEventStore(status: .writeOnly)
        let result = await call("calendar_list_calendars", store: store)
        #expect(result.isError)
        #expect(result.text.contains("write-only") || result.text.contains("Write-only"))
        #expect(result.text.contains("full access"))
    }

    @Test("calendar_status reports without needing permission")
    func statusWorksWhileDenied() async {
        let store = FakeEventStore(status: .denied)
        let result = await call("calendar_status", store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Calendar permission: DENIED.\n\n"))
        #expect(result.text.contains("Privacy & Security → Calendars"))
        #expect(store.accessRequests == 0)
    }

    @Test("calendar_status with access granted reports it, the binary and the sizes, and no remedy")
    func statusWhenGranted() async {
        let result = await call("calendar_status")
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Calendar permission: GRANTED (full access).\n\n"))
        #expect(result.text.contains("  binary "))
        #expect(result.text.contains("  time zone      America/New_York"))
        #expect(!result.text.contains("System Settings"))
    }

    @Test("The first call that needs data asks for access, and goes on once it is granted")
    func accessIsRequestedOnce() async {
        let store = FakeEventStore(status: .notDetermined)
        let result = await call("calendar_list_calendars", store: store)
        #expect(!result.isError)
        #expect(store.accessRequests == 1)
        #expect(result.text.hasPrefix("3 calendars, ordered by name, then account"))
    }

    @Test("A consent request that fails is reported with its reason, not as a missing grant")
    func failedAccessRequestIsReported() async {
        let store = FakeEventStore(status: .notDetermined)
        store.requestAccessError = NSError(
            domain: "EKErrorDomain", code: 29,
            userInfo: [NSLocalizedDescriptionKey: "Invented consent failure"])
        let result = await call("calendar_list_calendars", store: store)
        #expect(result.isError)
        #expect(result.text == "Calendar returned an error: Invented consent failure")
    }

    // MARK: Search

    @Test("Search echoes the range and time zone it used")
    func searchEchoesRange() async {
        let result = await call(
            "calendar_search_events", ["from_date": .string("2026-08-01"), "to_date": .string("2026-08-31")])
        #expect(!result.isError)
        #expect(result.text.contains("2026-08-01 → 2026-08-31"))
        #expect(result.text.contains("America/New_York"))
    }

    @Test("A recurring hit is marked and carries an occurrence id")
    func recurringHitIsMarked() async {
        let result = await call(
            "calendar_search_events", ["from_date": .string("2026-08-13"), "to_date": .string("2026-08-15")])
        #expect(result.text.contains("Weekly sync  [Work]  series  id=ev-series|"))
    }

    @Test("A page that does not hold every match says so before the data, with the next call")
    func truncationIsAnnounced() async {
        let result = await call(
            "calendar_search_events",
            ["from_date": .string("2026-08-01"), "to_date": .string("2026-08-31"), "limit": .int(2)])
        #expect(result.text.hasPrefix("Showing 1–2 of 5 events. Pass offset=2 for the next page.\n\n"))
    }

    @Test("A range that runs backwards is refused, with the form expected")
    func backwardsRangeIsRefused() async {
        let result = await call(
            "calendar_search_events", ["from_date": .string("2026-08-31"), "to_date": .string("2026-08-01")])
        #expect(result.isError)
        #expect(result.text.contains("'to_date' is before 'from_date'"))
        #expect(result.text.contains("from_date=2026-08-01 and to_date=2026-08-31"))
    }

    // MARK: Editing past events

    @Test("An event that has ended can be updated")
    func pastEventCanBeUpdated() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_update_event", ["id": .string("ev-past"), "title": .string("Rewritten")],
            store: store)
        #expect(!result.isError)
        #expect(store.updated.count == 1)
    }

    @Test("An event that has ended can be deleted")
    func pastEventCanBeDeleted() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_delete_event", ["id": .string("ev-past"), "confirm": .bool(true)], store: store)
        #expect(!result.isError)
        #expect(store.deleted.count == 1)
    }

    @Test("An event in progress can be edited")
    func runningEventIsEditable() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_update_event", ["id": .string("ev-running"), "end": .string("2026-08-09T13:00")],
            store: store)
        #expect(!result.isError)
        #expect(store.updated.count == 1)
    }

    @Test("A read-only calendar refuses writes")
    func readOnlyCalendarRefusesWrites() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_update_event", ["id": .string("ev-holiday"), "title": .string("Nope")], store: store)
        #expect(result.isError)
        #expect(result.text.contains("read-only"))
        #expect(store.updated.isEmpty)
    }

    // MARK: Moving between calendars

    @Test("An event can be moved to another calendar")
    func eventCanBeMovedToAnotherCalendar() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_update_event", ["id": .string("ev-past"), "calendar": .string("Personal")],
            store: store)
        #expect(!result.isError)
        #expect(result.text.contains("Fields changed: calendar"))
        #expect(result.text.contains("Personal"))
        #expect(store.updated.count == 1)
    }

    @Test("Moving to an unknown calendar is refused")
    func movingToUnknownCalendarIsRefused() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_update_event", ["id": .string("ev-past"), "calendar": .string("Nope")], store: store)
        #expect(result.isError)
        #expect(result.text.contains("No calendar named"))
        #expect(store.updated.isEmpty)
    }

    @Test("Moving to a read-only calendar is refused")
    func movingToReadOnlyCalendarIsRefused() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_update_event", ["id": .string("ev-past"), "calendar": .string("Holidays")],
            store: store)
        #expect(result.isError)
        #expect(result.text == ToolError.calendarReadOnly(title: "Holidays").message)
        #expect(store.updated.isEmpty)
    }

    @Test("A recurring event's calendar cannot be changed")
    func recurringEventCalendarCannotBeChanged() async {
        let store = FakeEventStore()
        let id = store.events.first { $0.isRecurring }!.id.encoded
        let result = await call(
            "calendar_update_event", ["id": .string(id), "calendar": .string("Personal")], store: store)
        #expect(result.isError)
        #expect(result.text.contains("recurring series"))
        #expect(store.updated.isEmpty)
    }

    // MARK: Create

    @Test("An unknown calendar is refused, listing the writable ones")
    func unknownCalendarIsRefused() async {
        let result = await call(
            "calendar_create_event",
            [
                "calendar": .string("Nonexistent"), "title": .string("X"),
                "start": .string("2026-09-01T09:00"), "end": .string("2026-09-01T10:00"),
            ])
        #expect(result.isError)
        #expect(result.text.contains("Personal"))
        #expect(result.text.contains("Work"))
        #expect(!result.text.contains("Holidays"), "a read-only calendar is not an option")
    }

    @Test("Creating into a read-only calendar is refused")
    func createIntoReadOnlyIsRefused() async {
        let result = await call(
            "calendar_create_event",
            [
                "calendar": .string("Holidays"), "title": .string("X"),
                "start": .string("2026-09-01"), "end": .string("2026-09-02"),
            ])
        #expect(result.isError)
        #expect(result.text == ToolError.calendarReadOnly(title: "Holidays").message)
    }

    /// All-day is inferred from the shape of the input, not from a flag.
    @Test("Two plain days make an all-day event; a time makes a timed one")
    func allDayIsInferred() async {
        let store = FakeEventStore()
        _ = await call(
            "calendar_create_event",
            [
                "calendar": .string("Personal"), "title": .string("Trip"),
                "start": .string("2026-09-01"), "end": .string("2026-09-03"),
            ], store: store)
        #expect(store.events.last?.isAllDay == true)

        _ = await call(
            "calendar_create_event",
            [
                "calendar": .string("Personal"), "title": .string("Call"),
                "start": .string("2026-09-01T09:00"), "end": .string("2026-09-01T10:00"),
            ], store: store)
        #expect(store.events.last?.isAllDay == false)
    }

    /// Allowed on purpose, but it must never be silent.
    @Test("Creating an event in the past is allowed and flagged")
    func pastCreateIsFlagged() async {
        let result = await call(
            "calendar_create_event",
            [
                "calendar": .string("Personal"), "title": .string("Logged after the fact"),
                "start": .string("2026-07-01T09:00"), "end": .string("2026-07-01T10:00"),
            ])
        #expect(!result.isError)
        #expect(result.text.contains("in the past"))
    }

    @Test("An end before the start is refused")
    func endBeforeStartIsRefused() async {
        let store = FakeEventStore()
        let before = store.events.count
        let result = await call(
            "calendar_create_event",
            [
                "calendar": .string("Personal"), "title": .string("Backwards"),
                "start": .string("2026-09-01T10:00"), "end": .string("2026-09-01T09:00"),
            ], store: store)
        #expect(result.isError)
        #expect(result.text == ToolError.endBeforeStart.message)
        #expect(store.events.count == before)
    }

    /// Moving only the start, past an end that stays put, must still be caught.
    @Test("An update that would invert the event is refused")
    func updateCannotInvertEvent() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_update_event", ["id": .string("ev-future"), "start": .string("2026-08-12T20:00")],
            store: store)
        #expect(result.isError)
        #expect(result.text == ToolError.endBeforeStart.message)
        #expect(store.updated.isEmpty)
    }

    // MARK: Span

    @Test("Span defaults to this occurrence, never the whole series")
    func spanDefaultsToThis() async {
        let store = FakeEventStore()
        let id = store.events.first { $0.isRecurring }!.id.encoded
        _ = await call(
            "calendar_update_event", ["id": .string(id), "title": .string("Renamed")], store: store)
        #expect(store.updated.first?.span == .this)
    }

    @Test("Span future is passed through")
    func spanFutureIsHonoured() async {
        let store = FakeEventStore()
        let id = store.events.first { $0.isRecurring }!.id.encoded
        _ = await call(
            "calendar_delete_event",
            ["id": .string(id), "confirm": .bool(true), "span": .string("future")], store: store)
        #expect(store.deleted.first?.span == .future)
    }

    @Test("An unrecognised span is refused rather than guessed")
    func badSpanIsRefused() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_update_event",
            ["id": .string("ev-future"), "title": .string("X"), "span": .string("all")], store: store)
        #expect(result.isError)
        #expect(result.text == "Argument 'span' is not valid: expected \"this\" or \"future\", got \"all\"")
        #expect(store.updated.isEmpty)
    }

    @Test("An update with no field to change is refused")
    func emptyUpdateIsRefused() async {
        let store = FakeEventStore()
        let result = await call("calendar_update_event", ["id": .string("ev-future")], store: store)
        #expect(result.isError)
        #expect(result.text == ToolError.nothingToUpdate.message)
        #expect(store.updated.isEmpty)
    }

    @Test("An id that names no event is refused by every tool that takes one, and nothing is written")
    func unknownIDIsRefused() async {
        let store = FakeEventStore()
        let calls: [(String, [String: Value])] = [
            ("calendar_get_event", ["id": "ev-missing"]),
            ("calendar_update_event", ["id": "ev-missing", "title": "X"]),
            ("calendar_delete_event", ["id": "ev-missing", "confirm": true]),
        ]
        for (tool, arguments) in calls {
            let result = await call(tool, arguments, store: store)
            #expect(result.isError, "\(tool)")
            #expect(result.text.hasPrefix("No event exists with id 'ev-missing'."), "\(tool)")
        }
        #expect(store.updated.isEmpty && store.deleted.isEmpty)
    }

    // MARK: Delete

    @Test("Delete without confirm=true changes nothing")
    func deleteRequiresConfirmation() async {
        let store = FakeEventStore()
        let before = store.events.count
        let result = await call("calendar_delete_event", ["id": .string("ev-future")], store: store)
        #expect(result.isError)
        #expect(result.text.contains("confirm=true"))
        #expect(store.events.count == before)
    }

    @Test("Delete describes what it removed and how to recreate it")
    func deleteIsAuditable() async {
        let store = FakeEventStore()
        let result = await call(
            "calendar_delete_event", ["id": .string("ev-future"), "confirm": .bool(true)], store: store)
        #expect(!result.isError)
        #expect(result.text.contains("Deleted 'Dentist' from Personal. Its id no longer exists: ev-future"))
        #expect(result.text.contains("calendar_create_event with these arguments"))
        // The arguments as calendar_create_event takes them, each once.
        #expect(
            result.text.hasSuffix(
                """
                  calendar Personal
                  account  iCloud
                  title    Dentist
                  start    2026-08-12T16:00
                  end      2026-08-12T16:30
                  location Clinic
                  alarms   "-60m"
                """))
    }

    /// The recreate line cannot restore a recurrence rule, so it must say so.
    @Test("Deleting a series occurrence warns the recreate call is a one-off")
    func seriesDeleteWarnsAboutRecurrence() async {
        let store = FakeEventStore()
        let id = store.events.first { $0.isRecurring }!.id.encoded
        let result = await call(
            "calendar_delete_event", ["id": .string(id), "confirm": .bool(true)], store: store)
        #expect(result.text.contains("not the recurrence rule"))
    }

    // MARK: Detail

    @Test("Detail states whether the event is past, in progress or upcoming")
    func detailReportsState() async {
        let past = await call("calendar_get_event", ["id": .string("ev-past")])
        #expect(past.text.contains("ended"))

        let running = await call("calendar_get_event", ["id": .string("ev-running")])
        #expect(running.text.contains("in progress"))

        let future = await call("calendar_get_event", ["id": .string("ev-future")])
        #expect(future.text.contains("upcoming"))
    }

    /// EventKit cannot invite anyone, so attendees must be labelled read-only.
    @Test("Attendees are shown as read-only")
    func attendeesAreMarkedReadOnly() async {
        let result = await call("calendar_get_event", ["id": .string("ev-past")])
        #expect(result.text.contains("Aurora Fakeperson"))
        #expect(result.text.contains("cannot invite"))
    }

    @Test("An unknown tool name is refused")
    func unknownToolIsRefused() async {
        let store = FakeEventStore(status: .notDetermined)
        let result = await call("calendar_wipe_everything", store: store)
        #expect(result.isError)
        #expect(result.text == "'calendar_wipe_everything' is not a tool of this server.")
        // Checked before access is asked for, so a mistyped name raises no dialog.
        #expect(store.accessRequests == 0)
    }

    // MARK: Events over more than one day

    @Test("An event over midnight shows both days, in a search row and in its record")
    func eventOverMidnightShowsBothDays() async {
        let store = FakeEventStore(events: [
            Fixtures.event(
                id: "ev-night", title: "Invented night shift",
                start: Fixtures.date(2026, 8, 31, 22, 0), end: Fixtures.date(2026, 9, 1, 2, 0)),
            Fixtures.event(
                id: "ev-late", title: "Invented late call",
                start: Fixtures.date(2026, 8, 30, 23, 0), end: Fixtures.date(2026, 8, 31, 0, 0)),
        ])
        let search = await call(
            "calendar_search_events", ["from_date": "2026-08-30", "to_date": "2026-08-31"], store: store)
        #expect(search.text.contains("Mon 31 Aug 2026  22:00–Tue 01 Sep 2026 02:00  Invented night shift"))
        // Ending at the midnight after it, an event still ends on the day it started.
        #expect(search.text.contains("Sun 30 Aug 2026  23:00–00:00"))

        let record = await call("calendar_get_event", ["id": "ev-night"], store: store)
        #expect(record.text.contains("when     Mon 31 Aug 2026, 22:00 – Tue 01 Sep 2026, 02:00 · America/New_York"))
        let late = await call("calendar_get_event", ["id": "ev-late"], store: store)
        #expect(late.text.contains("when     Sun 30 Aug 2026, 23:00–00:00 · America/New_York"))
    }

    @Test("A multi-day all-day event shows its first and last day; a one-day one shows its day")
    func multiDayAllDayEventShowsItsLastDay() async {
        // The end is the midnight after the last day: 1 to 3 September.
        let store = FakeEventStore(events: [
            Fixtures.event(
                id: "ev-trip", title: "Invented trip", start: Fixtures.date(2026, 9, 1),
                end: Fixtures.date(2026, 9, 4), isAllDay: true)
        ] + Fixtures.events)
        let search = await call(
            "calendar_search_events", ["from_date": "2026-08-15", "to_date": "2026-09-02"], store: store)
        #expect(search.text.contains("Tue 01 Sep 2026  all day to Thu 03 Sep 2026  Invented trip"))
        let holidayRow = search.text.split(separator: "\n").first { $0.contains("Public holiday") }
        #expect(holidayRow?.hasPrefix("Sat 15 Aug 2026  all day ") == true)
        #expect(holidayRow?.contains(" to ") == false)

        let record = await call("calendar_get_event", ["id": "ev-trip"], store: store)
        #expect(record.text.contains("when     Tue 01 Sep 2026 – Thu 03 Sep 2026 · all day"))
        let holiday = await call("calendar_get_event", ["id": "ev-holiday"], store: store)
        #expect(holiday.text.contains("when     Sat 15 Aug 2026 · all day"))
    }

    @Test("The recreate call a delete prints makes the same days of an all-day event")
    func deletedAllDayEventRecreatesTheSameDays() async throws {
        let trip = Fixtures.event(
            id: "ev-trip", title: "Invented trip", start: Fixtures.date(2026, 9, 1),
            end: Fixtures.date(2026, 9, 4), calendarTitle: "Personal", isAllDay: true)
        let store = FakeEventStore(events: [trip])
        let deleted = await call("calendar_delete_event", ["id": "ev-trip", "confirm": true], store: store)
        #expect(deleted.text.contains("  start    2026-09-01\n  end      2026-09-04"))

        let recreated = await call(
            "calendar_create_event",
            ["calendar": "Personal", "title": "Invented trip", "start": "2026-09-01", "end": "2026-09-04"],
            store: store)
        #expect(!recreated.isError)
        let event = try #require(store.events.last)
        #expect(event.isAllDay && event.start == trip.start && event.end == trip.end)
    }

    // MARK: Search filters

    @Test("query matches the title, the location and the notes, whatever the case")
    func queryMatchesTitleLocationAndNotes() async {
        let start = Fixtures.date(2026, 8, 20, 9, 0)
        let store = FakeEventStore(events: [
            Fixtures.event(id: "ev-title", title: "Invented PLANNING", start: start, end: start.addingTimeInterval(3600)),
            Fixtures.event(
                id: "ev-place", title: "Invented visit", start: start, end: start.addingTimeInterval(3600),
                location: "Planning office"),
            Fixtures.event(
                id: "ev-notes", title: "Invented call", start: start, end: start.addingTimeInterval(3600),
                notes: "About the planning."),
            Fixtures.event(id: "ev-other", title: "Invented lunch", start: start, end: start.addingTimeInterval(3600)),
        ])
        let result = await call(
            "calendar_search_events",
            ["from_date": "2026-08-20", "to_date": "2026-08-20", "query": "planning"], store: store)
        #expect(result.text.hasPrefix("3 events · "))
        for id in ["ev-title", "ev-place", "ev-notes"] { #expect(result.text.contains("id=\(id)\n") || result.text.hasSuffix("id=\(id)"), "\(id)") }
        #expect(!result.text.contains("id=ev-other"))
    }

    @Test("calendars keeps the events of the calendars it names")
    func calendarsFilterKeepsTheNamedCalendars() async {
        let result = await call(
            "calendar_search_events",
            ["from_date": "2026-08-01", "to_date": "2026-08-31", "calendars": ["Personal", "Holidays"]])
        #expect(result.text.hasPrefix("2 events · "))
        #expect(result.text.contains("id=ev-future") && result.text.contains("id=ev-holiday"))
        #expect(!result.text.contains("[Work]"))
    }

    @Test("A calendar name that matches no calendar is refused, alone or beside one that does")
    func unknownSearchCalendarIsRefused() async {
        let expected = ToolError.calendarNotFound(
            title: "Nope", available: ["Holidays", "Personal", "Work"], writableOnly: false
        ).message
        for names: Value in [["Nope"], ["Work", "Nope"]] {
            let store = FakeEventStore()
            let result = await call("calendar_search_events", ["calendars": names], store: store)
            #expect(result.isError)
            #expect(result.text == expected)
            #expect(store.searches.isEmpty)
        }
    }

    // MARK: Two calendars of one name

    private static let sharedName = FakeEventStore(
        calendars: Fixtures.calendars + [
            CalendarInfo(title: "Work", sourceName: "Exchange", isWritable: true, isDefaultForNewEvents: false)
        ])

    private static let visit: [String: Value] = [
        "calendar": "Work", "title": "Invented visit", "start": "2026-09-01T09:00", "end": "2026-09-01T10:00",
    ]

    @Test("A calendar name two accounts share is refused until an account says which")
    func ambiguousCalendarNeedsAnAccount() async throws {
        let store = FakeEventStore(calendars: Self.sharedName.calendarList)
        let before = store.events.count
        let ambiguous = await call("calendar_create_event", Self.visit, store: store)
        #expect(ambiguous.text == ToolError.calendarAmbiguous(title: "Work", accounts: ["Exchange", "iCloud"]).message)
        let moved = await call("calendar_update_event", ["id": "ev-future", "calendar": "Work"], store: store)
        #expect(moved.text == ambiguous.text)
        #expect(store.events.count == before && store.updated.isEmpty)

        let created = await call(
            "calendar_create_event", Self.visit.merging(["account": "Exchange"]) { _, new in new }, store: store)
        #expect(!created.isError)
        let event = try #require(store.events.last)
        #expect(event.calendarTitle == "Work" && event.calendarAccount == "Exchange")

        let movedThere = await call(
            "calendar_update_event", ["id": "ev-future", "calendar": "Work", "account": "Exchange"], store: store)
        #expect(!movedThere.isError)
        #expect(store.events.first { $0.id.seriesIdentifier == "ev-future" }?.calendarAccount == "Exchange")
    }

    @Test("An account that holds no calendar of that name is refused, and so is an account without a calendar")
    func accountMustNameTheCalendarsAccount() async {
        let store = FakeEventStore(calendars: Self.sharedName.calendarList)
        let wrong = await call(
            "calendar_create_event", Self.visit.merging(["account": "Nope"]) { _, new in new }, store: store)
        #expect(wrong.text == ToolError.accountNotFound(title: "Work", account: "Nope", accounts: ["Exchange", "iCloud"]).message)
        let alone = await call("calendar_update_event", ["id": "ev-future", "account": "Exchange"], store: store)
        #expect(alone.text == ToolError.accountWithoutCalendar.message)
        #expect(store.updated.isEmpty && store.events.count == Fixtures.events.count)
    }

    @Test("Two calendars of one name in one account are refused without suggesting an account")
    func indistinguishableCalendarsAreRefused() async {
        let store = FakeEventStore(
            calendars: Fixtures.calendars + [
                CalendarInfo(title: "Work", sourceName: "iCloud", isWritable: true, isDefaultForNewEvents: false)
            ])
        let result = await call(
            "calendar_create_event", Self.visit.merging(["account": "iCloud"]) { _, new in new }, store: store)
        #expect(result.text == ToolError.calendarIndistinguishable(title: "Work", account: "iCloud").message)
        #expect(store.events.count == Fixtures.events.count)
    }

    // MARK: URLs

    @Test("A URL that cannot be read is refused on create and on update, never dropped")
    func unreadableURLIsRefused() async {
        let expected = "Argument 'url' is not valid: \"http://[::1\" is not a URL"
        let store = FakeEventStore()
        let created = await call(
            "calendar_create_event",
            ["calendar": "Personal", "title": "X", "start": "2026-09-01T09:00", "end": "2026-09-01T10:00",
             "url": "http://[::1"], store: store)
        #expect(created.text == expected)
        let updated = await call("calendar_update_event", ["id": "ev-future", "url": "http://[::1"], store: store)
        #expect(updated.text == expected)
        #expect(store.events.count == Fixtures.events.count && store.updated.isEmpty)

        let set = await call("calendar_update_event", ["id": "ev-future", "url": "https://example.com/a"], store: store)
        #expect(!set.isError)
        #expect(store.events.first { $0.id.seriesIdentifier == "ev-future" }?.url == "https://example.com/a")
    }

    // MARK: Emptying fields

    @Test("An update with \"\" empties location, notes and url, and [] removes every alarm")
    func updateEmptiesFields() async throws {
        let start = Fixtures.date(2026, 8, 20, 9, 0)
        let store = FakeEventStore(events: [
            Fixtures.event(
                id: "ev-full", title: "Invented full", start: start, end: start.addingTimeInterval(3600),
                location: "Invented place", notes: "Invented notes", url: "https://example.com",
                alarms: [-15, -60])
        ])
        let result = await call(
            "calendar_update_event",
            ["id": "ev-full", "location": "", "notes": "", "url": "", "alarms": []], store: store)
        #expect(result.text.hasPrefix("Updated event 'Invented full' in Work. Fields changed: location, notes, url, alarms.\n"))
        let event = try #require(store.events.first)
        #expect(event.location == nil && event.notes == nil && event.url == nil)
        #expect(event.alarmOffsetsMinutes.isEmpty)
    }

    @Test("span reaches the store, and the receipt says which occurrences changed")
    func spanReachesTheStoreAndTheReceipt() async {
        let id = Value.string(Fixtures.events.first { $0.isRecurring }!.id.encoded)
        let later = FakeEventStore()
        let future = await call(
            "calendar_update_event", ["id": id, "title": "Invented rename", "span": "future"], store: later)
        #expect(later.updated.first?.span == .future)
        #expect(future.text.hasPrefix("Updated event 'Invented rename' in Work (this and later occurrences). Fields changed: title.\n"))

        let one = FakeEventStore()
        let this = await call("calendar_update_event", ["id": id, "title": "Invented rename"], store: one)
        #expect(one.updated.first?.span == .this)
        #expect(this.text.hasPrefix("Updated event 'Invented rename' in Work (this occurrence only). Fields changed: title.\n"))
    }

    @Test("create refuses an alarm further from the start than the reach, and takes one at it")
    func createAlarmReach() async {
        let days = Configuration.alarmReachDays
        let store = FakeEventStore()
        let arguments: [String: Value] = [
            "calendar": "Personal", "title": "Invented visit", "start": "2026-09-01T09:00",
            "end": "2026-09-01T10:00",
        ]
        let tooFar = await call(
            "calendar_create_event", arguments.merging(["alarms": [.string("-\(days + 1)d")]]) { _, new in new },
            store: store)
        #expect(tooFar.text == ToolError.alarmTooFar.message)
        #expect(store.events.count == Fixtures.events.count)
        let atTheReach = await call(
            "calendar_create_event", arguments.merging(["alarms": [.string("-\(days)d")]]) { _, new in new },
            store: store)
        #expect(!atTheReach.isError)
        #expect(store.events.last?.alarmOffsetsMinutes == [-days * 1440])
    }
}
