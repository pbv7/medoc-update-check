# Update Detection Rationale

This document captures the reasoning behind the 2-marker validation model for M.E.Doc updates.

## Core Markers (Both Required)

- **Marker V (Version):** `Версія програми - {NUMBER}` confirms the target version was applied.
- **Marker C (Completion):** `Завершення роботи, операція "Оновлення"` confirms the operation finished.

## Classification

- ✅ **Success:** V present AND C present.
- ❌ **Failed:** Missing V or C (includes incomplete/aborted operations).
- ℹ️ **NoUpdate:** The Planner logs contain no update trigger to evaluate.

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

## Encoding and Timestamps

- Logs use Windows-1251 (Cyrillic). With the wrong encoding the patterns do not match, so an update is reported as NoUpdate.
- `Planner.log` timestamps use 4-digit year (`dd.MM.yyyy`); update logs use 2-digit year (`dd.MM.yy`).
- Since ~03.04.2026, Planner logs use one file per process (`Planner=PID_YYYY-MM-DD.log`) with a 2-digit
  year. The old `Planner.log` can remain on disk, so both formats are read and the newest trigger wins.
- Since ~17.02.2026, update logs may use multi-phase naming
  (`update=PID_YYYY-MM-DD.log`); `Find-UpdateLogFile` discovers the correct
  file by trying legacy `update_YYYY-MM-DD.log` first and falling back to
  `update=PID_YYYY-MM-DD.log`.

## Event IDs (Relevant Range)

- **1000** Success — both markers present.
- **1001** NoUpdate — no update trigger/operation to evaluate.
- **1201** UpdateLogMissing — trigger found, but no update log with the update operation (reported as Failed).
- **1204** EncodingError — a log file could not be read.
- **1302** UpdateValidationFailed — missing version or completion marker (including incomplete operations).

## Outcomes in Practice

- **Success:** Both markers found in last operation block.
- **Failed:** Any marker missing in the last operation block,
  or update log missing (checked for both `update_YYYY-MM-DD.log`
  and `update=PID_YYYY-MM-DD.log` formats).
- **NoUpdate:** No update trigger found in the Planner logs (nothing to evaluate).
