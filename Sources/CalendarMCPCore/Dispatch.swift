import Foundation

/// Routes a `tools/call` to the store and renders the answer.
///
/// Never touches EventKit directly: everything goes through `EventStore`, which is
/// what lets the tests drive every branch below against an in-memory double with no
/// calendar and no consent dialog.
public struct CalendarTools: ToolHandler {
    private let store: any EventStore
    private let calendar: Calendar
    private let format: Format
    /// Injected so the day a search with no dates starts from can be tested at a fixed
    /// instant instead of depending on when the suite happens to run.
    private let now: @Sendable () -> Date
    private let timeout: Duration
    private let scanBudget: Duration

    public init(
        store: any EventStore,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        timeout: Duration = Configuration.callTimeout,
        scanBudget: Duration = Configuration.scanBudget
    ) {
        self.store = store
        self.calendar = calendar
        self.format = Format(calendar: calendar)
        self.now = now
        self.timeout = timeout
        self.scanBudget = scanBudget
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let outcome = await Deadline.run(within: timeout) {
            do {
                return Result<String, any Error>.success(try await run(parameters))
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .success(let text)?:
            return ToolOutput(text: text, isError: false)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started)
        case nil:
            return failure(
                ToolError.timedOut(seconds: Int(timeout.components.seconds)), tool: parameters.name, since: started)
        }
    }

    private func failure(_ error: any Error, tool: String, since started: ContinuousClock.Instant) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let message = (error as? ToolError)?.message ?? ToolError.storeFailure(error.localizedDescription).message
        return ToolOutput(text: message, isError: true)
    }

    private func run(_ parameters: ToolCall) async throws -> String {
        let arguments = Arguments(parameters.arguments, calendar: calendar)

        // Checked before access is asked for, so a mistyped name never raises the consent
        // dialog.
        guard let tool = ToolCatalog.all().first(where: { $0.name == parameters.name }) else {
            throw ToolError.unknownTool(parameters.name)
        }
        // An argument the tool does not take is refused, not ignored: a search sent with a
        // misspelt `startDate` would otherwise run from today and look like an answer.
        let taken = (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
        if let stray = (parameters.arguments ?? [:]).keys.sorted().first(where: { !taken.contains($0) }) {
            throw ToolError.unknownArgument(name: stray, tool: tool.name, taken: taken)
        }
        if parameters.name == ToolCatalog.statusName { return status() }

        try await requireAccess()

        switch parameters.name {
        case ToolCatalog.listSourcesName: return try await listSources(arguments)
        case ToolCatalog.listCalendarsName: return try await listCalendars(arguments)
        case ToolCatalog.createCalendarName: return try await createCalendar(arguments)
        case ToolCatalog.updateCalendarName: return try await updateCalendar(arguments)
        case ToolCatalog.deleteCalendarName: return try await deleteCalendar(arguments)
        case ToolCatalog.refreshSourcesName: return try await refreshSources()
        case ToolCatalog.searchName: return try await search(arguments)
        case ToolCatalog.getName: return try await get(arguments)
        case ToolCatalog.createName: return try await create(arguments)
        case ToolCatalog.updateName: return try await update(arguments)
        case ToolCatalog.deleteName: return try await delete(arguments)
        default: throw ToolError.unknownTool(parameters.name)
        }
    }

    private func requireAccess() async throws {
        var authorization = store.authorization()
        if authorization == .notDetermined {
            authorization = try await store.requestAccess()
        }
        guard authorization.isUsable else { throw ToolError.notAuthorized(authorization) }
    }

    // MARK: Status

    private func status() -> String {
        let authorization = store.authorization()
        let limits: Value = [
            "sourcesPerPage": .int(Configuration.defaultSourceLimit),
            "calendarsPerPage": .int(Configuration.defaultCalendarLimit),
            "eventsPerPage": .int(Configuration.defaultSearchLimit),
            "searchReachDays": .int(Configuration.longestScanDays),
            "eventRecordCharacters": .int(Configuration.defaultMaxCharacters),
            "attendeesPerPage": .int(Configuration.defaultAttendeeLimit),
            "deletedRecordCharacters": .int(Configuration.deletedRecordCharacters),
            "callTimeoutSeconds": .int(Int(Configuration.callTimeout.components.seconds)),
        ]
        let value: Value = [
            "authorizationStatus": .string(authorization.name),
            "timeZone": .string(calendar.timeZone.identifier),
            "binary": .string(Self.binaryPath),
            "limits": limits,
        ]
        // What to do comes first, like every other notice, and the data after it.
        let remedy = authorization == .fullAccess ? [] : [ToolError.authorizationMessage(authorization)]
        return ToolStandard.withNotices(remedy, Format.json(value))
    }

    // MARK: Sources and calendars

    private func listSources(_ arguments: Arguments) async throws -> String {
        let page = try arguments.page(defaultLimit: Configuration.defaultSourceLimit, limits: Configuration.sourceLimitRange)
        let sources = try await store.sources().sorted {
            ($0.title.lowercased(), $0.sourceIdentifier) < ($1.title.lowercased(), $1.sourceIdentifier)
        }
        return ToolStandard.page(
            of: sources, limit: page.limit, offset: page.offset, things: "sources", notices: arguments.notices
        ) { rows in
            Format.json(["sources": .array(rows.map(Format.value))])
        }
    }

    private func listCalendars(_ arguments: Arguments) async throws -> String {
        let page = try arguments.page(
            defaultLimit: Configuration.defaultCalendarLimit, limits: Configuration.calendarLimitRange)
        let list = try await store.calendars()
        let calendars = list.calendars.sorted {
            ($0.title.lowercased(), $0.calendarIdentifier) < ($1.title.lowercased(), $1.calendarIdentifier)
        }
        return ToolStandard.page(
            of: calendars, limit: page.limit, offset: page.offset, things: "calendars", notices: arguments.notices
        ) { rows in
            Format.json([
                "defaultCalendarForNewEvents": Format.text(list.defaultCalendarForNewEvents),
                "calendars": .array(rows.map { Format.value($0) }),
            ])
        }
    }

    private func createCalendar(_ arguments: Arguments) async throws -> String {
        let created = try await store.createCalendar(
            title: try arguments.requiredString("title"),
            sourceIdentifier: try arguments.requiredString("sourceIdentifier"),
            color: try arguments.color("color"))
        return Format.json(Format.value(created))
    }

    private func updateCalendar(_ arguments: Arguments) async throws -> String {
        let identifier = try arguments.requiredString("calendarIdentifier")
        let changes = CalendarChanges(title: try arguments.optionalString("title"), color: try arguments.color("color"))
        guard !changes.isEmpty else { throw ToolError.nothingToUpdate }
        return Format.json(Format.value(try await store.updateCalendar(calendarIdentifier: identifier, changes: changes)))
    }

    private func deleteCalendar(_ arguments: Arguments) async throws -> String {
        let identifier = try arguments.requiredString("calendarIdentifier")
        guard try arguments.bool("confirm") else {
            throw ToolError.confirmationRequired(action: "Deleting a calendar and every event in it")
        }
        let removed = try await store.deleteCalendar(calendarIdentifier: identifier)
        return Format.json(["removed": Format.value(removed)])
    }

    private func refreshSources() async throws -> String {
        try await store.refreshSources()
        return Format.json(["refreshSourcesIfNecessary": "requested"])
    }

    // MARK: Search

    /// The stretch of time a search covers.
    struct SearchRange {
        var lower: Date
        /// `nil` when the search has no end.
        var upper: Date?
        /// `endDate` alone: the range starts as far back as one call looks, so earlier
        /// events exist that were never looked at.
        var startsAtTheReach = false
    }

    /// The first instant past `endDate`, which is included at the precision written: a
    /// plain day runs to its end, and a moment takes the events that start on it.
    private func inclusiveEnd(_ arguments: Arguments) throws -> Date? {
        guard let text = try arguments.optionalString("endDate"), let end = try arguments.optionalDate("endDate") else {
            return nil
        }
        return DateParsing.isDay(text)
            ? calendar.date(byAdding: .day, value: 1, to: end) ?? end : end.addingTimeInterval(1)
    }

    /// `end` is the first instant past the range.
    private func searchRange(start: Date?, end: Date?) throws -> SearchRange {
        switch (start, end) {
        case (let start?, let end?):
            guard end > start else { throw ToolError.rangeEndsBeforeItStarts }
            return SearchRange(lower: start, upper: end)
        case (let start?, nil):
            return SearchRange(lower: start, upper: nil)
        case (nil, let end?):
            let lower = calendar.date(byAdding: .day, value: -Configuration.longestScanDays, to: end) ?? end
            return SearchRange(lower: lower, upper: end, startsAtTheReach: true)
        case (nil, nil):
            return SearchRange(lower: calendar.startOfDay(for: now()), upper: nil)
        }
    }

    /// Why a scan ended, which decides what the result may say about the total.
    enum ScanEnd: Equatable {
        /// The whole range was looked at: the matches are all there are.
        case rangeCovered
        /// Enough matches for the page and one more: more exist, how many is not known.
        case pageFilled
        /// `Configuration.longestScanDays` were looked at and the range goes on.
        case reachExhausted
        /// `scanBudget` ran out between two pieces of the range.
        case outOfTime
    }

    struct Scan {
        var found: [EventSummary] = []
        var examined = 0
        /// The first instant not looked at.
        var reached: Date
        var end = ScanEnd.rangeCovered
    }

    /// A total order, so that no two events tie and a page boundary falls in the same
    /// place on the next call. EventKit promises no order of its own
    /// (`EKEventStore.eventsMatchingPredicate:`).
    static func precedes(_ lhs: EventSummary, _ rhs: EventSummary) -> Bool {
        let left = (lhs.id.occurrenceDate ?? .distantPast, lhs.id.eventIdentifier)
        let right = (rhs.id.occurrenceDate ?? .distantPast, rhs.id.eventIdentifier)
        return (lhs.startDate, lhs.endDate, left.0, left.1) < (rhs.startDate, rhs.endDate, right.0, right.1)
    }

    /// Walks the range one query at a time, oldest first, until it holds `needed` matches,
    /// the range ends, one call's reach is used up or the time budget runs out.
    ///
    /// `predicateForEvents(withStart:end:calendars:)` shortens a range longer than four
    /// years to its first four (`EKEventStore.h`), hence the pieces. Each query returns
    /// every event that overlaps its span, so an event that runs across a boundary comes
    /// back twice. It is kept only by the piece it starts in (or by the first piece, when it
    /// began before the range), which also keeps the pieces in order.
    private func scan(
        _ range: SearchRange, query: String?, calendarIdentifiers: [String]?, needed: Int
    ) async throws -> Scan {
        func matches(_ event: EventSummary) -> Bool {
            guard let query else { return true }
            return [event.title, event.location, event.notes].compactMap { $0 }
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
        let reach = calendar.date(byAdding: .day, value: Configuration.longestScanDays, to: range.lower) ?? range.lower
        let stop = range.upper.map { min($0, reach) } ?? reach
        let outOfTime = ContinuousClock.now + scanBudget

        var scan = Scan(reached: range.lower)
        while scan.reached < stop {
            // Never before the first piece: a call that returned nothing could not be
            // narrowed into one that returns something.
            if scan.reached > range.lower, ContinuousClock.now >= outOfTime {
                scan.end = .outOfTime
                return scan
            }
            let pieceStart = scan.reached
            let pieceEnd = min(
                calendar.date(byAdding: .day, value: Configuration.scanChunkDays, to: pieceStart) ?? stop, stop)
            let piece = try await store.events(
                startDate: pieceStart, endDate: pieceEnd, calendarIdentifiers: calendarIdentifiers)
            scan.examined += piece.count
            scan.found += piece.filter { event in
                guard event.startDate < pieceEnd, matches(event) else { return false }
                return pieceStart == range.lower ? true : event.startDate >= pieceStart
            }.sorted(by: Self.precedes)
            scan.reached = pieceEnd
            if scan.found.count >= needed { break }
        }
        if let upper = range.upper, scan.reached >= upper {
            scan.end = .rangeCovered
        } else {
            scan.end = scan.found.count >= needed ? .pageFilled : .reachExhausted
        }
        return scan
    }

    private func search(_ arguments: Arguments) async throws -> String {
        let range = try searchRange(start: try arguments.optionalDate("startDate"), end: try inclusiveEnd(arguments))
        let query = try arguments.optionalString("query")
        let identifiers = try arguments.stringArray("calendarIdentifiers")
        let page = try arguments.page(defaultLimit: Configuration.defaultSearchLimit, limits: Configuration.searchLimitRange)
        // An identifier that names no calendar would otherwise narrow the search to nothing,
        // which reads as an answer.
        if let identifiers {
            let known = Set(try await store.calendars().calendars.map(\.calendarIdentifier))
            if let unknown = identifiers.first(where: { !known.contains($0) }) {
                throw ToolError.calendarNotFound(unknown)
            }
        }

        // One more than the page holds, so that a full page can say whether more exist.
        let scan = try await scan(
            range, query: query, calendarIdentifiers: identifiers?.isEmpty == true ? nil : identifiers,
            needed: page.offset + page.limit + 1)
        let found = scan.found.count
        let reached = format.date(scan.reached).stringValue ?? ""

        var stopped: [String] = []
        switch scan.end {
        case .rangeCovered, .pageFilled:
            break
        case .reachExhausted:
            stopped.append(
                Notice.scanStopped(
                    after: scan.examined, things: "events", narrowBy: "startDate=\(reached) for the events from then on"))
        case .outOfTime:
            stopped.append(
                Notice.partial(
                    after: scan.examined, things: "events", narrowBy: "startDate=\(reached) for the events from then on"))
        }
        if range.startsAtTheReach {
            // The last second before the range, so the call that continues leaves no gap.
            let lower = format.date(range.lower.addingTimeInterval(-1)).stringValue ?? ""
            stopped.append(
                Notice.scanStopped(
                    after: scan.examined, things: "events", narrowBy: "endDate=\(lower) for the events before it"))
        }

        return ToolStandard.fitting(page.limit) { size in
            let rows = Array(scan.found.dropFirst(page.offset).prefix(size))
            let position: String? =
                switch scan.end {
                case .rangeCovered:
                    Notice.page(offset: page.offset, count: rows.count, total: found, things: "events")
                case .pageFilled:
                    Notice.page(offset: page.offset, count: rows.count, total: nil, things: "events")
                case .reachExhausted, .outOfTime:
                    Notice.page(
                        offset: page.offset, count: rows.count, total: found,
                        things: "events found before the scan stopped")
                }
            var clipped: [String] = []
            let rendered = Format.json([
                "startDate": format.date(range.lower), "endDate": format.date(range.upper),
                "timeZone": .string(calendar.timeZone.identifier),
                "events": .array(rows.map { format.row($0, clipped: &clipped) }),
            ])
            return ToolStandard.withNotices(
                arguments.notices + [position].compactMap { $0 } + stopped
                    + Format.clipNotices(clipped, tool: ToolCatalog.getName),
                rendered)
        }
    }

    // MARK: One event

    /// The event `eventIdentifier` (and `occurrenceDate`) or `calendarItemExternalIdentifier`
    /// names. An external identifier can match more than one event (`EKCalendarItem.h`
    /// lists when), and then the caller is told which ones to choose from.
    private func lookUp(_ arguments: Arguments) async throws -> EventRecord {
        let external = try arguments.optionalString("calendarItemExternalIdentifier")
        let identifier = try arguments.optionalString("eventIdentifier")
        guard (external == nil) != (identifier == nil) else {
            throw ToolError.badArgument(
                name: "eventIdentifier", reason: "pass either eventIdentifier or calendarItemExternalIdentifier")
        }
        guard let external else {
            let id = try arguments.eventID()
            guard let event = try await store.event(id) else { throw ToolError.eventNotFound(id) }
            return event
        }
        let matches = try await store.events(externalIdentifier: external)
        guard matches.count == 1, let event = matches.first else {
            guard !matches.isEmpty else {
                throw ToolError.eventNotFound(EventID(eventIdentifier: external))
            }
            let listed = matches.prefix(3).map {
                "\(ToolStandard.echo($0.id.eventIdentifier)) in \(ToolStandard.echo($0.calendar.title))"
            }
            throw ToolError.badArgument(
                name: "calendarItemExternalIdentifier",
                reason: "\(matches.count) events share it; read one by eventIdentifier: \(listed.joined(separator: "; "))\(matches.count > 3 ? " and \(matches.count - 3) more" : "")")
        }
        return event
    }

    private func get(_ arguments: Arguments) async throws -> String {
        let attendeePage = try arguments.page(
            defaultLimit: Configuration.defaultAttendeeLimit, limits: Configuration.attendeeLimitRange)
        let window = try arguments.window()
        let event = try await lookUp(arguments)

        // By name, then address: EventKit documents no order a second page could rely on.
        let attendees = event.attendees.sorted { ($0.name ?? "", $0.url) < ($1.name ?? "", $1.url) }
        let listed = Array(attendees.dropFirst(attendeePage.offset).prefix(attendeePage.limit))
        let record = Format.json(format.value(event, attendees: listed))

        var notices = arguments.notices
        if let position = Notice.page(
            offset: attendeePage.offset, count: listed.count, total: attendees.count, things: "attendees")
        {
            notices.append(position)
        }
        return ToolStandard.fitting(window.maxCharacters) { size in
            let part = ToolStandard.window(
                of: record, characterOffset: window.characterOffset, maxCharacters: size, label: "Event")
            return ToolStandard.withNotices(notices + [part.notice].compactMap { $0 }, part.text)
        }
    }

    // MARK: Writes

    /// Every property an event write can set, read from the arguments. `isUpdate` decides
    /// whether a text property may be emptied.
    private func changes(_ arguments: Arguments) throws -> EventChanges {
        var changes = EventChanges()
        changes.calendarIdentifier = try arguments.optionalString("calendarIdentifier")
        changes.title = try arguments.requiredEdit("title") { try Self.text($0, "title") }
        changes.startDate = try arguments.requiredEdit("startDate") { try arguments.dateValue($0, "startDate") }
        changes.endDate = try arguments.requiredEdit("endDate") { try arguments.dateValue($0, "endDate") }
        changes.isAllDay = try arguments.requiredEdit("isAllDay") { try Arguments.boolValue($0, "isAllDay") }
        changes.timeZone = try arguments.timeZoneEdit("timeZone")
        changes.location = try arguments.stringEdit("location")
        changes.structuredLocation = try arguments.structuredLocationEdit("structuredLocation")
        changes.url = try arguments.urlEdit("url")
        changes.notes = try arguments.stringEdit("notes")
        changes.availability = try arguments.requiredEdit("availability") {
            try Arguments.member(try Self.text($0, "availability"), of: EventKitNames.availability, argument: "availability")
        }
        changes.alarms = try arguments.alarmsEdit("alarms")
        changes.recurrenceRules = try arguments.recurrenceRulesEdit("recurrenceRules")
        return changes
    }

    private static func text(_ raw: Value, _ name: String) throws -> String {
        guard let text = raw.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        return text
    }

    /// The calendar a write names has to exist and accept changes: EventKit's own error for
    /// a read-only calendar does not say which one.
    private func requireWritable(_ identifier: String) async throws {
        guard let target = try await store.calendars().calendars.first(where: { $0.calendarIdentifier == identifier })
        else { throw ToolError.calendarNotFound(identifier) }
        guard target.allowsContentModifications else { throw ToolError.calendarReadOnly(title: target.title) }
    }

    private func receipt(_ event: EventRecord, changed: [String]? = nil) -> String {
        let rendered = format.receipt(event, changed: changed)
        return ToolStandard.withNotices(Format.clipNotices(rendered.clipped, tool: ToolCatalog.getName), rendered.text)
    }

    private func create(_ arguments: Arguments) async throws -> String {
        let changes = try changes(arguments)
        for required in ["title", "startDate", "endDate"] where !changes.changedFields.contains(required) {
            throw ToolError.missingArgument(required)
        }
        if let identifier = changes.calendarIdentifier { try await requireWritable(identifier) }
        return receipt(try await store.createEvent(changes))
    }

    private func update(_ arguments: Arguments) async throws -> String {
        let id = try arguments.eventID()
        let span = try arguments.span()
        let changes = try changes(arguments)
        guard !changes.isEmpty else { throw ToolError.nothingToUpdate }
        guard let existing = try await store.event(id) else { throw ToolError.eventNotFound(id) }
        guard existing.calendar.allowsContentModifications else {
            throw ToolError.calendarReadOnly(title: existing.calendar.title)
        }
        if let identifier = changes.calendarIdentifier { try await requireWritable(identifier) }
        let updated = try await store.updateEvent(id, changes: changes, span: span)
        return receipt(updated, changed: changes.changedFields)
    }

    private func delete(_ arguments: Arguments) async throws -> String {
        let id = try arguments.eventID()
        let span = try arguments.span()
        let confirmed = try arguments.bool("confirm")
        guard let existing = try await store.event(id) else { throw ToolError.eventNotFound(id) }
        guard existing.calendar.allowsContentModifications else {
            throw ToolError.calendarReadOnly(title: existing.calendar.title)
        }
        guard confirmed else { throw ToolError.confirmationRequired(action: "Deleting an event") }
        let removed = try await store.deleteEvent(id, span: span)
        let record = Format.json(["removed": format.value(removed, attendees: removed.attendees)])
        return ToolStandard.fitting(Configuration.deletedRecordCharacters) { size in
            let shown = ToolStandard.window(of: record, characterOffset: 0, maxCharacters: size).text
            let notices = shown.count < record.count ? [Notice.cutForGood(limit: shown.count, total: record.count)] : []
            return ToolStandard.withNotices(notices, shown)
        }
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path } ?? "(unknown)"
    }
}

extension CalendarAuthorization {
    /// `EKAuthorizationStatus` by its Swift case name.
    var name: String {
        switch self {
        case .notDetermined: "notDetermined"
        case .restricted: "restricted"
        case .denied: "denied"
        case .writeOnly: "writeOnly"
        case .fullAccess: "fullAccess"
        }
    }
}
