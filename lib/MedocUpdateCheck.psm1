#Requires -Version 7.0
<#
.SYNOPSIS
    Universal M.E.Doc Update Status Check Module

.DESCRIPTION
    Reusable module for checking M.E.Doc update status across multiple servers.
    Analyzes server logs to determine if updates succeeded or failed.

.NOTES
    Author: Bohdan Potishuk
    For use with: configs/Config-<COMPUTERNAME>.ps1 and Run.ps1
    Version: Check git tags with 'git describe --tags' or see Release History in README.md
#>

# Import shared configuration validation functions
Import-Module (Join-Path $PSScriptRoot "ConfigValidation.psm1") -Force

# Centralized Event ID definitions for Windows Event Log
# Each range represents a category of events for easy filtering and monitoring
enum MedocEventId {
    # 1000-1099: Normal flow (operational, not errors)
    Success = 1000                          # ✅ Update successful (both markers confirmed)
    NoUpdate = 1001                         # ℹ️ No update detected (normal, no updates since last check)

    # 1100-1199: Configuration errors
    ConfigMissingKey = 1100                 # ❌ Missing required config key
    ConfigInvalidValue = 1101               # ❌ Invalid config value

    # 1200-1299: Environment/filesystem errors
    PlannerLogMissing = 1200                # ❌ No Planner log found (Planner.log or Planner=PID_YYYY-MM-DD.log)
    UpdateLogMissing = 1201                 # ❌ No update log with the update operation (update_YYYY-MM-DD.log or update=PID_YYYY-MM-DD.log)
    LogsDirectoryMissing = 1202             # ❌ M.E.Doc logs directory disappeared during the run (a wrong path gives 1101)
    CheckpointDirCreationFailed = 1203      # ❌ Checkpoint directory creation failed
    EncodingError = 1204                    # ❌ Log file could not be read

    # 1300-1399: Update/marker validation failures
    UpdateValidationFailed = 1302           # ❌ Update failed (Missing version or completion marker)

    # 1400-1499: Notification/communication errors
    TelegramAPIError = 1400                 # ❌ Telegram API error
    TelegramSendError = 1401                # ❌ Telegram message send failed

    # 1500-1599: Checkpoint/state persistence errors
    CheckpointWriteError = 1500             # ❌ Checkpoint file write failed

    # 1900+: Unexpected/general errors
    GeneralError = 1900                     # ❌ Unexpected error (catch-all for unhandled exceptions)
}

function Get-VersionInfo {
    <#
    .SYNOPSIS
        Parse version string from M.E.Doc log format

    .PARAMETER RawVersion
        Raw version string from log (e.g., "ezvit.11.02.164-11.02.165.upd")
        Format: ezvit.{FromVersion}-{ToVersion}.upd

    .OUTPUTS
        Hashtable with FromVersion and ToVersion properties
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$RawVersion
    )

    # Parse standard M.E.Doc format: ezvit.11.02.164-11.02.165.upd
    # Separator is always hyphen (-) in M.E.Doc logs
    $parts = $RawVersion -split '-'

    if ($parts.Count -ge 2) {
        # Has from and to versions
        $fromVersion = $parts[0].Trim().Replace('ezvit.', '')
        $toVersion = $parts[1].Trim().Replace('.upd', '')
    } else {
        # Single version (unlikely but handle gracefully)
        $fromVersion = "previous"
        $toVersion = $RawVersion.Replace('ezvit.', '').Replace('.upd', '')
    }

    return @{
        FromVersion = $fromVersion
        ToVersion   = $toVersion
    }
}

function Format-UpdateTelegramMessage {
    <#
    .SYNOPSIS
        Format update result into human-readable Telegram message with emoji

    .PARAMETER UpdateResult
        Result object from Test-UpdateOperationSuccess with Status/ErrorId/Success properties

    .PARAMETER ServerName
        Server name for display

    .PARAMETER CheckTime
        Time when check was performed (current time)

    .OUTPUTS
        Formatted message string with emoji for Telegram
    #>
    param(
        [Parameter(Mandatory = $false)]
        $UpdateResult,

        [Parameter(Mandatory = $true)]
        [string]$ServerName,

        [Parameter(Mandatory = $true)]
        [string]$CheckTime
    )

    if ($UpdateResult) {
        # Check explicit Status field for NoUpdate case (Status='NoUpdate', ErrorId=1001)
        if ($UpdateResult.Status -eq "NoUpdate") {
            # NO UPDATE case: Informational message
            return "ℹ️ NO UPDATE | $ServerName`nChecked: $CheckTime"
        } elseif ($UpdateResult.Success) {
            # SUCCESS case: Clean message (no flags shown)
            $durationStr = ""
            if ($UpdateResult.UpdateDuration) {
                $minutes = [int][math]::Floor($UpdateResult.UpdateDuration / 60)
                $seconds = $UpdateResult.UpdateDuration % 60
                $durationStr = "`nDuration: $minutes min $seconds sec"
            }

            $startTimeStr = if ($UpdateResult.UpdateStartTime) { $UpdateResult.UpdateStartTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            $endTimeStr = if ($UpdateResult.UpdateEndTime) { $UpdateResult.UpdateEndTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }

            return "✅ UPDATE OK | $ServerName`nVersion: $($UpdateResult.FromVersion) → $($UpdateResult.ToVersion)`nStarted: $startTimeStr`nCompleted: $endTimeStr$durationStr`nChecked: $CheckTime"
        } else {
            # FAILURE case: Generic failure message without marker details
            $startTimeStr = if ($UpdateResult.UpdateStartTime) { $UpdateResult.UpdateStartTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            $failedTimeStr = if ($UpdateResult.UpdateEndTime) { $UpdateResult.UpdateEndTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }

            return "❌ UPDATE FAILED | $ServerName`nVersion: $($UpdateResult.FromVersion) → $($UpdateResult.ToVersion)`nStarted: $startTimeStr`nFailed at: $failedTimeStr`nReason: $($UpdateResult.Reason)`nChecked: $CheckTime"
        }
    } else {
        # Legacy: $null case (should not happen with new code, but kept for safety)
        return "ℹ️ NO UPDATE | $ServerName`nChecked: $CheckTime"
    }
}

function Format-UpdateEventLogMessage {
    <#
    .SYNOPSIS
        Format update result into structured Event Log message (key=value format)

    .PARAMETER UpdateResult
        Result object from Test-UpdateOperationSuccess with Status/ErrorId/Success properties

    .PARAMETER ServerName
        Server name for display

    .PARAMETER CheckTime
        Time when check was performed (current time)

    .OUTPUTS
        Structured message string for Event Log (parseable key=value format)
    #>
    param(
        [Parameter(Mandatory = $false)]
        $UpdateResult,

        [Parameter(Mandatory = $true)]
        [string]$ServerName,

        [Parameter(Mandatory = $true)]
        [string]$CheckTime
    )

    if ($UpdateResult) {
        # Check explicit Status field for NoUpdate case (Status='NoUpdate', ErrorId=1001)
        if ($UpdateResult.Status -eq "NoUpdate") {
            # NO UPDATE case: Minimal informational status
            return "Server=$ServerName | Status=NO_UPDATE | CheckTime=$CheckTime"
        } elseif ($UpdateResult.Success) {
            # SUCCESS case: Full details, no flag details
            $startTimeStr = if ($UpdateResult.UpdateStartTime) { $UpdateResult.UpdateStartTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            $endTimeStr = if ($UpdateResult.UpdateEndTime) { $UpdateResult.UpdateEndTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            return "Server=$ServerName | Status=UPDATE_OK | FromVersion=$($UpdateResult.FromVersion) | ToVersion=$($UpdateResult.ToVersion) | UpdateStarted=$startTimeStr | UpdateCompleted=$endTimeStr | Duration=$($UpdateResult.UpdateDuration) | CheckTime=$CheckTime"
        } else {
            # FAILURE case: Include marker details for automated alerting, include reason
            $startTime = if ($UpdateResult.UpdateStartTime) { $UpdateResult.UpdateStartTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            $markerDetails = "MarkerV=$($UpdateResult.MarkerVersionConfirm) | MarkerC=$($UpdateResult.MarkerCompletionMarker) | OpFound=$($UpdateResult.OperationFound)"

            return "Server=$ServerName | Status=UPDATE_FAILED | FromVersion=$($UpdateResult.FromVersion) | ToVersion=$($UpdateResult.ToVersion) | UpdateStarted=$startTime | $markerDetails | Reason=$($UpdateResult.Reason) | CheckTime=$CheckTime"
        }
    } else {
        # Legacy: $null case (should not happen with new code, but kept for safety)
        return "Server=$ServerName | Status=NO_UPDATE | CheckTime=$CheckTime"
    }
}

function Find-LastUpdateOperation {
    <#
    .SYNOPSIS
        Locates the last (most recent) update operation block in log content

    .DESCRIPTION
        Searches backward from the end of the log file to find the most recent
        update operation. Handles logs that may contain multiple update operations
        by returning only the last one.

    .PARAMETER UpdateLogContent
        Full content of the update log file as a string

    .OUTPUTS
        Hashtable with the following keys:
        - Found: $true if the start marker was found (also for an incomplete operation), $false otherwise
        - StartPosition: Index where operation begins (or $null if not found)
        - EndPosition: Index where operation ends (end of content if the operation is incomplete, $null if not found)
        - Content: The operation block content (or empty string if not found)

    .NOTES
        Search strategy:
        1. Search backward from end for: 'Початок роботи, операція "Оновлення"'
        2. Search forward from it for: 'Завершення роботи, операція "Оновлення"'
        3. Extract content between markers
        4. If there is no completion marker, return everything after the start marker,
           so an older success is not reported
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$UpdateLogContent
    )

    $startMarker = 'Початок роботи, операція "Оновлення"'
    $endMarker = 'Завершення роботи, операція "Оновлення"'

    # Find the LAST start marker
    $lastStartPosition = $UpdateLogContent.LastIndexOf($startMarker)

    if ($lastStartPosition -eq -1) {
        # No operation found
        return @{
            Found        = $false
            StartPosition = $null
            EndPosition  = $null
            Content      = ""
        }
    }

    # Check if there's a completion marker AFTER the last start marker
    $contentAfterStart = $UpdateLogContent.Substring($lastStartPosition)
    $completionRelativePosition = $contentAfterStart.IndexOf($endMarker)

    if ($completionRelativePosition -eq -1) {
        # Incomplete operation: start without completion
        $operationContent = $contentAfterStart
        return @{
            Found        = $true
            StartPosition = $lastStartPosition
            EndPosition  = $UpdateLogContent.Length
            Content      = $operationContent
        }
    }

    # Complete operation: both markers present
    $completionPosition = $lastStartPosition + $completionRelativePosition
    $operationEnd = $completionPosition + $endMarker.Length
    $operationContent = $UpdateLogContent.Substring($lastStartPosition, $operationEnd - $lastStartPosition)

    return @{
        Found        = $true
        StartPosition = $lastStartPosition
        EndPosition  = $operationEnd
        Content      = $operationContent
    }
}

function Test-UpdateMarker {
    <#
    .SYNOPSIS
        Validates presence of version confirmation (V) and completion (C) markers

    .DESCRIPTION
        Tests whether both required markers are present in the operation block:
        - Marker V: Version confirmation ("Версія програми - {VERSION}")
        - Marker C: Update completion ("Завершення роботи, операція \"Оновлення\"")

    .PARAMETER OperationContent
        Content of the update operation block (from Find-LastUpdateOperation)

    .PARAMETER TargetVersion
        Last part of the expected version (e.g., "187")

    .OUTPUTS
        Hashtable with the following keys:
        - VersionConfirm: $true if version marker present, $false otherwise
        - CompletionMarker: $true if completion marker present, $false otherwise

    .NOTES
        This function ONLY validates marker presence. Determination of success/failure
        (orchestration logic) is the responsibility of the caller.

        Version matching uses word boundary (\b) to ensure exact matches.
        For example, version "187" will NOT match "1870" or "2187".
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$OperationContent,

        [Parameter(Mandatory = $true)]
        [string]$TargetVersion
    )

    # Test for version marker with flexible whitespace and word boundary
    # Pattern: "Версія" + flexible spaces + "програми" + optional spaces + "-" + optional spaces + version + word boundary
    $versionPattern = "Версія\s+програми\s*-\s*$([regex]::Escape($TargetVersion))\b"
    $hasVersionConfirm = $OperationContent -match $versionPattern

    # Test for completion marker
    $completionPattern = 'Завершення роботи, операція "Оновлення"'
    $hasCompletionMarker = $OperationContent -match [regex]::Escape($completionPattern)

    return @{
        VersionConfirm    = $hasVersionConfirm
        CompletionMarker  = $hasCompletionMarker
    }
}

function Test-UpdateState {
    <#
    .SYNOPSIS
        Tests update state by analyzing markers in the log file

    .DESCRIPTION
        Analyzes the full update log to determine if the update succeeded or failed.
        Uses the two-marker system:
        - Marker V: Version confirmation (Версія програми - {VERSION})
        - Marker C: Update completion (Завершення роботи, операція "Оновлення")

        Success requires BOTH markers to be present.

    .PARAMETER UpdateLogContent
        Full content of the update log file

    .PARAMETER TargetVersion
        Expected version number from the update operation

    .OUTPUTS
        Hashtable with the following keys:
        - Status: "Success" or "Failed"
        - VersionConfirm: $true if version marker present
        - CompletionMarker: $true if completion marker present
        - OperationFound: $true if operation block was located
        - Message: Human-readable reason (success or failure reason)

    .NOTES
        Classification logic:
        1. Locate the last update operation in the log
        2. If no operation found → Status = "Failed"
        3. Check for V and C markers in operation
        4. If (V = true AND C = true) → Status = "Success"
        5. Otherwise → Status = "Failed"

        This function handles multiple operations correctly by evaluating
        only the LAST operation (most recent).
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$UpdateLogContent,

        [Parameter(Mandatory = $true)]
        [string]$TargetVersion
    )

    # Step 1: Find the last update operation
    $operationResult = Find-LastUpdateOperation -UpdateLogContent $UpdateLogContent

    # Step 2: Test markers
    # If operation block not found, still check for version marker in full log content
    # This provides more granular feedback when completion marker is missing
    if (-not $operationResult.Found) {
        # Check for version marker in the full log content
        $versionPattern = "Версія\s+програми\s*-\s*$([regex]::Escape($TargetVersion))\b"
        $hasVersionConfirm = $UpdateLogContent -match $versionPattern

        # Completion marker is definitely false (operation block not found)
        $hasCompletionMarker = $false

        # Determine more specific failure message
        $message = if ($hasVersionConfirm) {
            "Missing completion marker (operation incomplete)"
        } else {
            "No update operation found in log"
        }

        return @{
            Status            = "Failed"
            VersionConfirm    = $hasVersionConfirm
            CompletionMarker  = $hasCompletionMarker
            OperationFound    = $false
            Message           = $message
        }
    }

    # Operation block found - test markers within it
    $markerResult = Test-UpdateMarker -OperationContent $operationResult.Content `
                                      -TargetVersion $TargetVersion

    # Step 3: Determine success based on both markers
    $bothMarkersPresent = $markerResult.VersionConfirm -and $markerResult.CompletionMarker
    $status = $bothMarkersPresent ? "Success" : "Failed"

    # Build appropriate message
    $message = if ($bothMarkersPresent) {
        "Update completed successfully with both required markers"
    } else {
        "Missing required markers: " + (@(
            $markerResult.VersionConfirm ? $null : "Version confirmation"
            $markerResult.CompletionMarker ? $null : "Completion marker"
        ) | Where-Object { $_ } | Join-String -Separator " and ")
    }

    return @{
        Status            = $status
        VersionConfirm    = $markerResult.VersionConfirm
        CompletionMarker  = $markerResult.CompletionMarker
        OperationFound    = $operationResult.Found
        Message           = $message
    }
}

function Find-UpdateLogFile {
    <#
    .SYNOPSIS
        Discovers the correct update log file for a given date, supporting both old and new formats

    .DESCRIPTION
        M.E.Doc update logs changed from single-phase to multi-phase format around 17.02.2026.
        Old format: update_YYYY-MM-DD.log (single file with all phases)
        New format: update=PID_YYYY-MM-DD.log (separate file per phase)

        Discovery logic:
        1. Try update_YYYY-MM-DD.log (old format) - if it contains the "Оновлення" operation
           (not just "Розпакування"), return it as "classic" format
        2. If old file is missing OR only has extraction phase: search for update=*_YYYY-MM-DD.log
           and check newest files first (deterministic ordering by LastWriteTime, then Name)
        3. Among new-format matches, find the one containing 'Початок роботи, операція "Оновлення"'
           (exact match - not "Оновлення update.exe")
        4. Return structured discovery result:
           - Found: suitable file discovered
           - NotFound: no suitable file found
           - ReadError: at least one candidate file could not be read, and no suitable file was found

    .PARAMETER MedocLogsPath
        Directory containing M.E.Doc log files

    .PARAMETER UpdateLogDate
        Date string in YYYY-MM-DD format

    .PARAMETER Encoding
        System.Text.Encoding object for reading log files

    .OUTPUTS
        Hashtable with status-aware discovery result:
        - @{ Status = "Found"; Path = [string]; Format = "classic" | "new" }
        - @{ Status = "NotFound" }
        - @{ Status = "ReadError"; ErrorMessage = [string]; Path = [string] }
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$MedocLogsPath,

        [Parameter(Mandatory = $true)]
        [string]$UpdateLogDate,

        [Parameter(Mandatory = $true)]
        [System.Text.Encoding]$Encoding
    )

    # Regex pattern to match the Upgrade phase "Оновлення" operation specifically,
    # excluding the self-update phase "Оновлення update.exe".
    # Uses negative lookahead to reject "Оновлення update.exe" while accepting "Оновлення".
    $upgradeOperationPattern = 'операція "Оновлення(?! update\.exe)"'

    # Track last read failure for diagnostics when no suitable file is found
    $hadReadError = $false
    $lastReadErrorMessage = $null
    $lastReadErrorPath = $null

    # Step 1: Try classic format (update_YYYY-MM-DD.log)
    $classicPath = Join-Path $MedocLogsPath "update_$UpdateLogDate.log"
    if (Test-Path $classicPath) {
        try {
            $content = Get-Content $classicPath -Encoding $Encoding -Raw -ErrorAction Stop
            # Check if this file contains the actual Upgrade operation (not just Розпакування)
            if ($content -match $upgradeOperationPattern) {
                return @{ Status = "Found"; Path = $classicPath; Format = "classic" }
            }
        } catch {
            # Keep searching: a readable new-format file may still exist
            $hadReadError = $true
            $lastReadErrorPath = $classicPath
            $lastReadErrorMessage = $_.Exception.Message
        }
    }

    # Step 2: Search for new format files (update=PID_YYYY-MM-DD.log)
    # Sort deterministically to ensure repeatable file selection when multiple matches exist
    $newFormatFiles = @(Get-ChildItem -Path $MedocLogsPath -Filter "update=*_$UpdateLogDate.log" -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime, Name -Descending)

    # Step 3: Find the file containing the Upgrade phase operation
    foreach ($file in $newFormatFiles) {
        try {
            $content = Get-Content $file.FullName -Encoding $Encoding -Raw -ErrorAction Stop
            if ($content -match $upgradeOperationPattern) {
                return @{ Status = "Found"; Path = $file.FullName; Format = "new" }
            }
        } catch {
            $hadReadError = $true
            $lastReadErrorPath = $file.FullName
            $lastReadErrorMessage = $_.Exception.Message
            continue
        }
    }

    if ($hadReadError) {
        return @{
            Status = "ReadError"
            ErrorMessage = $lastReadErrorMessage
            Path = $lastReadErrorPath
        }
    }

    return @{ Status = "NotFound" }
}

function Test-UpdateOperationSuccess {
    <#
    .SYNOPSIS
        Detects M.E.Doc update in the Planner logs and validates success via update log file
        (supports both update_YYYY-MM-DD.log and update=PID_YYYY-MM-DD.log formats)

    .PARAMETER MedocLogsPath
        Directory containing the Planner logs (Planner.log or Planner=PID_YYYY-MM-DD.log) and update log files
        (update_YYYY-MM-DD.log or update=PID_YYYY-MM-DD.log)

    .PARAMETER SinceTime
        Optional: Only search for updates at or after this timestamp (for checkpoint filtering)

    .PARAMETER EncodingCodePage
        Log file encoding code page (default: $defaultCodePage)

    .OUTPUTS
        Always returns a hashtable with these keys:
        - Status: "Success", "Failed", "NoUpdate", or "Error"
        - ErrorId: Event ID from [MedocEventId] enum
        NoUpdate and Error add only:
        - Message: What happened
        Success and Failed add:
        - Success: $true if validation passed
        - FromVersion: Starting version (e.g., "11.02.183")
        - ToVersion: Target version (e.g., "11.02.184")
        - TargetVersion: Last part of ToVersion (e.g., "184"), used to match the version marker
        - UpdateTime: Timestamp when update was detected in the Planner logs
        - UpdateStartTime: When update process started (from update log)
        - UpdateEndTime: When update process completed (from update log)
        - UpdateDuration: Duration in seconds
        - UpdateLogPath: Path to classic or new-format update log
        - MarkerVersionConfirm: $true if "Версія програми - {VERSION}" found
        - MarkerCompletionMarker: $true if completion marker found
        - OperationFound: $true if operation block boundaries were identified
        - Reason: Human-readable reason for status (e.g., which markers are missing)

    .NOTES
        Strategy: Dual-log validation
        1. Detect the latest update trigger in the Planner logs: "Завантаження оновлення ezvit.X.X.X-X.X.X.upd"
        2. Extract target version from update filename
        3. Find and parse update log (FAILURE if missing, ERROR if unreadable)
        4. Verify both required markers:
           - Version confirmation: Версія програми - {TARGET_VERSION}
           - Completion marker: Завершення роботи, операція "Оновлення"
        5. Return SUCCESS only if both markers present, otherwise FAILURE
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$MedocLogsPath,

        [Parameter(Mandatory = $false)]
        $SinceTime,

        [Parameter(Mandatory = $false)]
        [int]$EncodingCodePage = $defaultCodePage
    )

    $Encoding = [System.Text.Encoding]::GetEncoding($EncodingCodePage)

    # Collect Planner logs. M.E.Doc wrote a single Planner.log until about 03.04.2026. Since then each
    # process writes its own Planner=PID_YYYY-MM-DD.log. The old file can stay on disk after the switch,
    # so read both formats and let the newest trigger win.
    $classicPlannerLogPath = Join-Path $MedocLogsPath 'Planner.log'
    $plannerLogPaths = @(
        if (Test-Path $classicPlannerLogPath) { $classicPlannerLogPath }

        Get-ChildItem -Path $MedocLogsPath -Filter 'Planner=*.log' -File -ErrorAction SilentlyContinue |
            Where-Object Name -Match '^Planner=\d+_\d{4}-\d{2}-\d{2}\.log$' |
            ForEach-Object FullName
    )

    if ($plannerLogPaths.Count -eq 0) {
        $errorMsg = "Planner log not found in $MedocLogsPath (expected Planner.log or Planner=PID_YYYY-MM-DD.log)"
        Write-Error $errorMsg
        return @{
            Status  = "Error"
            ErrorId = [MedocEventId]::PlannerLogMissing
            Message = $errorMsg
        }
    }

    # Build encoding troubleshooting message (reused in multiple error handlers)
    $encodingTroubleshoot = "Troubleshooting: Verify EncodingCodePage matches M.E.Doc log file encoding. Common supported values: $($validCodePages -join ', ')."

    # Phase 1: Find the LATEST update trigger across all Planner logs
    # Planner.log uses a 4-digit year, Planner=PID files use a 2-digit year
    $plannerTimestampFormats = [string[]]@('dd.MM.yyyy H:mm:ss', 'dd.MM.yy H:mm:ss')
    $updateTime = $null
    $targetVersionNum = $null
    $fromVersion = $null
    $toVersion = $null

    # Do not skip files by the date in their name: a file stays open past midnight and also holds
    # lines from the next day
    foreach ($plannerLogPath in $plannerLogPaths) {
        try {
            # @() is required: Get-Content returns a plain string for a one-line file, and indexing
            # it would yield characters instead of lines
            $lines = @(Get-Content $plannerLogPath -Encoding $Encoding -ErrorAction Stop)
        } catch {
            $errorMsg = "Error reading $plannerLogPath with encoding $EncodingCodePage : $_`n"
            $errorMsg += "$encodingTroubleshoot "
            $errorMsg += "Ensure the Planner log file is accessible and not locked by another process."
            Write-Error $errorMsg
            return @{
                Status  = "Error"
                ErrorId = [MedocEventId]::EncodingError
                Message = $errorMsg
            }
        }

        # Search from the end so the first trigger found is the most recent one in this file
        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            # Planner.log:     23.10.2025 5:00:00 EventText
            # Planner=PID log: 23.10.25 05:00:00.123 0000000F WARNING Planner EventText
            # Regex captures: [1]=Date, [2]=Time, [3]=Event (with thread, level and source in the new format)
            if ($lines[$i] -notmatch '^(\d{2}\.\d{2}\.(?:\d{4}|\d{2}))\s+(\d{1,2}:\d{2}:\d{2})(?:\.\d+)?\s+(.+)$') {
                continue
            }
            $logEvent = $matches[3]
            try {
                $timestamp = [DateTime]::ParseExact(
                    "$($matches[1]) $($matches[2])",
                    $plannerTimestampFormats,
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [System.Globalization.DateTimeStyles]::None)
            } catch {
                continue
            }

            # Break only when records are strictly older than checkpoint
            # Records with timestamp equal to checkpoint are still processed (may contain new updates)
            if ($SinceTime -and $timestamp -lt $SinceTime) {
                break
            }

            if ($logEvent -match 'Завантаження оновлення.*ezvit\.[\d\.]+-[\d\.]+\.upd') {
                if (-not $updateTime -or $timestamp -gt $updateTime) {
                    $updateTime = $timestamp
                    $fromVersion = $null
                    $toVersion = $null
                    $targetVersionNum = $null

                    # Extract version: ezvit.11.02.185-11.02.186.upd → 185 and 186
                    if ($logEvent -match 'ezvit\.(\d+\.\d+\.\d+)-(\d+\.\d+\.(\d+))\.upd') {
                        $fromVersion = $matches[1]         # 11.02.185
                        $toVersion = $matches[2]           # 11.02.186
                        $targetVersionNum = $matches[3]    # 186 (last part only, used for marker validation)
                    }
                }
                break
            }
        }
    }

    # If no update operation found
    if (-not $updateTime) {
        return @{
            Status  = "NoUpdate"
            ErrorId = [MedocEventId]::NoUpdate
            Message = "No update operation found in logs"
        }
    }

    # Phase 2: Locate update log file (supports both old and new formats)
    $updateLogDate = $updateTime.ToString('yyyy-MM-dd')
    $logFileResult = Find-UpdateLogFile -MedocLogsPath $MedocLogsPath -UpdateLogDate $updateLogDate -Encoding $Encoding

    if ($logFileResult.Status -eq "ReadError") {
        $failedPath = if ($logFileResult.Path) { $logFileResult.Path } else { Join-Path $MedocLogsPath "update_$updateLogDate.log" }
        $errorDetails = if ($logFileResult.ErrorMessage) { $logFileResult.ErrorMessage } else { "Unknown read error during update log discovery" }
        $errorMsg = "Error reading update log during discovery for date $updateLogDate at $failedPath with encoding $EncodingCodePage : $errorDetails`n"
        $errorMsg += "$encodingTroubleshoot "
        $errorMsg += "Ensure update log file is accessible and not locked by another process."
        Write-Error $errorMsg
        return @{
            Status  = "Error"
            ErrorId = [MedocEventId]::EncodingError
            Message = $errorMsg
        }
    } elseif ($logFileResult.Status -eq "NotFound") {
        # No suitable update log found in either format = FAILURE
        $updateLogPath = Join-Path $MedocLogsPath "update_$updateLogDate.log"
        return @{
            Status               = "Failed"
            ErrorId              = [MedocEventId]::UpdateLogMissing
            Success              = $false
            FromVersion          = $fromVersion
            ToVersion            = $toVersion
            TargetVersion        = $targetVersionNum
            UpdateTime           = $updateTime
            UpdateStartTime      = $null
            UpdateEndTime        = $null
            UpdateDuration       = $null
            UpdateLogPath        = $updateLogPath
            MarkerVersionConfirm   = $false
            MarkerCompletionMarker = $false
            OperationFound         = $false
            Reason                 = "Update log file not found (validation skipped because update log is missing)"
        }
    } elseif ($logFileResult.Status -ne "Found") {
        $errorMsg = "Unexpected update log discovery status: $($logFileResult.Status)"
        Write-Error $errorMsg
        return @{
            Status  = "Error"
            ErrorId = [MedocEventId]::GeneralError
            Message = $errorMsg
        }
    }

    $updateLogPath = $logFileResult.Path

    # Phase 3: Parse update log and check for both markers
    # Update logs use a 2-digit year (DD.MM.YY)
    # Example: 23.10.25 10:30:15.100 00000001 INFO    Message

    # Read update log with encoding error handling
    try {
        $updateLogLines = @(Get-Content $updateLogPath -Encoding $Encoding -ErrorAction Stop)
    } catch {
        $errorMsg = "Error reading update log $updateLogPath with encoding $EncodingCodePage : $_`n"
        $errorMsg += "$encodingTroubleshoot "
        $errorMsg += "Ensure update log file is accessible and not locked by another process."
        Write-Error $errorMsg
        return @{
            Status  = "Error"
            ErrorId = [MedocEventId]::EncodingError
            Message = $errorMsg
        }
    }

    # Convert to string for searching (handles both single line and array)
    $updateLogContent = $updateLogLines -join "`n"

    # Extract update log timestamps (start and end)
    # Format: DD.MM.YY HH:MM:SS.MMM XXXXXXXX LEVEL message
    # - Date: 2-digit year (23.10.25)
    # - Time: HH:MM:SS with optional milliseconds (.MMM) - ignored in parsing
    # - Log ID: XXXXXXXX (8 hex digits, e.g., 00000001)
    # - Level: INFO/WARNING/ERROR (ignored in parsing)
    # - Message: Event description
    $updateStartTime = $null
    $updateEndTime = $null

    # Find first and last timestamps in the update log
    # Searches for first and last lines matching the 2-digit year format
    if ($updateLogLines.Count -gt 0) {
        for ($i = 0; $i -lt $updateLogLines.Count; $i++) {
            $line = $updateLogLines[$i]
            # Match timestamp: DD.MM.YY HH:MM:SS (2-digit year, not 4-digit)
            # Milliseconds (.MMM) are not captured
            # Log ID and LEVEL are ignored - only timestamp matters for duration calculation
            if ($line -match '^(\d{2}\.\d{2}\.\d{2})\s+(\d{1,2}:\d{2}:\d{2})') {
                try {
                    $dateStr = $matches[1]      # DD.MM.YY
                    $timeStr = $matches[2]      # HH:MM:SS
                    $timestampStr = "$dateStr $timeStr"
                    $timestamp = [DateTime]::ParseExact($timestampStr, 'dd.MM.yy H:mm:ss', $null)

                    # Set first timestamp as start time
                    if (-not $updateStartTime) {
                        $updateStartTime = $timestamp
                    }
                    # Keep updating end time to get the last one
                    $updateEndTime = $timestamp
                } catch {
                    continue
                }
            }
        }
    }

    # Calculate update duration in seconds if both times are available
    $updateDuration = $null
    if ($updateStartTime -and $updateEndTime) {
        $updateDuration = [int]($updateEndTime - $updateStartTime).TotalSeconds
    }

    # Test update state using marker-based validation
    # Returns: Status (Success/Failed), VersionConfirm, CompletionMarker, OperationFound, Message
    $classificationResult = Test-UpdateState -UpdateLogContent $updateLogContent `
                                             -TargetVersion $targetVersionNum

    # Determine final status and ErrorId
    $status = $classificationResult.Status
    $errorId = if ($status -eq "Success") {
        [MedocEventId]::Success
    } else {
        # All failures now map to UpdateValidationFailed (marker-based classification)
        [MedocEventId]::UpdateValidationFailed
    }

    return @{
        Status               = $status
        ErrorId              = $errorId
        Success              = ($status -eq "Success")
        FromVersion          = $fromVersion
        ToVersion            = $toVersion
        TargetVersion        = $targetVersionNum
        UpdateTime           = $updateTime
        UpdateStartTime      = $updateStartTime
        UpdateEndTime        = $updateEndTime
        UpdateDuration       = $updateDuration
        UpdateLogPath        = $updateLogPath
        MarkerVersionConfirm = $classificationResult.VersionConfirm
        MarkerCompletionMarker = $classificationResult.CompletionMarker
        OperationFound       = $classificationResult.OperationFound
        Reason               = $classificationResult.Message
    }
}

function Invoke-EventLogSourceExists {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseSingularNouns',
        '',
        Justification = '"Exists" is a verb here, not a plural noun.'
    )]
    param([string]$EventLogSource)
    [System.Diagnostics.EventLog]::SourceExists($EventLogSource)
}

function Invoke-CreateEventLogSource {
    param(
        [string]$EventLogSource,
        [string]$EventLogName
    )
    [System.Diagnostics.EventLog]::CreateEventSource($EventLogSource, $EventLogName)
}

function New-EventLogHandle {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSUseShouldProcessForStateChangingFunctions',
        '',
        Justification = 'Only creates an object in memory.'
    )]
    param([string]$EventLogName)
    [System.Diagnostics.EventLog]::new($EventLogName)
}

function Write-EventLogEntry {
    <#
    .SYNOPSIS
        Writes an entry to Windows Event Log

    .PARAMETER Message
        Message to log

    .PARAMETER EventType
        Type of event: Information, Warning, or Error

    .PARAMETER EventId
        Numeric event ID for filtering

    .PARAMETER EventLogSource
        Event Log source name

    .PARAMETER EventLogName
        Event Log name (usually "Application")
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [Parameter(Mandatory = $false)]
        [ValidateSet("Information", "Warning", "Error")]
        [string]$EventType = "Information",

        [Parameter(Mandatory = $false)]
        [int]$EventId = 1000,

        [Parameter(Mandatory = $false)]
        [string]$EventLogSource = "M.E.Doc Update Check",

        [Parameter(Mandatory = $false)]
        [string]$EventLogName = "Application"
    )

    try {
        # PowerShell 7+ doesn't have Write-EventLog/New-EventLog cmdlets
        # Use .NET directly to write to Event Log (works on all Windows/PowerShell versions)

        # Check if source exists, create if needed
        if (-not (Invoke-EventLogSourceExists -EventLogSource $EventLogSource)) {
            try {
                Invoke-CreateEventLogSource -EventLogSource $EventLogSource -EventLogName $EventLogName
            } catch {
                # May fail if running without admin privileges or Event Log is unavailable
                # When creation fails, we cannot write to Event Log - warn and exit gracefully
                Write-Warning "Could not create Event Log source: $_"
                return
            }
        }

        # Write to Event Log using .NET
        $eventLog = New-EventLogHandle -EventLogName $EventLogName
        $eventLog.Source = $EventLogSource

        # Convert EventType string to EventLogEntryType enum
        $entryType = [System.Diagnostics.EventLogEntryType]::$EventType

        $eventLog.WriteEntry($Message, $entryType, $EventId)
        $eventLog.Dispose()
    } catch {
        # Fallback: if we can't write to Event Log
        Write-Warning "Could not write to Event Log: $_"
    }
}

function Send-TelegramMessage {
    <#
    .SYNOPSIS
        Sends a Telegram message and retries temporary failures

    .DESCRIPTION
        Retries when Telegram cannot be reached, is overloaded (HTTP 429) or has a server error (HTTP 5xx).
        Other answers, such as a wrong token or chat ID, are not retried because a retry cannot help.

    .PARAMETER BotToken
        Telegram bot token

    .PARAMETER ChatId
        Telegram chat/channel ID

    .PARAMETER Text
        Message text

    .PARAMETER RetryDelaySeconds
        Pauses between attempts. The number of attempts is one more than the number of pauses.

    .OUTPUTS
        Hashtable with the following keys:
        - Sent: $true if Telegram accepted the message
        - EventId: Event ID from [MedocEventId] enum if not sent, otherwise $null
        - ErrorMessage: What went wrong if not sent, otherwise $null
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$BotToken,

        [Parameter(Mandatory = $true)]
        [string]$ChatId,

        [Parameter(Mandatory = $true)]
        [string]$Text,

        [int[]]$RetryDelaySeconds = @(10, 30, 60)
    )

    $uri = "https://api.telegram.org/bot$BotToken/sendMessage"
    $maxAttempts = $RetryDelaySeconds.Count + 1

    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        try {
            $response = Invoke-RestMethod -Uri $uri -Method Post -TimeoutSec 30 -ErrorAction Stop -Body @{
                chat_id = $ChatId
                text    = $Text
            }
        } catch {
            # Status code is 0 when there was no answer at all (network failure or timeout)
            $statusCode = [int]$_.Exception.Response.StatusCode
            $isTemporary = ($statusCode -eq 0) -or ($statusCode -eq 429) -or ($statusCode -ge 500)

            if ($isTemporary -and $attempt -lt $maxAttempts) {
                $delay = $RetryDelaySeconds[$attempt - 1]
                Write-Warning "Telegram attempt $attempt of $maxAttempts failed, next one in $delay seconds: $_"
                Start-Sleep -Seconds $delay
                continue
            }

            return @{
                Sent         = $false
                EventId      = [MedocEventId]::TelegramSendError
                ErrorMessage = "Failed to send Telegram message (attempts: $attempt): $_"
            }
        }

        if (-not $response.ok) {
            return @{
                Sent         = $false
                EventId      = [MedocEventId]::TelegramAPIError
                ErrorMessage = "Telegram API error: $($response.description)"
            }
        }

        return @{ Sent = $true; EventId = $null; ErrorMessage = $null }
    }
}

function Invoke-MedocUpdateCheck {
    <#
    .SYNOPSIS
        Main function to check M.E.Doc update status and send notification

    .DESCRIPTION
        Checks the logs, sends the result to Telegram, then saves the checkpoint and writes the
        result to the Event Log. The checkpoint is saved only after Telegram accepted the message,
        so an update is not lost when Telegram cannot be reached.

    .PARAMETER Config
        Hashtable with configuration (required keys):
        - ServerName: Display name for this server
        - MedocLogsPath: Path to M.E.Doc logs directory (containing Planner logs and update log files:
          update_YYYY-MM-DD.log or update=PID_YYYY-MM-DD.log)
        - BotToken: Telegram bot token
        - ChatId: Telegram chat/channel ID

        Optional keys:
        - LastRunFile: Path to checkpoint file (if not provided, uses $env:ProgramData/MedocUpdateCheck/checkpoints/)
        - EncodingCodePage: Log file encoding code page (default: $defaultCodePage)
        - EventLogSource: Event Log source name (default: "M.E.Doc Update Check")

    .OUTPUTS
        [pscustomobject] with properties:
        - Outcome: 'Success' | 'NoUpdate' | 'UpdateFailed' | 'Error'
          * Success: Update confirmed with both markers
          * NoUpdate: No update detected in logs since last run
          * UpdateFailed: Update detected but validation failed (missing markers, version mismatch, or no update log)
          * Error: Configuration, I/O, or notification transport error
        - EventId: [int] from MedocEventId enum (for Event Log tracing)
        - NotificationSent: [bool] - whether notification reached Telegram
        - UpdateResult: [hashtable] from Test-UpdateOperationSuccess (when test was executed) or $null if config validation failed before test

    .EXAMPLE
        $result = Invoke-MedocUpdateCheck -Config $config
        if ($result.Outcome -eq 'Success') {
            Write-Host "Update successful, notification sent"
        }
    #>
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config
    )

    try {
        # Helper: Build standardized outcome object
        function New-OutcomeObject {
            [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
                'PSUseShouldProcessForStateChangingFunctions',
                '',
                Justification = 'Only creates an object in memory.'
            )]
            param($Outcome, $EventId, [bool]$NotificationSent, $UpdateResult)

            [pscustomobject]@{
                Outcome          = $Outcome
                EventId          = [int]$EventId
                NotificationSent = $NotificationSent
                UpdateResult     = $UpdateResult
            }
        }
        # Set first: every Event Log entry below uses it, config errors included
        if (-not $Config.EventLogSource) { $Config.EventLogSource = "M.E.Doc Update Check" }

        # Validate required config keys
        $requiredKeys = @("ServerName", "MedocLogsPath", "BotToken", "ChatId")
    foreach ($key in $requiredKeys) {
        if (-not $Config.ContainsKey($key)) {
            Write-EventLogEntry -Message "Missing required config key: $key" -EventType Error -EventId ([MedocEventId]::ConfigMissingKey) -EventLogSource $Config.EventLogSource
            Write-Error "Missing required config key: $key"
            return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::ConfigMissingKey) -NotificationSent:$false -UpdateResult $null)
        }
    }

    # Validate required config values (non-empty, valid format)
    # ServerName validation: non-empty string and valid format
    $serverNameResult = Test-ServerName -ServerName $Config.ServerName
    if (-not $serverNameResult.Valid) {
        $errorMsg = "Config error: $($serverNameResult.ErrorMessage)"
        Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::ConfigInvalidValue) -EventLogSource $Config.EventLogSource
        Write-Error $errorMsg
        return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::ConfigInvalidValue) -NotificationSent:$false -UpdateResult $null)
    }

    # MedocLogsPath validation: directory exists
    $logsPathResult = Test-MedocLogsPath -MedocLogsPath $Config.MedocLogsPath
    if (-not $logsPathResult.Valid) {
        $errorMsg = "Config error: $($logsPathResult.ErrorMessage)"
        Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::ConfigInvalidValue) -EventLogSource $Config.EventLogSource
        Write-Error $errorMsg
        return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::ConfigInvalidValue) -NotificationSent:$false -UpdateResult $null)
    }

    # BotToken validation: must be non-empty and match Telegram format
    $botTokenResult = Test-BotToken -BotToken $Config.BotToken
    if (-not $botTokenResult.Valid) {
        $errorMsg = "Config error: $($botTokenResult.ErrorMessage)"
        Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::ConfigInvalidValue) -EventLogSource $Config.EventLogSource
        Write-Error $errorMsg
        return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::ConfigInvalidValue) -NotificationSent:$false -UpdateResult $null)
    }

    # ChatId validation: must be numeric (negative or positive)
    $chatIdResult = Test-ChatId -ChatId $Config.ChatId
    if (-not $chatIdResult.Valid) {
        $errorMsg = "Config error: $($chatIdResult.ErrorMessage)"
        Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::ConfigInvalidValue) -EventLogSource $Config.EventLogSource
        Write-Error $errorMsg
        return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::ConfigInvalidValue) -NotificationSent:$false -UpdateResult $null)
    }

    # Set defaults for optional config
    if (-not $Config.ContainsKey("EncodingCodePage")) { $Config.EncodingCodePage = $defaultCodePage }

    # EncodingCodePage validation: must be valid Windows codepage (with fallback to default)
    $encodingResult = Test-EncodingCodePage -EncodingCodePage $Config.EncodingCodePage -UseDefault
    if ($encodingResult.IsWarning) {
        Write-EventLogEntry -Message $encodingResult.ErrorMessage -EventType Warning -EventId ([MedocEventId]::ConfigInvalidValue) -EventLogSource $Config.EventLogSource
        Write-Warning $encodingResult.ErrorMessage
        $Config.EncodingCodePage = $encodingResult.DefaultValue
    } elseif (-not $encodingResult.Valid) {
        $errorMsg = "Config error: $($encodingResult.ErrorMessage)"
        Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::ConfigInvalidValue) -EventLogSource $Config.EventLogSource
        Write-Error $errorMsg
        return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::ConfigInvalidValue) -NotificationSent:$false -UpdateResult $null)
    }

    # Checkpoint file handling - support both explicit path and automatic system-wide location
    if (-not $Config.ContainsKey("LastRunFile")) {
        # Use system-wide ProgramData directory (best practice for system services)
        # On non-Windows systems, fallback to XDG_DATA_HOME or HOME/.local/share
        if ($env:ProgramData) {
            $baseDir = $env:ProgramData
        } elseif ($IsLinux -or $IsMacOS) {
            # Prefer user-writable XDG data directory path
            $baseDir = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { "$env:HOME/.local/share" }
        } else {
            # Fallback for unknown systems
            $baseDir = $env:HOME
        }
        $checkpointDir = Join-Path -Path (Join-Path -Path $baseDir -ChildPath "MedocUpdateCheck") -ChildPath "checkpoints"

        # Create directory if it doesn't exist
        if (-not (Test-Path $checkpointDir)) {
            try {
                # Use -ErrorAction Stop to convert non-terminating errors to exceptions (catch them in the catch block)
                New-Item -ItemType Directory -Path $checkpointDir -Force -ErrorAction Stop | Out-Null
            } catch {
                # Cannot create checkpoint directory = cannot persist state = blocking error
                $errorMsg = "Failed to create checkpoint directory: $_"
                Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::CheckpointDirCreationFailed) -EventLogSource $Config.EventLogSource
                Write-Error $errorMsg
                return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::CheckpointDirCreationFailed) -NotificationSent:$false -UpdateResult $null)
            }
        }

        # Generate checkpoint filename from server name
        $checkpointFileName = "last_run_$($Config.ServerName -replace '[^\w\-]', '_').txt"
        $Config.LastRunFile = Join-Path $checkpointDir $checkpointFileName
    } else {
        # If explicit LastRunFile is provided, ensure directory exists
        $checkpointDir = Split-Path -Parent $Config.LastRunFile
        if (-not (Test-Path $checkpointDir)) {
            try {
                # Use -ErrorAction Stop to convert non-terminating errors to exceptions (catch them in the catch block)
                New-Item -ItemType Directory -Path $checkpointDir -Force -ErrorAction Stop | Out-Null
            } catch {
                # Cannot create checkpoint directory = cannot persist state = blocking error
                $errorMsg = "Failed to create checkpoint directory: $_"
                Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::CheckpointDirCreationFailed) -EventLogSource $Config.EventLogSource
                Write-Error $errorMsg
                return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::CheckpointDirCreationFailed) -NotificationSent:$false -UpdateResult $null)
            }
        }
    }

    $currentTimestamp = Get-Date -Format "dd.MM.yyyy HH:mm:ss"

    # Verify M.E.Doc logs directory exists
    if (-not (Test-Path $Config.MedocLogsPath)) {
        $errorMsg = "M.E.Doc logs directory not found: $($Config.MedocLogsPath)"
        Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::LogsDirectoryMissing) -EventLogSource $Config.EventLogSource
        Write-Error $errorMsg
        return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::LogsDirectoryMissing) -NotificationSent:$false -UpdateResult $null)
    }

    # Get last run time from checkpoint file for filtering logs
    $lastRunTime = $null
    if (Test-Path $Config.LastRunFile) {
        $lastRunTimestamp = Get-Content $Config.LastRunFile
        try {
            $lastRunTime = [DateTime]::ParseExact($lastRunTimestamp, 'dd.MM.yyyy HH:mm:ss', $null)
        } catch {
            $lastRunTime = $null
        }
    }

    # Analyze update operation result
    # Use the M.E.Doc logs directory from config (already a directory, not a file path)
    $updateResult = Test-UpdateOperationSuccess -MedocLogsPath $Config.MedocLogsPath `
        -SinceTime $lastRunTime `
        -EncodingCodePage $Config.EncodingCodePage

    # Determine Event ID and messages based on update result
    $telegramMessage = $null
    $eventLogMessage = $null
    $eventId = $null

    # Handle errors from Test-UpdateOperationSuccess
    if ($updateResult.Status -eq "Error") {
        # Planner log missing or other file system error. Test-UpdateOperationSuccess only returns it, so log it here
        $errorMsg = $updateResult.Message
        Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([int]$updateResult.ErrorId) -EventLogSource $Config.EventLogSource
        Write-Error $errorMsg
        return (New-OutcomeObject -Outcome 'Error' -EventId ([int]$updateResult.ErrorId) -NotificationSent:$false -UpdateResult $updateResult)
    }

    # Format messages using new formatting functions
    $telegramMessage = Format-UpdateTelegramMessage -UpdateResult $updateResult -ServerName $Config.ServerName -CheckTime $currentTimestamp
    $eventLogMessage = Format-UpdateEventLogMessage -UpdateResult $updateResult -ServerName $Config.ServerName -CheckTime $currentTimestamp

    # Use Event ID from updateResult
    $eventId = [int]$updateResult.ErrorId

    # Send first, save the checkpoint after. If sending fails, the checkpoint stays unchanged
    # and the next run reports the same update again.
    $sendResult = Send-TelegramMessage -BotToken $Config.BotToken -ChatId $Config.ChatId -Text $telegramMessage
    if (-not $sendResult.Sent) {
        Write-EventLogEntry -Message $sendResult.ErrorMessage -EventType Error -EventId $sendResult.EventId -EventLogSource $Config.EventLogSource
        Write-Error $sendResult.ErrorMessage
        return (New-OutcomeObject -Outcome 'Error' -EventId $sendResult.EventId -NotificationSent:$false -UpdateResult $updateResult)
    }

    # Save the checkpoint right after sending, so nothing in between can cause a duplicate message
    $checkpointError = $null
    try {
        $currentTimestamp | Set-Content $Config.LastRunFile -ErrorAction Stop
    } catch {
        $checkpointError = "Failed to update checkpoint file (the Telegram message was sent, the next run may repeat it): $_"
    }

    # Log the result with appropriate level: success/no-update = Information, all failures = Error
    $logLevel = switch ($eventId) {
        ([int][MedocEventId]::Success) { "Information" }          # Success - both markers confirmed
        ([int][MedocEventId]::NoUpdate) { "Information" }         # No update - normal condition, not an error
        ([int][MedocEventId]::UpdateValidationFailed) { "Error" } # Marker validation failed
        default { "Error" }                                       # Other event IDs (all are errors)
    }
    Write-EventLogEntry -Message $eventLogMessage `
        -EventType $logLevel -EventId $eventId `
        -EventLogSource $Config.EventLogSource

    if ($checkpointError) {
        Write-EventLogEntry -Message $checkpointError -EventType Error -EventId ([MedocEventId]::CheckpointWriteError) -EventLogSource $Config.EventLogSource
        Write-Error $checkpointError
        return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::CheckpointWriteError) -NotificationSent:$true -UpdateResult $updateResult)
    }

    # Determine final outcome mapping for success / no-update / validation failure
    $finalOutcome = switch ($updateResult.Status) {
        'Success'   { 'Success' }
        'NoUpdate'  { 'NoUpdate' }
        'Failed'    { 'UpdateFailed' }
        default     { 'Error' }
    }

    # Map outcome to a final EventId to ensure correctness
    $finalEventId = switch ($finalOutcome) {
        'Success'      { [int][MedocEventId]::Success }
        'NoUpdate'     { [int][MedocEventId]::NoUpdate }
        'UpdateFailed' { [int]$updateResult.ErrorId }
        default        { [int][MedocEventId]::GeneralError }
    }

    return (New-OutcomeObject -Outcome $finalOutcome -EventId $finalEventId -NotificationSent:$true -UpdateResult $updateResult)
    } catch {
        # Catch-all for any unexpected exceptions in Invoke-MedocUpdateCheck
        $errorMsg = "Unexpected error during update check: $_"
        try {
            Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::GeneralError) -EventLogSource $Config.EventLogSource
        } catch {
            # If Event Log fails, still report the error
            Write-Error $errorMsg
        }
        Write-Error $errorMsg
        return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::GeneralError) -NotificationSent:$false -UpdateResult $null)
    }
}

# Maps an outcome string to process exit code for schedulers/ops tools
function Get-ExitCodeForOutcome {
    <#
    .SYNOPSIS
        Maps update check outcome to process exit code for Task Scheduler and monitoring.

    .DESCRIPTION
        Converts high-level outcomes returned by Invoke-MedocUpdateCheck into integer
        exit codes suitable for schedulers and monitoring systems. This mapping is
        stable and may be relied upon by external tooling.

        Exit codes allow operators to configure alerts in Task Scheduler:
        - Exit code 0 (success/no-update) - routine completion, no action needed
        - Exit code 1 (error) - operational/configuration problem, requires investigation
        - Exit code 2 (validation failure) - update detected but failed verification, critical

    .PARAMETER Outcome
        One of: 'Success', 'NoUpdate', 'UpdateFailed', 'Error'.

    .OUTPUTS
        [int] Exit code:
        - 0: Success or NoUpdate (routine operation)
        - 1: Error (configuration, I/O, Telegram transport issues)
        - 2: UpdateFailed (update validation failed - missing markers, version mismatch, or no update log)

    .EXAMPLE
        $result = Invoke-MedocUpdateCheck -Config $config
        $exitCode = Get-ExitCodeForOutcome -Outcome $result.Outcome
        exit $exitCode

    .NOTES
        Keep this mapping stable once published; external tooling may rely on it.
        Operators should alert on exit codes 1 and 2 in Task Scheduler.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Success','NoUpdate','UpdateFailed','Error')]
        [string]$Outcome
    )

    switch ($Outcome) {
        'Success'     { 0 }
        'NoUpdate'    { 0 }
        'UpdateFailed'{ 2 }
        default       { 1 }
    }
}

# Export public functions
# NOTE: Helper functions (Find-LastUpdateOperation, Test-UpdateMarker, Test-UpdateState)
# are exported to enable direct testing with 'using module' instead of InModuleScope.
# InModuleScope has known issues on Windows CI (parameter binding errors).
# These functions are not intended for external use outside this project.
Export-ModuleMember -Function @(
    "Get-VersionInfo",
    "Format-UpdateTelegramMessage",
    "Format-UpdateEventLogMessage",
    "Find-UpdateLogFile",
    "Find-LastUpdateOperation",
    "Test-UpdateMarker",
    "Test-UpdateState",
    "Test-UpdateOperationSuccess",
    "Write-EventLogEntry",
    "Invoke-MedocUpdateCheck",
    "Get-ExitCodeForOutcome"
)
