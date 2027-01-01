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
    PlannerLogUnrecognized = 1205           # ❌ Planner logs do not show a recent M.E.Doc update check, or show an unknown one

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

# Statuses that say what happened to the update. Anything else means the check itself did not work
$conclusiveStatuses = @("Success", "Failed", "NoUpdate")

function Get-CheckErrorReason {
    <#
    .SYNOPSIS
        Returns the reason why a check gave no usable result

    .PARAMETER UpdateResult
        Result object from Test-UpdateOperationSuccess, or $null
    #>
    param($UpdateResult)

    if (-not $UpdateResult) { return "The check returned no result" }
    if ($UpdateResult.Message) { return $UpdateResult.Message }
    return "The check returned an unknown status: '$($UpdateResult.Status)'"
}

function Format-UpdateTelegramMessage {
    <#
    .SYNOPSIS
        Format update result into human-readable Telegram message with emoji

    .PARAMETER UpdateResult
        Result object from Test-UpdateOperationSuccess with Status/ErrorId/Success properties.
        An error, an unknown status or $null gives a "check not reliable" message, never "no update"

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

    if ($UpdateResult -and $UpdateResult.Status -in $conclusiveStatuses) {
        # The result is known, but some log records are missing or not understood
        $warningStr = if ($UpdateResult.Warning) { "`n⚠️ $($UpdateResult.Warning)" } else { "" }

        # Check explicit Status field for NoUpdate case (Status='NoUpdate', ErrorId=1001)
        if ($UpdateResult.Status -eq "NoUpdate") {
            # NO UPDATE case: Informational message
            return "ℹ️ NO UPDATE | $ServerName$warningStr`nChecked: $CheckTime"
        }

        # The logs do not name the old version of an update that was started by hand
        $versionStr = $UpdateResult.FromVersion ? "$($UpdateResult.FromVersion) → $($UpdateResult.ToVersion)" : $UpdateResult.ToVersion

        if ($UpdateResult.Success) {
            # SUCCESS case: Clean message (no flags shown)
            $durationStr = ""
            if ($UpdateResult.UpdateDuration) {
                $minutes = [int][math]::Floor($UpdateResult.UpdateDuration / 60)
                $seconds = $UpdateResult.UpdateDuration % 60
                $durationStr = "`nDuration: $minutes min $seconds sec"
            }

            $startTimeStr = if ($UpdateResult.UpdateStartTime) { $UpdateResult.UpdateStartTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            $endTimeStr = if ($UpdateResult.UpdateEndTime) { $UpdateResult.UpdateEndTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }

            return "✅ UPDATE OK | $ServerName`nVersion: $versionStr`nStarted: $startTimeStr`nCompleted: $endTimeStr$durationStr$warningStr`nChecked: $CheckTime"
        } else {
            # FAILURE case: Generic failure message without marker details
            $startTimeStr = if ($UpdateResult.UpdateStartTime) { $UpdateResult.UpdateStartTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            $failedTimeStr = if ($UpdateResult.UpdateEndTime) { $UpdateResult.UpdateEndTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }

            return "❌ UPDATE FAILED | $ServerName`nVersion: $versionStr`nStarted: $startTimeStr`nFailed at: $failedTimeStr`nReason: $($UpdateResult.Reason)$warningStr`nChecked: $CheckTime"
        }
    } else {
        return "⚠️ CHECK NOT RELIABLE | $ServerName`nReason: $(Get-CheckErrorReason -UpdateResult $UpdateResult)`nChecked: $CheckTime"
    }
}

function Format-UpdateEventLogMessage {
    <#
    .SYNOPSIS
        Format update result into structured Event Log message (key=value format)

    .PARAMETER UpdateResult
        Result object from Test-UpdateOperationSuccess with Status/ErrorId/Success properties.
        An error, an unknown status or $null gives a "check not reliable" message, never "no update"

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

    if ($UpdateResult -and $UpdateResult.Status -in $conclusiveStatuses) {
        # The result is known, but some log records are missing or not understood
        $warningStr = if ($UpdateResult.Warning) { " | Warning=$($UpdateResult.Warning)" } else { "" }

        # Check explicit Status field for NoUpdate case (Status='NoUpdate', ErrorId=1001)
        if ($UpdateResult.Status -eq "NoUpdate") {
            # NO UPDATE case: Minimal informational status
            return "Server=$ServerName | Status=NO_UPDATE$warningStr | CheckTime=$CheckTime"
        } elseif ($UpdateResult.Success) {
            # SUCCESS case: Full details, no flag details
            $startTimeStr = if ($UpdateResult.UpdateStartTime) { $UpdateResult.UpdateStartTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            $endTimeStr = if ($UpdateResult.UpdateEndTime) { $UpdateResult.UpdateEndTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            return "Server=$ServerName | Status=UPDATE_OK | FromVersion=$($UpdateResult.FromVersion ?? 'N/A') | ToVersion=$($UpdateResult.ToVersion) | UpdateStarted=$startTimeStr | UpdateCompleted=$endTimeStr | Duration=$($UpdateResult.UpdateDuration)$warningStr | CheckTime=$CheckTime"
        } else {
            # FAILURE case: Include marker details for automated alerting, include reason
            $startTime = if ($UpdateResult.UpdateStartTime) { $UpdateResult.UpdateStartTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "N/A" }
            $markerDetails = "MarkerV=$($UpdateResult.MarkerVersionConfirm) | MarkerC=$($UpdateResult.MarkerCompletionMarker) | OpFound=$($UpdateResult.OperationFound)"

            return "Server=$ServerName | Status=UPDATE_FAILED | FromVersion=$($UpdateResult.FromVersion ?? 'N/A') | ToVersion=$($UpdateResult.ToVersion) | UpdateStarted=$startTime | $markerDetails | Reason=$($UpdateResult.Reason)$warningStr | CheckTime=$CheckTime"
        }
    } else {
        return "Server=$ServerName | Status=CHECK_NOT_RELIABLE | Reason=$(Get-CheckErrorReason -UpdateResult $UpdateResult) | CheckTime=$CheckTime"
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

function Get-NewestUpdateOperation {
    <#
    .SYNOPSIS
        Finds the newest update in the update logs, whoever started it

    .DESCRIPTION
        The Planner logs only name updates started by the nightly M.E.Doc check. The update logs also hold
        updates started by hand, and show when an update finished after it was reported as failed.

    .PARAMETER MedocLogsPath
        Directory containing the update logs (update_YYYY-MM-DD.log or update=PID_YYYY-MM-DD.log)

    .PARAMETER Since
        Ignore updates whose last record is older. An unfinished update with a last record at exactly this
        time was already reported and is ignored too

    .PARAMETER CheckTime
        Ignore updates whose last record is newer (wrong server clock)

    .PARAMETER ConfirmedOnly
        Ignore updates that did not finish or did not confirm a version

    .PARAMETER Encoding
        System.Text.Encoding object for reading log files

    .OUTPUTS
        Hashtable with the following keys:
        - Operation: $null, or the newest update with Path, Content, Start, End (time of its last record), IsFinished,
          Version (last part, e.g. "187", or $null if the log does not confirm one) and Build (the same as a number)
        - ReadErrorPath, ReadErrorMessage: a log that was written since $Since and could not be read, otherwise $null
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$MedocLogsPath,

        [Parameter(Mandatory = $true)]
        [datetime]$Since,

        [Parameter(Mandatory = $true)]
        [datetime]$CheckTime,

        [Parameter(Mandatory = $true)]
        [System.Text.Encoding]$Encoding,

        [switch]$ConfirmedOnly
    )

    $newest = $null
    $readErrorPath = $null
    $readErrorMessage = $null

    # The date in the name is the start date, so an update can end on the next day
    $files = Get-ChildItem -Path $MedocLogsPath -Filter 'update*.log' -File -ErrorAction SilentlyContinue |
        ForEach-Object {
            $fileDate = [datetime]::MinValue
            if ($_.Name -match '^update(?:=\d+)?_(\d{4}-\d{2}-\d{2})\.log$' -and
                [datetime]::TryParseExact($matches[1], 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture,
                    [System.Globalization.DateTimeStyles]::None, [ref]$fileDate) -and
                $fileDate -ge $Since.Date.AddDays(-1)) {
                [pscustomobject]@{ Path = $_.FullName; Date = $fileDate; Written = $_.LastWriteTime -gt $_.CreationTime ? $_.LastWriteTime : $_.CreationTime }
            }
        } | Sort-Object Date, Path -Descending

    foreach ($file in $files) {
        # Files are sorted from new to old: the rest cannot hold a newer update
        if ($newest -and $file.Date -lt $newest.End.Date.AddDays(-1)) { break }

        try {
            $content = Get-Content -LiteralPath $file.Path -Encoding $Encoding -Raw -ErrorAction Stop
        } catch {
            # An older log was already named by the check that could not read it
            if ($file.Written -ge $Since) {
                $readErrorPath = $file.Path
                $readErrorMessage = $_.Exception.Message
            }
            continue
        }
        if (-not $content) { continue }

        # Newest update first. The next round looks at the text before this one
        while ($content) {
            $found = Find-LastUpdateOperation -UpdateLogContent $content
            if (-not $found.Found) { break }

            # Go back to the beginning of the first line, which holds its time. A [char] is compared exactly,
            # a string search depends on the system culture
            $blockStart = $content.LastIndexOf([char]"`n", $found.StartPosition) + 1
            $block = $content.Substring($blockStart, $found.EndPosition - $blockStart)
            $content = $content.Substring(0, $blockStart)

            $times = @(
                foreach ($match in [regex]::Matches($block, '(?m)^(\d{2}\.\d{2}\.\d{2})\s+(\d{1,2}:\d{2}:\d{2})')) {
                    $time = [datetime]::MinValue
                    if ([datetime]::TryParseExact("$($match.Groups[1].Value) $($match.Groups[2].Value)", 'dd.MM.yy H:mm:ss',
                            [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$time)) {
                        $time
                    }
                }
            )
            if ($times.Count -eq 0 -or $times[-1] -gt $CheckTime) { continue }
            if ($times[-1] -lt $Since -or ($newest -and $times[-1] -le $newest.End)) { break }

            $isFinished = $block.Contains('Завершення роботи, операція "Оновлення"')
            if (-not $isFinished -and $times[-1] -eq $Since) { break }

            $versions = [regex]::Matches($block, 'Версія\s+програми\s*-\s*(\d+)\b')
            $version = $versions.Count -gt 0 ? $versions[-1].Groups[1].Value : $null
            if ($ConfirmedOnly -and -not ($isFinished -and $version)) { continue }

            $newest = [pscustomobject]@{
                Path       = $file.Path
                Content    = $block
                Start      = $times[0]
                End        = $times[-1]
                IsFinished = $isFinished
                Version    = $version
                Build      = $version ? $version -as [int] : $null
            }
            break
        }
    }

    return @{
        Operation        = $newest
        ReadErrorPath    = $readErrorPath
        ReadErrorMessage = $readErrorMessage
    }
}

# Planner logs since about 03.04.2026: Planner=PID_YYYY-MM-DD.log
$plannerPidLogPattern = '^Planner=\d+_\d{4}-\d{2}-\d{2}\.log$'

function Get-UnknownPlannerLogHint {
    <#
    .SYNOPSIS
        Names files that look like Planner logs but have an unknown name, to help find a changed log name

    .PARAMETER MedocLogsPath
        Directory containing the M.E.Doc logs

    .PARAMETER Since
        Only name files created or changed since this time

    .OUTPUTS
        Text to add to an error message, or an empty string if there are no such files
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$MedocLogsPath,

        [Parameter(Mandatory = $true)]
        [datetime]$Since
    )

    # Windows can update LastWriteTime late while M.E.Doc keeps the file open, so check CreationTime too
    $names = @(
        Get-ChildItem -Path $MedocLogsPath -Filter '*Planner*' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'Planner.log' -and $_.Name -notmatch $plannerPidLogPattern } |
            Where-Object { $_.LastWriteTime -ge $Since -or $_.CreationTime -ge $Since } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 3 -ExpandProperty Name
    )

    if ($names.Count -eq 0) { return "" }
    return " New files with an unknown name: $($names -join ', ')."
}

function Test-UpdateOperationSuccess {
    <#
    .SYNOPSIS
        Finds the newest M.E.Doc update in the Planner logs and the update logs, and validates its success
        (supports both update_YYYY-MM-DD.log and update=PID_YYYY-MM-DD.log formats)

    .PARAMETER MedocLogsPath
        Directory containing the Planner logs (Planner.log or Planner=PID_YYYY-MM-DD.log) and update log files
        (update_YYYY-MM-DD.log or update=PID_YYYY-MM-DD.log)

    .PARAMETER SinceTime
        Optional: Only search for updates at or after this timestamp (for checkpoint filtering)

    .PARAMETER EncodingCodePage
        Log file encoding code page (default: $defaultCodePage)

    .PARAMETER MaxUpdateCheckAgeHours
        How old the newest M.E.Doc update check result may be (default: $defaultMaxUpdateCheckAgeHours)

    .PARAMETER CheckTime
        Time to compare the logs with (default: now)

    .OUTPUTS
        Always returns a hashtable with these keys:
        - Status: "Success", "Failed", "NoUpdate", or "Error"
        - ErrorId: Event ID from [MedocEventId] enum
        NoUpdate and Error add:
        - Message: What happened
        NoUpdate, Success and Failed add:
        - CheckpointTime: SinceTime for the next check. Everything before it was understood or is named in Warning
        - Warning: Why an update may be missing (a period without records or with unknown ones), otherwise $null
        Success and Failed add:
        - Success: $true if validation passed
        - FromVersion: Starting version (e.g., "11.02.183"), or $null for an update started by hand
        - ToVersion: Target version (e.g., "11.02.184"). For an update started by hand only the last part
          (e.g., "184"), or "unknown"
        - TargetVersion: Last part of ToVersion (e.g., "184"), used to match the version marker
        - UpdateTime: When the Planner logs name this version, or UpdateStartTime if they do not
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
        3. Find and parse the newest update log (FAILURE if missing, ERROR if unreadable)
        4. Verify both required markers:
           - Version confirmation: Версія програми - {TARGET_VERSION}
           - Completion marker: Завершення роботи, операція "Оновлення"
        5. Return SUCCESS only if both markers present, otherwise FAILURE

        The Planner logs only name updates started by the nightly M.E.Doc check. If the update logs have a newer
        update, that one is validated instead: it was started by hand, or repeated after a failure.

        M.E.Doc checks for updates every night and logs the result: a downloaded package, or
        "Нові оновлення відсутні". NoUpdate needs such a fresh result. Without it the check returns ERROR,
        because a new log name, format, encoding or text looks the same as a quiet night.

        CheckpointTime follows the check results and the reported update in the logs, not the time of the run.
        It stops at an unknown update record after them. A period without results longer than 1.5 x MaxUpdateCheckAgeHours is named in
        Warning, so save CheckpointTime only after Warning was delivered.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$MedocLogsPath,

        [Parameter(Mandatory = $false)]
        $SinceTime,

        [Parameter(Mandatory = $false)]
        [int]$EncodingCodePage = $defaultCodePage,

        [Parameter(Mandatory = $false)]
        [int]$MaxUpdateCheckAgeHours = $defaultMaxUpdateCheckAgeHours,

        [Parameter(Mandatory = $false)]
        [datetime]$CheckTime = (Get-Date)
    )

    $Encoding = [System.Text.Encoding]::GetEncoding($EncodingCodePage)

    # Collect Planner logs. M.E.Doc wrote a single Planner.log until about 03.04.2026. Since then each
    # process writes its own Planner=PID_YYYY-MM-DD.log. The old file can stay on disk after the switch,
    # so read both formats and let the newest trigger win.
    $classicPlannerLogPath = Join-Path $MedocLogsPath 'Planner.log'
    $plannerLogPaths = @(
        if (Test-Path $classicPlannerLogPath) { $classicPlannerLogPath }

        Get-ChildItem -Path $MedocLogsPath -Filter 'Planner=*.log' -File -ErrorAction SilentlyContinue |
            Where-Object Name -Match $plannerPidLogPattern |
            ForEach-Object FullName
    )

    $oldestValidCheck = $CheckTime.AddHours(-$MaxUpdateCheckAgeHours)

    if ($plannerLogPaths.Count -eq 0) {
        $errorMsg = "Planner log not found in $MedocLogsPath (expected Planner.log or Planner=PID_YYYY-MM-DD.log)."
        $errorMsg += Get-UnknownPlannerLogHint -MedocLogsPath $MedocLogsPath -Since $oldestValidCheck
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
    $triggerPattern = 'Завантаження оновлення.*ezvit\.(?<from>\d+\.\d+\.\d+)-(?<to>\d+\.\d+\.(?<target>\d+))\.upd'

    # Do not skip files by the date in their name: a file stays open past midnight and also holds
    # lines from the next day
    $records = [System.Collections.Generic.List[object]]::new()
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

        for ($i = 0; $i -lt $lines.Count; $i++) {
            $line = $lines[$i]

            # Only lines about an update package (.upd) or "no new updates" matter
            if ($line -notmatch '\.upd\b|Нові оновлення відсутні') { continue }

            # Planner.log:     23.10.2025 5:00:00 EventText
            # Planner=PID log: 23.10.25 05:00:00.123 0000000F WARNING Planner EventText
            # Regex captures: [1]=Date, [2]=Time, [3]=Event (with thread, level and source in the new format)
            $logEvent = $line.Trim()
            $timestamp = [datetime]::MinValue
            $isTimeKnown = $false
            if ($line -match '^(\d{2}\.\d{2}\.(?:\d{4}|\d{2}))\s+(\d{1,2}:\d{2}:\d{2})(?:\.\d+)?\s+(.+)$') {
                $logEvent = $matches[3]
                $isTimeKnown = [DateTime]::TryParseExact(
                    "$($matches[1]) $($matches[2])",
                    $plannerTimestampFormats,
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [System.Globalization.DateTimeStyles]::None,
                    [ref]$timestamp)
            }
            if (-not $isTimeKnown) {
                # An update line must not get lost: use the time of the line before it, or of the file, and
                # treat it as unknown below
                if ($line -notmatch '\.upd\b') { continue }
                $timestamp = (Get-Item -LiteralPath $plannerLogPath).LastWriteTime
                for ($j = $i - 1; $j -ge 0; $j--) {
                    $lineTime = [datetime]::MinValue
                    if ($lines[$j] -match '^(\d{2}\.\d{2}\.(?:\d{4}|\d{2}))\s+(\d{1,2}:\d{2}:\d{2})' -and
                        [DateTime]::TryParseExact("$($matches[1]) $($matches[2])", $plannerTimestampFormats,
                            [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$lineTime)) {
                        $timestamp = $lineTime.AddSeconds(1)    # After that line, which may be the last one checked
                        break
                    }
                }
            }

            # Skip times in the future: M.E.Doc cannot have written them, so the date was not read correctly
            if ($timestamp -gt $CheckTime) { continue }

            $records.Add([pscustomobject]@{
                Time      = $timestamp
                Event     = $logEvent
                File      = Split-Path $plannerLogPath -Leaf
                IsPackage = $logEvent -match '\.upd\b'
                IsTrigger = $isTimeKnown -and $logEvent -match $triggerPattern
                ToVersion = if ($logEvent -match '-(\d+\.\d+\.\d+)\.upd\b') { $matches[1] -as [version] } else { $null }
            })
        }
    }

    # What M.E.Doc's own update checks found: an update trigger or "no new updates"
    $checkResults = @($records | Where-Object { $_.IsTrigger -or -not $_.IsPackage } | Sort-Object Time -Stable)
    $lastUpdateCheckTime = if ($checkResults.Count -gt 0) { $checkResults[-1].Time } else { $null }

    # Records with timestamp equal to SinceTime are still processed (may contain new updates)
    $trigger = $checkResults | Where-Object { $_.IsTrigger -and (-not $SinceTime -or $_.Time -ge $SinceTime) } | Select-Object -Last 1

    # Another line about the newest known package or an older one (cleanup, for example) is not a new update
    $newestVersion = $checkResults | Where-Object IsTrigger | Sort-Object ToVersion | Select-Object -Last 1 -ExpandProperty ToVersion
    $unknownRecords = @($records |
        Where-Object { $_.IsPackage -and -not $_.IsTrigger -and (-not $SinceTime -or $_.Time -ge $SinceTime) } |
        Where-Object { -not $_.ToVersion -or -not $newestVersion -or $_.ToVersion -gt $newestVersion } |
        Sort-Object Time -Stable)

    # Is there a reason to believe that an update is missing in the records above?
    $problem = $null
    if ($unknownRecords.Count -gt 0) {
        $shownEvent = $unknownRecords[0].Event
        if ($shownEvent.Length -gt 200) { $shownEvent = $shownEvent.Substring(0, 200) + "..." }
        $problem = "Unknown update record in $($unknownRecords[0].File): $shownEvent"
        if ($unknownRecords.Count -gt 1) { $problem += " (and $($unknownRecords.Count - 1) more)" }
    } elseif (-not $lastUpdateCheckTime -or $lastUpdateCheckTime -lt $oldestValidCheck) {
        $lastCheckText = if ($lastUpdateCheckTime) { $lastUpdateCheckTime.ToString('dd.MM.yyyy HH:mm:ss') } else { "none" }
        $problem = "No M.E.Doc update check result in the Planner logs for the last $MaxUpdateCheckAgeHours hours (last one: $lastCheckText). "
        $problem += "M.E.Doc did not finish its update check, or its logs changed."
        $problem += Get-UnknownPlannerLogHint -MedocLogsPath $MedocLogsPath -Since $oldestValidCheck
    }

    # The newest update in the update logs. It can be newer than the trigger: started by hand, or finished
    # after the last check. Without a checkpoint, do not look further back than the Planner logs do
    $operation = $null
    $operationSearch = $null
    $operationsSince = $SinceTime ?? ($checkResults.Count -gt 0 ? $checkResults[0].Time : $null)
    if ($operationsSince) {
        $operationSearch = Get-NewestUpdateOperation -MedocLogsPath $MedocLogsPath -Since $operationsSince -CheckTime $CheckTime -Encoding $Encoding
        $operation = $operationSearch.Operation
    }

    if (-not $trigger -and -not $operation) {
        if ($problem) {
            Write-Error $problem
            return @{
                Status  = "Error"
                ErrorId = [MedocEventId]::PlannerLogUnrecognized
                Message = $problem
            }
        }

        # The log that cannot be read may hold an update
        if ($operationSearch.ReadErrorPath) {
            $errorMsg = "Error reading update log $($operationSearch.ReadErrorPath) with encoding $EncodingCodePage : $($operationSearch.ReadErrorMessage)`n"
            $errorMsg += "$encodingTroubleshoot "
            $errorMsg += "Ensure update log file is accessible and not locked by another process."
            Write-Error $errorMsg
            return @{
                Status  = "Error"
                ErrorId = [MedocEventId]::EncodingError
                Message = $errorMsg
            }
        }
    }

    # Follow the check results up to the newest one, or up to the first unknown record. Nights without a
    # result in between are named in the message. The checkpoint is saved only after that message is
    # delivered. Gaps before the update do not matter: M.E.Doc installs updates in order
    $reportedUntil = @($trigger.Time; $operation.End) | Where-Object { $_ } | Sort-Object | Select-Object -Last 1
    $understoodUntil = $reportedUntil ?? $SinceTime ?? $lastUpdateCheckTime
    $gaps = [System.Collections.Generic.List[string]]::new()
    foreach ($checkResult in $checkResults) {
        if ($checkResult.Time -lt $understoodUntil) { continue }
        if ($unknownRecords | Where-Object { $_.Time -ge $understoodUntil -and $_.Time -le $checkResult.Time }) { break }
        # Half a period more than the limit: a check that only ran some hours later is not a missed night
        if (($checkResult.Time - $understoodUntil).TotalHours -gt 1.5 * $MaxUpdateCheckAgeHours) {
            $gaps.Add("$($understoodUntil.ToString('dd.MM.yyyy HH:mm')) and $($checkResult.Time.ToString('dd.MM.yyyy HH:mm'))")
        }
        $understoodUntil = $checkResult.Time
    }
    if ($gaps.Count -gt 0) {
        $gapText = "No M.E.Doc update check result between $($gaps -join ', between '). Check the M.E.Doc version by hand."
        $problem = if ($problem) { "$problem $gapText" } else { $gapText }
    }

    # One second is added because the next check includes records at exactly this time. Not for an unfinished
    # update: it can still finish within the same second
    $isStillOpen = $operation -and -not $operation.IsFinished -and $understoodUntil -eq $operation.End -and $trigger.Time -ne $operation.End
    $checkpointTime = if ($isStillOpen) {
        $understoodUntil
    } elseif ($reportedUntil -or $understoodUntil -ne $SinceTime) {
        $understoodUntil.AddSeconds(1)
    } else {
        $SinceTime
    }

    # If no update operation found
    if (-not $reportedUntil) {
        return @{
            Status         = "NoUpdate"
            ErrorId        = [MedocEventId]::NoUpdate
            Message        = "No update operation found in logs"
            CheckpointTime = $checkpointTime
            Warning        = $problem
        }
    }

    # Phase 2: Use the newest update in the update logs, whoever started it. Without one since the trigger,
    # locate the update log of the trigger, which may be missing or hold no readable times
    $isOperationUsed = $operation -and (-not $trigger -or $operation.End -gt $trigger.Time)
    $versionTrigger = $trigger
    $newVersion = $null
    $unreadableLogs = @($operationSearch.ReadErrorPath)
    if ($isOperationUsed) {
        $logFileResult = @{ Status = "Found"; Path = $operation.Path }

        # The version before this update. An update that does not raise it has failed
        $installedSearch = Get-NewestUpdateOperation -MedocLogsPath $MedocLogsPath -Since $operation.Start.AddYears(-1) `
            -CheckTime $operation.Start.AddSeconds(-1) -Encoding $Encoding -ConfirmedOnly
        $installed = $installedSearch.Operation
        $unreadableLogs += $installedSearch.ReadErrorPath
        if (-not $installed -or $operation.Build -gt $installed.Build) { $newVersion = $operation.Version }

        # As long as the version from the last trigger is not installed, the update must confirm it or a newer one
        $versionTrigger = $checkResults | Where-Object { $_.IsTrigger -and $_.Time -le $operation.End } | Select-Object -Last 1
        if ($versionTrigger) {
            $null = $versionTrigger.Event -match $triggerPattern
            $fromBuild = ([version]$matches['from']).Build
            $triggerBuild = $versionTrigger.ToVersion.Build
            # In a new series the old version has the higher number: 11.02.220 → 11.03.001
            $isReached = { param($Build) $Build -ge $triggerBuild -and ($fromBuild -lt $triggerBuild -or $Build -lt $fromBuild) }

            if ($installed -and $installed.End -ge $versionTrigger.Time -and (& $isReached $installed.Build)) {
                $versionTrigger = $null
            } elseif ($operation.Build -ne $triggerBuild -and (& $isReached $operation.Build)) {
                $versionTrigger = $null
                $newVersion = $operation.Version
            }
        }
    } else {
        $updateLogDate = $trigger.Time.ToString('yyyy-MM-dd')
        $logFileResult = Find-UpdateLogFile -MedocLogsPath $MedocLogsPath -UpdateLogDate $updateLogDate -Encoding $Encoding
    }

    $unreadableLogs = @($unreadableLogs | Where-Object { $_ } | Split-Path -Leaf | Sort-Object -Unique)
    if ($unreadableLogs.Count -gt 0) {
        $readErrorText = "Could not read $($unreadableLogs -join ', '), so this result may be wrong. Check the M.E.Doc version by hand."
        $problem = if ($problem) { "$problem $readErrorText" } else { $readErrorText }
    }

    if ($versionTrigger) {
        # Extract version: ezvit.11.02.185-11.02.186.upd → 185 and 186
        $null = $versionTrigger.Event -match $triggerPattern
        $fromVersion = $matches['from']           # 11.02.185
        $toVersion = $matches['to']               # 11.02.186
        $targetVersionNum = $matches['target']    # 186 (last part only, used for marker validation)
        $updateTime = $versionTrigger.Time
    } else {
        # Started by hand: the update log only holds the last part of the new version, if any
        $fromVersion = $null
        $toVersion = $newVersion ?? "unknown"
        $targetVersionNum = $toVersion
        $updateTime = $operation.Start
    }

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
            CheckpointTime         = $checkpointTime
            Warning                = $problem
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
    $updateStartTime = $null
    $updateEndTime = $null

    if ($isOperationUsed) {
        # Do not read the log again: M.E.Doc may have continued it, and the checkpoint belongs to this content
        $updateLogContent = $operation.Content
        $updateStartTime = $operation.Start
        $updateEndTime = $operation.End
    } else {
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
        CheckpointTime       = $checkpointTime
        Warning              = $problem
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
        so an update is not lost when Telegram cannot be reached. It holds the time up to which the
        logs were understood. A failed update that succeeds later is reported again as successful.

        If the check itself fails, it sends "CHECK NOT RELIABLE" and keeps the checkpoint, so the next
        run looks at the same period again. Only errors in the server name or the Telegram settings are
        not sent, because they are needed for the message.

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
        - MaxUpdateCheckAgeHours: How old the newest M.E.Doc update check result may be (default: $defaultMaxUpdateCheckAgeHours)
        - EventLogSource: Event Log source name (default: "M.E.Doc Update Check")

    .OUTPUTS
        [pscustomobject] with properties:
        - Outcome: 'Success' | 'NoUpdate' | 'UpdateFailed' | 'Error'
          * Success: Update confirmed with both markers
          * NoUpdate: M.E.Doc checked for updates and found none, and none was started by hand since last run
          * UpdateFailed: Update detected but validation failed (missing markers, version mismatch, or no update log)
          * Error: Configuration, I/O, or notification transport error, or logs that are too old or not understood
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

    # Used by the catch block: whether Telegram settings are valid, and whether a message was already sent
    $canNotify = $false
    $notificationSent = $false
    $currentTime = Get-Date
    $currentTimestamp = $currentTime.ToString("dd.MM.yyyy HH:mm:ss")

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

        # Helper: Report a check that gave no usable result to the Event Log and Telegram
        function Send-CheckError {
            param($EventId, [string]$Message, $UpdateResult)

            $errorResult = @{ Status = "Error"; ErrorId = $EventId; Message = $Message }
            $eventLogMessage = Format-UpdateEventLogMessage -UpdateResult $errorResult -ServerName $Config.ServerName -CheckTime $currentTimestamp
            Write-EventLogEntry -Message $eventLogMessage -EventType Error -EventId ([int]$EventId) -EventLogSource $Config.EventLogSource

            $telegramMessage = Format-UpdateTelegramMessage -UpdateResult $errorResult -ServerName $Config.ServerName -CheckTime $currentTimestamp
            $sendResult = Send-TelegramMessage -BotToken $Config.BotToken -ChatId $Config.ChatId -Text $telegramMessage
            # With -ErrorAction Stop, Write-Error below jumps to the catch block, which must not send again
            Set-Variable -Name notificationSent -Value $sendResult.Sent -Scope 1
            if (-not $sendResult.Sent) {
                Write-EventLogEntry -Message $sendResult.ErrorMessage -EventType Error -EventId $sendResult.EventId -EventLogSource $Config.EventLogSource
                Write-Error $sendResult.ErrorMessage
            }

            Write-Error $Message
            return (New-OutcomeObject -Outcome 'Error' -EventId $EventId -NotificationSent:$sendResult.Sent -UpdateResult $UpdateResult)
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

    # Everything needed for a Telegram message is valid, so errors below are sent too
    $canNotify = $true

    # MedocLogsPath validation: directory exists
    $logsPathResult = Test-MedocLogsPath -MedocLogsPath $Config.MedocLogsPath
    if (-not $logsPathResult.Valid) {
        return (Send-CheckError -EventId ([MedocEventId]::ConfigInvalidValue) -Message "Config error: $($logsPathResult.ErrorMessage)")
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
        return (Send-CheckError -EventId ([MedocEventId]::ConfigInvalidValue) -Message "Config error: $($encodingResult.ErrorMessage)")
    }

    # MaxUpdateCheckAgeHours validation: whole number of hours (with fallback to default)
    if (-not $Config.ContainsKey("MaxUpdateCheckAgeHours")) { $Config.MaxUpdateCheckAgeHours = $defaultMaxUpdateCheckAgeHours }
    $maxAgeResult = Test-MaxUpdateCheckAge -MaxUpdateCheckAgeHours $Config.MaxUpdateCheckAgeHours
    if ($maxAgeResult.IsWarning) {
        Write-EventLogEntry -Message $maxAgeResult.ErrorMessage -EventType Warning -EventId ([MedocEventId]::ConfigInvalidValue) -EventLogSource $Config.EventLogSource
        Write-Warning $maxAgeResult.ErrorMessage
        $Config.MaxUpdateCheckAgeHours = $maxAgeResult.DefaultValue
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
                return (Send-CheckError -EventId ([MedocEventId]::CheckpointDirCreationFailed) -Message "Failed to create checkpoint directory: $_")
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
                return (Send-CheckError -EventId ([MedocEventId]::CheckpointDirCreationFailed) -Message "Failed to create checkpoint directory: $_")
            }
        }
    }

    # Verify M.E.Doc logs directory exists
    if (-not (Test-Path $Config.MedocLogsPath)) {
        return (Send-CheckError -EventId ([MedocEventId]::LogsDirectoryMissing) -Message "M.E.Doc logs directory not found: $($Config.MedocLogsPath)")
    }

    # Read the checkpoint: the logs were already checked up to this time
    $lastRunTime = $null
    if (Test-Path $Config.LastRunFile) {
        $lastRunTimestamp = Get-Content $Config.LastRunFile
        try {
            $lastRunTime = [DateTime]::ParseExact($lastRunTimestamp, 'dd.MM.yyyy HH:mm:ss', $null)
        } catch {
            $lastRunTime = $null
        }

        # A wrong server clock can leave a checkpoint in the future, which would hide every update until then
        if ($lastRunTime -gt $currentTime) {
            Write-Warning "Checkpoint $lastRunTimestamp is in the future and is ignored: $($Config.LastRunFile)"
            $lastRunTime = $null
        }
    }

    # Analyze update operation result
    # Use the M.E.Doc logs directory from config (already a directory, not a file path)
    $updateResult = Test-UpdateOperationSuccess -MedocLogsPath $Config.MedocLogsPath `
        -SinceTime $lastRunTime `
        -EncodingCodePage $Config.EncodingCodePage `
        -MaxUpdateCheckAgeHours $Config.MaxUpdateCheckAgeHours `
        -CheckTime $currentTime

    # Determine Event ID and messages based on update result
    $telegramMessage = $null
    $eventLogMessage = $null
    $eventId = $null

    # No usable result: send the reason and keep the checkpoint, so the next run checks this period again
    if (-not $updateResult -or $updateResult.Status -notin $conclusiveStatuses) {
        $errorEventId = if ($updateResult.ErrorId) { $updateResult.ErrorId } else { [MedocEventId]::GeneralError }
        return (Send-CheckError -EventId $errorEventId -Message (Get-CheckErrorReason -UpdateResult $updateResult) -UpdateResult $updateResult)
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

    $notificationSent = $true

    # Save the checkpoint right after sending, so nothing in between can cause a duplicate message.
    # It holds how far the logs were understood, not the time of this run, and never moves back.
    $checkpointError = $null
    if (-not $lastRunTime -or $updateResult.CheckpointTime -gt $lastRunTime) {
        try {
            $updateResult.CheckpointTime.ToString("dd.MM.yyyy HH:mm:ss") | Set-Content $Config.LastRunFile -ErrorAction Stop
        } catch {
            $checkpointError = "Failed to update checkpoint file (the Telegram message was sent, the next run may repeat it): $_"
        }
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
            # If the result was already sent, a second message would contradict it
            if ($canNotify -and -not $notificationSent) {
                return (Send-CheckError -EventId ([MedocEventId]::GeneralError) -Message $errorMsg)
            }
            Write-EventLogEntry -Message $errorMsg -EventType Error -EventId ([MedocEventId]::GeneralError) -EventLogSource $Config.EventLogSource
        } catch {
            # If reporting fails too, still return the error
            Write-Warning "Could not report the error: $_"
        }
        Write-Error $errorMsg
        return (New-OutcomeObject -Outcome 'Error' -EventId ([MedocEventId]::GeneralError) -NotificationSent:$notificationSent -UpdateResult $null)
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
        - 1: Error (configuration, I/O, Telegram transport issues, logs too old or not understood)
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
