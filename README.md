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

| Tool | What it does |
|---|---|
| `calendar_status` | Checks whether this server has permission to reach Calendar. It reads no events. |
| `calendar_list_calendars` | Lists the calendars of every account. |
| `calendar_search_events` | Finds events between 'from_date' and 'to_date', both days included, and from today onwards when neither is given. 'from_date' alone runs on with no end; 'to_date' alone covers the 1464 days up to it. 'query' matches text in the title, the location and the notes; 'calendars' matches the calendar name. One call looks at no more than 1464 days, oldest first, and stops as soon as its page is full. |
| `calendar_get_event` | Reads one event by its id. For a repeating series the id encodes which occurrence is meant, so it cannot be shortened or rebuilt by hand. |
| `calendar_create_event` | Adds one event to a calendar: a single event with no recurrence and no attendees, which EventKit does not let a program add. It is all-day when 'start' and 'end' are both plain days (2026-08-12), and timed otherwise. A date in the past is accepted. |
| `calendar_update_event` | Changes fields of one event, whether it is past, in progress or upcoming. A field left out stays as it is; "" empties location, notes or url, and [] removes every alarm. On a repeating series, 'span' sets whether the change reaches one occurrence or that one and all later ones. |
| `calendar_delete_event` | Permanently deletes one event, whether it is past, in progress or upcoming. It cannot be undone, and nothing can read the event afterwards. On a repeating series, 'span' sets whether one occurrence or that one and every later one is removed. |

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

- **No repeating events can be created**, and no attendees invited. Both are EventKit
  limitations, not choices.
- **A recurring event cannot change calendar.** Its calendar belongs to the whole series,
  and EventKit cannot hold one occurrence in a different calendar from the rest, so the
  server refuses the move rather than guess what it would do to the series. Move it in
  Calendar.app.
- **Identifiers are not durable.** Resynchronising an account can regenerate them, which
  is why every workflow starts with a search.
- **An event that started before the searched range** appears with its real start date and
  an `ongoing` marker. It genuinely overlaps the range; the marker exists so that does not
  read as a bug.
- **A search cannot say how many events match when it stops at a full page** before the end
  of a range longer than 366 days: it says that more exist and how to get them. A range
  inside 366 days always gets an exact total.
- **`calendar_delete_event` cuts a record longer than 38,000 characters**, and says so first. The
  rest is gone with the event.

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
