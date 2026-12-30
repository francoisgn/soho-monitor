<p align="center">
  <img src="docs/assets/banner.png" width="100%" alt="SoHo Monitor banner: the app icon, the name and one line (native macOS monitor for the small office), next to stylised CPU, memory, Claude, disk and NAS cards of the desktop panel on a night blue to indigo gradient">
</p>

<h1 align="center">SoHo Monitor</h1>

<p align="center">
  <strong>A native macOS system monitor for a small office or home office: your disk by your own categories, live CPU and memory, the NAS and your Claude plan usage.</strong><br>
  <sub>disk usage by category · live CPU and memory · Synology NAS card · Claude plan usage · menu bar extra and Liquid Glass desktop panel</sub>
</p>

<p align="center">
  <a href="https://buymeacoffee.com/francoisgn"><img alt="Buy me a coffee" src="https://img.shields.io/badge/Buy%20me%20a%20coffee-%E2%98%95-FFDD00?logo=buymeacoffee&amp;logoColor=black"></a>
</p>

<p align="center"><sub>English &nbsp;|&nbsp; license <a href="LICENSE">MIT</a> &nbsp;|&nbsp; repository slug <code>soho-monitor</code></sub></p>

<p align="center">
  <a href="Package.swift"><img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&amp;logoColor=white"></a>
  <a href="Sources/SohoMonitor"><img alt="SwiftUI Liquid Glass" src="https://img.shields.io/badge/SwiftUI-Liquid_Glass-0A84FF?logo=swift&amp;logoColor=white"></a>
  <a href="Package.swift"><img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&amp;logoColor=white"></a>
  <a href="Package.swift"><img alt="Swift Package Manager" src="https://img.shields.io/badge/SwiftPM-package-F05138?logo=swift&amp;logoColor=white"></a>
  <a href="https://github.com/francoisgn/soho-monitor/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/francoisgn/soho-monitor/actions/workflows/ci.yml/badge.svg"></a>
  <a href=".pre-commit-config.yaml"><img alt="pre-commit" src="https://img.shields.io/badge/pre--commit-swift--format_·_gitleaks_·_actionlint-FAB040?logo=precommit&amp;logoColor=white"></a>
  <a href="https://github.com/francoisgn/belayline-agentic-harness"><img alt="Belayline harness" src="https://img.shields.io/badge/harness-Belayline-111111"></a>
  <a href="LICENSE"><img alt="license MIT" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

## TL;DR

- 🟢 One SwiftUI app, configured by a YAML file you version with your dotfiles: it replaces an Übersicht widget (shell + JSX) with real glass and live sampling.
- 🟢 Working today: the **disk**, **CPU / memory**, **Claude**, **NAS** (Synology) and **UniFi** cards, in a menu bar extra and a movable desktop panel.
- 🟠 The only helper is a small Node script for the Claude card (official Claude Agent SDK); choosing menu bar indicators is still to come, see the [issues](https://github.com/francoisgn/soho-monitor/issues).
- 🔴 Never sends a prompt, never reads a token or the Keychain for Claude; secrets stay in the Keychain.

The desktop panel stacks glass cards for CPU, memory, disk, Claude plan usage, the Synology NAS and the UniFi
network; every card is described in its own section below.

## Features

| Module | What it shows | Status |
|---|---|---|
| Disk | Usage of the startup volume by configurable groups and categories (YAML), segmented bar, legend, top 3 folders per group, free space thresholds | 🟢 done |
| System | CPU and memory cards (large figure, thin bar, sparkline of the last 120 samples, chip and core pills, memory pressure and swap) on the desktop panel; GPU, network, busiest processes and menu bar indicators to come | 🔵 in progress |
| Synology | NAS card: volume usage and health, storage pool and disk health, CPU · RAM · disk activity, temperature and uptime, Docker containers with a status dot, DSM update badge; DSM Web API with a dedicated account, password in the Keychain, per-host TLS policy (system, pinned SHA-256, opt-out), polled only while the panel is on screen | 🟢 done |
| UniFi | UniFi card: Internet throughput of the gateway, devices (state, uptime, firmware update) and number of connected clients, each section optional; UniFi Network local integration API (read-only, GET), API key in the Keychain, per-host TLS policy, polled only while the panel is on screen | 🟢 done |
| Claude | Usage of your Claude plans, one block per Claude Code profile: weekly limit bar, 5-hour session and per-model weekly lines (ring, percent, short reset time), pace colours | 🟢 done |

Design: Apple system fonts (SF Pro, SF Pro Rounded for figures), native materials and Liquid Glass (macOS 26),
subtle gradients, cards inspired by the system monitor of [OnlySwitch](https://github.com/jacklandrin/OnlySwitch)
(MIT).

<p align="center"><img src="docs/images/app-icon.png" alt="App icon: default, dark, tinted light, tinted dark, clear" width="480"></p>

App icon: three glass gauges (disk, CPU, Claude) on a night blue → indigo gradient, a layered Icon Composer file
(`Resources/AppIcon.icon`) that macOS renders in five styles: default, dark, tinted light, tinted dark and clear.

## Disk module

A desktop card (above the wallpaper, below every window, on all Spaces) and a menu bar extra:

<p align="center"><img src="docs/images/disk-card.png" alt="Disk card: 76 % used, macOS version and 117.8 GB free under it; thin segmented bar, 376.6 GB of 494.4 GB; Dev, Applications and Photos chips, +7 more" width="420"></p>

- **Card**, laid out as the NAS card: the CPU and memory cards' header (icon, "Disk", share of the disk used as the
  large figure; the volume name is read by VoiceOver), then the Mac's macOS version and build with the free space
  just under the large figure (orange / red under the configured thresholds); one thin continuous segmented bar
  (groups by size, `macOS` and `Other` last) with "X of Y" at its end; legend chips with their size and ⚠︎ when a
  group was measured partially. The legend shows the three biggest configured groups (`macOS` and `Other` only when
  fewer are configured); "+N more" unfolds every chip until "Less" or until the panel is hidden. Hover a segment
  (free space included) or a chip to highlight it and read its name, size and share of the bar in place of the macOS
  version; click a chip for the group's three biggest folders (name, path, size, gauge). Drag any card to move the
  panel, double-click one to put it back in its default place: the top-left corner of the main screen, under the menu
  bar. The panel hangs from its top-left corner (the one remembered), so it grows downward as cards are added or
  expand, and it is kept inside the screen (a panel taller than the screen keeps its top visible).
- **Menu**: summary line ("Macintosh HD: 183.9 GB free of 494.4 GB"), last update or "Scanning…", configuration or
  scan errors, Show / Hide Panel, Tile Opacity, Panel Opacity, Rescan Now, Full Disk Access Settings… (only after a refused scan), Quit.
- **Tile Opacity** (menu): Glass (default, the plain Liquid Glass look), Light Frost, Frosted, Solid or Opaque, applied
  at once to every card of the desktop panel and remembered across launches. Nothing more transparent than
  plain glass: its blur keeps the text legible over a busy wallpaper. With Reduce Transparency on (System Settings ›
  Accessibility › Display), the cards are opaque whatever the choice.
- **Panel Opacity** (menu): 100% (default), 85%, 70%, 55%, 40% or 30%, fades the whole desktop panel (glass, text
  and figures alike) at once and is remembered across launches. It combines with Tile Opacity, which only changes
  the tiles' backgrounds: Opaque tiles at 55% are a solid panel, half see-through. Never fainter than 30%. With
  Increase Contrast or Reduce Transparency on (System Settings › Accessibility › Display), the panel is shown at 100%
  whatever the choice, and the menu says so. The menu bar menu itself is never faded.
- **Scan**: every configured path is measured with `du -k -d 1` (one pass gives its size and its direct
  sub-folders) at background quality of service, every `scan_interval_minutes` (default 30) while the desktop panel is
  on screen, and on demand. When the panel is hidden, fully covered or the screen is locked, scans slow down to once
  every 6 hours at most (or `scan_interval_minutes` if longer; a failed attempt also waits that long), so the
  menu bar's first line is normally not older than that; a scan in flight is not cancelled. When the panel comes back on screen with a cache older than the interval, one scan
  starts at once and the card shows the cached figures with their age meanwhile. One scan
  at a time, across processes too (a lock file next to the cache: `--scan` refuses while the app scans, and the
  reverse). A failed scan is retried after one interval (6 h off screen), not at once. A full pass of a well-filled home folder takes several minutes. iOS simulator runtimes come from
  `xcrun simctl runtime list -j`; the APFS container size, free space and the macOS volumes from `diskutil`.
  The last result is cached in `~/Library/Caches/soho-monitor/disk-snapshot.json`, so the card shows figures at
  launch.
- **Counting rules**: categories are measured in file order; a path counted by an earlier category is subtracted
  from the paths that contain it (net values, never twice, at least 0); a path inside one already counted adds
  nothing. `macOS` = the container's volumes except Data (System, Preboot, Recovery, VM, Update); `Other` = used −
  macOS − everything counted, at least 0 (`du` counts APFS clones in full, so categories can exceed the real use).
  The top 3 of a group are the direct sub-folders of its paths, each net of what was counted at or below it.
- **Full Disk Access**: without it, protected folders (Mail, Messages, other apps' containers) are read partially
  (`du`: "Operation not permitted"): their chip shows ⚠︎ and a block of the card explains it, with a button to the
  right pane of System Settings and "Dismiss", which lasts until a scan of the app meets no refusal (the ⚠︎, a footer
  line and "Full Disk Access Settings…" in the menu stay). One new scan starts when you leave System Settings, and one
  at the next launch, as macOS may ask to quit and reopen the app; without a refusal the block goes away by itself.
  macOS has no API that tells whether the access is on: the app only knows that folders were refused, and a few system
  folders may stay refused with it. From macOS 27.3 the access can also be
  [limited to the folders you choose](https://support.apple.com/en-sg/149699). A folder your user
  cannot read whatever the privacy settings (`du`: "Permission denied", e.g. a root-owned `drwx------` folder) is not
  a Full Disk Access matter: the footer names it instead, in its usual grey and on a line of its own under the update
  time (`not readable by your user: <folder>`, `~`-relative and cut in the middle when long, `+N more` for several),
  the chip's ⚠︎ turns grey, and hovering that line or that ⚠︎ lists every such folder. When both happen, the macOS refusal wins and the folders are still listed on
  hover. Without Xcode's `simctl`, the iOS runtimes count 0 and the footer says "partial: some sizes could not be
  measured". Grant Full Disk Access to `SohoMonitor.app` in System Settings › Privacy & Security › Full Disk Access.
  Signed with your Apple Development certificate (found in the keychain), the grant survives rebuilds; an ad hoc
  signature (no certificate) changes at every build and may need it again (remove SohoMonitor from the list, then add it).

  <img src="docs/images/disk-full-disk-access.png" alt="Disk card after a refused scan, light and dark, demo data: ⚠︎ on the Mail chip, block “macOS refused some folders” with Open Settings… and Dismiss; below, the same with the ad hoc signature note" width="640">

- **Local Network**: macOS asks once whether SohoMonitor may reach devices on the local network (NAS, UniFi
  controller); without it a LAN host is unreachable (for an IP address: "blocked by macOS Local Network privacy").
  Allow it in System Settings › Privacy & Security › Local Network
  ([TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)).
- **Headless scan**: `SohoMonitor.app/Contents/MacOS/SohoMonitor --scan` runs one scan with the current
  configuration, writes the cache and prints the groups (useful to check the figures, or to fill the cache from a
  terminal that already has disk access).

### Configuration

One YAML file, `~/.config/soho-monitor/config.yaml` (or `$XDG_CONFIG_HOME/soho-monitor/config.yaml`, or the path in
`$SOHO_MONITOR_CONFIG`). Start from [`config/example.yaml`](config/example.yaml); a symbolic link to a file in your
dotfiles works. The app checks the file every 2 seconds and reloads it when it changes; an invalid file is reported
in the card and the menu (every problem, with its line) and the last valid configuration stays in use. Unknown keys
are warnings.

| Key | Type | Default | Meaning |
|---|---|---|---|
| `disk.scan_interval_minutes` | integer, 1–1440 | 30 | Minutes between two automatic scans while the panel is on screen (at most once every 6 h when it is not) |
| `disk.free_space.warning_below_percent` | number, 0–100 | 20 | Free space below this share of the disk: orange pill |
| `disk.free_space.critical_below_percent` | number, 0–100 | 10 | Below this: red pill (must be lower than the warning) |
| `disk.categories` | list, required | — | Categories, measured in this order |
| `disk.categories[].group` | string, required | — | Colour in the bar and chip in the legend; `macOS` and `Other` are reserved |
| `disk.categories[].label` | string | the group | Line in the group's detail; `group`/`label` must be unique |
| `disk.categories[].paths` | list of strings | — | Folders or files; `~` and globs (`*`, `?`, `[…]`) allowed |
| `disk.categories[].source` | `ios-runtimes` | — | Instead of `paths`: iOS simulator runtimes (size from `simctl`) |

A category has either `paths` or `source`. Put the most specific paths first (DerivedData before
`~/Library/Developer`). Quote a path that starts with a YAML indicator (`*`, `&`, `!`, `[`, `{`).

## System module

Two glass cards above the disk card on the desktop panel:

<p align="center"><img src="docs/images/system-cards.png" alt="CPU and memory cards" width="420"></p>

- **CPU**: total usage of all cores (user + system + nice ticks over all ticks between two samples, from
  `host_processor_info`), chip name (`machdep.cpu.brand_string`), core count and the split per performance level
  (`hw.perflevelN`, e.g. "4P + 6E"); hover the figure for user / system. The first second shows "Sampling…": a rate
  needs two samples.
- **Memory**: used share and "used of total" (used = app + wired + compressed, the Activity Monitor-like split of
  `host_statistics64`; cached files and purgeable memory are not counted as used), breakdown on hover, memory
  pressure pill ("Normal" / "Warning" / "Critical", with a coloured dot; event driven: `DispatchSource`
  memory-pressure source, seeded by `kern.memorystatus_vm_pressure_level`), swap used (`vm.swapusage`). Sizes in
  binary units (16 GB = 16 GiB). The bar turns orange / red with the pressure level, or above 85 % / 95 % used when
  the pressure is unknown.
- **Sampling**: once per second, and only while the panel is on screen: hidden, or fully covered by windows
  (`NSWindow` occlusion state), nothing is sampled. After the Mac wakes, the first CPU sample is dropped rather than averaged over the sleep. A
  metric that cannot be read shows a dash and the reason in a red pill, never a fake 0 %.

## Claude module

A second card in the desktop panel, shown when the configuration lists Claude Code profiles:

<p align="center"><img src="docs/images/claude-card.png" alt="Claude card: sparkle icon and title; profiles Work (Max) and Personal (Team), each with a weekly bar, then 5-hour and per-model rings with percent and reset time" width="420"></p>

- **Header**: the other cards' icon in a tinted circle (SF Symbol `sparkle`, purple as the Claude gauge of the app
  icon) and the title; a small spinner while it refreshes.
- **Per profile**, in configuration order: its label and plan, a bar with the **weekly** limit (all models), its
  percent and reset; below, one line per other limit, two side by side: the **5-hour session** and each
  **per-model weekly** limit (e.g. Fable), as a small ring, the percent, the name and the time to the reset. Reset
  times are short: `44m`, `3h05`, `2d12h` (`now` once passed, `–` unknown); VoiceOver reads them in full.
- **Colours** (bar and rings): **green** while the usage keeps pace with the window, **yellow** when it runs ahead
  by more than 5 points (more used than the elapsed share of the window plus 5 points: 20 % an hour on the 5-hour
  window, so 25 % one hour in is still green; the elapsed share of the 7 days on a weekly one), **red** at 90 % or
  more whatever the pace. The server's severity is a floor: a row it rates warning or critical is never shown
  milder. VoiceOver says "above pace" or "critical" in words.
- **States**: "Waiting for first update…"; a problem (not logged in, limits unavailable or none reported, Node.js
  or Claude Code not found, config directory not found, helper error or timeout) is written under the block and the
  last good figures stay; figures older than two refresh intervals are dimmed with their age.
<p align="center"><img src="docs/diagrams/claude-usage.svg" alt="Claude usage data flow: the Claude card asks ClaudeUsageProvider, which runs the bundled usage.mjs helper with node (30 s timeout, environment allowlist, CLAUDE_CONFIG_DIR); the helper's Claude Agent SDK session, whose prompt never sends a message, asks the installed claude binary, logged in with the profile's own login, for the plan usage kept on claude.ai; one JSON line (kind, percent, severity, resets_at) comes back to the card. The app and the helper never send a prompt and never read a token, a credentials file or the Keychain." width="100%"></p>
<sub>Source: <a href="docs/diagrams/claude-usage.excalidraw">claude-usage.excalidraw</a> (excalidraw.com › Open).</sub>

- **Source** ([ADR 0001](docs/adr/0001-claude-usage-source.md)): a Node helper bundled in the app
  (`Contents/Resources/claude-usage/`) uses Anthropic's Claude Agent SDK to ask the **installed, unmodified
  `claude`** for the data behind `/usage`, with the profile's own login (`CLAUDE_CONFIG_DIR`). No prompt is sent
  (nothing is spent) and the app never reads a token, a credentials file or the Keychain. The figures come from
  your plan's usage on the server, so they include work done elsewhere.
- **Refresh**: every `claude.refresh_minutes` (default 5) and only while the panel is on screen: hidden, fully covered
  by windows, screen locked or display asleep, no new refresh starts (a helper already running finishes and its
  result is kept). Back on screen, each profile last tried at least that long ago is refreshed at once, never twice
  within the interval. One profile at a time, at background priority, 30 s timeout.
- **Requirements**: Node.js 18.14+ and Claude Code, found in your login shell's `PATH` or in `/opt/homebrew/bin`,
  `/usr/local/bin`, `~/.local/bin`; each profile logged in once (`CLAUDE_CONFIG_DIR=<dir> claude`, then `/login`).
  Building the app needs `npm` (`scripts/bundle-app.sh` installs the helper's pinned dependency from its lockfile).

| Key | Type | Default | Meaning |
|---|---|---|---|
| `claude.refresh_minutes` | integer, 1–1440 | 5 | Minutes between two refreshes while the panel is on screen |
| `claude.accounts` | list | none (card off) | Claude Code profiles, shown in this order |
| `claude.accounts[].label` | string, required | — | Name in the card; unique |
| `claude.accounts[].config_dir` | string, required | — | The profile's `CLAUDE_CONFIG_DIR` (`~` allowed); unique; a missing directory is a warning and the app does not run Claude Code for it |

## Synology module

The NAS card, shown when the configuration has a `synology:` section. Until a password is saved it offers
**Set Up…** (credential window: type the password, test the connection, save it in the Keychain) and **Test** (the
saved password); then it shows the NAS's data:

<p align="center"><img src="docs/images/nas-card.png" alt="NAS card: 90 % used, DS-demo, DSM 7.1.1, 54 °C, up 77 days, 792.6 GB free; volume bar 6.88 TB of 7.67 TB; volume almost full and pool attention dots; CPU 79 %, RAM 31 %, disk 59 %; containers 6/6 running; DSM update badge" width="420"></p>
<sub>Rendered from the anonymised test fixtures (`Tests/SohoMonitorCoreTests/Fixtures/Synology`), not a live NAS.</sub>

- **Storage**: the first volume's used share as the large figure, its free space just under it; one bar per volume,
  coloured by DSM's own health (indigo when normal, orange attention or an unknown status, red degraded or crashed);
  a dot for the volume's health ("almost full" when DSM says so) and one for the worst storage pool or disk, named
  when it is not healthy.
- **System**: model, DSM version, system temperature (the card's only one; orange when DSM raises its temperature
  warning) and uptime under the title; CPU (user + system + other load), RAM (`real_usage`) and disk activity (how busy the disks were, all drives
  together: `disk.total.utilization`) on one line, orange from 70 % (RAM 85 %), red from 90 % (RAM 95 %), as the Mac's cards.
- **Containers**: running / total, then one dot per container, problems first: red unhealthy or exited with an
  error, orange stopped, restarting or paused, grey stopped on purpose (`expected_stopped`), green running. Only
  names, images and states are read: never environment variables, command lines or mounts.
- **DSM update**: a badge with the new version when DSM has one, checked every `update_interval_hours`; nothing is
  ever downloaded or installed.
- **States**: a section that cannot be read (no permission for its API, DSM error) shows a red pill while the others
  render; an API the account may not use is not asked again until the configuration or the password changes, one the
  NAS does not list is asked again after 10 minutes (the DSM update check: after its own retry, up to an hour). When
  the NAS does not answer, the last data stays dimmed with its age, then "Unreachable"; a refused password brings back
  the setup content with the reason; a changed pinned certificate shows the fingerprint now presented.
- **Polling**: every `interval_seconds` (at least 60) and only while the panel is on screen (not hidden, fully
  covered by windows, screen locked or display asleep; a cycle already running finishes and is kept) and the network
  is up, one request at a time, one login kept between refreshes, also across off-screen periods; backoff up to 10
  minutes after failures. Back on screen, a cycle starts at once if one is due.
- **Session**: a test shows its result as soon as DSM accepts the login and logs out afterwards. The API discovery is
  kept while the app runs, and asked again after a configuration change, an unreachable NAS, a lost session or an
  error an outdated one could explain. Quitting (also when you log out of macOS or shut the Mac down) logs out of
  DSM, best effort: it waits 2 s at most and sends nothing to a NAS that stopped answering. In those cases, and after
  a crash or a forced quit, the session stays until DSM expires it.
- **Demo**: `SOHO_MONITOR_NAS_DEMO=<folder of recorded DSM answers>` plays them back instead of the NAS (no Keychain,
  no network), e.g. the test fixtures, for screenshots.

| Key | Type | Default | Meaning |
|---|---|---|---|
| `synology.host` | string, required | — | Host name or IP address of the NAS (HTTPS only) |
| `synology.port` | integer | 5001 | DSM HTTPS port |
| `synology.user` | string, required | — | Dedicated DSM account, without 2-factor authentication |
| `synology.keychain_item` | string | `synology` | Keychain item (service `soho-monitor`) holding its password |
| `synology.interval_seconds` | integer, 60–86400 | 60 | Seconds between two refreshes while the panel is on screen |
| `synology.sections` | list | all | `storage`, `system`, `update`, `docker`: parts of the card, each with its own calls |
| `synology.expected_stopped` | list of names | none | Containers stopped on purpose: grey, not flagged |
| `synology.update_interval_hours` | integer, 1–168 | 6 | Hours between two DSM update checks |
| `synology.tls` | mapping | system trust | `pin_sha256: "<fingerprint>"` or `allow_self_signed: true` (see `config/example.yaml`) |

## UniFi module

The UniFi card, shown when the configuration has a `unifi:` section. It reads the UniFi Network local integration API
with an API key kept in the Keychain; it has three sections, **Internet**, **Devices** and **Clients**, that `unifi.sections` turns on one by one.

- **Throughput**: one pill per direction (`↓` download, `↑` upload) and its last 120 samples, drawn from zero: the
  current rates of the gateway's uplink, as its latest statistics report them. The API document does not say whether
  they are bits or bytes per second; the app reads bits. If the card shows 8 times less than the console's dashboard,
  please open an issue.
- **Not shown**: the state and the address of the WAN, which the API does not give (v11.0.97 and v11.1.65). A gateway
  device that is not online has a pill with its state, and no throughput.
- **Devices**: counts (adopted, online, offline, other, pending), then up to 8 devices, problems first: state, or
  uptime for an online one, and a mark for a firmware update. A state the app does not know is shown as sent. Devices
  waiting for adoption need UniFi Network 10 or later; an older console shows none.
- **Uptimes**: one call per device, so at most 4 per refresh (plus the gateway's), each device asked again after 10
  minutes. With many devices the uptimes appear over several refreshes. An uptime is the one last read, at each refresh never
  older than 30 minutes: past that (long pause, long interval, very many devices) the device only reads "Online" until it is
  read again.
- **Clients**: how many are connected (total, wired, wireless, VPN when there is one) and the last 120 totals. Teleport
  clients and types the app does not know are in the total only; the total's tooltip says how many. No client name or
  address is decoded, kept or shown. One call per refresh for up to 200 clients, 10 at most: past 2000 clients the total
  stays exact and the counts by type read "≥".
- **States**: no gateway in the site: no Internet section (a line says so when it is the
  only one configured); a call that fails shows its reason in the sections that need it, and the others still show; when
  the console does not answer, the last data stays dimmed with its age, then "Unreachable"; a missing or refused key stops polling until **Check Again**, which reads it from the Keychain again.
- **Site**: the one named by `unifi.site`, else the first that the console lists. A site that does not exist is an error
  on the card, with the names of the available ones.
- **Polling**: every `interval_seconds` (at least 30), under the same rules as the NAS card. A section left out costs no
  request. Requests of one refresh, for up to 200 devices and 200 clients:

  | `unifi.sections` | Requests |
  |---|---|
  | `wan` | up to 2: device list (to find the gateway), gateway statistics |
  | `devices` | up to 6: device list, devices waiting for adoption, up to 4 uptimes |
  | `clients` | 1: client list |
  | all three | up to 8 (the device list is shared) |

  The site list is one more request, at the first refresh and after one that could not read the site.
- **Away from home** (NAS card too): without a network the card says "Unreachable" at once and sends nothing. On another
  network the attempts are spaced up to 10 minutes apart; a network change brings the next one forward, but a network that
  comes and goes gets one immediate attempt per interval (or per minute, if shorter) at most. Back on screen after a pause that skipped a refresh, the
  old figures are dimmed until the answer comes, and cleared if they are older than 15 minutes; with an interval above
  7.5 minutes, figures up to twice the interval old still count as current.
- **Demo**: `SOHO_MONITOR_UNIFI_DEMO=<folder of API answers>` plays them back instead of the console (no Keychain, no
  network), e.g. `Tests/SohoMonitorCoreTests/Fixtures/UniFi`.

| Key | Type | Default | Meaning |
|---|---|---|---|
| `unifi.host` | string, required | — | Host name or IP address of the console (HTTPS, port 443) |
| `unifi.site` | string | first site | Name (as the console shows it) or id of the site to show |
| `unifi.sections` | list | all | `wan` (Internet), `devices`, `clients`: parts of the card, each with its own calls |
| `unifi.keychain_item` | string | `unifi` | Keychain item (service `soho-monitor`) holding the API key; how to save it: `config/example.yaml` |
| `unifi.interval_seconds` | integer, 30–86400 | 30 | Seconds between two refreshes while the panel is on screen |
| `unifi.tls` | mapping | system trust | As `synology.tls` |

## How it works

From your configuration to the cards:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/functional-dark.svg">
    <img src="docs/diagrams/functional.svg" width="100%" alt="How your figures reach your desktop: you write config.yaml; the app checks it every 2 seconds, and on an error shows it and keeps the last valid file; while the panel is on screen it measures the disk by category, reads CPU and memory once a second, asks Claude Code for the plan usage without sending a prompt, and asks the Synology NAS and the UniFi console, with the password and the API key kept in the Keychain, after checking their certificates; off screen only a rare disk scan runs. The disk figures reach the menu bar, all five sources reach the desktop panel, and you glance, hover or click.">
  </picture>
</p>

The same path as text:

1. **You describe** what to watch in `config.yaml`: disk categories, Claude Code profiles, the NAS, the UniFi console.
2. **Is the file valid?** The app checks it for changes every 2 seconds. An error is shown in the card and the menu, and the last valid configuration stays in use.
3. **Is the panel on screen?** Hidden, fully covered, screen locked or display asleep: the app rests, and only a rare disk scan still runs (at most every 6 hours).
4. **On screen, it measures and asks**: the size of each disk category, CPU and memory once a second, the Claude plan usage through your installed Claude Code (no prompt sent), and the Synology NAS and the UniFi console over HTTPS, with their password and API key from the Keychain and their certificates checked against your TLS settings.
5. **You look**: the desktop panel shows one glass card per source, and a failed reading says why on its card. The menu bar menu shows the free disk space, toggles the panel and starts a scan.

Folders, tools and services:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/architecture-dark.svg">
    <img src="docs/diagrams/architecture.svg" width="100%" alt="What SoHo Monitor is made of: the SwiftUI app in Sources/SohoMonitor imports the library Sources/SohoMonitorCore, whose folders read your config.yaml and scan cache, macOS tools and counters, the macOS Keychain, the Synology NAS and the UniFi console over HTTPS; the library runs the Node script of Helpers/claude-usage, which asks the installed Claude Code for the plan usage kept on claude.ai. Tests cover the library, scripts/bundle-app.sh builds the signed app, the GitHub workflows lint, test and bundle, and call reusable workflows of the Belayline repository.">
  </picture>
</p>

The same map as text:

| Part | Role | Talks to |
|---|---|---|
| `Sources/SohoMonitor` | SwiftUI app: menu bar extra, desktop panel, cards and their models | imports `SohoMonitorCore` |
| `Sources/SohoMonitorCore` | Tested library, no UI: `Config/`, `Disk/`, `System/`, `Secrets/`, `Synology/` and `UniFi/` with `Network/`, `Claude/` | `config.yaml` (parsed with [Yams](https://github.com/jpsim/Yams)) and the `disk-snapshot.json` cache; macOS (`du`, `diskutil`, `simctl`, kernel counters); the Keychain; the NAS (DSM Web API) and the UniFi console (integration API), HTTPS only, read-only |
| `Helpers/claude-usage` | Node script on the Claude Agent SDK, run by the library with `node` | the installed Claude Code, which asks claude.ai for the plan usage ([data flow](docs/diagrams/claude-usage.svg)) |
| `Tests/` | Swift Testing suites, with anonymised NAS and UniFi answers | `SohoMonitorCore` |
| `scripts/bundle-app.sh` | Builds the app, adds the helper and signs `SohoMonitor.app` | `Sources/`, `Helpers/` |
| `.github/workflows` | Lint, test and bundle | `Tests/`, `scripts/`, and reusable workflows of [Belayline](https://github.com/francoisgn/belayline-agentic-harness) |

<sub>Diagram sources and how to regenerate them: <a href="docs/diagrams/README.md">docs/diagrams</a>.</sub>

## Quick start

Requirements: macOS 26 or later, Xcode 26 or later (Swift 6.2 toolchain); Node.js 18.14+ with `npm` and Claude
Code for the Claude card.

```sh
git clone git@github.com:francoisgn/soho-monitor.git && cd soho-monitor
swift build && swift test          # library and tests
scripts/bundle-app.sh --install    # build/SohoMonitor.app, copied to ~/Applications
open ~/Applications/SohoMonitor.app
```

Open `Package.swift` in Xcode to work on the UI. Disk categories need **Full Disk Access** for `SohoMonitor.app`
(System Settings › Privacy & Security › Full Disk Access).

## Source map

<!-- readme:begin sitemap -->
```text
Package.swift     — Swift package: SohoMonitorCore (library), SohoMonitor (app), SohoMonitorBench, tests
Package.resolved  — pinned dependency versions
Sources/          — SohoMonitorCore (config, collectors, models, no UI), SohoMonitor (SwiftUI app), SohoMonitorBench
Helpers/          — Node helper of the Claude card (pinned Claude Agent SDK, lockfile), copied into the bundle
Tests/            — Swift Testing suites of the Core library
config/           — example configuration: start from config/example.yaml
Resources/        — app icon (Icon Composer package, compiled by actool)
docs/             — architecture notes (ADRs), diagrams with their SVG export, social preview, card screenshots
scripts/          — bundle-app.sh (release build to build/SohoMonitor.app), local-check.sh, footprint and diagram tools
CLAUDE.md         — rules for Claude Code (the rules for every coding agent are in AGENTS.md)
AGENTS.md         — rules for coding agents, on top of the Belayline harness vendored in .harness/
CONTRIBUTING.md   — how to contribute (issue, branch, checks, PR)
CHANGELOG.md      — release notes
SECURITY.md       — how to report a vulnerability
LICENSE           — MIT
README.md         — this page
```
<!-- readme:end sitemap -->

## Development

```sh
pre-commit install            # once per clone (hooks pinned; swift-format comes with the toolchain)
pre-commit run --all-files    # swift-format, ShellCheck, actionlint, zizmor, markdownlint, JSON/YAML, gitleaks
scripts/local-check.sh        # the same as CI, with a summary
```

CI: linters on Linux; `swift format lint`, `swift build`, `swift test` and the app bundle on GitHub-hosted macOS 26;
full-history gitleaks. Coding agents follow [`CLAUDE.md`](CLAUDE.md) / [`AGENTS.md`](AGENTS.md); see also
[CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md) and [CHANGELOG.md](CHANGELOG.md).

### Measuring the footprint

`scripts/measure-footprint.sh` measures the app's CPU the same way before and after a change (target of
[#103](https://github.com/francoisgn/soho-monitor/issues/103): at most 3 % of one core with the panel visible, about
0 % hidden). Run it on a Mac, never in CI (no display):

```sh
scripts/bundle-app.sh                                    # build/SohoMonitor.app
scripts/measure-footprint.sh --app build/SohoMonitor.app --panel shown --seconds 120 --label before
scripts/measure-footprint.sh --app build/SohoMonitor.app --panel hidden --label before-hidden
```

It runs a re-signed copy of the bundle under its own bundle identifier (the installed app's preferences, caches and
scan lock are not touched), with `config/footprint-measure.yaml` and the NAS demo fixtures, waits `--warmup` seconds,
then records `--seconds` of CPU time (`ps`), one `top` sample per second and a 10 s `sample`, and quits the copy
(also on Ctrl-C). `--help` lists the options (`--out`, `--tile-opacity`, `--panel-opacity`...). The summary
(`build/footprint/<label>/summary.txt`) gives the average CPU % of one core (CPU seconds over wall seconds), the
`top` mean, median, p95, max, idle wake-ups per second, the machine and its load average.

A `shown` run is a **visible** run only if the screen is unlocked, the display awake and the panel uncovered: an
occluded panel is not drawn, so the figure would be the idle one. The script reads the lock and display state, and
treats an average under `--min-visible` (0.2 % by default) as covered; any of these ends with a `warn` and "locked or
covered" in the summary. Take baselines on an idle, unlocked Mac and note the load average.

### Micro-benchmarks

`SohoMonitorBench` times the hot pure functions of `SohoMonitorCore` (a sampling tick, the system and disk card
bodies, the `du` parser, `DiskTally.add`, the DSM and Claude decoders, the configuration parser), so that a change
that makes one slower shows in numbers. It is opt-in and uses no extra dependency: `swift build` compiles it (it
cannot rot), `swift test` and CI never run it (timings on shared runners are noise).

```sh
swift run -c release SohoMonitorBench                  # all benchmarks, about 5 s
swift run -c release SohoMonitorBench Disk             # only the names containing "Disk" (case-insensitive)
swift run -c release SohoMonitorBench --json out.json  # also write the figures as JSON
```

One line per benchmark: ns/op (median of 5 rounds), iterations per round. A debug build warns: its figures are
meaningless. The figures compare two runs on the same machine; they do not replace `scripts/measure-footprint.sh`,
which measures the app itself (a tick costs about 5 µs of Core code, far below the CPU target).

## Contributing

Humans and coding agents follow the same path: an issue first, a branch from `main`, `scripts/local-check.sh`, a draft
pull request. Details in [CONTRIBUTING.md](CONTRIBUTING.md); agent rules in [`CLAUDE.md`](CLAUDE.md) and
[`AGENTS.md`](AGENTS.md); vulnerabilities go through [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE). The vendored harness files in `.harness/` carry Belayline's own MIT licence
([`.harness/LICENSE`](.harness/LICENSE)).

## Support

<p align="center">
  If soho-monitor saves you a trip to Activity Monitor or a NAS dashboard, you can buy me a coffee:
</p>

<p align="center">
  <a href="https://buymeacoffee.com/francoisgn"><img alt="Buy me a coffee" src="https://img.shields.io/badge/Buy%20me%20a%20coffee-%E2%98%95-FFDD00?logo=buymeacoffee&amp;logoColor=black"></a>
</p>

Bugs and ideas: [issues](https://github.com/francoisgn/soho-monitor/issues).
