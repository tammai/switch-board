# Implementation plan — unattended run (Phase 0 read-only + Phase 1 on fakes)

Written 2026-11-29. Source of truth for scope: `docs/SPEC.md`, `docs/01-plan.md`, `docs/03-playbook.md`,
`docs/schema.md`, `docs/orca-learnings.md`, `docs/DESIGN.md`, `CLAUDE.md`, `docs/sdlc/constitution.md`.
This file says how that scope is cut into features, in what order they run, and what every worker must follow.

## 1. Scope of this run (Tam's answers, 2026-11-29)

**In:** read-only Phase 0 observations (F0), and all of Phase 1 built and tested against a temp `HOME`, a fake
Keychain and a fake `orca` CLI (F1–F9).

**Held for Tam (never done in this run):**
- Anything that reads a secret: `security … -w`, token values, the usage endpoint with a real token (S1, S3, S5).
- Anything that changes the real machine: `orca account select`, logging in to a profile, edits to the real
  `~/.zshrc`, `~/.claude/settings.json`, VS Code settings or Claude Desktop data (S4, S6, S8, S9, S11 live parts;
  the Phase 1 integrations gate).
- Phases 2–5, signing, notarization, publishing, pushing to a remote.
- Merging into `main`: finished work lands on `integration/phase-1`; Tam merges that.

The Phase 0 gate ("review spike results before Phase 1") is relaxed by Tam for code that runs on fakes only.
Everything a held spike would confirm stays marked **[verify]** in code comments and in `contract/`, behind a
provider module that fails safe (constitution IV).

## 2. Decisions for this run

| Decision | Ruled out | Why |
|---|---|---|
| All non-UI logic lives in the `SwitchboardShared` framework; the app target holds only SwiftUI/AppKit glue | Logic in the app target with app-hosted tests | Hosted tests launch the real menu bar app, which would touch the real home. Unhosted tests against a framework can't. Revisit at Phase 3 if the sandboxed widget must not link Keychain/GRDB code. |
| Folders under `mac/SwitchboardShared/`: `Core/`, `Profiles/`, `Integrations/`, `Backends/`, `Providers/`, `Sessions/`, `Usage/`, `Platform/`; tests mirror them under `mac/SwitchboardTests/` | One flat folder | Matches SPEC §7 and keeps parallel features in separate folders. |
| Every side effect sits behind a protocol with a fake: `KeychainClient`, `ProcessRunner` (runs `orca`, `git`, `osascript`), `HTTPClient`, `Clock`, `FileSystemRoot` (the home folder is injected, never `NSHomeDirectory()` in logic) | Calling system APIs directly | Constitution III: tests never touch the real machine. |
| One sdlc feature per row of §3, each built by one Orca worker in its own child worktree and branch | One L feature with a sequential backlog | Features are independent enough to run in parallel; each keeps its own change file and state file, so records don't collide. |
| `integration/phase-1` collects the finished feature branches | Merging each into `main` | A merge into `main` is Tam's call. |

## 3. Features and order

Each feature is one sdlc change (Define → Build → Review → Ship, ending at the local commit). A feature starts
only when every feature in its **Needs** column is merged into `integration/phase-1`.

| ID | Feature | Plan items (`docs/01-plan.md`) | Owns (may create or edit) | Needs |
|---|---|---|---|---|
| F0 | Orca contract from read-only observation | S10 (read-only half), `contract/orca.md` | `contract/orca.md`, `contract/fixtures/orca/**`, `spikes/S10-orca/**` | — |
| F1 | Core foundation | `contract/` (behaviour spec, `schema.sql`), `Vault`, `SafeFS`, `Pointer` | `contract/provider-behaviour.md`, `contract/schema.sql`, `mac/project.yml`, `mac/SwitchboardShared/Core/**`, `mac/SwitchboardTests/Core/**`, `mac/SwitchboardTests/Support/**` | — |
| F2 | Profiles | `Profiles` | `mac/SwitchboardShared/Profiles/**`, tests | F1 |
| F3 | Usage | `Usage` (statusLine files, endpoint poller, normalisation, source order) | `mac/SwitchboardShared/Usage/**`, `contract/fixtures/usage/**`, tests | F1 |
| F4 | Orca backend and sync | `BackendResolver`, `OrcaBackend`, `NativeBackend`, `OrcaSync`, the Orca usage source | `mac/SwitchboardShared/Backends/**`, tests, the fake `orca` CLI under `mac/SwitchboardTests/Support/` | F0, F1 |
| F5 | Integrations | shell hook, VS Code env, statusLine feed, session hooks (install/uninstall on a temp `HOME` only) | `mac/SwitchboardShared/Integrations/**`, `contract/fixtures/integrations/**`, tests | F1 |
| F6 | Code provider | `CodeProvider` switch and add-account flow | `mac/SwitchboardShared/Providers/**`, tests | F2, F4 |
| F7 | Sessions | registry from hook files and process scan, restart planner, focus/move/stop behind `Platform/` protocols | `mac/SwitchboardShared/Sessions/**`, `mac/SwitchboardShared/Platform/**`, tests | F5 |
| F10 | Wiring and hardening (added 2026-11-29 after wave 2) | cross-feature seams and tickets, see note | the files its note names, `contract/*.md` where two contracts must agree, `mac/SwitchboardTests/Wiring/**`; never `Sessions/` or `Platform/` | F3, F4, F5, F6 |
| F8 | Popover and notifications | `GlassStyle`, menu bar icon, popover (5 tabs), notifications, app wiring | `mac/Switchboard/**` except `Sessions*`, view-model code in `mac/SwitchboardShared/App/**`, tests | F3, F6, F7, F10 |
| F9 | Sessions dashboard | Sessions tab and pop-out `NSPanel`, grouping, filters, search, row and bulk actions, "needs you" badge | `mac/Switchboard/Sessions*/**`, tests | F8 |

Waves: **1** F0 + F1 · **2** F2 + F3 + F4 + F5 · **3** F6 + F7 + F10 · **4** F8 · **5** F9.

### Feature notes

**F0 — Orca contract (docs and fixtures; no app code).** Allowed commands, all read-only: `orca --version`,
`orca --help`, `orca account --help`, `orca account list --json`, listing `~/Library/Application Support/orca/`
(names only), `jq 'del(.authToken)'` on `orca-runtime.json`, `jq 'keys'` style shape reads of `~/.claude.json`
(`oauthAccount | keys` only), `security find-generic-password -s "Claude Code-credentials"` **without `-w`**
(attributes only). Forbidden: `orca account select|add|rm`, any `-w`, any RPC call that mutates, any write outside
the repo. Deliver `contract/orca.md` (CLI shapes, account fields, how the profile home is found, the runtime file's
keys, the Orca version seen, what stays **[verify]**) and redacted fixtures (emails, ids, labels and paths replaced
by obviously fake values; no token-like strings). Sized Trivial/S under sdlc: no behaviour to test.

**F1 — Core foundation.** `contract/schema.sql` from `docs/schema.md` (no secret columns);
`contract/provider-behaviour.md` skeleton with the rules of `docs/03-playbook.md` as numbered, testable statements;
GRDB.swift added to `mac/project.yml` (pinned, `Package.resolved` committed); `Vault` actor (GRDB store for Account,
CodeProfile, DesktopLogin, ActiveState, UsageSnapshot, SwitchEvent, Integration, Settings; migrations);
`KeychainClient` protocol with a read-only real client and an in-memory fake; `SafeFS` (atomic write, marked blocks
`# >>> switchboard >>>` … `# <<< switchboard <<<`, owned JSON keys, timestamped 0700 backups keeping 20, exact
restore, refuse to overwrite a hand-edited block); `Pointer` (atomic write/read of
`~/.switchboard/active-claude-config-dir`, empty = System default); log redaction of token-like strings; the shared
side-effect protocols of §2 with their fakes and a `TempHome` test helper. Must-have tests: a kill between write and
rename leaves the old file intact; redaction; no secret reaches SQLite.

**F2 — Profiles.** Create a managed profile home under the injected app-support root; share-links from `~/.claude`
only into empty or missing targets (`user-owned` result otherwise); identity from the profile's `.claude.json`
`oauthAccount`; Keychain service naming `Claude Code-credentials-<sha256(NFC(path))[0..8]>`, account-name rule, all
path aliases, and never falling back to the default item; duplicate account + organisation refused; status
`ok/missing/needs_sign_in`.

**F3 — Usage.** Parse statusLine feed files (`~/.switchboard/usage/<configDirHash>.json`) and the endpoint response
(`five_hour`, `seven_day`, `limits[]` weekly_scoped, `extra_usage`; `used_percentage` or `utilization`; `resets_at`
as s / ms / ISO); endpoint poller over the injected `HTTPClient` (headers per SPEC §5, unexpired token only, 429 →
`Retry-After` else 1, 2, 4 … 30 min, 401 → `auth_error`, proxy from the profile's `settings.json`); source order
Orca → statusLine → endpoint → Desktop token behind a `UsageSource` protocol (the Orca source arrives with F4, the
Desktop-token source is a stub marked **[verify S5]**); unknown shape → `unknown`; staleness after 2 intervals;
80 % / 95 % threshold events naming the account with most headroom. Fixtures are hand-written from the documented
shapes, not recorded.

**F4 — Orca backend and sync.** `BackendResolver` (running / installed-not-running / none, re-check points);
`OrcaBackend` over `ProcessRunner` using the shapes in `contract/orca.md` (list, select; RPC `accounts.subscribe`
only behind a version check, CLI fallback, CLI failure → "installed, not running"); `NativeBackend`; `OrcaSync`
(subscribe → 30 s polling, 2 s debounce, diff applied to `Vault`: add / rename / hide-with-history, active change,
needs-sign-in, usage); Orca-owned accounts keep metadata and profile path only; the Orca `UsageSource`. A fake
`orca` executable for tests.

**F5 — Integrations.** Four integrations, each `install` / `uninstall` / `status`, opt-in, through `SafeFS`, on the
injected home: the `claude` shell function for zsh, bash and fish (re-reads the pointer each launch, a user-set
`CLAUDE_CONFIG_DIR` wins); the VS Code environment setting; the statusLine wrapper (writes `rate_limits` per config
dir at most every 15 s, then runs the user's own statusLine command unchanged); session hooks (`SessionStart`,
`UserPromptSubmit`, `Stop`, `SessionEnd`, `Notification`) writing `~/.switchboard/sessions/<sessionId>.json`,
chained beside existing hooks. Uninstall restores each file byte for byte. The shell scripts are tested by running
them in a temp `HOME` with a stub `claude`. The file formats written here go into `contract/` first.

**F6 — Code provider.** Switch = (Orca-owned and Orca running → `orca account select` first) → atomic pointer write
→ `SwitchEvent` → callbacks for UI, widget and *On switch*; System default always present and not removable;
add-account flow as a state machine over injected "open terminal" and "read identity" steps; latest-change-wins
push to Orca when it starts; `ActiveState.changedBy`.

**F7 — Sessions.** `RunningSession` registry from the hook files plus a process-scan abstraction (limited rows for
sessions without hooks); states working / idle / needs_you / ended_unexpectedly (removed within 2 s, crashed shown
1 min); restart planner for Restart / New only / Ask with *Max wait*, SIGINT then SIGTERM after 5 s and never
SIGKILL, max 3 re-restarts, never Orca / Agent Teams / remote sessions; per-session move; focus, relaunch and stop
behind `Platform/` protocols (`TerminalController` for Terminal.app and iTerm2 via AppleScript, VS Code, Orca) whose
real implementations are thin and marked **[verify S9/S11]**, tested through fakes.

**F10 — Wiring and hardening.** Features built in parallel met badly at three seams; fix them, then close the
cross-feature tickets. (1) **The integration branch does not build:** `Usage/StatusLineFeed.swift` (F3, a
`UsageProvider` struct) and `Integrations/StatusLineFeed.swift` (F5, an enum) share a file name and a type name.
Keep one owner of the feed's path and key (one function both the installer and the reader use), rename the reader,
and make `contract/usage.md` U2 and `contract/integrations.md` I3.4 state one format, including how the config dir
is normalised before hashing (the shell wrapper hashes the raw `CLAUDE_CONFIG_DIR` with trailing slashes removed;
the reader hashes the NFC, standardised path). Prove it end to end: a test runs the real wrapper script in a temp
`HOME` with a statusLine payload on stdin and reads the result through the usage reader. (2) **Usage sources are
not connected:** make F4's Orca usage source a `UsageProvider` (source `.orca`), and add a `UsageTokenProvider`
backed by `KeychainClient` through F2's `ProfileCredentialLookup` (fake Keychain in tests; `[verify S1/S3]`), so
`UsageMonitor` can run the full source order. (3) **Tickets:** a Vault transaction for account adoption
(ADOPT-NO-TXN); a Vault query for the pending-push rule instead of reading the newest 50 events (PENDING-WINDOW);
`URLSessionHTTPClient` never follows redirects and gains `init(configuration:delegate:)` so F3's proxy client
reuses it; remove the default `itemExists` once every conformer implements it; `OrcaSync`'s `poll`/`trigger`/`sync`
can no longer be called around `CodeProvider`'s queue. Each is a behaviour change: contract first, test first.
The tickets' details are in the Review sections of the F3, F4, F5 and F6 change files under `docs/sdlc/changes/`.

**F8 — Popover and notifications.** Read `docs/DESIGN.md` and `docs/sdlc/design-system.md` first. `GlassStyle`
helper (macOS 26 glass, materials fallback); template menu bar icon with 5-hour ring and badge; popover 360 pt with
tabs Accounts, Sessions (placeholder list until F9), Usage, Activity, Settings; `@Observable` view models in
`SwitchboardShared/App/` tested without UI; notifications; the composition root. **The app must not install any
integration or write outside its own app-support folder on launch**; with integrations not installed it shows
their opt-in toggles as off. Launching the built app on Tam's machine is not part of verification: verify with
`make build` and unit tests.

**F9 — Sessions dashboard.** Sessions tab and pop-out `NSPanel` (960 × 600, min 720 × 420, optional stay-on-top),
group by account / project / state, "needs you" filter, search, row actions (Focus, Move to account, Stop with
confirmation, Copy resume command, Open folder, Reveal transcript), bulk move and stop, the floating bulk-action
bar and "needs you" chip (the only two custom glass elements), menu bar badge, keyboard per SPEC §6.

## 4. Worker rules (every feature)

1. **Workflow.** Run the feature as one sdlc change. If the `sdlc:` skills are loaded in your session, use
   `/sdlc:start` semantics in autopilot ("run unattended"). If they are not, the plugin is on disk: set
   `CLAUDE_PLUGIN_ROOT` to
   `/Users/tammai/Library/Application Support/orca/claude-profiles/629a3243-c121-4765-a2bc-74e406f8745e/home/plugins/cache/sdlc/sdlc/3.17.0`
   in every shell call that uses it, read `commands/start.md` and then `skills/orchestrator/references/flow.md`
   there, and follow them with its scripts (`brief.py`, `state.py`, `verify.py`, `ship.py`). Where the flow
   dispatches an `sdlc:` review agent you don't have, start a general subagent on `opus` with that agent's file
   (`agents/code-reviewer.md`, `agents/ui-reviewer.md`) as its instructions. Never start `autopilot.py`.
2. **Unattended.** Nobody answers questions. Take the flow's recommendation at every stop it lets autopilot take;
   L approves its own plan as the flow describes. **Review has no cap (Tam, 2026-11-29: "fix until pass"):** keep
   doing fix rounds, test-first, each followed by a re-review, until every review ends `VERDICT: PASS`; never waive
   a finding. When the round-cap hook stops you, `ask` the coordinator with the open finding ids; the standing
   answer is "one more fix round". A real blocker (a held item of §1, a contradiction with the spec) is reported with `worker_done` as blocked, with the exact
   question; ask the coordinator through Orca's `ask` only when the answer could come from this plan.
3. **Branch and commit.** Work on the branch your worktree was created with. Ship ends at the local commit: no
   push, no PR, no merge. Commit messages end with `Co-Authored-By: Claude <noreply@anthropic.com>` naming the
   model you run as. Leave the worktree clean.
4. **Files.** Edit only what your feature **Owns** in §3, plus your own records under `docs/sdlc/` and `.sdlc/`.
   Do not edit `docs/01-plan.md`, `docs/log.md`, `CLAUDE.md` or this file: the coordinator ticks the plan and
   writes the log when it merges you. So tick the Definition of Done items for those two files as
   `n/a: the coordinator records it at merge`, and put every decision you made in your change file's
   `## Decisions` and in your final report. A file you need outside your list: add it if it is new and yours in
   spirit (record the deviation); if another feature owns it, report it instead of editing it.
5. **Commands.** From `mac/`: `make install`, `make lint`, `make build`, `make test`. A single test:
   `make test XCB_EXTRA='-only-testing:SwitchboardTests/<Suite>/<test>'`. Tests use Swift Testing. Do not change `xcode-select`, install
   tools, or edit `.sdlc/config.json`'s commands.
6. **Safety (constitution I–IV, VI).** No test and no command you run may read or write the real `~/.claude`,
   Keychain secrets, Orca's data, Claude Desktop data, shell rc files or VS Code settings. Home is always injected.
   Never print or store a token. Never launch the built app. Network access only for SwiftPM resolution.
7. **Unverified formats.** Whatever §1 holds for Tam is implemented from `docs/` as documented, marked
   `[verify S<n>]` at the call site and in `contract/`, behind a provider module, failing safe on an unknown shape.
8. **Done means** `verify.py` passes, the reviews the flow fires have passed, the feature's commit exists on your
   branch, and your report gives: branch and commit, AC list with test results, review verdicts, decisions,
   deviations, every `[verify]` point you left, and anything blocked.

## 4a. Notes from merged features (read before you start)

- **F0** `contract/orca.md` is the only source for Orca shapes. No `needsSignIn` or label field exists:
  `usageMetadata.failureKind: "stale-token"` means usage unknown, not "signed out". `activeAccountId: null` is
  System default. Profile home is `accounts[].home`. Usage is only in the unfiltered `orca account list --json`.
  Errors are `{ok:false,error:{code,message}}` with exit 1.
- **F1** public API is listed in `docs/sdlc/changes/2026-11-29-l-core-foundation.md`; use it, don't rebuild it:
  `FileSystemRoot`, `KeychainClient`/`SecretValue`, `ProcessRunner`, `HTTPClient`, `WallClock` (the clock protocol;
  not `Clock`), `AppLog` (always redacted), `Vault` actor and its records, `SafeFS`, `Pointer`, and the test
  support in `mac/SwitchboardTests/Support/` (`TempHome`, `FakeKeychain`, `FakeProcessRunner`, `FakeHTTPClient`,
  `FakeClock`). Vault methods are `internal`; every feature lives in the same module, so that is enough.
- **Redaction never parses secret values** (`knowledge/decisions/2026-11-redaction-no-value-parsing.md`): from the
  first secret key on a line to end of line, plus a linear bare-token pass. Do not add value-parsing regexes
  anywhere; log through `AppLog`. Six security rounds were spent learning this.
- **Open tickets handed to you:** F4: `ProcessRunner` has no cancellation or timeout; add one where `orca` is
  called. F5: the shell function must quote the pointer's content and treat it as data, never evaluate it. F5 and
  F1's `SafeFS`: a rollback must never remove something the backup recorded as absent if it is the user's symlink.
- **F2** contract is `contract/profiles.md` (P1–P5); API in `docs/sdlc/changes/2026-11-29-m-profiles.md`:
  `ProfileManager` actor, `ClaudeKeychainNaming`, `ProfileCredentialLookup`, `ProfileIdentity`, `ProfileSharing`.
  An unknown identity counts as `needs_sign_in`. Config dirs compare by `realpath`
  (`knowledge/gotchas/resolving-symlinks-is-not-realpath.md`).
- **F4** contract is `contract/backends.md` (B1–B5); API in `docs/sdlc/changes/2026-11-29-l-orca-backend.md`:
  `BackendResolver` (off / notInstalled / installedNotRunning / running; 5 s timeout; minimum Orca 1.4.281),
  `OrcaBackend.select` (by Orca id or `system`; success only on exit 0 and `ok:true`), `NativeBackend`, `OrcaSync`
  (polling only: the RPC is not built), the Orca usage source, `TerminatingProcessRunner` (SIGTERM only, in
  `Backends/`). System default is also selected through Orca when Orca runs. `OrcaSync` already moves the pointer
  and `ActiveState` when Orca's selection changes: F6 must route its own switches so the two don't double-apply.
- **F5** contract is `contract/integrations.md`; API in `docs/sdlc/changes/2026-11-29-l-integrations.md`:
  `OptInIntegration` (`name`, `install()`, `uninstall()`, `status()`), `ShellHookIntegration`,
  `VSCodeEnvIntegration` (`apply(_ target: PointerTarget)`, which a Code switch calls), `StatusLineFeedIntegration`,
  `SessionHooksIntegration`, `StatusLineFeed.feedFile(configDirPath:root:)`. The session file format F7 reads is
  contract I4.4. The fish function has never run (fish is not installed here; its tests are skipped).
- **F6** contract is `contract/code-provider.md` (K1–K6); API in `docs/sdlc/changes/` (the code-provider change):
  `CodeProvider` (switch, `outcomes()` stream of switch results, `repairPointer()`, `reconcileWithOrca(sync:)`,
  `syncOrca`/`pollOrca`), `AddAccountFlow`, `KeychainClient.itemExists` (attributes only, no prompt).
  **Rules for F8's composition root:** call `repairPointer()` on launch; when Orca is seen running call
  `reconcileWithOrca(sync:)` before polling and retry it while it returns `.readFailed`; poll Orca only through
  `CodeProvider.syncOrca`/`pollOrca`, never `OrcaSync.poll`/`trigger`/`sync` directly, so the pointer and the
  active state have one owner; connect `CodeProvider.outcomes()` to F5's `VSCodeEnvIntegration.apply`, to the
  *On switch* handling in F7, and to notifications.
- **F3** contract is `contract/usage.md` (U1–U…); API in `docs/sdlc/changes/2026-11-29-l-usage.md`:
  `UsageProvider`, `UsageTokenProvider`, `UsageMonitor` (`refresh`), the statusLine feed reader, the endpoint
  poller, threshold events. Redirects are never followed; `Retry-After` is honoured up to 24 h. F8 schedules
  `UsageMonitor.refresh` and must coalesce refreshes.
- **F7** contract is `contract/sessions.md` (SR1–SR4); API in `docs/sdlc/changes/2026-11-29-l-sessions.md`:
  `SessionRegistry` actor (`updates(every:)` stream of `RunningSession` rows), `RestartPlanner`,
  `SessionRestarter` (On switch, Ask answers, per-session move with the target config dir as a parameter,
  `SessionSwitchReport`), `SessionActions` (stop, focus, copy resume command), `ResumeCommand`, and
  `ProcessScanner`/`ProcessSignaller`/`TerminalController` in `Platform/`. **Not built, and F9 must handle their
  absence:** session title, git branch / worktree, model / context / cost (they need per-session statusLine data,
  S11); a scan-only session has no account. F9 shows those cells empty with the hint SPEC §4f gives, and may add
  git branch from `cwd` through `ProcessRunner` if it stays small. F8 formats the switch and *Ask* notifications
  from `SessionSwitchReport` and wires registry and restarter into the switch flow.
- **F10** record is `docs/sdlc/changes/2026-11-29-l-wiring-hardening.md`. The usage reader is now
  `StatusLineUsageProvider`; the feed key has one owner. Usage runs the full source order through
  `OrcaUsageProvider`, the statusLine provider, the endpoint poller and `KeychainUsageTokenProvider`.
  `OrcaSync` is claimed by its `CodeProvider`: after the claim its `sync`/`poll`/`trigger` refuse.
  **Left for F8:** fill `UsageTarget.configDirPath` from `CodeProfile.configDir`; add `CodeProvider.triggerOrcaSync`
  (there is no trigger path once the sync is claimed, ticket CR-6); without a token a Keychain read happens on
  every refresh (CR-8), so cache "no token" for the refresh interval.
- **F8** contract is `contract/app.md` (A1–A6); record `docs/sdlc/changes/` (the popover change). `AppModel`
  (`@MainActor @Observable`, no SwiftUI) in `SwitchboardShared/App/` is the composition root; views are in
  `mac/Switchboard/UI/`. The Sessions tab is `mac/Switchboard/UI/RunningSessionsListView.swift`: **F9 replaces that
  file** and owns `mac/Switchboard/UI/Sessions*`, `mac/Switchboard/Sessions*/**` and
  `mac/SwitchboardShared/App/Sessions*`. Launch safety (A-rules) must keep holding: opening the dashboard installs
  nothing and signals nothing. `KeyboardShortcuts` is not in `project.yml`; global shortcuts are out of F9's scope
  (in-panel keys ↑↓ ↩ ⌘M use SwiftUI/AppKit key handling).
- **Lesson from wave 2:** two features each defined the statusLine feed (same file name, same type name, slightly
  different hashing), and the branch stopped building when both were merged. Before you add a type or a file, grep
  the tree for the name; before you define a format another feature reads or writes, look for it in `contract/`.
- `docs/sdlc/recurring-defects.md` lists defects reviews found before; check your code against it as you write.

## 5. After this run (Tam)

State on 2026-11-30: F0–F10 are merged into `integration/phase-1`; `make lint`, `make build` (debug and release)
and `make test` (798 tests, 161 suites) pass there. `main` holds only the docs, the sdlc setup and the skeleton.
Each feature's record is under `docs/sdlc/changes/`; decisions by date are in `docs/log.md`.

1. **Look at the app.** It has never been launched. Nothing visual is checked: appearances, accessibility
   settings, the popover layout, the Sessions panel toolbar, the menu bar icon, notification buttons, ⌘1–5, ⌘M
   against Minimize, VoiceOver. Launching is safe by test (contract/app.md A-rules), but it is your first run.
2. **Run the held spikes** with `docs/02-runbook.md` and correct `SPEC.md`/`contract/` where they disagree with
   what was built: S1 (Keychain names, aliases, `oauthAccount` keys, no-prompt existence query), S3 (usage
   endpoint), S5 (Desktop token), S6 (statusLine payload and feed), S8 (shell function incl. fish, VS Code setting
   key), S9 (hooks payload, `--resume` across config dirs, shared `projects/`), S10 (`orca account select` output,
   RPC, Orca quit, minimum version, what stale-token means), S11 (AppleScript focus, Notification hook). Every such
   point is marked `[verify S<n>]` in code and contracts.
3. **Accept or undo the trust-anchor edits**: change files edited after Review began in F1 (AC-005), F2, F3
   (AC-006), F6 (AC-006, AC-007), F7, F10 (AC-001, AC-002). Reviews ran past the configured cap on your instruction
   ("fix until pass"); nothing was waived.
4. **Decide:** (a) the Phase 1 gate, installing integrations into the real `~/.zshrc`, Claude `settings.json` and
   VS Code settings; (b) F8's question whether an Orca push about 30 s after a login-time launch counts as "on
   launch"; (c) F3's CR-3, a stale statusLine reading can hide the endpoint's auth_error; (d) F6's
   NOTPUSHABLE-STICKY; (e) SPEC §4d's "needs sign-in" row, since Orca exposes no such flag; (f) the `usage_endpoint`
   setting (default off) added to `docs/schema.md`; (g) the UI reviews' proposed `DESIGN.md` additions; (h) F5's
   SEC-004, copies of your settings files kept outside backup rotation; (i) whether logic stays in
   `SwitchboardShared` once the sandboxed widget links it.
5. **Not built in Phase 1:** Orca live sync over the socket (polling every 30 s instead); session title, git
   branch, model, context, cost; global shortcuts (`KeyboardShortcuts` not added); Open Terminal / VS Code as; Run
   doctor; focusing a session from a needs-you notification; the widget target. Open tickets are in each change
   file's `## Review`.
6. Then review `integration/phase-1` and merge it into `main`.
