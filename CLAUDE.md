# CLAUDE.md

Instructions for coding agents (Claude Code reads this file; other agents read `AGENTS.md`). Product details: [README.md](README.md).

<!-- harness:begin harness -->
## Shared harness: Belayline 1.1.0

This block is managed by `scripts/harness-sync.sh`, which lives in the [Belayline](https://github.com/francoisgn/belayline-agentic-harness) harness repository, not in this repository: do not edit it here (propose changes in the harness). To update: skill `/harness-update`, or, from the root of this repository, clone the harness at the wanted tag next to it (`git clone --depth 1 --branch vX.Y.Z https://github.com/francoisgn/belayline-agentic-harness.git ../belayline`) then run `../belayline/scripts/harness-sync.sh --target .` (`.harness/docs/ADOPTION.md` §Updates).

**Precedence**: the project rules win over the harness. The project records each deviation from the harness, with its reason, in the "Harness overrides" section of its `AGENTS.md`; its settings go in `.harness/config.json`; everything outside this block belongs to the project. Order on a conflict: "Harness overrides" section, then the rest of the project rules (`AGENTS.md`, `CLAUDE.md`), then `.harness/config.json`, then `.harness/docs/`. Report an unresolved conflict in an issue of the project.

@.harness/docs/ESSENTIALS.md

Read as the task requires (not loaded by default): method `.harness/docs/METHODOLOGY.md`, conventions `.harness/docs/CONVENTIONS.md`, lessons `.harness/docs/LESSONS.md` (self-review before every PR), reviews `.harness/docs/REVIEW-ROUNDS.md`, orchestration and model choice `.harness/docs/ORCHESTRATION.md`, branches and releases `.harness/docs/BRANCHING-RELEASE.md`, CI budget and security `.harness/docs/CI-BUDGET.md`, project README `.harness/docs/README-STANDARD.md`, Mac handoff `.harness/docs/MAC-HANDOFF.md`.
Skills: `/intent`, `/lot-start`, `/lot-finish`, `/local-check`, `/review-round`, `/feedback-triage`, `/lessons-check`, `/readme-update`, `/status-report`, `/lesson-propose`, `/harness-update`.
<!-- harness:end harness -->

## The project

A native macOS system monitor (SwiftUI, macOS 26+): disk usage by configurable categories, live CPU / memory /
network, and SOHO services (Synology DSM, UniFi Network, Claude plan usage), in a menu bar extra and a movable
desktop panel. Configuration: one YAML file (`~/.config/soho-monitor/config.yaml`). Details: [README.md](README.md).

| Path | Role |
|---|---|
| `Sources/SohoMonitorCore/` | Everything testable: config parsing and validation, collectors, models, formatting. No SwiftUI import |
| `Sources/SohoMonitor/` | SwiftUI app: `MenuBarExtra`, desktop panel (`NSPanel`), cards, design tokens |
| `Sources/SohoMonitorBench/` | Opt-in micro-benchmarks of the hot Core functions (`swift run -c release SohoMonitorBench`); built by `swift build`, never run in tests or CI |
| `Tests/SohoMonitorCoreTests/` | Swift Testing (`import Testing`, `@Test`, `#expect`) |
| `config/` | Example configuration, documented key by key |
| `Resources/AppIcon.icon/` | App icon, Icon Composer package (`icon.json` + SVG layers); edit it in Icon Composer |
| `scripts/bundle-app.sh` | Release build and `.app` bundle (Apple Development certificate if present, else ad hoc) |

## Build and tests

```sh
swift build && swift test               # library, app, tests (macOS 26 + Xcode 26 or later)
swift format lint --strict --recursive Package.swift Sources Tests
scripts/bundle-app.sh [--install]       # build/SohoMonitor.app
scripts/local-check.sh                  # pre-commit + build + tests, as CI
```

UI changes: run the bundled app and look at it (screenshot in the PR); a passing build is not a working UI.

## Project conventions

- **Swift 6 language mode, strict concurrency.** Collectors are `Sendable`; UI state is `@MainActor` and
  `@Observable`. No force unwrap or `try!` outside tests.
- **Public APIs only by default.** A private API (GPU usage, SMC temperatures) lives behind a configuration flag,
  off by default, isolated in one file, and fails soft.
- **Low footprint.** Live sampling at most once per second and only while visible; heavy work (disk scan) in a
  background task at low priority, results cached on disk; never block the main actor.
- **Secrets in the Keychain only**: never in the YAML, logs, UI or crash output. Network calls only to hosts named in
  the configuration; TLS verification on, except an explicit per-host opt-out for a LAN device's self-signed
  certificate (pinned fingerprint preferred).
- **Configuration**: YAML, validated with clear error messages shown in the UI; unknown keys are warnings; the app
  keeps the last valid configuration when a reload fails.
- **Design**: SF Pro / SF Pro Rounded (`.system(design: .rounded)` for figures), native materials and
  `glassEffect` (macOS 26), subtle gradients, Apple system colours, light and dark.
- **Language**: English for code, docs, commits and UI strings.

## Branches and CI

- Model B: one integration branch, `main`, protected by `guard-git` (and a GitHub ruleset). Work on
  `<type>/<short-name>`; several agents may work at once, each in its own `git worktree`.
- Commits: `<zone>: <message>` in English (`disk:`, `system:`, `ui:`, `config:`, `synology:`, `unifi:`, `claude:`,
  `build:`, `ci:`, `docs:`, `harness:`).
- CI (`.github/workflows/ci.yml`): pre-commit on Linux, swift-format / build / tests / bundle on GitHub-hosted
  `macos-26` (skipped on a draft and on a PR that only changes `docs/` or root `*.md` files), gitleaks on the full
  history. Never a self-hosted runner (public repository).
- CodeQL (`.github/workflows/codeql.yml`, replaces the default setup, which stays off): actions,
  javascript-typescript, python (Linux) and swift (`macos-26`, skipped on a draft), default query suite, on PRs to
  `main`, pushes to `main` and weekly; every ready PR is analysed, documentation-only ones included.
- Harness workflows:
  `harness.yml` (label and issue hygiene), `harness-pr.yml` (PR hygiene, the `merge-gate` commit status: a required
  check of `main` once #163 is merged) and `harness-sync.yml` (Monday: a draft PR when a newer Belayline tag exists;
  its CI starts on the move to "Ready").
- CodeRabbit: `coderabbit-trigger.yml` posts `@coderabbitai review` once when a PR to `main` becomes ready (under 10
  stars CodeRabbit does not review on its own); never on later pushes: ask again by hand with the same comment. It
  needs the secret `CODERABBIT_TRIGGER_TOKEN` (one fine-grained token of the owner shared by the owner's public
  repositories that use the trigger, "Pull requests: read and write" only, kept in the owner's keychain, service
  `github-coderabbit-trigger`, and KeePass; CodeRabbit ignores `github-actions[bot]`), set by the owner; without it
  the job only prints a notice, and with an expired or revoked one a warning: the job never fails, so it never
  reddens the merge gate. Not a required check. The free tier allows about 1 review per hour (CodeRabbit's review
  footer): the allowance, like the chat-message limit, is shared by all the owner's repositories, and a request over
  it is dropped, not queued; ask again with `@coderabbitai review` after the time CodeRabbit gives.

## Merging

The author squash-merges its own PR, and only through this procedure (every PR an agent merges, #132):

1. Ready for review, verdict posted on the PR, then `gh pr checks <pr> --watch --required` until the required checks
   are green (`merge-gate`, once required, stays red until the verdict is there).
2. `GH_TOKEN=$(gh auth token) python3 .harness/scripts/merge-gate.py <pr> --repo francoisgn/soho-monitor
   --ignore-check "gate / Merge gate"` (read-only; the ignored check is the gate's own job). Merge only on
   `may merge` (exit 0); `not ready` (exit 1), `could not check` (exit 2) or `waiting` (exit 3: CI still running is
   the only missing line) is never a go: fix what it names, or wait, and run it again.
3. `gh pr merge <pr> --squash --match-head-commit <the 40-character sha the gate printed> --delete-branch`.

The `merge-gate` status is recomputed on PR events, PR comments and the end of a `CI` or `CodeQL` run: if it is still
pending with every check finished (the `CodeQL` results check can end after its run), re-run the last
`gate / Merge gate` job.

A job that expired in the queue ("not acquired by Runner", no step ran; check name cancelled or failed): re-run it
with `gh run rerun <run-id> --failed`; the end of the re-run recomputes the gate, no push needed.

The gate counts only verdicts whose author has write access to the repository (others are printed as ignored), and
wants an adversarial verdict line naming the **exact head**
(`**Adversarial review (<model>): APPROVED** — head <sha>`, `.harness/docs/REVIEW-ROUNDS.md` §Traceability):

- **Never merge on CHANGES REQUESTED**, even when the fix looks trivial: fix, then a new verdict on the new head.
- **After APPROVED**, the gate keeps the approval across a merge of `main` that brings nothing but `main`'s content,
  and across the nits the verdict asked for ("APPROVED, with nits" or a `Nits:` list) committed as `nits: <what>`
  (at most 3 files and 20 lines in all, only files of the approved diff; REVIEW-ROUNDS.md §Convergence). Any other
  commit makes the approval stale: a new verdict on the new head (a form-only delta gets a short confirmation on the
  delta only, by the same reviewer).
- **Override**: only the operator (admin) comments `/merge-override <sha> <reason>`; the gate then answers
  `may merge` for that head and the reason stays on the PR. An agent never posts one.
- No reviewer available (quota, outage): wait.

## Project-specific labels

One `area:` per issue (`.github/labels.local.json`): `disk`, `system`, `synology`, `unifi`, `claude`, `ui`, `config`,
`build`. Plus the harness labels (`type:`, `priority:`, `status:`, `difficulty:`).
