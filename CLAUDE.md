# CLAUDE.md

## Data rule

No agent working on this repository modifies or deletes an event or a calendar the owner made, or reads the owner's calendar, unless the owner chooses it.

Tests run against `FakeEventStore`, with invented data. Debugging against live data is the owner's call: ask once, as an explicit choice, naming the tools, the data and what would be left behind, and take the gentlest route (read, then your own event named `TESTING: ...`, removed in the same session).

## EventKit is the surface

EventKit is the whole of it: `EKEventStore`, `EKSource`, `EKCalendar`, `EKEvent`, `EKStructuredLocation`, `EKAlarm`, `EKRecurrenceRule`, `EKRecurrenceEnd`, `EKRecurrenceDayOfWeek`, `EKParticipant` (read only) and `EKSpan`. Every capability EventKit offers for events and calendars is a tool, named and typed as EventKit names and types it. No route outside EventKit.

Left out, and why: reminders are another entity, permission and server; `EKParticipant` writes and `EKEvent.status` writes do not exist; procedure alarms (`EKAlarm.url`) are refused by EventKit; `EKVirtualConferenceProvider` is for an app extension; `EKEventStoreChangedNotification` has nowhere to be delivered.

The one declared exception to using EventKit alone is `query` in `calendar_search_events`, approved by the owner because EventKit has no text filter. `CalendarTools.matches` keeps, among the events a piece of the range returned, those whose title, location, notes or url contain it (`localizedStandardContains`), before they count toward the page, so paging and totals count matches. `EventSummary` carries `notes` and `url` only for it and rows never show them.

## Architecture

Sizes are constants in `Configuration`; schemas, descriptions, instructions and `calendar_status` quote them by interpolation. `BoundsTests` holds every bound, notice and length; a new listing takes `limit` and `offset` through `Arguments.page` and gets an entry in its `listings`.

`calendar_search_events` pages at the source. EventKit has no cursor, no order and silently shortens a query longer than four years (`EKEventStore.h`), so `CalendarTools.scan` walks the range in pieces of `Configuration.scanChunkDays`, oldest first, sorts each piece, and stops when the page is full, the range ends, `Configuration.longestScanDays` have been looked at or `Configuration.scanBudget` has run out. Which of the four it was decides the notice. `endDate` is not included, as in the predicate.

`SystemEventStore` is an actor on its own serial queue holding one long-lived `EKEventStore`, because the header recommends it. Every EventKit object is read into a record inside the actor while the store is alive and none leaves it; the store made by `EKEventStore(sources:)` for `sourceIdentifiers` is kept alive with `withExtendedLifetime` until its calendars are read. A failed write calls `reset()`.

`EventKitNames` holds the Swift case names of every enumeration the tools read or write; the schemas offer them from the same lists. `Format` renders results keyed by EventKit property names and rewrites no value EventKit holds, an all-day event's `endDate` included.

What EventKit answers with an Objective-C exception, which Swift cannot catch, is refused first by `Arguments.recurrenceRule`: an interval or occurrence count of 0 and a week number out of range.

An occurrence is addressed by `eventIdentifier` and `occurrenceDate`; its object name in results and in the log is its title with the date. `expected_name` is always the title.

Arguments are checked before access is asked for: unknown arguments, required ones, `confirm` and `dependentRequired` in `requireDeclared`, so a refused call never raises the consent dialog.

## Changes

Three files carry the version and must agree: `extension/manifest.json`, `CalendarMCPServer.version` and `CFBundleShortVersionString` in `Resources/Info.plist`; `VersionTests` checks them. The README's tool table quotes the first paragraph of each tool's description, and `VersionTests` checks it.
