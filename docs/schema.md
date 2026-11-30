# Data structure

## Storage (macOS; Windows in the last column)
| What | macOS | Windows |
|---|---|---|
| Accounts, usage history, switch log, settings (no secrets) | SQLite (GRDB) `~/Library/Application Support/Switchboard/switchboard.db` | `%LOCALAPPDATA%\Switchboard\switchboard.db` |
| Switchboard-owned Claude profiles | `~/Library/Application Support/Switchboard/claude-profiles/<accountId>/home` | `%LOCALAPPDATA%\Switchboard\claude-profiles\…` |
| Active Claude Code pointer | `~/.switchboard/active-claude-config-dir` (path or empty) | `%USERPROFILE%\.switchboard\active-claude-config-dir` |
| statusLine usage feed | `~/.switchboard/usage/<configDirHash>.json` | same under `%USERPROFILE%` |
| Session registry (from hooks) | `~/.switchboard/sessions/<sessionId>.json` | same |
| Claude Desktop snapshots | `…/Switchboard/desktop/<accountId>/` (0700) | user-only ACL |
| Previous Desktop snapshots | `…/Switchboard/desktop-previous/<accountId>/` (0700), one per account, not rotated | same |
| Backups (config edits) | `…/Switchboard/backups/<timestamp>/` (0700), keep 20 | same |
| Backups (Desktop swaps) | `…/Switchboard/desktop-backups/<timestamp>/` (0700), keep 10; journal `…/Switchboard/desktop-swap-journal.json` | same |
| Widget snapshot / switch request | App Group container | Widgets provider storage |

Claude Code tokens are **not** stored by Switchboard; they stay in Claude's own Keychain items / `.credentials.json`. The SQLite DDL lives in `contract/schema.sql`.

## Entities

### Account
| Field | Type | Source |
|---|---|---|
| id | uuid | generated (`system` reserved for System default) |
| label, color | string | user (or Orca label) |
| email, accountUuid, orgUuid, orgName | string? | profile identity / Orca |
| plan | string | `subscriptionType` refined by `rateLimitTier` (e.g. `max_20x`) |
| owner | enum system, switchboard, orca | |
| orcaAccountId | string? | owner = orca |
| removedInOrca | bool | hidden, history kept |
| createdAt, updatedAt, orcaSyncedAt | datetime | |

### CodeProfile
| accountId | configDir | sharedLinks [path] | shareHistory bool | status ok/missing/needs_sign_in | lastVerifiedAt |

### DesktopLogin
| accountId | snapshotPath | status ok/needs_relogin/needs_update | lastVerifiedAt |

### ActiveState
| surface code/desktop | accountId | since | changedBy switchboard/orca/widget/shortcut |

### UsageSnapshot
| Field | Type | Notes |
|---|---|---|
| accountId | uuid | |
| source | enum orca, statusline, endpoint, desktop_token | |
| fiveHourPct, sevenDayPct | float? 0–100 | `used_percentage` or `utilization` |
| scopedWeekly | json? | `[{model, pct, resetsAt}]` from `limits[]` |
| extraUsage | json? | credits/spend when reported |
| fiveHourResetsAt, sevenDayResetsAt | datetime? | normalised from s / ms / ISO |
| fetchedAt | datetime | |
| status | enum ok, stale, auth_error, rate_limited, unknown | |
| raw | json | redacted |

### RunningSession (hooks + process scan + statusLine, in memory)
| Field | Type |
|---|---|
| sessionId, pid, tty | string / int / string? |
| accountId, configDir | uuid / path |
| cwd, gitBranch, worktree | path / string? |
| title | string? (memory only, privacy setting) |
| state | working, idle, needs_you, ended_unexpectedly |
| terminalApp, tabRef | terminal/iterm/vscode/orca/other, string? |
| model, contextPct, costUsd | from statusLine |
| inOrca, agentTeam, fromProcessScanOnly | bool |
| startedAt, lastActivityAt | datetime |

### OrcaStatus (in memory)
| installed | version | running | cliPath | rpcEndpoint? | supported bool | changeSignal subscribe/polling | lastSyncAt | lastError |

### SwitchEvent
| id | at | surface | via native/orca | fromAccountId | toAccountId | result ok/failed/restored | restarted | keptRunning | error |

### Integration
| name shell/vscode/statusline/hooks | installed bool | files [path] | backupId | installedAt |

### Settings
useOrca (true), showSessionTitles (true), sessionsPanelOnTop (false), onSwitch (restart \| keep \| ask, default keep), restartMaxWaitSec (120), shareHistory (true), notifyThresholds [80, 95], notifyOnOrcaSwitch (true), orcaPollSec (30), endpointPollActiveMin (5), endpointPollInactiveMin (30), widgetPrivacy (labels_only), launchAtLogin, shortcuts, usageEndpoint (false; added by F8 on 2026-11-30 so no Keychain secret is read until the user turns endpoint polling on; for Tam to confirm).

### WidgetSnapshot (App Group, no secrets)
```json
{ "version": 2, "generatedAt": "2026-11-29T09:12:00Z", "privacy": "labels_only",
  "active": { "code": "acc-1", "desktop": "acc-2" },
  "accounts": [ { "id": "acc-1", "label": "Work", "color": "#F97316", "owner": "orca", "plan": "max_5x",
    "fiveHourPct": 72, "fiveHourResetsAt": "2026-11-29T11:00:00Z", "sevenDayPct": 41,
    "usageStatus": "ok", "usageSource": "statusline", "fetchedAt": "2026-11-29T09:11:30Z" } ],
  "lastSwitch": { "accountId": "acc-1", "result": "ok", "at": "2026-11-29T09:10:02Z" } }
```
### SwitchRequest (App Group)
| id | requestedAt | accountId | surfaces | origin widget |
