# Changelog

Notable changes, newest first. Entries accumulate under "Unreleased" until the first tag (`vX.Y.Z`,
[semver](https://semver.org)).

## Unreleased

### Changed

- NAS and UniFi cards (#34): figures that missed a refresh while the panel was hidden are dimmed until the next answer,
  and cleared past 15 minutes (or twice the interval, if longer), instead of showing as current; a network that comes
  and goes gets one immediate attempt per interval (or per minute, if shorter) at most; another network without a cut
  in between (Wi-Fi, VPN) shortens the wait after failures.
- NAS (#68, #174): a credential test shows its result without waiting for the DSM logout; the API discovery is kept
  while the app runs; quitting logs out of the open DSM session, best effort: 2 s at most, nothing to a NAS that stopped answering (DSM
  then expires the session).
- Claude and NAS polling follow the panel's on-screen state (#106), like the CPU and memory cards: hidden, fully
  covered by windows, screen locked or display asleep, no Claude refresh and no NAS cycle starts (one in flight
  finishes and is kept; hiding the panel from the menu still cancels a Claude helper). Back on screen, what is due is
  refreshed at once, never twice within its interval.

### Added

- UniFi card, composition (#34): `unifi.site` (name or id; an unknown one is reported with the available sites) and
  `unifi.sections` (`wan`, `devices`, `clients`; a section left out sends no request). A device list that cannot be
  read no longer hides the clients; a refresh that reads nothing counts as a failure and is spaced out.
- Full Disk Access (#43): when macOS refuses folders to a scan, the disk card says so and opens the right pane of System
  Settings; dismissible for good, gone after a scan without refusal, one new scan on the way back or at the relaunch.
  Inferred from the scan's own refusals only, and worded so: the footer no longer says that the access is missing.
- UniFi card, clients section (#32): connected clients in total, wired, wireless and VPN, with the history of the
  total; counts only, no client name or address is decoded, kept or shown. One more call per refresh for up to 200 clients.
- UniFi card, devices section (#31): counts and list of adopted and pending devices, problems first, uptime and
  firmware update mark; at most 4 uptime calls per refresh.
- UniFi card, Internet section (#30): download and upload rates of the gateway's uplink with their history, polled
  every `unifi.interval_seconds` (at least 30) while the panel is on screen; new `unifi:` section (`host`,
  `keychain_item`, `tls`, `interval_seconds`). The WAN state and address are not shown: the integration API does not
  give them. `SOHO_MONITOR_UNIFI_DEMO` plays recorded answers back.
- `SohoMonitorBench` (#114): opt-in micro-benchmarks of the hot Core functions (`swift run -c release
  SohoMonitorBench [filter] [--json file]`), no extra dependency, never run by `swift test` or CI.
- NAS card (#23, #24, #25, #26, #27): volume usage and health, storage pool and disk health, CPU · RAM · disk
  activity, model, DSM version, temperature and uptime, Docker containers with a status dot (problems first,
  `expected_stopped`), DSM update badge; one polling cycle per `interval_seconds` while the panel is on screen, one
  login kept between cycles, a failing section shown as unavailable while the others render, an API refused or
  missing not asked again in the session; new keys `synology.sections`, `synology.expected_stopped`,
  `synology.update_interval_hours`; parsers tested against anonymised answers of a real DSM 7.1.1 NAS;
  `SOHO_MONITOR_NAS_DEMO` plays recorded answers back for screenshots.
- Panel Opacity (#86): a menu bar submenu (100% default, 85, 70, 55, 40, 30%) that fades the whole desktop panel,
  text included (window alpha, saved as `panel.opacity`, tolerant reading: clamped to 30...100 and snapped to a
  step); shown at 100% under Increase Contrast or Reduce Transparency, and the menu says so. Combines with Tile
  Opacity.
- Tile Opacity (#77, #81): a menu bar submenu (Glass default, Light Frost, Frosted, Solid, Opaque) for the desktop
  tiles' backgrounds, every card included (saved as `panel.tileOpacity`); opaque under Reduce Transparency.
- System module, CPU and memory (#3, #4, #5, #6): shared sampling engine (demand tokens, one timer only while a card
  is on screen, 1 s minimum interval, no catch-up burst after sleep, failing metric shown as unavailable); card design
  system (glass card with an opaque fallback under Reduce Transparency, large rounded figure, pills, thin bar,
  sparkline, orange / red levels); CPU card (usage from Mach tick deltas, chip name, core counts and P/E split) and
  memory card (used / total, app / wired / compressed / cached breakdown on hover, pressure from a dispatch source,
  swap) above the disk card on the desktop panel.
- Desktop panel anchored by its top-left corner (default: top-left of the main screen, under the menu bar; saved as
  `panel.topLeft`, the old bottom-left `panel.origin` is dropped): it grows downward and stays inside the screen.
- App icon (#50): stacked glass gauges (blue, orange, purple) on a night blue → indigo gradient, an Icon Composer
  package (`Resources/AppIcon.icon`) compiled by `actool` in `scripts/bundle-app.sh` into `Assets.car` (default,
  dark, tinted, clear) and `AppIcon.icns`; without `actool` the app is built with the generic icon and a warning.
- Claude module (#35, #36–#39): `claude:` configuration section (profiles by `label` and `config_dir`,
  `refresh_minutes`); a bundled Node helper (`Helpers/claude-usage`, pinned Claude Agent SDK) that asks the installed
  `claude` for the plan usage of one profile without sending a prompt (ADR 0001); desktop card per profile with the
  weekly bar, then one line per 5-hour session and per-model weekly limit (ring, percent, short reset time, #78),
  pace colours (green on pace, yellow more than 5 points ahead of the window's elapsed share (#82), red at 90 %,
  never milder than the server's severity), waiting / problem / stale states; refreshed only while the panel is on
  screen.
- Disk module (#1): YAML configuration (`~/.config/soho-monitor/config.yaml`, example in `config/example.yaml`) with
  validation, line-located errors, live reload and last valid configuration kept; scanner (`du -k -d 1` at background
  QoS, subtraction of earlier categories, top 3 folders per group, partial flag, iOS runtimes from `simctl`, APFS
  container and macOS volumes from `diskutil`), one scan at a time, snapshot cached in
  `~/Library/Caches/soho-monitor/`; menu bar extra (summary, Show / Hide Panel, Rescan Now, Quit) and desktop-level
  glass card (segmented bar, legend chips, hover detail, top 3 panel, drag to move, double-click to reset);
  `SohoMonitor --scan` headless mode.
- Bootstrap: Swift package (`SohoMonitorCore`, `SohoMonitor` menu bar app, tests), `scripts/bundle-app.sh`,
  Belayline harness subset, pre-commit (swift-format, ShellCheck, actionlint, zizmor, markdownlint, gitleaks), CI on
  GitHub-hosted macOS 26, Dependabot, security policy, MIT licence.
