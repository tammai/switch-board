# Recurring defects

One line per defect: what it looks like, then the severity.

- Redaction that parses where a secret value ends (a regex over quotes, encodings or delimiters) leaks the value's tail or backtracks exponentially. High.
- A rollback that removes whatever the backup recorded as absent deletes the user's own symlink. High.
