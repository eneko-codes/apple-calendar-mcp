import Foundation
import Synchronization

public struct ToolReply: Sendable {
    public var text: String
    public var objects: [TouchedObject]
    public var count: Int?

    public init(_ text: String, objects: [TouchedObject], count: Int? = nil) {
        self.text = text
        self.objects = objects
        self.count = count
    }
}

final class Subject: Sendable {
    private let held = Mutex<[TouchedObject]>([])
    var objects: [TouchedObject] { held.withLock { $0 } }
    func set(_ objects: [TouchedObject]) { held.withLock { $0 = objects } }
}

public struct CalendarTools: ToolHandler {
    @TaskLocal static var subject: Subject?

    private let store: any EventStore
    private let calendar: Calendar
    private let format: Format
    private let timeout: Duration
    private let scanBudget: Duration

    public init(
        store: any EventStore,
        calendar: Calendar = .current,
        timeout: Duration = Configuration.callTimeout,
        scanBudget: Duration = Configuration.scanBudget
    ) {
        self.store = store
        self.calendar = calendar
        self.format = Format(calendar: calendar)
        self.timeout = timeout
        self.scanBudget = scanBudget
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let subject = Subject()
        let outcome = await Self.$subject.withValue(subject) {
            await Deadline.run(within: timeout) {
                do {
                    return Result<ToolReply, any Error>.success(try await run(parameters))
                } catch {
                    return .failure(error)
                }
            }
        }
        switch outcome {
        case .success(let reply)?:
            return ToolOutput(text: reply.text, objects: reply.objects, count: reply.count)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started, objects: subject.objects)
        case nil:
            let readOnly = ToolCatalog.all().first { $0.name == parameters.name }?.annotations.readOnlyHint ?? true
            return failure(
                ToolError.timedOut(seconds: Int(timeout.components.seconds), readOnly: readOnly),
                tool: parameters.name, since: started, objects: subject.objects)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant, objects: [TouchedObject]
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let known = error as? ToolError ?? .storeFailure(error.localizedDescription)
        return ToolOutput(failure: Diagnostics.kind(of: known), text: known.message, objects: objects)
    }

    private func run(_ parameters: ToolCall) async throws -> ToolReply {
        let arguments = Arguments(parameters.arguments, calendar: calendar)

        guard let tool = ToolCatalog.all().first(where: { $0.name == parameters.name }) else {
            throw ToolError.unknownTool(parameters.name)
        }
        let taken = (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
        if let stray = (parameters.arguments ?? [:]).keys.sorted().first(where: { !taken.contains($0) }) {
            if tool.name == ToolCatalog.updateName, stray == "calendarIdentifier" {
                throw ToolError.badArgument(
                    name: stray, reason: "an event is moved to another calendar by \(ToolCatalog.moveName)")
            }
            throw ToolError.unknownArgument(name: stray, tool: tool.name, taken: taken)
        }
        if parameters.name == ToolCatalog.statusName { return status() }
        try requireDeclared(of: tool, arguments)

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
        case ToolCatalog.moveName: return try await move(arguments)
        case ToolCatalog.deleteName: return try await delete(arguments)
        default: throw ToolError.unknownTool(parameters.name)
        }
    }

    private func requireDeclared(of tool: Tool, _ arguments: Arguments) throws {
        let schema = tool.inputSchema.objectValue ?? [:]
        let required = schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
        for name in required where name != "confirm" && !arguments.isGiven(name) {
            throw ToolError.missingArgument(name)
        }
        for (trigger, needed) in schema["dependentRequired"]?.objectValue ?? [:] where arguments.isGiven(trigger) {
            for name in needed.arrayValue?.compactMap(\.stringValue) ?? [] where !arguments.isGiven(name) {
                throw ToolError.requiredWith(name: name, trigger: trigger)
            }
        }
        if required.contains("confirm"), !(try arguments.bool("confirm")) {
            throw ToolError.confirmationRequired(action: ToolCatalog.confirmationActions[tool.name] ?? tool.name)
        }
    }

    private func concerning(_ objects: TouchedObject...) {
        Self.subject?.set(objects)
    }

    private func requireName(_ expected: String, is present: String, kind: String) throws {
        let trimmed = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard trimmed(expected).caseInsensitiveCompare(trimmed(present)) == .orderedSame else {
            throw ToolError.nameMismatch(kind: kind, expected: expected, present: present)
        }
    }

    private func object(_ source: SourceRecord) -> TouchedObject {
        TouchedObject(name: source.title, identifier: source.sourceIdentifier)
    }

    private func object(_ calendar: CalendarRecord) -> TouchedObject {
        TouchedObject(name: calendar.title, identifier: calendar.calendarIdentifier)
    }

    private func object(_ event: EventRecord) -> TouchedObject {
        TouchedObject(
            name: format.name(title: event.title, id: event.id), identifier: event.id.eventIdentifier)
    }

    private func object(_ event: EventSummary) -> TouchedObject {
        TouchedObject(
            name: format.name(title: event.title, id: event.id), identifier: event.id.eventIdentifier)
    }

    private func requireAccess() async throws {
        var authorization = store.authorization()
        if authorization == .notDetermined {
            authorization = try await store.requestAccess()
        }
        guard authorization.isUsable else { throw ToolError.notAuthorized(authorization) }
    }

    private func status() -> ToolReply {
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
        let remedy = authorization == .fullAccess ? [] : [ToolError.authorizationMessage(authorization)]
        return ToolReply(ToolStandard.withNotices(remedy, Format.json(value)), objects: [])
    }

    private func listSources(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(defaultLimit: Configuration.defaultSourceLimit, limits: Configuration.sourceLimitRange)
        let sources = try await store.sources().sorted {
            ($0.title.lowercased(), $0.sourceIdentifier) < ($1.title.lowercased(), $1.sourceIdentifier)
        }
        var shown: [SourceRecord] = []
        let text = ToolStandard.page(
            of: sources, limit: page.limit, offset: page.offset, things: "sources", notices: arguments.notices
        ) { rows in
            shown = rows
            return Format.json(["sources": .array(rows.map(Format.value))])
        }
        return ToolReply(text, objects: shown.map(object))
    }

    private func listCalendars(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(
            defaultLimit: Configuration.defaultCalendarLimit, limits: Configuration.calendarLimitRange)
        let list = try await store.calendars(sourceIdentifiers: try arguments.identifiers("sourceIdentifiers"))
        let calendars = list.calendars.sorted {
            ($0.title.lowercased(), $0.calendarIdentifier) < ($1.title.lowercased(), $1.calendarIdentifier)
        }
        var shown: [CalendarRecord] = []
        let text = ToolStandard.page(
            of: calendars, limit: page.limit, offset: page.offset, things: "calendars", notices: arguments.notices
        ) { rows in
            shown = rows
            return Format.json([
                "defaultCalendarForNewEvents": Format.text(list.defaultCalendarForNewEvents),
                "calendars": .array(rows.map { Format.value($0) }),
            ])
        }
        return ToolReply(text, objects: shown.map(object))
    }

    private func createCalendar(_ arguments: Arguments) async throws -> ToolReply {
        let created = try await store.createCalendar(
            title: try arguments.requiredString("title"),
            sourceIdentifier: try arguments.requiredString("sourceIdentifier"),
            color: try arguments.color("color"))
        return ToolReply(Format.json(Format.value(created)), objects: [object(created)])
    }

    private func updateCalendar(_ arguments: Arguments) async throws -> ToolReply {
        let identifier = try arguments.requiredString("calendarIdentifier")
        let changes = CalendarChanges(title: try arguments.optionalString("title"), color: try arguments.color("color"))
        guard !changes.isEmpty else { throw ToolError.nothingToUpdate }
        let updated = try await store.updateCalendar(calendarIdentifier: identifier, changes: changes)
        let fields: [Value] = (changes.title == nil ? [] : ["title"]) + (changes.color == nil ? [] : ["color"])
        return ToolReply(
            Format.json(["changedFields": .array(fields), "calendar": Format.value(updated)]),
            objects: [object(updated)])
    }

    private func presentCalendar(_ identifier: String) async throws -> CalendarRecord {
        guard let found = try await store.calendars(sourceIdentifiers: nil).calendars.first(where: { $0.calendarIdentifier == identifier })
        else { throw ToolError.calendarNotFound(identifier) }
        return found
    }

    private func deleteCalendar(_ arguments: Arguments) async throws -> ToolReply {
        let identifier = try arguments.requiredString("calendarIdentifier")
        let expected = try arguments.expectedName()
        let present = try await presentCalendar(identifier)
        concerning(object(present))
        try requireName(expected, is: present.title, kind: "calendar")
        let removal = try await store.deleteCalendar(calendarIdentifier: identifier)
        let kept = removal.stillExists ? [Self.calendarKeptForReminders] : []
        return ToolReply(
            ToolStandard.withNotices(kept, Format.json(["removed": Format.value(removal.calendar)])),
            objects: [object(removal.calendar)])
    }

    static let calendarKeptForReminders = """
        Only its events were removed. EventKit still holds this calendar, which also holds reminders \
        that this server has no access to.
        """

    private func refreshSources() async throws -> ToolReply {
        let sources = try await store.sources().sorted {
            ($0.title.lowercased(), $0.sourceIdentifier) < ($1.title.lowercased(), $1.sourceIdentifier)
        }
        try await store.refreshSources()
        let named = Array(sources.prefix(Configuration.defaultSourceLimit))
        let notices =
            sources.count > named.count
            ? ["\(named.count) of \(sources.count) sources are named here. calendar_list_sources lists every source."] : []
        return ToolReply(
            ToolStandard.withNotices(
                notices,
                Format.json(["refreshSourcesIfNecessary": "requested", "sources": .array(named.map(Format.value))])),
            objects: named.map(object), count: sources.count)
    }

    enum ScanEnd: Equatable {
        case rangeCovered
        case pageFilled
        case reachExhausted
        case outOfTime
    }

    struct Scan {
        var found: [EventSummary] = []
        var examined = 0
        var reached: Date
        var end = ScanEnd.rangeCovered
    }

    static func precedes(_ lhs: EventSummary, _ rhs: EventSummary) -> Bool {
        let left = (lhs.id.occurrenceDate ?? .distantPast, lhs.id.eventIdentifier)
        let right = (rhs.id.occurrenceDate ?? .distantPast, rhs.id.eventIdentifier)
        return (lhs.startDate, lhs.endDate, left.0, left.1) < (rhs.startDate, rhs.endDate, right.0, right.1)
    }

    static func matches(_ event: EventSummary, query: String?) -> Bool {
        guard let query else { return true }
        return [event.title, event.location, event.notes, event.url].compactMap { $0 }
            .contains { $0.localizedStandardContains(query) }
    }

    private func scan(
        _ range: Range<Date>, query: String?, calendarIdentifiers: [String]?, needed: Int
    ) async throws -> Scan {
        let reach =
            calendar.date(byAdding: .day, value: Configuration.longestScanDays, to: range.lowerBound) ?? range.lowerBound
        let stop = min(range.upperBound, reach)
        let outOfTime = ContinuousClock.now + scanBudget

        var scan = Scan(reached: range.lowerBound)
        while scan.reached < stop {
            if scan.reached > range.lowerBound, ContinuousClock.now >= outOfTime {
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
                let belongsToAnEarlierPiece = pieceStart > range.lowerBound && event.startDate < pieceStart
                let belongsToALaterPiece = pieceEnd < range.upperBound && event.startDate >= pieceEnd
                return !belongsToAnEarlierPiece && !belongsToALaterPiece && Self.matches(event, query: query)
            }.sorted(by: Self.precedes)
            scan.reached = pieceEnd
            if scan.found.count >= needed { break }
        }
        if scan.reached >= range.upperBound {
            scan.end = .rangeCovered
        } else {
            scan.end = scan.found.count >= needed ? .pageFilled : .reachExhausted
        }
        return scan
    }

    private func search(_ arguments: Arguments) async throws -> ToolReply {
        let start = try arguments.requiredDate("startDate")
        let end = try arguments.requiredDate("endDate")
        guard start < end else { throw ToolError.rangeEndsBeforeItStarts }
        let identifiers = try arguments.identifiers("calendarIdentifiers")
        let query = try arguments.optionalString("query")
        let page = try arguments.page(defaultLimit: Configuration.defaultSearchLimit, limits: Configuration.searchLimitRange)

        let scan = try await scan(
            start..<end, query: query, calendarIdentifiers: identifiers, needed: page.offset + page.limit + 1)
        let found = scan.found.count
        let continuation = "startDate=\(format.date(scan.reached).stringValue ?? "") for the events from then on"
        let stopped: [String] =
            switch scan.end {
            case .rangeCovered, .pageFilled: []
            case .reachExhausted:
                [Notice.scanStopped(after: scan.examined, things: "events", narrowBy: continuation)]
            case .outOfTime:
                [Notice.partial(after: scan.examined, things: "events", narrowBy: continuation)]
            }

        var shown: [EventSummary] = []
        let text = ToolStandard.fitting(page.limit) { size in
            let rows = Array(scan.found.dropFirst(page.offset).prefix(size))
            shown = rows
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
            let emptiness: [String] =
                rows.isEmpty && page.offset == 0 && scan.end == .rangeCovered
                ? [
                    Self.nothingFound(
                        from: format.date(start).stringValue ?? "", to: format.date(end).stringValue ?? "",
                        inTheCalendarsNamed: identifiers != nil, matching: query != nil)
                ] : []
            var clipped: [String] = []
            let rendered = Format.json([
                "startDate": format.date(start), "endDate": format.date(end),
                "timeZone": .string(calendar.timeZone.identifier),
                "query": query.map { .string(ToolStandard.echo($0)) } ?? .null,
                "events": .array(rows.map { format.row($0, clipped: &clipped) }),
            ])
            return ToolStandard.withNotices(
                arguments.notices + [position].compactMap { $0 } + emptiness + stopped
                    + Format.clipNotices(clipped, tool: ToolCatalog.getName),
                rendered)
        }
        return ToolReply(text, objects: shown.map(object))
    }

    static func nothingFound(from start: String, to end: String, inTheCalendarsNamed named: Bool, matching: Bool) -> String {
        let where_ = named ? "in the calendars named" : "in any calendar"
        let filter = matching ? " whose title, location, notes or url contain the query" : ""
        return "No event\(filter) overlaps \(start) to \(end) \(where_). That does not show that none exists outside that range or in other calendars."
    }

    private func lookUp(_ arguments: Arguments) async throws -> EventRecord {
        let names = ["eventIdentifier", "calendarItemIdentifier", "calendarItemExternalIdentifier"]
        let given = try names.compactMap { name in try arguments.optionalString(name).map { (name: name, value: $0) } }
        guard given.count == 1, let key = given.first else {
            throw ToolError.badArgument(name: names[0], reason: "pass exactly one of \(names.joined(separator: ", "))")
        }
        if key.name == "eventIdentifier" {
            let id = try arguments.eventID()
            guard let event = try await store.event(id) else { throw ToolError.eventNotFound(id) }
            return event
        }
        guard try arguments.optionalDate("occurrenceDate") == nil else {
            throw ToolError.badArgument(
                name: "occurrenceDate",
                reason: "it names an occurrence together with eventIdentifier only; \(key.name) reads the first one")
        }
        let matches =
            key.name == "calendarItemIdentifier"
            ? try await store.event(calendarItemIdentifier: key.value).map { [$0] } ?? []
            : try await store.events(externalIdentifier: key.value)
        guard let event = matches.first else {
            throw ToolError.calendarItemNotFound(argument: key.name, value: key.value)
        }
        guard matches.count == 1 else {
            let listed = matches.prefix(3).map {
                "\(ToolStandard.echo($0.id.eventIdentifier)) in \(ToolStandard.echo($0.calendar.title))"
            }
            throw ToolError.badArgument(
                name: key.name,
                reason: "\(matches.count) events share it; read one by eventIdentifier: \(listed.joined(separator: "; "))\(matches.count > 3 ? " and \(matches.count - 3) more" : "")")
        }
        return event
    }

    private func get(_ arguments: Arguments) async throws -> ToolReply {
        let attendeePage = try arguments.page(
            defaultLimit: Configuration.defaultAttendeeLimit, limits: Configuration.attendeeLimitRange)
        let window = try arguments.window()
        let event = try await lookUp(arguments)

        let attendees = event.attendees.sorted { ($0.name ?? "", $0.url) < ($1.name ?? "", $1.url) }
        let listed = Array(attendees.dropFirst(attendeePage.offset).prefix(attendeePage.limit))
        let record = Format.json(format.value(event, attendees: listed))

        var notices = arguments.notices
        if let position = Notice.page(
            offset: attendeePage.offset, count: listed.count, total: attendees.count, things: "attendees")
        {
            notices.append(position)
        }
        let text = ToolStandard.fitting(window.maxCharacters) { size in
            let part = ToolStandard.window(
                of: record, characterOffset: window.characterOffset, maxCharacters: size, label: "Event")
            return ToolStandard.withNotices(notices + [part.notice].compactMap { $0 }, part.text)
        }
        return ToolReply(text, objects: [object(event)])
    }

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

    private func requireWritable(_ identifier: String) async throws {
        guard let target = try await store.calendars(sourceIdentifiers: nil).calendars.first(where: { $0.calendarIdentifier == identifier })
        else { throw ToolError.calendarNotFound(identifier) }
        guard target.allowsContentModifications else { throw ToolError.calendarReadOnly(title: target.title) }
    }

    private func receipt(_ event: EventRecord, changed: [String]? = nil) -> String {
        let rendered = format.receipt(event, changed: changed)
        return ToolStandard.withNotices(Format.clipNotices(rendered.clipped, tool: ToolCatalog.getName), rendered.text)
    }

    private func create(_ arguments: Arguments) async throws -> ToolReply {
        let changes = try changes(arguments)
        for required in ["title", "startDate", "endDate"] where !changes.changedFields.contains(required) {
            throw ToolError.missingArgument(required)
        }
        if let identifier = changes.calendarIdentifier { try await requireWritable(identifier) }
        let created = try await store.createEvent(changes)
        return ToolReply(receipt(created), objects: [object(created)])
    }

    private func update(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.eventID()
        let span = try arguments.span()
        let changes = try changes(arguments)
        guard !changes.isEmpty else { throw ToolError.nothingToUpdate }
        guard let existing = try await store.event(id) else { throw ToolError.eventNotFound(id) }
        concerning(object(existing))
        guard existing.calendar.allowsContentModifications else {
            throw ToolError.calendarReadOnly(title: existing.calendar.title)
        }
        let updated = try await store.updateEvent(id, changes: changes, span: span)
        return ToolReply(receipt(updated, changed: changes.changedFields), objects: [object(updated)])
    }

    private func move(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.eventID()
        let span = try arguments.span()
        let target = try arguments.requiredString("calendarIdentifier")
        let expected = try arguments.expectedName()
        guard let existing = try await store.event(id) else { throw ToolError.eventNotFound(id) }
        concerning(object(existing))
        try requireName(expected, is: existing.title, kind: "event")
        guard existing.calendar.allowsContentModifications else {
            throw ToolError.calendarReadOnly(title: existing.calendar.title)
        }
        try await requireWritable(target)
        var changes = EventChanges()
        changes.calendarIdentifier = target
        let moved = try await store.updateEvent(id, changes: changes, span: span)
        return ToolReply(receipt(moved, changed: changes.changedFields), objects: [object(moved)])
    }

    private func delete(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.eventID()
        let span = try arguments.span()
        let expected = try arguments.expectedName()
        guard let existing = try await store.event(id) else { throw ToolError.eventNotFound(id) }
        concerning(object(existing))
        try requireName(expected, is: existing.title, kind: "event")
        guard existing.calendar.allowsContentModifications else {
            throw ToolError.calendarReadOnly(title: existing.calendar.title)
        }
        let removed = try await store.deleteEvent(id, span: span)
        let record = Format.json(["removed": format.value(removed, attendees: removed.attendees)])
        let text = ToolStandard.fitting(Configuration.deletedRecordCharacters) { size in
            let shown = ToolStandard.window(of: record, characterOffset: 0, maxCharacters: size).text
            let notices = shown.count < record.count ? [Notice.cutForGood(limit: shown.count, total: record.count)] : []
            return ToolStandard.withNotices(notices, shown)
        }
        return ToolReply(text, objects: [object(removed)])
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path } ?? "(unknown)"
    }
}

extension CalendarAuthorization {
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
