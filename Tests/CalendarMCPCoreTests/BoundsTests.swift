import Foundation
import Testing

@testable import CalendarMCPCore

/// The edges of the tool standard for this server's own tools: each bound and one past it,
/// the text of each notice, pages and windows that chain, the longest result, and the texts
/// the model reads. Every calendar, event, person and place in here is invented.
@Suite("Bounds")
struct BoundsTests {

    // MARK: Invented rows, as many as a test asks for

    private static func padded(_ index: Int) -> String { String(format: "%04d", index) }

    /// `text` filled out to `width` characters, about the widest an ordinary one gets.
    private static func wide(_ text: String, _ width: Int) -> String {
        text + String(repeating: "x", count: max(width - text.count, 0))
    }

    /// As long as the identifier EventKit gives an event of a synced account: two UUIDs
    /// joined by a colon.
    private static func identifier(_ index: Int) -> String {
        let block = String(format: "%08d", index) + "-0000-4000-8000-000000000000"
        return block + ":" + block
    }

    /// A calendar as wide as an ordinary one gets.
    private static let wideCalendar = Fixtures.calendar(
        "00000000-0000-4000-8000-0000000000AA", wide("Invented calendar ", 40))

    /// One event an hour from 1 August 2026, each an occurrence of a series, so that its
    /// row carries an occurrenceDate too and is as wide as an ordinary one gets.
    private static func meetings(_ count: Int) -> [EventRecord] {
        (0..<count).map { index in
            let start = Fixtures.date(2026, 8, 1).addingTimeInterval(TimeInterval(index) * 3600)
            return Fixtures.event(
                id: identifier(index), title: wide("Invented meeting \(padded(index)) ", Configuration.rowFieldWidth),
                start: start, end: start.addingTimeInterval(1800), calendar: wideCalendar,
                location: wide("Example Building, Room \(padded(index)) ", Configuration.rowFieldWidth),
                recurring: true)
        }
    }

    private static let august: [String: Value] = ["startDate": "2026-08-01", "endDate": "2026-09-01"]

    /// One event with `count` attendees, handed over out of order.
    private static func crowd(_ count: Int, notes: String? = nil) -> EventRecord {
        Fixtures.event(
            id: "ev-crowd", title: "Invented assembly", start: Fixtures.date(2026, 8, 20, 9, 0),
            end: Fixtures.date(2026, 8, 20, 10, 0), notes: notes,
            attendees: (0..<count).reversed().map {
                Participant(
                    name: wide("Invented Attendee \(padded($0)) ", 40),
                    url: "mailto:attendee-\(padded($0))@example.com", participantStatus: "accepted",
                    participantRole: "required")
            })
    }

    /// One listing tool, and a store that gives it `count` rows of the widest ordinary
    /// width. `row` is text found in row `index` only.
    private struct Listing: Sendable, CustomTestStringConvertible {
        var tool: String
        var things: String
        /// How the tool's description states its default page.
        var statedDefault: String
        var limits: ClosedRange<Int>
        var defaultLimit: Int
        var arguments: [String: Value] = [:]
        var store: @Sendable (Int) -> FakeEventStore
        var row: @Sendable (Int) -> String

        var testDescription: String { tool }

        func call(_ count: Int, _ extra: [String: Value] = [:]) async -> ToolResult {
            await CalendarMCPCoreTests.call(tool, arguments.merging(extra) { _, new in new }, store: store(count))
        }

        /// The rows of a store with `count` of them that `text` shows, in order.
        func rows(in text: String, of count: Int) -> [Int] {
            (0..<count).filter { text.contains(row($0)) }
        }
    }

    private static let sources = Listing(
        tool: ToolCatalog.listSourcesName, things: "sources",
        statedDefault: "Returns \(Configuration.defaultSourceLimit) to a page",
        limits: Configuration.sourceLimitRange, defaultLimit: Configuration.defaultSourceLimit,
        store: { count in
            FakeEventStore(
                sources: (0..<count).reversed().map {
                    SourceRecord(
                        sourceIdentifier: "00000000-0000-4000-8000-\(String(format: "%012d", $0))",
                        title: wide("Invented account \(padded($0)) ", 40), sourceType: "calDAV")
                }, events: [])
        },
        row: { "Invented account \(padded($0)) " })

    private static let calendars = Listing(
        tool: ToolCatalog.listCalendarsName, things: "calendars",
        statedDefault: "\(Configuration.defaultCalendarLimit) calendars to a page",
        limits: Configuration.calendarLimitRange, defaultLimit: Configuration.defaultCalendarLimit,
        store: { count in
            FakeEventStore(
                calendars: (0..<count).reversed().map {
                    Fixtures.calendar(
                        "00000000-0000-4000-8000-\(String(format: "%012d", $0))",
                        wide("Invented calendar \(padded($0)) ", 40),
                        source: SourceRecord(
                            sourceIdentifier: "00000000-0000-4000-8000-0000000000BB",
                            title: wide("Example account ", 40), sourceType: "calDAV"))
                }, events: [])
        },
        row: { "Invented calendar \(padded($0)) " })

    private static let search = Listing(
        tool: ToolCatalog.searchName, things: "events",
        statedDefault: "Returns \(Configuration.defaultSearchLimit) events to a page",
        limits: Configuration.searchLimitRange, defaultLimit: Configuration.defaultSearchLimit, arguments: august,
        store: { FakeEventStore(calendars: Fixtures.calendars + [wideCalendar], events: meetings($0)) },
        row: { "Invented meeting \(padded($0)) " })

    private static let attendees = Listing(
        tool: ToolCatalog.getName, things: "attendees",
        statedDefault: "\(Configuration.defaultAttendeeLimit) attendees to a page",
        limits: Configuration.attendeeLimitRange, defaultLimit: Configuration.defaultAttendeeLimit,
        arguments: ["eventIdentifier": "ev-crowd", "max_characters": .int(Configuration.maxCharactersRange.upperBound)],
        store: { FakeEventStore(events: [crowd($0)]) },
        row: { "Invented Attendee \(padded($0)) " })

    private static let listings = [sources, calendars, search, attendees]

    // MARK: Pages

    @Test("A call with no optional argument returns one default page, announced before the data", arguments: [sources, calendars, search])
    private func defaultPage(_ listing: Listing) async {
        let total = listing.defaultLimit + 5
        let result = await listing.call(total)
        #expect(!result.isError, "\(result.text.prefix(300))")
        #expect(
            result.text.hasPrefix(
                "Showing 1–\(listing.defaultLimit) of \(total) \(listing.things). Pass offset=\(listing.defaultLimit) for the next page.\n\n"))
        #expect(listing.rows(in: result.text, of: total) == Array(0..<listing.defaultLimit))
        #expect(result.text.utf16.count <= ToolStandard.usualPage)
    }

    @Test("A result that holds every row from the start carries no notice", arguments: listings)
    private func wholeListingHasNoNotice(_ listing: Listing) async {
        let result = await listing.call(listing.defaultLimit)
        #expect(listing.rows(in: result.text, of: listing.defaultLimit).count == listing.defaultLimit)
        #expect(result.notices.isEmpty, "\(result.notices)")
    }

    @Test("limit at its maximum is used as asked, and a full page of the widest rows fits a result", arguments: [sources, calendars, search])
    private func limitAtItsMaximum(_ listing: Listing) async {
        let maximum = listing.limits.upperBound
        let total = maximum + 10
        let result = await listing.call(total, ["limit": .int(maximum)])
        #expect(
            result.text.hasPrefix(
                "Showing 1–\(maximum) of \(total) \(listing.things). Pass offset=\(maximum) for the next page.\n\n"))
        #expect(listing.rows(in: result.text, of: total) == Array(0..<maximum))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("limit one past either end is moved to the nearest value, and the result says which", arguments: listings)
    private func limitPastItsRange(_ listing: Listing) async {
        let maximum = listing.limits.upperBound
        let over = await listing.call(maximum + 10, ["limit": .int(maximum + 1)])
        #expect(over.text.hasPrefix("limit=\(maximum + 1) is outside 1–\(maximum); \(maximum) was used.\n"))
        let under = await listing.call(maximum + 10, ["limit": .int(0)])
        #expect(under.text.hasPrefix("limit=0 is outside 1–\(maximum); 1 was used.\nShowing 1–1 of \(maximum + 10) "))
        #expect(listing.rows(in: under.text, of: maximum + 10) == [0])
    }

    @Test("Each page starts where the last one ended, and the last says that is all", arguments: listings)
    private func pagesChain(_ listing: Listing) async {
        let first = await listing.call(7, ["limit": .int(3)])
        #expect(first.text.hasPrefix("Showing 1–3 of 7 \(listing.things). Pass offset=3 for the next page.\n"))
        #expect(listing.rows(in: first.text, of: 7) == [0, 1, 2])
        let second = await listing.call(7, ["limit": .int(3), "offset": .int(3)])
        #expect(listing.rows(in: second.text, of: 7) == [3, 4, 5])
        let last = await listing.call(7, ["limit": .int(3), "offset": .int(6)])
        #expect(last.text.hasPrefix("Showing 7–7 of 7 \(listing.things). That is all.\n"))
        #expect(listing.rows(in: last.text, of: 7) == [6])
    }

    @Test("An offset past the end returns no row and says so; a negative one is moved to zero", arguments: listings)
    private func offsetEdges(_ listing: Listing) async {
        let past = await listing.call(7, ["offset": .int(7)])
        #expect(!past.isError)
        #expect(past.text.hasPrefix("Showing 0 of 7 \(listing.things): offset=7 is past the end. That is all.\n"))
        #expect(listing.rows(in: past.text, of: 7).isEmpty)

        let negative = await listing.call(7, ["offset": .int(-1)])
        let range = Configuration.offsetRange
        #expect(negative.text.hasPrefix("offset=-1 is outside \(range.lowerBound)–\(range.upperBound); 0 was used.\n"))
        #expect(listing.rows(in: negative.text, of: 7) == Array(0..<7))
    }

    @Test("A listing states its order, and keeps it whatever order the store answers in")
    func orderIsStated() {
        let descriptions = Dictionary(uniqueKeysWithValues: ToolCatalog.all().map { ($0.name, $0.description ?? "") })
        #expect(descriptions[ToolCatalog.listSourcesName]?.contains("ordered by title then sourceIdentifier") == true)
        #expect(descriptions[ToolCatalog.listCalendarsName]?.contains("ordered by title then calendarIdentifier") == true)
        #expect(descriptions[ToolCatalog.searchName]?.contains("ordered by startDate") == true)
    }

    @Test("Events that start together are ordered by end, the same on every call")
    func tiesAreBroken() async {
        let start = Fixtures.date(2026, 8, 5, 10, 0)
        func event(_ id: String, minutes: Double) -> EventRecord {
            Fixtures.event(id: id, title: id, start: start, end: start.addingTimeInterval(minutes * 60))
        }
        let events = [event("ev-b", minutes: 30), event("ev-a", minutes: 30), event("ev-c", minutes: 15)]
        for order in [events, events.reversed()] {
            let result = await call(ToolCatalog.searchName, Self.august, store: FakeEventStore(events: order))
            let identifiers = (result.json["events"] as? [[String: Any]] ?? []).compactMap { $0["eventIdentifier"] as? String }
            #expect(identifiers == ["ev-c", "ev-a", "ev-b"])
        }
    }

    // MARK: Rows wider than any maximum foresaw

    @Test("A page of rows too wide to fit holds fewer of them and says where to resume")
    func widePageShrinks() async throws {
        let filler = String(repeating: "w", count: 1000)
        let store = FakeEventStore(
            calendars: (0..<80).map { Fixtures.calendar("cal-\(Self.padded($0))", "row-\(Self.padded($0))-\(filler)") },
            events: [])
        var offset = 0
        var seen: [Int] = []
        while offset < 80 {
            let result = await call(ToolCatalog.listCalendarsName, ["limit": .int(80), "offset": .int(offset)], store: store)
            #expect(result.text.utf16.count <= ToolStandard.longestResult)
            let shown = (0..<80).filter { result.text.contains("row-\(Self.padded($0))-") }
            let last = try #require(shown.last)
            #expect(shown.first == offset)
            #expect(shown.count < 80)
            let next = last + 1 < 80 ? "Pass offset=\(last + 1) for the next page." : "That is all."
            #expect(result.text.hasPrefix("Showing \(offset + 1)–\(last + 1) of 80 calendars. \(next)\n\n"))
            seen += shown
            offset = last + 1
        }
        #expect(seen == Array(0..<80))
    }

    // MARK: Long fields in a search row

    @Test("A title, calendar title or location wider than a row allows is clipped, and the result says so before the data")
    func longRowFieldsAreClipped() async {
        let long = String(repeating: "L", count: Configuration.rowFieldWidth + 1)
        let calendar = Fixtures.calendar("cal-long", long)
        let event = Fixtures.event(
            id: "ev-long", title: long, start: Fixtures.date(2026, 8, 20, 9, 0), end: Fixtures.date(2026, 8, 20, 10, 0),
            calendar: calendar, location: long)
        let result = await call(
            ToolCatalog.searchName, Self.august, store: FakeEventStore(calendars: [calendar], events: [event]))
        for field in ["title", "calendar.title", "location"] {
            #expect(
                result.notices.contains(
                    Notice.clipped(field: field, width: Configuration.rowFieldWidth, tool: ToolCatalog.getName)),
                "\(field)")
        }
        let row = (result.json["events"] as? [[String: Any]])?.first
        #expect((row?["title"] as? String)?.count == Configuration.rowFieldWidth + 1)  // 80 and the ellipsis
        #expect(row?["eventIdentifier"] as? String == "ev-long")
    }

    @Test("A title exactly as wide as a row allows is shown whole, with no notice")
    func titleAtTheWidthIsWhole() async {
        let title = String(repeating: "T", count: Configuration.rowFieldWidth)
        let event = Fixtures.event(id: "ev-t", title: title, start: Fixtures.date(2026, 8, 20, 9, 0), end: Fixtures.date(2026, 8, 20, 10, 0))
        let result = await call(ToolCatalog.searchName, Self.august, store: FakeEventStore(events: [event]))
        #expect(result.notices.isEmpty)
        #expect((result.json["events"] as? [[String: Any]])?.first?["title"] as? String == title)
    }

    // MARK: The range of a search

    private static func adding(days: Int, to date: Date) -> Date {
        Fixtures.calendar.date(byAdding: .day, value: days, to: date)!
    }

    private static func iso(_ date: Date) -> String {
        Format(calendar: Fixtures.calendar).date(date).stringValue ?? ""
    }

    private static func single(_ id: String, _ start: Date, hours: Double = 1) -> EventRecord {
        Fixtures.event(id: id, title: id, start: start, end: start.addingTimeInterval(hours * 3600))
    }

    private static func identifiers(_ result: ToolResult) -> [String] {
        (result.json["events"] as? [[String: Any]] ?? []).compactMap { $0["eventIdentifier"] as? String }
    }

    @Test("endDate is included: a plain day runs to its end, and a moment takes what starts on it")
    func endDateIsInclusive() async {
        let store = FakeEventStore(events: [
            Self.single("ev-last", Fixtures.date(2026, 8, 31, 23, 0), hours: 0.5),
            Self.single("ev-next", Fixtures.date(2026, 9, 1, 0, 0)),
        ])
        let day = await call(ToolCatalog.searchName, ["startDate": "2026-08-31", "endDate": "2026-08-31"], store: store)
        #expect(Self.identifiers(day) == ["ev-last"])
        #expect(day.json["endDate"] as? String == "2026-09-01T00:00:00-04:00")
        let moment = await call(ToolCatalog.searchName, ["startDate": "2026-08-31", "endDate": "2026-08-31T23:00"], store: store)
        #expect(Self.identifiers(moment) == ["ev-last"])
        let before = await call(ToolCatalog.searchName, ["startDate": "2026-08-31", "endDate": "2026-08-31T22:59"], store: store)
        #expect(Self.identifiers(before).isEmpty)
    }

    @Test("With no date the search starts at midnight today and runs on")
    func noDateStartsToday() async {
        let result = await call(ToolCatalog.searchName)
        #expect(!result.isError)
        #expect(result.json["startDate"] as? String == "2026-08-09T00:00:00-04:00")
        #expect(result.json["endDate"] is NSNull)
        #expect(Self.identifiers(result) == ["ev-running", "ev-future", "ev-series", "ev-holiday"])
    }

    @Test("startDate alone runs on: one call looks one reach ahead, says where it stopped, and the next call continues")
    func startDateAloneRunsOn() async {
        let from = Fixtures.date(2026, 8, 1)
        let reach = Self.adding(days: Configuration.longestScanDays, to: from)
        let store = FakeEventStore(events: [
            Self.single("ev-1", Fixtures.date(2026, 9, 1, 9, 0)),
            Self.single("ev-2", Fixtures.date(2029, 9, 1, 9, 0)),
            Self.single("ev-beyond", Self.adding(days: 30, to: reach)),
        ])
        let first = await call(ToolCatalog.searchName, ["startDate": "2026-08-01"], store: store)
        #expect(
            first.notices
                == "The scan stopped after 2 events; more may exist. Narrow by startDate=\(Self.iso(reach)) for the events from then on.")
        #expect(Self.identifiers(first) == ["ev-1", "ev-2"])

        // One query a piece, each inside what EventKit serves whole, end to end with no gap.
        let pieces = store.searches
        #expect(pieces.count == Configuration.longestScanDays / Configuration.scanChunkDays)
        #expect(pieces.first?.startDate == from && pieces.last?.endDate == reach)
        for (piece, next) in zip(pieces, pieces.dropFirst()) { #expect(piece.endDate == next.startDate) }
        for piece in pieces { #expect(piece.endDate == Self.adding(days: Configuration.scanChunkDays, to: piece.startDate)) }

        let second = await call(ToolCatalog.searchName, ["startDate": .string(Self.iso(reach))], store: store)
        #expect(Self.identifiers(second) == ["ev-beyond"])
    }

    @Test("A range inside one call's reach is covered whole, so its total is exact")
    func rangeInsideTheReachIsExact() async {
        let store = FakeEventStore(events: [
            Self.single("ev-early", Fixtures.date(2026, 3, 1, 9, 0)), Self.single("ev-late", Fixtures.date(2028, 3, 1, 9, 0)),
        ])
        let result = await call(ToolCatalog.searchName, ["startDate": "2026-01-01", "endDate": "2028-12-30"], store: store)
        #expect(result.notices.isEmpty)
        #expect(Self.identifiers(result) == ["ev-early", "ev-late"])
        #expect(store.searches.count == 3)
    }

    @Test("The scan stops as soon as its page is full, and then says only that more exist")
    func scanStopsWhenThePageIsFull() async {
        let limit = Configuration.defaultSearchLimit
        let events = (0..<40).map {
            Self.single("ev-\(Self.padded($0))", Fixtures.date(2026, 8, 10).addingTimeInterval(TimeInterval($0) * 3600), hours: 0.5)
        }
        let store = FakeEventStore(events: events)
        let first = await call(ToolCatalog.searchName, store: store)
        #expect(first.notices == "Showing 1–\(limit) events; more exist. Pass offset=\(limit) for the next page.")
        #expect(store.searches.count == 1)
    }

    @Test("endDate alone covers one reach up to it, and says how to look further back")
    func endDateAloneLooksBack() async {
        let end = Fixtures.date(2026, 8, 10)
        let lower = Self.adding(days: -Configuration.longestScanDays, to: end)
        let continueAt = Self.iso(lower.addingTimeInterval(-1))
        let store = FakeEventStore(events: [
            Self.single("ev-old", Self.adding(days: -400, to: lower)), Self.single("ev-recent", Fixtures.date(2026, 8, 5, 9, 0)),
        ])
        let result = await call(ToolCatalog.searchName, ["endDate": "2026-08-09"], store: store)
        #expect(
            result.notices
                == "The scan stopped after 1 events; more may exist. Narrow by endDate=\(continueAt) for the events before it.")
        #expect(Self.identifiers(result) == ["ev-recent"])
        let earlier = await call(ToolCatalog.searchName, ["endDate": .string(continueAt)], store: store)
        #expect(Self.identifiers(earlier) == ["ev-old"])
    }

    @Test("A search out of time returns what it has, marked partial, with the call that continues")
    func searchOutOfTimeIsPartial() async {
        let store = FakeEventStore(events: [
            Self.single("ev-early", Fixtures.date(2026, 6, 1, 9, 0)), Self.single("ev-late", Fixtures.date(2028, 6, 1, 9, 0)),
        ])
        let result = await call(
            ToolCatalog.searchName, ["startDate": "2026-01-01", "endDate": "2028-12-31"], store: store, scanBudget: .zero)
        let reached = Self.adding(days: Configuration.scanChunkDays, to: Fixtures.date(2026, 1, 1))
        #expect(!result.isError)
        #expect(
            result.notices.hasSuffix(
                "Partial: the time limit was reached after 1 events. Narrow by startDate=\(Self.iso(reached)) for the events from then on."))
        #expect(Self.identifiers(result) == ["ev-early"])
        #expect(store.searches.count == 1)
    }

    @Test("An event that runs across two pieces of the range is listed once, and one that began before it is listed")
    func eventsAcrossBoundaries() async {
        let boundary = Self.adding(days: Configuration.scanChunkDays, to: Fixtures.date(2026, 1, 1))
        let store = FakeEventStore(events: [
            Fixtures.event(
                id: "ev-across", title: "across", start: Self.adding(days: -5, to: boundary), end: Self.adding(days: 5, to: boundary)),
            Fixtures.event(id: "ev-before", title: "before", start: Fixtures.date(2025, 12, 20), end: Fixtures.date(2026, 1, 10)),
        ])
        let result = await call(ToolCatalog.searchName, ["startDate": "2026-01-01", "endDate": "2027-12-31"], store: store)
        #expect(Self.identifiers(result) == ["ev-before", "ev-across"])
    }

    // MARK: The window on one event's record

    private static let longNotes = (0..<900).map { "Invented note line \(padded($0)), nothing real in it." }
        .joined(separator: "\n")

    private func get(_ event: EventRecord, _ extra: [String: Value] = [:]) async -> ToolResult {
        await call(
            ToolCatalog.getName, ["eventIdentifier": "ev-crowd"].merging(extra) { _, new in new },
            store: FakeEventStore(events: [event]))
    }

    private static func record(_ event: EventRecord) -> String {
        let attendees = event.attendees.sorted { ($0.name ?? "", $0.url) < ($1.name ?? "", $1.url) }
        return Format.json(Format(calendar: Fixtures.calendar).value(event, attendees: Array(attendees.prefix(Configuration.defaultAttendeeLimit))))
    }

    private func body(_ text: String) -> String {
        guard text.hasPrefix("Event: characters"), let gap = text.range(of: "\n\n") else { return text }
        return String(text[gap.upperBound...])
    }

    @Test("A long record comes as one default window, announced before the data")
    func defaultWindow() async {
        let event = Self.crowd(3, notes: Self.longNotes)
        let whole = Self.record(event)
        let size = Configuration.defaultMaxCharacters
        #expect(whole.count > size)
        let result = await get(event)
        #expect(
            result.text.hasPrefix("Event: characters 1–\(size) of \(whole.count). Pass character_offset=\(size) for the rest.\n\n"))
        #expect(body(result.text) == String(whole.prefix(size)))
    }

    @Test("Windows chain: each starts where the last ended, and together they are the whole record")
    func windowsChain() async {
        let event = Self.crowd(3, notes: Self.longNotes)
        let whole = Self.record(event)
        var offset = 0
        var joined = ""
        while offset < whole.count {
            let result = await get(event, ["character_offset": .int(offset)])
            let part = body(result.text)
            #expect(!part.isEmpty)
            joined += part
            offset += part.count
        }
        #expect(joined == whole)
    }

    @Test("A record that fits one window carries no notice")
    func shortRecordHasNoNotice() async {
        let result = await get(Self.crowd(2))
        #expect(result.notices.isEmpty)
        #expect(result.json["title"] as? String == "Invented assembly")
    }

    @Test("max_characters one past either end is moved and reported")
    func maxCharactersEdges() async {
        let upper = Configuration.maxCharactersRange.upperBound
        let over = await get(Self.crowd(2, notes: Self.longNotes), ["max_characters": .int(upper + 1)])
        #expect(over.text.hasPrefix("max_characters=\(upper + 1) is outside 1–\(upper); \(upper) was used.\n"))
        #expect(over.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("A window of characters that take several UTF-16 units each still fits a result")
    func wideCharactersFit() async {
        let notes = String(repeating: "𝄞", count: 30_000)
        let result = await get(Self.crowd(1, notes: notes), ["max_characters": .int(Configuration.maxCharactersRange.upperBound)])
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
        #expect(result.text.contains("Pass character_offset="))
    }

    // MARK: Receipts

    @Test("Creating answers with a short receipt, not the event")
    func createReceipt() async {
        let result = await call(
            ToolCatalog.createName,
            ["title": "Invented talk", "startDate": "2026-08-20T09:00", "endDate": "2026-08-20T10:00", "notes": Value.string(Self.longNotes)])
        #expect(!result.isError)
        #expect(result.text.utf16.count < 1_000)
        #expect(result.json["notes"] == nil)
    }

    @Test("A receipt clips a long title and says so")
    func receiptClipsTitle() async {
        let title = String(repeating: "R", count: 500)
        let result = await call(ToolCatalog.updateName, ["eventIdentifier": "ev-past", "title": .string(title)])
        #expect(result.notices == Notice.clipped(field: "title", width: Configuration.rowFieldWidth, tool: ToolCatalog.getName))
    }

    @Test("A deleted record too long for one result is cut, and the result says first that the rest is gone")
    func deletedRecordIsCut() async {
        let notes = String(repeating: "N", count: ToolStandard.longestResult)
        let event = Self.crowd(1, notes: notes)
        let result = await call(ToolCatalog.deleteName, ["eventIdentifier": "ev-crowd", "confirm": true], store: FakeEventStore(events: [event]))
        #expect(result.text.hasPrefix("Cut at \(Configuration.deletedRecordCharacters) of "))
        #expect(result.text.contains("the rest cannot be read again."))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
    }

    // MARK: Values refused, never moved

    @Test("A wrong type is refused with the form expected")
    func wrongTypes() async {
        let limit = await call(ToolCatalog.searchName, ["limit": "ten"])
        #expect(limit.text.contains("a whole number was expected"))
        let date = await call(ToolCatalog.searchName, ["startDate": 5])
        #expect(date.text.contains("text was expected"))
        let identifiers = await call(ToolCatalog.searchName, ["calendarIdentifiers": "cal-work"])
        #expect(identifiers.text.contains("an array of text was expected"))
        let alarms = await call(
            ToolCatalog.createName, ["title": "X", "startDate": "2026-08-20", "endDate": "2026-08-21", "alarms": "-900"])
        #expect(alarms.text.contains("an array was expected"))
    }

    @Test("An argument a tool does not take is refused with the ones it takes, not ignored")
    func unknownArgument() async {
        let result = await call(ToolCatalog.searchName, ["from_date": "2026-08-01"])
        #expect(result.isError)
        #expect(result.text.contains("'from_date' is not an argument of calendar_search_events"))
        #expect(result.text.contains("startDate"))
    }

    @Test("A day or a time that does not exist is refused, never moved to a nearby one")
    func nonexistentDates() async {
        for value in ["2026-02-30", "2026-03-08T02:30"] {
            let result = await call(ToolCatalog.searchName, ["startDate": .string(value)])
            #expect(result.isError, "\(value)")
            #expect(result.text.contains("does not exist"), "\(value)")
        }
    }

    // MARK: Errors and time

    @Test("An error repeats at most a short piece of what the caller sent")
    func errorsEchoLittle() async {
        let long = String(repeating: "q", count: 5_000)
        let result = await call(ToolCatalog.getName, ["eventIdentifier": .string(long)])
        #expect(result.isError)
        #expect(result.text.count < 1_000)
    }

    @Test("Every error this server words is far inside the longest error, whatever it is handed")
    func errorsAreBounded() {
        let huge = String(repeating: "z", count: 100_000)
        let errors: [ToolError] = [
            .badArgument(name: "x", reason: "y"), .unknownTool(huge),
            .unknownArgument(name: huge, tool: "t", taken: ["a"]), .badDate(argument: "a", value: huge),
            .nonexistentDate(argument: "a", value: huge), .eventNotFound(EventID(eventIdentifier: huge)),
            .calendarNotFound(huge), .sourceNotFound(huge), .calendarReadOnly(title: huge), .storeFailure(huge),
            .timedOut(seconds: 30), .notAuthorized(.denied),
        ]
        for error in errors { #expect(error.message.utf16.count < ToolStandard.longestError / 4, "\(error)") }
    }

    @Test("A call that does not finish is abandoned at its deadline and answered with an error that says so")
    func deadline() async {
        let store = FakeEventStore()
        store.searchDelay = .seconds(5)
        let result = await call(ToolCatalog.searchName, store: store, timeout: .milliseconds(100))
        #expect(result.isError)
        #expect(result.text.contains("did not finish within"))
    }

    @Test("The deadline of a call, and the time a search may spend, are within the standard's time limit")
    func timesAreWithinTheStandard() {
        #expect(Configuration.callTimeout < ToolStandard.timeLimit)
        #expect(Configuration.scanBudget < Configuration.callTimeout)
        // EventKit shortens a query longer than four years (EKEventStore.h).
        #expect(Configuration.scanChunkDays <= 4 * 365)
    }

    // MARK: What the model reads

    @Test("The instructions and every tool description are within the longest a client keeps")
    func textsFit() {
        #expect(ToolStandard.overlongTexts(instructions: CalendarMCPServer.instructions, catalog: ToolCatalog.all()).isEmpty)
    }

    @Test("Every listing's schema and description state the default the code enforces", arguments: listings)
    private func schemaStatesTheLimits(_ listing: Listing) throws {
        let tool = try #require(ToolCatalog.all().first { $0.name == listing.tool })
        let properties = tool.inputSchema.objectValue?["properties"]?.objectValue
        let limit = properties?["limit"]?.objectValue
        #expect(limit?["minimum"]?.intValue == listing.limits.lowerBound)
        #expect(limit?["maximum"]?.intValue == listing.limits.upperBound)
        #expect(limit?["default"]?.intValue == listing.defaultLimit)
        #expect(tool.description?.contains(listing.statedDefault) == true, "\(listing.tool)")
    }

    @Test("Every integer in a schema with a default has it inside its range")
    func schemaDefaultsAreInRange() {
        func walk(_ value: Value, _ path: String) {
            guard let node = value.objectValue else { return }
            if let def = node["default"]?.intValue {
                if let minimum = node["minimum"]?.intValue { #expect(def >= minimum, "\(path)") }
                if let maximum = node["maximum"]?.intValue { #expect(def <= maximum, "\(path)") }
            }
            for (key, child) in node["properties"]?.objectValue ?? [:] { walk(child, "\(path).\(key)") }
            if let items = node["items"] { walk(items, "\(path)[]") }
        }
        for tool in ToolCatalog.all() { walk(tool.inputSchema, tool.name) }
    }

    @Test("The texts the model reads state the sizes the code enforces")
    func textsStateTheSizes() {
        #expect(CalendarMCPServer.instructions.contains("no more than \(Configuration.longestScanDays) days"))
        #expect(CalendarMCPServer.instructions.contains("after \(Configuration.callTimeout.components.seconds) seconds"))
    }
}
