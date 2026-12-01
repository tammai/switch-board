# Recurring defects

One line per defect: what it looks like, then the severity.

- Redaction that parses where a secret value ends (a regex over quotes, encodings or delimiters) leaks the value's tail or backtracks exponentially. High.
- A rollback that removes whatever the backup recorded as absent deletes the user's own symlink. High.
- A managed-path check that looks only at the last path components lets a symlinked parent redirect writes. High.
- Two dependent store writes without a transaction leave a row that blocks every retry. High.
- An actor method that awaits mid-way is re-entered and applies the same change twice (duplicate rows). High.
- An absent key read as the same thing as an explicit null picks a default the source never chose. High.
- A hook or feed spools an untrusted payload to disk before filtering it. High.
- An owned file is written through a symlink found in its place. High.
- An uninstall removes empty containers the user already had. Medium.
- Two features built in parallel each define the same type or file format; each passes alone and the merge breaks the build or the two disagree at runtime. High.
- Text typed into a terminal is quoted for sh only; fish reads `\'` and `\\` inside single quotes, so a backslash breaks out. High.
- A process is classified by a denylist of names; anything unlisted becomes actionable. Use an allowlist and fail to unknown. High.
- A destructive action (stop, delete) runs before checking that its follow-up (relaunch) can succeed. Medium.
- The last re-check before a destructive action tests only freshness (idle, pid), not the safety rules. Medium.
- A wrapper delegate that forwards every selector it doesn't handle hands the caller every decision it meant to keep (redirects, trust); forward an allowlist. High.
- A transaction that saves whole rows read before earlier awaits undoes concurrent updates; write only the changed column, conditionally. Medium.
- An event stream's observer awaits a long step (a restart waiting up to *Max wait*) inside its `for await` loop, so every later event waits and can't join or retarget the work under way. High.
- A write to a user's file is gated on "not uninstalled" instead of "installed": a needs-attention state (hand edit, unfinished install) gets overwritten. High.
- A "seen stopped" flag that any non-running check result sets (a timeout, a setting turned off) lets a later step act as if the other app had restarted. Medium.
- A setting the view model exposes (show titles, a column's visibility) is tested on the model only, and the view never applies it. High.
- A toggle styled `.plain` (a filter chip) loses its on-state highlight, so the filter looks off while it hides rows; show the state in text too. High.
- A crash journal left by an interrupted operation isn't checked before the next operation starts, so the new one overwrites it and its backup is later pruned. High.
- A put-back or recovery deletes what is live instead of moving it aside, so a login made after the interruption is lost. High.
- A kept copy (snapshot) is replaced before its backup exists, so a failure after the swap leaves the old copy where the next sweep deletes it; make the backup first and undo the swap on failure. High.
- A confirmation dialog whose `isPresented` setter cancels the pending action loses it: SwiftUI closes the dialog before the button's Task runs; pass the action with the question. High.

- A rule that every refusal says why is kept on the main path only; an early return (launch failed, already busy, store unreadable) drops the action silently. High.
- A step that changes kept data (an account's saved login) runs before the operation is known to succeed, so every later failure or kill has to undo it; make it the last step. High.
- A multi-rename change records nothing durable before its first rename, so recovery guesses how far it got from what is on disk and the guess is wrong in some state (no snapshot, an older copy present); write a record naming every temp name first, delete nothing until the operation commits, and make the undo rerunnable. High.
- A confirmation that moves or drops user data reuses a dialog whose confirm button takes Return, and its text leaves out a consequence the other confirmations state (a reply in progress stops, the backup is rotated); make Cancel the default, the confirm button destructive, and say every consequence. Medium.
- A second entry point to a guarded operation (a doctor's Fix calling launch recovery) skips the guard the first one has (busy flag, one-at-a-time), so it can run over an operation in progress. High.
- A timeout built with a task group still waits for the slow child: the group doesn't return until every child ends, so a process that ignores SIGTERM holds the caller forever; race with a continuation resumed once. Medium.
- Program output is cut to length before it is redacted, so a token split by the cut no longer looks like one and part of it is shown; sanitize and redact first, then cut. High.
- A double optional (`T??`) whose `.some(nil)` means something (System default) is flattened with `try?` or `?? nil`, so that value reads as "none"; unwrap it with `do`/`catch` and test the `.some(nil)` case. High.
