# Glance

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/banner-mocha.png">
  <img alt="Glance banner: the app icon beside the word Glance and the line 'A calendar that lives where you already look', next to three windows — the settings pane, the calendar popover with a March 2026 month grid over an agenda, and an event editor." src="docs/banner-latte.png" width="880">
</picture>

A small native macOS menu bar calendar: today's date in the menu bar, a
month grid and agenda under it, Catppuccin themes, meeting join links and
event editing. Swift 6 (strict concurrency) and AppKit, EventKit for data,
no third-party code at all.

Glance is **$0.99 on the Mac App Store**. Requires **macOS 26** or later —
the current release and the one before it. There is no build for older
releases.

Website: **[glancecal.com](https://glancecal.com)**

[![Buy me a coffee](https://img.shields.io/badge/buy%20me%20a%20coffee-stevefrost-FFDD00?style=flat&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/stevefrost)

## Screenshots

Both themes are shown: GitHub picks the one matching your light or dark
setting.

| | |
|---|---|
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/settings-general-mocha.png"><img alt="Settings, General tab" src="docs/settings-general-latte.png" width="380"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/settings-appearance-mocha.png"><img alt="Settings, Appearance tab: the four Catppuccin flavours" src="docs/settings-appearance-latte.png" width="380"></picture> |
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/settings-calendars-mocha.png"><img alt="Settings, Calendars tab: calendars grouped by account" src="docs/settings-calendars-latte.png" width="380"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/editor-mocha.png"><img alt="The event editor" src="docs/editor-latte.png" width="380"></picture> |

These are drawn by the app itself, not captured from a screen — see
[Building](#building). The calendars in them are invented.

## Install

From the Mac App Store. On first launch Glance opens under its menu bar icon
and macOS asks for calendar access.

This repository is the source. It is not the distribution channel: the App
Store build is the only supported binary, and the store delivers updates.

## Privacy

Glance reads your calendars through macOS (EventKit) and nothing else. There
are no accounts and no sign-ins, and the app has no network access at all:
it's sandboxed without the outgoing-connections entitlement, and there is no
updater in the app at all — the store delivers updates. There is no code path
that could send your events, your habits or anything else off the Mac.
`script/check-offline.sh` and `OfflineGuardTests` fail the build if this ever
changes, including if an updater is added back.

## Features

- **Menu bar date icon** drawn as a template image and placed in real menu bar
  coordinates, so the box is centred in the bar instead of sitting a point
  high. Outline or filled style.
- **Clock text** next to the icon from any Unicode date pattern
  (`EEE h:mm a`, `HH:mm:ss`…). The item keeps a fixed width so nothing
  jitters; the icon can be hidden.
- **Month grid + agenda** in a popover-style window under the item. Handles
  multiple displays, auto-hiding and full-screen menu bars, and falls back
  to the screen's top-right corner when the item is hidden.
- **Themes**: Catppuccin Latte, Frappé, Macchiato, Mocha, Catppuccin
  auto (Latte/Mocha) and System light/dark.
- **Meetings**: Zoom, Google Meet, Teams, Webex (and a few others) are found
  in an event's location, URL or notes. The agenda gets a join button
  (opening the native app when installed) and highlights the call that is
  current or about to start. ⌘J joins it.
- **Events**: create, edit and delete (with confirmation and a this/future
  prompt for repeating events). Declined events are hidden.
- **Quick add**: type one line above the agenda, such as "Dentist Fri 14:00",
  "Lunch with Sam tomorrow 12:30", "Standup weekdays 9:00 #Work" or
  "Call 9-10am", and press Return to open the event editor with the title,
  day, time, repeat, calendar and optional end or duration filled in.
  Days: today, tomorrow, the day after tomorrow, weekday names, next or this
  <weekday>, month names with or without a year (Dec 25, 25 December,
  25th of Dec 2027), ISO and slash dates (2026-12-25, 12/25, 25/12/2026) and
  in N days, weeks or months. Times: 24-hour, 12-hour with am/pm (2pm, 2 pm,
  2:30 p.m.), noon, midday, midnight, ranges (9:30-10:00, 9-10am, 9 to 10 am,
  from 9 to 10am), durations (for 30 minutes, for 1h, for an hour, for half
  an hour) and relative starts (in 30 minutes, in an hour, in 2 hours).
  Period words after a day or this (tomorrow morning, this evening) and
  tonight default to 9:00, 14:00, 19:00 and 20:00; an explicit time wins.
  Repeats work anywhere in the line: every day or daily, every week or
  weekly, every month or monthly, every year, yearly or annually; every
  Monday (or a list such as every Monday and Wednesday); weekdays; every
  weekend; every 2 weeks, every other week or biweekly. A weekday repeat
  starts on the next matching day when no day is named. Add a writable
  calendar with #Work or "in Work" when the name matches a calendar.
  A bare hour needs am/pm or 24-hour form ("at 3" shows an inline message);
  "at 12" means noon. No day uses the selected day, no end lasts one hour,
  and no time makes an all-day event.
- **Up next**: a fixed one-line row under the quick add field shows the next
  timed event that has not ended yet within 7 days, with its start time or
  "Now" when it is running, and a Join button when it has a meeting link.
  All-day and declined events are skipped; with nothing coming up it says
  "Nothing coming up".
- **Search**: click the magnifier or press ⌘F to search enabled calendars,
  from one year back to one year forward. Words match the title, location or
  notes, ignoring case and accents. Up and Down move through results; Return
  or a click selects the event's day and opens the event editor. Esc closes
  search. It shows at most 50 results and a short More matches note when
  there are more.
- **Accessibility and keyboard**: Tab and Shift-Tab cycle through quick add
  (or search while it is open), the month grid, the Up next Join button and
  the agenda, with a theme-coloured focus ring on the focused control.
  VoiceOver reads each visible day with its full date, event count, today and
  selected state; each agenda row with time or All day, title, location and
  meeting link; the Up next row; search results with their count and selected
  state; and every editor control, with the Repeat and Alert values spoken.
  In the Settings window the same keys reach each control in order with the
  same theme-coloured focus ring; each tab exposes its selected tab, headings,
  popups and controls with their current values. Month changes, quick add
  messages and search counts are announced.
- **Calendars**: choose which appear, grouped by account.
- **Week numbers**, highlighted weekdays and first day of week.
- **Global hotkey** (Carbon, recorded in Settings) and **Open at login**.
- **Review prompt**: on the first calendar presentation at or after five normal
  launches, Glance asks StoreKit to show its review sheet once; QA runs do not
  count, Apple decides whether to show it, and it adds no network entitlement.

## Navigating the calendar

- Two-finger swipe left or right over the grid: next or previous month
  (follows your fingers whether or not natural scrolling is on).
- ← / → : previous or next month. ↑ / ↓ : previous or next year.
- ⇧-arrows or h / j / k / l : move the selected day.
- Space or t : jump to today.
- Return : new event on the selected day. Double-click a day does the same.
- Esc : close search or the popover. ⌘, : Settings. ⌘F : search events. ⌘J : join the current meeting. w : week numbers.

## Building

Needs Xcode 27 (the scripts use `DEVELOPER_DIR`, so `xcode-select` can point
anywhere).

```sh
script/test.sh                 # swift test
script/build-app.sh            # build/Glance.app
script/build-app.sh --install  # replace /Applications/Glance.app and launch it
script/docs-shots.sh           # every docs screenshot, both themes
script/qa-render-check.sh      # run the QA dumps on the built app and check them
```

The screenshots in this README are rendered by the app itself:
`--qa-keys dump-popover`, `dump-settings` and `dump-editor` draw each window
into a bitmap instead of reading the screen, and `--qa-demo-data` swaps
EventKit for an invented calendar, so no personal data is involved and the
command works on a Mac with no calendar account. The flags are QA-only and
inert unless passed. `script/docs-shots.sh` drives all of them in Mocha and
Latte and writes the ten PNGs in `docs/`. `script/qa-render-check.sh [OUTDIR]`
builds the app, runs the QA dumps with demo data (quick add message, search,
three Up next states, Repeat and Alert and Custom editor states, and all three
Settings tabs), prints `QA_SUMMARY` geometry and `QA_A11Y` accessibility lines
from the running app, fails if a PNG is missing, empty or blank or if a printed
window height disagrees with the sum of its printed parts, and fails if a
Settings control has no label, the selected tab is missing, a popup has no
value, or a window title or tab heading is absent. It also drives the popover with app-local key events (`popover-keyboard-test`) and checks Tab and Shift-Tab through the Up next Join button, quick add, search, and editor Return and Esc flows, printing `QA_KEY` lines. With `--qa-demo-data`, the demo calendar uses a QA-only in-memory writable store; normal runs keep using EventKit unchanged. The QA run can then exercise editor Save, edit and delete with app-local key events, and it prints the stored records as `QA_KEY` lines.

`build-app.sh` signs with the first "Apple Development" identity in the
keychain (override with `GLANCE_SIGN_IDENTITY`, or `-` for ad-hoc). A stable
identity keeps the Calendar permission across rebuilds. The app is sandboxed
with the calendars entitlement and the hardened runtime, and there is nothing
to embed beyond the app's own code. `script/check-offline.sh [Glance.app]`
runs the offline guard.

## Releasing

Two steps, both described by files in `script/`.

| Step | Needs | Does |
|---|---|---|
| `script/mas-build.sh` | this repo, Xcode 27, `xcodegen`, an Apple Distribution certificate and the "Glance Mac App Store" profile | Generates `Glance.xcodeproj` from `project.yml`, archives, refuses a build with a network entitlement or `get-task-allow`, then packages `build/mas/Glance.pkg` signed with the installer certificate |
| `script/mas-build.sh --upload` | also an App Store Connect app record and the API key | `altool --validate-app`, then upload |

For a release with an explicit version and build number, set both variables;
`project.yml` keeps its own defaults when they are unset:

```sh
GLANCE_VERSION=1.0.5 GLANCE_BUILD=<next-build> script/mas-build.sh
```

The build number is the next available App Store Connect build, not a local
counter. Check it in App Store Connect; the script does not query or write the
store.

Then set the version's text and screenshots in App Store Connect, attach the
build, and submit. `script/release.sh tag 1.2.0` tags the commit the build came
from, so a store version maps to a sha; `script/release.sh notes 1.2.0` prints
the notes file from `dist/`.

There is no notarization step and no appcast: the App Store signs, hosts and
updates the app. `notarize.sh`, `generate_appcast` and the EdDSA key are gone
with the direct download they existed for. The `appcast.xml` still attached to
the 1.0.3 GitHub release is an empty channel for that reason — old Sparkle
builds poll it, find nothing, and stay put.

Store version strings and git tags are not the same number, and cannot be made
the same retroactively: Apple fixes the version string at approval and refuses
to edit it while the version is `READY_FOR_SALE`. The first release is store
version **1.0**, build 1.0.0 (1), cut from `06c59f1` and tagged **v1.0.4** — the
tag counts every build of the script, the store counts submissions. From the
next release on, tag what you ship and the two agree.

### One-time store setup

All of this is in the developer portal and App Store Connect, done once:

- **App ID** `com.steveafrost.Glance`. Calendar access is an entitlement, not
  a portal capability, so there is nothing to tick.
- **Mac App Store provisioning profile** named `Glance Mac App Store`, made of
  that App ID and the Apple Distribution certificate.
- **Certificates**: the existing Apple Distribution identity signs the app; a
  `3rd Party Mac Developer Installer` identity signs the `.pkg`.
- **Installer keychain**. The installer identity is imported into its own
  keychain, not the login one, and `mas-installer-keychain.sh` sets it up:

  ```sh
  GLANCE_P12_PASSWORD=… GLANCE_INSTALLER_KEYCHAIN_PASSWORD=… \
    script/mas-installer-keychain.sh ~/Downloads/installer.p12
  ```

  From the login keychain, `productsign` blocks in
  `SecurityServer::generateSignature` on a GUI prompt that no unattended build
  can answer. A keychain with a known password and a partition list avoids it.
  `mas-build.sh` takes the password from `GLANCE_INSTALLER_KEYCHAIN_PASSWORD`,
  or from a login keychain item when that is unset. Store it once:

  ```sh
  security add-generic-password -a "$USER" -s glance-installer-keychain \
    -w "$GLANCE_INSTALLER_KEYCHAIN_PASSWORD" -U -T /usr/bin/security
  ```
- **App record** in App Store Connect. The API refuses to create this one
  (`apps` allows only GET and UPDATE), so it has to be made in the web UI.
- **Paid Apps agreement** active, or a $0.99 tier cannot be selected.

### Layout

- `Sources/GlanceCore` — pure, tested logic: day/week math, month grid,
  per-month event cache, meeting-link parser, clock format, icon geometry,
  popover placement, swipe tracking, agenda rows, event drafts, palettes.
- `Sources/Glance` — the AppKit app. The grid is one layer-backed view that
  draws every cell; the agenda is a view-based table with reused cells;
  EventKit lives on an actor and hands back Sendable snapshots.
- `script/measure-menubar.swift` — measures glyph rows in a menu bar
  screenshot (`screencapture -x -R<x>,0,<w>,30 bar.png`).

### Debug flags

`open /Applications/Glance.app --args <flags>`: `--show` opens the calendar
at launch, `--keep-open` stops it hiding on focus loss, `--print-geometry`
logs the status button geometry (`log show --predicate 'subsystem ==
"com.steveafrost.Glance"'`), `--reference-symbol` adds an SF Symbol item for
alignment checks, `--qa-keys "right,shift+down,return,swipe-left"`
feeds input through the real handlers. Any preference can be overridden for
one run, e.g. `-theme mocha -clockFormat "EEE h:mm a"`.

`script/measure-grid.sh OUT LABEL THEME KEYS [prefs]` measures how far each
day's event dots sit from the centre of its number's ink, in points, from a
screenshot and from offscreen 1x and 2x renders (the `dump-grid` QA key), e.g.
`script/measure-grid.sh /tmp/m dec latte right -highlightedWeekdays 0`.

## Credits

Glance is a from-scratch rewrite whose behaviour is modelled on
[Itsycal](https://www.mowglii.com/itsycal/) by Sanjay Madan (MIT), via
Steve's Catppuccin fork. No Itsycal code is included; see [LICENSE](LICENSE).
Colours are from the [Catppuccin](https://catppuccin.com) palette (MIT).

## Support

Glance's source is MIT-licensed; the App Store build is $0.99 with no
subscription and no pro tier. If it earns a place in your menu bar, you can
[buy me a coffee](https://buymeacoffee.com/stevefrost).
