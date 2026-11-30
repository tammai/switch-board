# App (contract)

Numbered, testable rules for the menu bar app's composition root, its notifications and what the popover shows.
Continues `contract/code-provider.md` (K1–K6), `usage.md` (U1–U5), `sessions.md` (SR1–SR4) and `integrations.md`.
Sources: `docs/SPEC.md` §4e, §5, §6; `docs/DESIGN.md`; `docs/04-implementation-plan.md` §3 F8 and §4a. Each rule
names its test (`mac/SwitchboardTests/App/<File>` › suite).

## A1 Launch
- **A1.1** Launch opens the Vault in Switchboard's Application Support folder and does, in order: `repairPointer`;
  one Orca check; when Orca runs, `reconcileWithOrca(pushPending: false)` (K3.4); the first usage refresh; the first
  sessions read. Only then are the switch observers (A2) subscribed and the loops started. → `LaunchSafetyTests`,
  `AppOrcaTests`
- **A1.2** Launch installs no integration, writes nothing outside `~/Library/Application Support/Switchboard` and
  `~/.switchboard` (except finishing an interrupted Desktop swap, `desktop.md` D4.2), calls no `orca account select`, reads no Keychain secret (U4.4) and sends no request. Each
  integration toggle shows its `status()`: off unless the user installed it. → `LaunchSafetyTests`
- **A1.3** A Vault that can't be opened leaves the app running with the error shown in the popover, with *Quit*;
  nothing else runs. A later read or usage problem is shown in the popover and cleared when that step works again. → `LaunchSafetyTests`

## A2 After a switch (`CodeProvider.outcomes()`)
- **A2.1** A successful outcome, in outcome order: the popover is reloaded; VS Code's setting gets the new config dir
  (F5 `apply`) only when the VS Code integration is `installed`. When it `needsAttention` (a hand edit, an unfinished
  install) nothing is written, since that would undo the user's edit (I0.2); that, or an `apply` that fails, is shown
  in the popover and added to the notification's body as `VS Code wasn't updated: <why>`. Then, in a task of its own
  so the next switch isn't held up and can join a restart under way (SR3.6), *On switch*:
  `SessionRestarter.handle` with the setting's mode, *Max wait* and the outcome's config dir; then one notification
  (A3), posted only when no newer switch has happened since; then usage is refreshed. A failed outcome runs none of
  this; the switch call itself posts A3.2 for every failure or refusal. "Switched from" is the account of the
  previous outcome handled (at launch, the account active after the launch steps). The restarter's sessions are read
  one at a time, in call order, so switches handled side by side classify in the order they happened. While a switch runs (popover, notification or shortcut), another is refused; that refusal posts nothing from the
  popover or a notification (the popover shows the switch running), and a shortcut says so (A7.3). → `AppSwitchTests`, `AppVSCodeTests`, `AppReviewR1Tests`, `AppShortcutReviewR1Tests`
- **A2.2** Orca-origin outcomes (K1.7) run the same steps; their notification, the *Ask* question included, is
  posted only when *Notify when Orca switches* is on. With it off, an *Ask* is answered *Keep* at once. → `AppSwitchTests`

## A3 Notifications (text only, actions as notification actions)
- **A3.1** Switch summary, id `switch` (a new one replaces the last): title `Switched to <label>`, then
  ` · N restarted`, ` · N still running (busy)`, ` · N still on <previous label>` for the counts that are not zero;
  body `Reload VS Code to use <label>` when the report asks for it, else empty. → `AppSwitchTests`
- **A3.2** Failed switch, id `switch`: title `Couldn't switch to <label>`, body the error text; the popover shows
  `Couldn't switch to <label>: <error>`, which the next successful Code switch clears. A successful switch clears no
  other message (Desktop recovery, read or usage problems). → `AppSwitchTests`, `AppMessageTests`
- **A3.3** *Ask each time*, id `ask`: title `Switched to <label>`, body `Restart N running sessions on <label>?`
  and the sessions' folder names; actions *Restart* and *Keep*, carrying the switch id; the answer goes to
  `SessionRestarter.answer(switchId:restart:)` and its report is posted as A3.1. With no session to restart, no
  question is asked: it is answered *Keep* and the summary A3.1 is posted instead. *Switch to* and *Restart* need an
  unlocked Mac; an action chosen while the app is still launching runs once launch has finished. → `AppSwitchTests`
- **A3.4** Threshold (U5), id `threshold-<accountId>-<window>`: title `<label> is at <threshold> % of its 5-hour
  limit` (or `weekly limit`), body `<suggested label> has the most headroom.` with action *Switch to <suggested>*
  carrying the account id, or `No other account has more headroom.` without an action. The action switches Code
  (origin `switchboard`). → `AppUsageTests`

## A4 Loops
- **A4.1** Orca, every `orcaPollSec`: check Orca; running and not yet reconciled in this run of Orca →
  `reconcileWithOrca`, with `pushPending: true` only when, since the last reconcile, Orca itself said it isn't
  running (`installedNotRunning(appNotRunning)`) or wasn't installed; a failed check (timeout, launch failure,
  unparsable answer, unsupported version) and *Use Orca* off don't count. A check or reconcile that began before
  *Use Orca* changed records nothing;
  `readFailed` or `orcaNotRunning` → reconcile again next tick; reconciled → `CodeProvider.syncOrca`. Orca not
  running → the next start reconciles again. Orca is never read around `CodeProvider` (K1.6). → `AppOrcaTests`
- **A4.2** Usage, every 60 s and on demand: targets are every listed account with its config dir (System default:
  `~/.claude`, no stored path; others: `CodeProfile.configDir` as URL and as stored text) and its poll interval
  (U4.2, active when one of its sessions runs). A refresh asked for while one runs joins the one queued after it,
  so at most one runs and one waits. → `AppUsageTests`
- **A4.3** Sessions: the registry's `updates(every: 1)` stream feeds the Sessions tab and the menu bar badge.

## A5 What the popover shows
- **A5.1** Account rows: System default first, then the others as the Vault lists them, hidden ones left out.
  Owner text `System`, `Switchboard` or `Orca`; plan `max_5x` → `Max 5x`; bars per window: `NN % · resets HH:mm`
  (a reset more than 24 h away adds the weekday), `unknown` without a figure, `NN % · as of HH:mm` when stale; level
  green below 60, orange 60–84, red from 85. Status text: `Profile missing — sign in again or remove`,
  `Sign in again` (`needs_sign_in`; `Sign in again in Orca` for an Orca account). Accessibility label:
  `<label>, <owner> account, <plan>, NN percent of 5-hour limit, resets HH:mm, active in Code` (and `, active on Desktop`, D6.1). → `PresentationTests`
- **A5.2** Menu bar icon: the active Code account's initials (System default: `S`), the 5-hour fraction of its
  latest reading (none without a figure), red only from 85 %, and the number of sessions in `needs_you`.
  → `PresentationTests`
- **A5.3** Activity: the 20 newest switches, newest first: `<from> → <to> · via Orca|natively`, then ` · failed:
  <error>` when it failed. → `AppSettingsTests`

## A6 Settings
- **A6.1** Integration toggles install or uninstall through F5; a refusal shows its message and the toggle shows
  the integration's `status()` again. Settings changes apply at once and are stored in the Vault one save at a time,
  each storing the settings as they are then, so changes made together are all kept; *Launch at login* goes
  through the injected `LoginItemControlling` and is stored only when that succeeds. → `AppSettingsTests`

## A7 Global shortcuts
- **A7.1** Eleven global shortcuts, in this order, each with a storage name (no dot) and an initial key with
  Control-Option-Command: *Open Switchboard* `⌃⌥⌘C` (`openPopover`), *Open Sessions panel* `⌃⌥⌘S`
  (`openSessionsPanel`), *Switch Code to account 1…9* `⌃⌥⌘1`…`⌃⌥⌘9` (`switchCode1`…`switchCode9`). Each can be
  changed or cleared in Settings › Shortcuts and works at once; they are kept in the app's user defaults (no
  secrets). → `GlobalShortcutListTests`
- **A7.2** *Switch Code to account N* switches Claude Code to the N-th account row of A5.1 (System default is 1,
  hidden accounts don't count), as read once the app has launched, with origin `shortcut` (K1.1); the switch is
  otherwise the popover's (A2, A3: *On switch*, the summary notification, a failure notification). → `AppShortcutTests`
- **A7.3** A shortcut that can't switch starts nothing, logs no event and says why, with notification id
  `shortcut` (so it never replaces a switch summary): N beyond the listed accounts → `No account N` /
  `Switchboard lists M accounts.` (`1 account.` for one); a switch already running → `Already switching` / `Wait for the switch to <label>
  to finish.`; no rows because the store couldn't be read → `Couldn't switch to account N` / `Switchboard couldn't read its
  accounts.`; launch failed → `Couldn't switch to account N` / the launch failure text.
  → `AppShortcutTests`, `AppShortcutReviewR1Tests`
- **A7.4** *Open Switchboard* opens the popover (closes it when open) and brings the app forward so its keys work;
  *Open Sessions panel* opens the pop-out panel (D5). Neither changes anything else. → manual (AC-006)
