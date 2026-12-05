<p align="center">
  <img src="extension/icon.png" width="128" height="128" alt="apple-calendar-mcp icon">
</p>

# apple-calendar-mcp

A local MCP server, written in Swift, exposing the macOS **Calendar** app to Claude
through `EventKit`. It ships as a Claude extension.

No network, no credentials, no cloud API. iCloud is only the sync engine that fills the
local calendar store; this server reads and writes that local store, and the gate is
macOS **privacy consent** rather than authentication.

Not affiliated with or endorsed by Apple Inc.

## Tools

Every argument and every key of a result is the EventKit property it maps to, with
EventKit's type: enumerations by their Swift case names (`busy`, `weekly`,
`futureEvents`), dates in ISO 8601, alarm offsets in seconds, colours as sRGB components.
Results are JSON. The one argument that is not EventKit's own is `query` in
`calendar_search_events`, a text filter applied to what EventKit returns.

| Tool | EventKit | What it does |
|---|---|---|
| `calendar_status` | `authorizationStatus(for:)` | Reports the permission without asking for it, and the sizes results keep to. |
| `calendar_list_sources` | `sources`, `delegateSources` | Lists the accounts that hold calendars. |
| `calendar_list_calendars` | `calendars(for: .event)`, `defaultCalendarForNewEvents` | Lists the event calendars with every `EKCalendar` property. |
| `calendar_create_calendar` | `saveCalendar(_:commit:)` | Creates an event calendar in a source. |
| `calendar_update_calendar` | `saveCalendar(_:commit:)` | Changes a calendar's title or colour. |
| `calendar_delete_calendar` | `removeCalendar(_:commit:)` | Removes a calendar and every event in it. Requires `confirm=true`. |
| `calendar_refresh_sources` | `refreshSourcesIfNecessary()` | Asks EventKit to pull new data from the accounts' servers. |
| `calendar_search_events` | `predicateForEvents(withStart:end:calendars:)` | Finds the events that overlap a range, a page at a time. |
| `calendar_get_event` | `event(withIdentifier:)`, `calendarItems(withExternalIdentifier:)` | Reads one event with every property EventKit gives. |
| `calendar_create_event` | `save(_:span:commit:)` | Saves a new event: time zone, location, availability, alarms, recurrence rules. |
| `calendar_update_event` | `save(_:span:commit:)` | Changes an event, or an occurrence and the later ones. |
| `calendar_delete_event` | `remove(_:span:commit:)` | Deletes an event, or an occurrence and the later ones. Requires `confirm=true`. |

An occurrence of a repeating event is addressed as EventKit addresses it: its
`eventIdentifier`, which every occurrence shares, and its `occurrenceDate`.

## Install

### Requirements

- macOS 15 or later
- Swift 6.0 or later (Xcode 26 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission
  again — see Signing.

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it and writes `dist/apple-calendar-mcp.mcpb`. Then open `dist/apple-calendar-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Grant the permission

`calendar_status` reports the permission without asking for it. The first call of a tool
that reads events, such as `calendar_list_calendars`, raises the consent dialog. Approve
**full access**. The entry appears as **apple-calendar-mcp** under
System Settings → Privacy & Security → Calendars.

macOS 14 split calendar access into full and write-only. **Write-only is not enough**:
every tool but `calendar_status` reads events or calendars, and an update or a delete
first reads the event it changes. `calendar_status` says so explicitly if that is the
state you land in.

The binary is **its own privacy subject**: Claude Desktop launches MCP servers through
`Contents/Helpers/disclaimer`, which calls `responsibility_spawnattrs_setdisclaim`, so the
child cannot inherit the host app's permissions — and Claude.app declares no Calendars
usage description anyway. Hence the `Info.plist` embedded at link time.

If no dialog ever appears:

```bash
otool -P extension/server/apple-calendar-mcp | grep NSCalendarsFullAccessUsageDescription
```

## Known limits

These are EventKit's, and the server reports them rather than working around them.

- **Attendees, the organizer and `status` are read only.** EventKit cannot invite anyone
  or cancel an event; to cancel, delete it.
- **Alarms that open a URL** cannot be created or changed since OS X 10.9 (`EKAlarm.h`).
- **Identifiers are not durable.** EventKit can change an `eventIdentifier` when an event
  moves calendar or an account resynchronises, which is why every workflow starts with a
  search. `calendarItemExternalIdentifier` is the server's own and more stable.
- **A search cannot say how many events match when it stops at a full page** before the end
  of a range longer than 366 days: it says that more exist and how to get them.
- **`calendar_delete_event` cuts a record longer than 38,000 characters**, and says so first.
  The rest is gone with the event.

## Development

```bash
swift build
swift test
```

All tests run against an in-memory fake at a fixed instant. They need no permissions and
never touch a real calendar — see `CLAUDE.md`, whose first section is the rule that makes
that non-negotiable.

`MCPServer.swift`, `Value.swift` and `ToolStandard.swift`, with their tests
`MCPProtocolTests.swift` and `ToolStandardTests.swift`, are the same files in every one of
the author's MCP servers. `BoundsTests.swift` holds this server's own tools to the limits
`ToolStandard.swift` sets.

Manual verification against a live calendar is the owner's job.

## Licence

MIT.
