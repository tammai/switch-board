-- Switchboard SQLite schema (contract). Both apps create exactly this; mac's migration "v1" is the reference.
-- No secrets: no column holds a token, password or credential (docs/schema.md, constitution II).
-- Conventions:
--   * Column names are snake_case.
--   * Datetimes are UTC text 'YYYY-MM-DD HH:MM:SS.SSS'.
--   * JSON columns are TEXT; dates inside JSON are ISO 8601 UTC ('2026-11-29T09:12:00Z'), keys camelCase.
--   * Booleans are INTEGER 0/1.
-- Settings keys (table settings, value = JSON): use_orca, show_session_titles, sessions_panel_on_top, on_switch,
--   restart_max_wait_sec, share_history, notify_thresholds, notify_on_orca_switch, orca_poll_sec,
--   endpoint_poll_active_min, endpoint_poll_inactive_min, widget_privacy, launch_at_login,
--   usage_endpoint (false: the endpoint source, which reads Claude's Keychain token, is off; contract U4.4).
--   A missing or malformed value means that setting's default (docs/schema.md "Settings").

CREATE TABLE account (
  id TEXT PRIMARY KEY NOT NULL,
  label TEXT NOT NULL,
  color TEXT,
  email TEXT,
  account_uuid TEXT,
  org_uuid TEXT,
  org_name TEXT,
  plan TEXT,
  owner TEXT NOT NULL CHECK (owner IN ('system', 'switchboard', 'orca')),
  orca_account_id TEXT,
  removed_in_orca INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  orca_synced_at TEXT
);

-- One row per account + organisation (playbook: a duplicate is refused).
CREATE UNIQUE INDEX account_identity ON account (account_uuid, ifnull(org_uuid, ''))
WHERE account_uuid IS NOT NULL;

-- System default is always present and can't be removed (playbook).
CREATE TRIGGER account_system_undeletable BEFORE DELETE ON account WHEN OLD.id = 'system'
BEGIN
  SELECT RAISE(ABORT, 'System default cannot be removed');
END;

CREATE TABLE code_profile (
  account_id TEXT PRIMARY KEY NOT NULL REFERENCES account (id) ON DELETE CASCADE,
  config_dir TEXT NOT NULL UNIQUE,
  shared_links TEXT NOT NULL DEFAULT '[]',
  share_history INTEGER NOT NULL DEFAULT 1,
  status TEXT NOT NULL CHECK (status IN ('ok', 'missing', 'needs_sign_in')),
  last_verified_at TEXT
);

CREATE TABLE desktop_login (
  account_id TEXT PRIMARY KEY NOT NULL REFERENCES account (id) ON DELETE CASCADE,
  snapshot_path TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('ok', 'needs_relogin', 'needs_update')),
  last_verified_at TEXT
);

CREATE TABLE active_state (
  surface TEXT PRIMARY KEY NOT NULL CHECK (surface IN ('code', 'desktop')),
  account_id TEXT NOT NULL REFERENCES account (id),
  since TEXT NOT NULL,
  changed_by TEXT NOT NULL CHECK (changed_by IN ('switchboard', 'orca', 'widget', 'shortcut'))
);

CREATE TABLE usage_snapshot (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  account_id TEXT NOT NULL REFERENCES account (id) ON DELETE CASCADE,
  source TEXT NOT NULL CHECK (source IN ('orca', 'statusline', 'endpoint', 'desktop_token')),
  five_hour_pct REAL CHECK (five_hour_pct BETWEEN 0 AND 100),
  seven_day_pct REAL CHECK (seven_day_pct BETWEEN 0 AND 100),
  scoped_weekly TEXT,
  extra_usage TEXT,
  five_hour_resets_at TEXT,
  seven_day_resets_at TEXT,
  fetched_at TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('ok', 'stale', 'auth_error', 'rate_limited', 'unknown')),
  raw TEXT
);

CREATE INDEX usage_snapshot_account_fetched ON usage_snapshot (account_id, fetched_at);

CREATE TABLE switch_event (
  id TEXT PRIMARY KEY NOT NULL,
  at TEXT NOT NULL,
  surface TEXT NOT NULL CHECK (surface IN ('code', 'desktop')),
  via TEXT NOT NULL CHECK (via IN ('native', 'orca')),
  from_account_id TEXT,
  to_account_id TEXT NOT NULL,
  result TEXT NOT NULL CHECK (result IN ('ok', 'failed', 'restored')),
  restarted INTEGER NOT NULL DEFAULT 0,
  kept_running INTEGER NOT NULL DEFAULT 0,
  error TEXT
);

CREATE INDEX switch_event_at ON switch_event (at);

CREATE TABLE integration (
  name TEXT PRIMARY KEY NOT NULL CHECK (name IN ('shell', 'vscode', 'statusline', 'hooks')),
  installed INTEGER NOT NULL DEFAULT 0,
  files TEXT NOT NULL DEFAULT '[]',
  backup_id TEXT,
  installed_at TEXT
);

CREATE TABLE settings (
  key TEXT PRIMARY KEY NOT NULL,
  value TEXT NOT NULL
);

INSERT INTO account (id, label, owner, removed_in_orca, created_at, updated_at)
VALUES ('system', 'System default', 'system', 0, '1970-01-01 00:00:00.000', '1970-01-01 00:00:00.000');
