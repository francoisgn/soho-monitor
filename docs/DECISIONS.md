# Operator decisions

Standing decisions of the operator. Only rows `in force` bind; a decision received in a comment or in chat is
recorded here in the agent's next commit, quoting its source. A decision that contradicts one in force names it (that
row becomes `replaced by <date>` or `lifted <date>`). One row `in force` per scope key. Architecture decisions stay in
`docs/adr/`.

| Date | Scope key | Decision | Status | Source |
|---|---|---|---|---|
| 2026-11-30 | `disk.scan-schedule` | Scheduled disk scans run at `scan_interval_minutes` only while the desktop panel is on screen; when it is not, a slow background scan runs every 6 hours (or the configured interval if longer) so the menu bar line is never older than that. A scan in flight is never cancelled; "Rescan Now" always works (option B). Opening the menu does not start a scan: the menu-style MenuBarExtra gives no open event (#109 review, #122) | replaced by 2026-12-29 | [#109 comment](https://github.com/francoisgn/soho-monitor/issues/109#issuecomment-7270163308) |
| 2026-12-29 | `disk.scan-schedule` | Scheduled disk scans run at `scan_interval_minutes` only while the desktop panel is on screen; when it is not, a slow background scan runs every 6 hours (or the configured interval if longer) so the menu bar line is never older than that. A scan in flight is never cancelled; "Rescan Now" always works (option B). Opening the menu bar menu with a cache older than `scan_interval_minutes` starts one scan, whatever the panel's state (#122). Replaces the row of 2026-11-30, which left the menu out | in force | Operator, orchestrator session of 2026-12-29: #122 put in the work queue; the rest unchanged from the [#109 comment](https://github.com/francoisgn/soho-monitor/issues/109#issuecomment-7270163308) |
