# Update Detection Rationale

This document captures the reasoning behind the 2-marker validation model for M.E.Doc updates.

## Core Markers (Both Required)

- **Marker V (Version):** `Версія програми - {NUMBER}` confirms the target version was applied.
- **Marker C (Completion):** `Завершення роботи, операція "Оновлення"` confirms the operation finished.

## Classification

- ✅ **Success:** V present AND C present.
- ❌ **Failed:** Missing V or C (includes incomplete/aborted operations).
- ℹ️ **NoUpdate:** The Planner logs have a fresh result of M.E.Doc's own update check, and no update.
- ⚠️ **Error:** There is no such fresh result, or an update record is not understood.

## Search Strategy (Last Operation Only)

1. Find the last start marker (`Початок роботи, операція "Оновлення"`) in the update log (`update_YYYY-MM-DD.log` or
   multi-phase `update=PID_YYYY-MM-DD.log`).
2. Search forward from it for the completion marker (C).
3. Evaluate markers V and C inside that block.
4. If completion marker is missing → Failed (operation incomplete). An older success is not reported.
5. Earlier operations are ignored; only the last operation is evaluated.

## Why Two Markers

- Version-only without completion ⇒ may be partial/rolled back.
- Completion-only without version ⇒ update didn’t actually land.
- Both together reliably indicate a finished, version-correct update.

## Why NoUpdate Needs Proof

"No trigger found" has two possible reasons: nothing happened, or the logs are no longer understood. M.E.Doc changed its log names
twice in 2026, and both times the second case looked like the first.

M.E.Doc checks for updates once a day, also on weekends, and always logs the result: a downloaded `.upd` package, or
`Нові оновлення відсутні`. So the script asks for that line instead of looking for signs of a change. A new name, timestamp format,
encoding or text, missing logs and a failed M.E.Doc check all have the same effect: the fresh result is missing.

- The result may be up to `MaxUpdateCheckAgeHours` old (default 25: one day plus a small reserve). It is compared with the current
  time, so a second run on the same day gives no warning.
- Any record with `.upd` since the checkpoint must match the known trigger and version format. Other lines about the
  newest known package or an older one are allowed.
- The checkpoint is the time of the last check result that was understood, not the time of the run. So nights that are not understood
  are checked again, also after a Telegram failure.
- If results return after a gap longer than 1.5 times the limit, the next message names the gap. A shorter gap only means that
  M.E.Doc checked some hours later than usual. The checkpoint moves past the gap only after that message is delivered, so every gap
  is reported, and only once.
- The checkpoint stops before an unknown update record. A line with `.upd` but without a readable time also counts as one. It gets the
  time of the line before it.
- Gaps before a reported update are not named: M.E.Doc installs updates in order, so the newer one includes them.

## Why the Update Logs Are Searched Too

The Planner logs only name updates started by M.E.Doc's nightly check. Two cases were silent because of that:

- An update was started by hand. The next check sent `NO UPDATE`.
- The nightly update failed, was reported, and succeeded later the same day. `UPDATE OK` never followed.

M.E.Doc writes every update to the update logs, whoever started it. So each check also looks there for the newest operation since the
checkpoint. Both cases need no special handling: the newest operation is reported, by the same two markers.

- An operation counts by the time of its last record. An update that was still running at the last check has a later last record once
  it has finished, so it is found again. A failed update without a new attempt is not.
- The checkpoint moves past the last record of the reported operation, so each one is reported once. For an unfinished operation it stays
  at that record, because the operation can still finish within the same second.
- As long as the version from the last trigger is not installed, the operation must confirm that version or a newer one. Otherwise it has
  failed, whoever started it, and the message names both versions from the trigger.
- The trigger names both versions, so a nightly update to a new series (11.02.220 to 11.03.001) is recognized, although the last number drops.
- After that, an operation was started by hand. It must confirm a version above the installed one, which is the version from the last
  successful operation before it. Otherwise it has failed, and its target version is unknown.
- Only the newest operation is reported, because it decides which version is installed.
- An unknown Planner record before the end of the reported operation is named once in the message. The checkpoint then moves past it.
- On the first run without a checkpoint, operations older than the oldest known Planner result are ignored.
- An update log that cannot be read gives Event ID 1204 if nothing else shows an update, because it may hold one. Next to a reported
  update it is named in the message. The time of the file decides whether it can hold something new. The same applies to an unreadable
  log that is needed to find the installed version.
- The content of the update log is read once. The result and the checkpoint always belong to the same content, even if M.E.Doc finishes
  the update during the check.
- Limit: the fresh M.E.Doc check result proves that the Planner logs are understood, but there is no such proof for the update logs.
  If their format changes, an update started by hand is missed. A nightly update is then reported as failed.
- Limit: the update logs only hold the last part of a version. If it starts again from a low number (11.02.x to 11.03.x), an update
  started by hand is reported as failed until the first nightly update of the new series.

## Encoding and Timestamps

- Logs use Windows-1251 (Cyrillic). With the wrong encoding the patterns do not match, which gives Event ID 1205.
- `Planner.log` timestamps use 4-digit year (`dd.MM.yyyy`); update logs use 2-digit year (`dd.MM.yy`).
- Since ~03.04.2026, Planner logs use one file per process (`Planner=PID_YYYY-MM-DD.log`) with a 2-digit
  year. The old `Planner.log` can remain on disk, so both formats are read and the newest trigger wins.
- Since ~17.02.2026, update logs may use multi-phase naming
  (`update=PID_YYYY-MM-DD.log`); `Find-UpdateLogFile` discovers the correct
  file by trying legacy `update_YYYY-MM-DD.log` first and falling back to
  `update=PID_YYYY-MM-DD.log`.

## Event IDs (Relevant Range)

- **1000** Success — both markers present, whoever started the update.
- **1001** NoUpdate — fresh M.E.Doc check result, no update.
- **1201** UpdateLogMissing — trigger found, but no update log with the update operation (reported as Failed).
- **1204** EncodingError — a log file could not be read.
- **1205** PlannerLogUnrecognized — no fresh M.E.Doc check result, or an unknown update record.
- **1302** UpdateValidationFailed — missing version or completion marker (including incomplete operations).

## Outcomes in Practice

- **Success:** Both markers found in last operation block, from the nightly check or started by hand.
- **Failed:** Any marker missing in the last operation block,
  or update log missing (checked for both `update_YYYY-MM-DD.log`
  and `update=PID_YYYY-MM-DD.log` formats).
- **NoUpdate:** M.E.Doc checked for updates and found none.
- **Error:** The check gives no reliable answer. Telegram gets `CHECK NOT RELIABLE` with the reason.
