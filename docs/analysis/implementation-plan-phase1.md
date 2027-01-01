# Implementation Plan — Phase 1 (2-Marker Refactor)

Summary of the refactor from a 3-flag model to the 2-marker model used in code and tests.

## Goals

- Replace flag-based validation with marker-based validation (Version + Completion).
- Improve testability with focused helper functions.
- Keep return shapes and Event IDs consistent and minimal.

## Key Helpers (Public)

- **Find-UpdateLogFile** — Discovers the update log file, supporting both
  legacy `update_YYYY-MM-DD.log` and multi-phase `update=PID_YYYY-MM-DD.log`
  formats with fallback.
- **Find-LastUpdateOperation** — Extracts the last operation block from the discovered update log.
- **Test-UpdateMarker** — Checks marker presence inside an operation block:
  - VersionConfirm (V): `Версія програми - {TARGET_VERSION}`
  - CompletionMarker (C): `Завершення роботи, операція "Оновлення"`
- **Test-UpdateState** — Orchestrates marker classification over the last operation:
  - Status: Success/Failed
  - VersionConfirm, CompletionMarker, OperationFound, Message

## Core Function Behavior

- **Test-UpdateOperationSuccess**
  - Detects update trigger in the Planner logs (`Planner.log`, 4-digit year, or `Planner=PID_YYYY-MM-DD.log`, 2-digit year).
    The newest trigger wins.
  - Reads corresponding update log via `Find-UpdateLogFile` (`update_YYYY-MM-DD.log` or multi-phase `update=PID_YYYY-MM-DD.log`, 2-digit year).
  - Also searches the update logs for a newer operation, for example one started by hand (added later, see
    [Update Detection Rationale](update-detection-rationale.md#why-the-update-logs-are-searched-too)).
  - Uses `Test-UpdateState` to classify:
    - Success: both markers present.
    - Failed: missing version marker, missing completion marker, or missing update log (both naming formats checked).
    - NoUpdate: no update, and the Planner logs have a fresh result of M.E.Doc's own update check (added later, see
      [Update Detection Rationale](update-detection-rationale.md#why-noupdate-needs-proof)).
    - Error: no such result, an unknown update record, or logs that cannot be read.
  - Return shape includes: Status, ErrorId, Success (bool), versions, timestamps, MarkerVersionConfirm, MarkerCompletionMarker, OperationFound, Reason.

- **Format-UpdateTelegramMessage / Format-UpdateEventLogMessage**
  - Report Success/Failed/NoUpdate with marker-based reasons (no 3-flag details).
  - Report everything else as `CHECK NOT RELIABLE` with the reason.

- **Invoke-MedocUpdateCheck**
  - Maps outcomes to Event IDs:
    - Success → 1000
    - NoUpdate → 1001
    - Failed (validation) → 1302
    - Failed (no update log) → 1201
    - Error (logs too old or not understood) → 1205
    - Errors (config/fs/encoding/telegram) → respective ranges

## What Changed from 3-Flag Model

- Removed dependence on infrastructure/restart flags; only markers V and C matter.
- Unified failures under `UpdateValidationFailed` (1302) for marker issues.
- Return properties renamed to marker-based (`MarkerVersionConfirm`, `MarkerCompletionMarker`, `OperationFound`).
- Failure messaging focuses on which marker(s) are missing, not per-flag status.

## Testing Approach

- Unit coverage for helper functions (operation extraction, marker detection, classification).
- Scenario coverage with Windows-1251 fixtures:
  - Success (both markers)
  - Missing version marker
  - Missing completion marker / incomplete block
  - No update (M.E.Doc check result without an update)
  - Missing update log (both `update_YYYY-MM-DD.log` and `update=PID_YYYY-MM-DD.log`)
- Logs that are too old or not understood are tested with files generated relative to the current time.
- Encoding error handling validated via mocked Get-Content failures.
