# apple-calendar-mcp

A local MCP server, written in Swift, that gives Claude the macOS **Calendar** app through EventKit, Apple's calendar framework. It ships as a Claude extension.

Every argument and every key of a result is the EventKit property it maps to, with EventKit's type: enumerations by their Swift case names (`busy`, `weekly`, `futureEvents`), dates in ISO 8601, alarm offsets in seconds, colours as sRGB components. Results are JSON. There is no network, no credential and no cloud API: iCloud is only the sync engine that fills the local calendar store, and the gate is macOS privacy consent.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `calendar_status` | Checks whether this server may reach Calendar, without asking macOS. Reads nothing. |
| `calendar_list_sources` | Lists every EKSource, the accounts that hold calendars, delegated ones included. |
| `calendar_list_calendars` | Lists every EKCalendar that holds events, or with sourceIdentifiers only those of the sources named, as EKEventStore(sources:) does; that reaches the calendars of delegated sources too. |
| `calendar_create_calendar` | Creates an event calendar in a source, with EKEventStore.saveCalendar. Some sources do not allow calendars to be added, and EventKit refuses then. The account syncs the new calendar to every device; calendar_delete_calendar undoes it. |
| `calendar_update_calendar` | Changes a calendar's title or color, with EKEventStore.saveCalendar. EventKit refuses a calendar that isImmutable. The previous values are overwritten and this server cannot restore them; the account syncs the change to every device. |
| `calendar_delete_calendar` | Permanently removes a calendar and every event in it, with EKEventStore.removeCalendar. It cannot be undone, and the account syncs the removal to every device. EventKit refuses a calendar that isImmutable. A calendar whose allowedEntityTypes holds reminder as well as event is a mixed one: without access to Reminders EventKit removes only its events and keeps the calendar. |
| `calendar_refresh_sources` | Starts a synchronisation: asks every account that holds calendars to pull new data from its server, with EKEventStore.refreshSourcesIfNecessary. EventKit decides whether one is necessary, and it finishes after the call returns, so events and calendars read afterwards can differ from those read before. The call itself creates, changes and deletes nothing. |
| `calendar_search_events` | Finds the events that overlap a range, with EKEventStore.predicateForEvents, which filters by date and calendar only; the optional text filter query is this server's own. One call looks at no more than 1464 days, oldest first. |
| `calendar_get_event` | Reads one EKEvent by eventIdentifier (and occurrenceDate for an occurrence of a repeating event), by calendarItemIdentifier, or by calendarItemExternalIdentifier, the server's own identifier, which is the same on every device. Pass exactly one of the three. |
| `calendar_create_event` | Saves a new EKEvent, repeating when it has recurrenceRules. EventKit cannot invite attendees, so an event made here has none. The account syncs it to every device; calendar_delete_event undoes it. |
| `calendar_update_event` | Changes properties of one EKEvent and saves it. A property left out stays as it is. On a repeating event, span thisEvent (the default) changes only the occurrence named by occurrenceDate, and futureEvents that occurrence and every later one. The previous values are overwritten and this server cannot restore them; the account syncs the change to every device. |
| `calendar_delete_event` | Permanently removes one EKEvent. For a repeating event, span thisEvent (the default) removes only the occurrence named by occurrenceDate and leaves the rest of the series, and futureEvents removes that occurrence and every later one; an event that does not repeat is removed whole. It cannot be undone, the account syncs the removal to every device, and nothing can read the event afterwards. |

The arguments that are not EventKit's own are the paging ones (`limit`, `offset`, `character_offset`, `max_characters`), `confirm`, `expected_name` and one declared exception: `query` in `calendar_search_events`. EventKit has no text search, so the server keeps, among the events its predicate returned for the date range and calendars, those whose title, location, notes or url contain the text, ignoring case and diacritics.

Each tool is its own permission switch in Claude, so reading, writing and deleting are chosen separately. Deleting a calendar or an event requires `confirm=true` and `expected_name`, the title it has now; moving an event to another calendar with `calendar_update_event` requires `expected_name` too. A title that differs changes nothing and is answered with both titles. An occurrence of a repeating event is addressed by its `eventIdentifier` and `occurrenceDate`, and `expected_name` is the series' title. Every result shows the title of each calendar, source and event beside its identifier, and an occurrence is named with its title and date in the log.

## What it can reach

Calendar data through EventKit and nothing else. The first tool that reads calendars makes macOS ask whether `apple-calendar-mcp` may access your calendars; approve **full access**, kept under System Settings → Privacy & Security → Calendars. Write-only access is not enough, because an update or a delete reads the event it changes. `calendar_status` reports the permission without asking.

The server runs inside the App Sandbox with the entitlements in `Resources/entitlements.plist`: Calendars and the folder of its log. It opens none of your files and cannot use the network.

The binary is its own privacy subject, because Claude Desktop starts MCP servers so that they cannot borrow the permissions of the app; the embedded `Resources/Info.plist` carries the usage description macOS shows.

## Log

Every call is logged, reads included, to `~/Library/Logs/codes.eneko.mcp/apple-calendar-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the tool, its effect, the kind of object, the name and identifier of each object touched (a name is cut to 60 characters), how many there were, the outcome, the kind of error and the duration. A call that deletes is written once before it acts and once after. It never holds the text of an event, a search text or any other argument.

## Install and build

Requirements: macOS 27.0 or later, Swift 6.0 or later (Xcode 27 ships it) and a code signing identity.

Run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, takes the icon from the Calendar.app installed on this Mac (the icon is never committed), signs the binary with the entitlements, checks the sandbox and the tools, and writes `dist/apple-calendar-mcp.mcpb`. Set `MCPB_SIGN_IDENTITY` to the name or hash of your Developer ID Application certificate; unset, it signs ad hoc and macOS asks for permission again after every rebuild. Then open `dist/apple-calendar-mcp.mcpb` with Claude Desktop.

```bash
swift build --build-tests
swift test
```

The tests run against an in-memory fake of the event store, need no permission and never touch a real calendar.

## Known limits

- **Not run against a live calendar.** The tests use a fake, and the packed binary was only asked for its tool list and for refusals that happen before any calendar is read. These EventKit calls are written from Apple's documentation and have not run against a real calendar here: `EKEventStore(sources:)` for `sourceIdentifiers`, `calendarItem(withIdentifier:)`, creating, changing and removing a calendar, saving and removing an event, and the mixed-calendar case of `removeCalendar`.
- **Attendees, the organizer and `status` are read only.** EventKit cannot invite anyone or cancel an event; to cancel, delete it.
- **Alarms that open a URL** cannot be created or changed (`EKAlarm.h`).
- **An occurrence is found by searching around its `occurrenceDate`.** EventKit has no lookup of one occurrence by date, so the server looks within 366 days either side of it; an occurrence that was moved further than that from its `occurrenceDate` is not found.
- **Identifiers are not durable.** EventKit can change an `eventIdentifier` when an event moves calendar or an account resynchronises; search again rather than reuse one. `calendarItemExternalIdentifier` is the server's own and more stable.
- **A search cannot say how many events match when it stops at a full page** before the end of a range longer than 366 days: it says that more exist and how to get them.
- **A calendar that also holds reminders** is kept by `calendar_delete_calendar` when the server has no access to Reminders; only its events are removed, and the result says so.
- **`calendar_refresh_sources` starts a synchronisation** that finishes after the call returns.
- **`calendar_delete_event` cuts a record longer than 38,000 characters**, and says so first. The rest is gone with the event.
- **Not exposed, because EventKit offers no way:** writing attendees or `status`, alarms that open a URL, `EKVirtualConferenceProvider` (an app extension supplies it) and `EKEventStoreChangedNotification` (a request and response server has nowhere to deliver it). Reminders belong to `apple-reminders-mcp`.

## Licence

MIT.
