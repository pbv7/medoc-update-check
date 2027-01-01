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

- **1000** Success — both markers present.
- **1001** NoUpdate — fresh M.E.Doc check result, no update.
- **1201** UpdateLogMissing — trigger found, but no update log with the update operation (reported as Failed).
- **1204** EncodingError — a log file could not be read.
- **1205** PlannerLogUnrecognized — no fresh M.E.Doc check result, or an unknown update record.
- **1302** UpdateValidationFailed — missing version or completion marker (including incomplete operations).

## Outcomes in Practice

- **Success:** Both markers found in last operation block.
- **Failed:** Any marker missing in the last operation block,
  or update log missing (checked for both `update_YYYY-MM-DD.log`
  and `update=PID_YYYY-MM-DD.log` formats).
- **NoUpdate:** M.E.Doc checked for updates and found none.
- **Error:** The check gives no reliable answer. Telegram gets `CHECK NOT RELIABLE` with the reason.
