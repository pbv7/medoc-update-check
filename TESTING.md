# Testing Guide for M.E.Doc Update Check

This document describes how to test the M.E.Doc Update Check project, including manual testing procedures and automated Pester tests.

## Platform Support & Testing Coverage

**Development & Comprehensive Testing:** macOS and Linux with cross-platform PowerShell 7

**Production Platform:** Windows (M.E.Doc servers)

**Testing Coverage:**

- ✅ **Comprehensive:** Core logic tested on macOS/Linux (log parsing, update detection, message formatting)
- ✅ **Comprehensive:** Telegram integration tested on macOS/Linux
- ⚠️ **Limited:** Windows-specific features (Event Log, Task Scheduler, CMS certificate handling, SYSTEM user context)
- ⚠️ **Limited:** Production validation only on developer's own Windows servers

**What This Means for Users:**

- Core functionality is well-tested and reliable on all platforms
- Windows-specific features work but have limited broad testing
- Before deploying to production, test thoroughly in your Windows environment

**For Contributors:**

When testing changes: run `./tests/Run-Tests.ps1` locally before pushing. CI runs the same tests on Windows.
For Windows-specific code changes, test on actual Windows Server before submission.

---

## Prerequisites

- PowerShell 7.0 or later
- Pester module (for automated tests): `Install-Module Pester -Force`
- Administrator privileges (for Event Log tests)

## Manual Testing

### 1. Module Loading Test

Verify that the module loads correctly without errors:

```powershell
cd C:\Script\MedocUpdateCheck

# Test module import
Import-Module ".\lib\MedocUpdateCheck.psm1" -Force
Get-Module MedocUpdateCheck

# Verify functions are available
Get-Command Test-UpdateOperationSuccess
Get-Command Write-EventLogEntry
Get-Command Invoke-MedocUpdateCheck
```

### 2. Configuration Loading Test

Test that configuration files load correctly:

```powershell
# Load configuration (use Config.template.ps1 or your custom config)
. ".\configs\Config.template.ps1"

# Verify config was loaded
$config

# Test with specific keys
$config.ServerName
$config.MedocLogsPath
$config.BotToken
$config.ChatId
```

### 3. Test-UpdateOperationSuccess Function

Test the update detection function with 2-marker validation
(Planner log + update log). The update log may use the classic
single-phase format (`update_YYYY-MM-DD.log`) or the newer multi-phase
format (`update=PID_YYYY-MM-DD.log`). The `Find-UpdateLogFile` function
handles discovery with fallback between formats.

**Note:** All results return status objects with `Status` field and `ErrorId` (MedocEventId enum value):

```powershell
# Test with successful update (both markers present)
$result = Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\success-both-markers"
$result.Status          # Should be "Success"
$result.ErrorId         # Should be [MedocEventId]::Success (1000)
$result.Success         # Should be $true
$result.TargetVersion   # Should show version number
$result.UpdateTime      # Should show update time

# Test with no updates. -CheckTime is needed because the test logs are old
$result = Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\failure-no-update-detected" -CheckTime "2025-10-26 08:00"
$result.Status          # Should be "NoUpdate" (returns status object, not $null)
$result.ErrorId         # Should be [MedocEventId]::NoUpdate (1001)

# Test with logs that are too old (the same test logs, compared with the current time)
$result = Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\failure-no-update-detected" -ErrorAction SilentlyContinue
$result.Status          # Should be "Error"
$result.ErrorId         # Should be [MedocEventId]::PlannerLogUnrecognized (1205)

# Test with missing version marker
$result = Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\failure-missing-version-marker"
$result.Status          # Should be "Failed"
$result.ErrorId         # Should be [MedocEventId]::UpdateValidationFailed (1302)
$result.MarkerVersionConfirm     # Should be $false
$result.MarkerCompletionMarker   # Should be $true

# Test with missing completion marker
$result = Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\failure-missing-completion-marker"
$result.Status          # Should be "Failed"
$result.ErrorId         # Should be [MedocEventId]::UpdateValidationFailed (1302)
$result.OperationFound           # Should be $true (the operation started but did not finish)
$result.MarkerCompletionMarker   # Should be $false
```

### 4. Checkpoint Filtering Test

Test that the function respects checkpoint times (avoids reprocessing):

```powershell
# Create a checkpoint time before the update
$checkpoint = [datetime]::ParseExact("23.10.2025 00:00:00", "dd.MM.yyyy HH:mm:ss", $null)

# Search with checkpoint - should find the update
$result = Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\success-both-markers" -SinceTime $checkpoint
$result.Success    # Should be $true

# Create checkpoint after the update time
$checkpoint2 = [datetime]::ParseExact("23.10.2025 12:00:00", "dd.MM.yyyy HH:mm:ss", $null)
$result2 = Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\success-both-markers" -SinceTime $checkpoint2 -CheckTime "2025-10-23 12:05"
$result2.Status    # Should be "NoUpdate" (no update after checkpoint)
```

### 5. Encoding Test

Test different log file encodings:

```powershell
# Windows-1251 (Cyrillic, default - required for M.E.Doc logs)
$result = Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\success-both-markers" -EncodingCodePage 1251
$result.Success    # Should be $true

# Wrong encoding (the test data is Windows-1251)
$result = Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\success-both-markers" -EncodingCodePage 65001
$result.Status     # "Error": the Cyrillic text is not recognized
$result.ErrorId    # Should be [MedocEventId]::PlannerLogUnrecognized (1205)
```

### 6. Run.ps1 Entry Point Test

Test the main entry point script:

```powershell
cd C:\Script\MedocUpdateCheck

# Run with your config using server's hostname
.\Run.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"
```

### 7. Event Log Test

Check that entries are written to Windows Event Log.

**Requirement:** PowerShell 7.0 or later (project requirement)

Use `Get-WinEvent` to query the Event Log:

```powershell
# View recent events from M.E.Doc Update Check source (PowerShell 7+)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
} -MaxEvents 10

# Filter by event level (Information = 4, Warning = 3, Error = 2)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    Level = 4  # Information (Success / NoUpdate)
} -MaxEvents 5

# Check for errors (Level 2 = Error)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    Level = 2
} -MaxEvents 20

# Check for success and no-update messages (Level 4 = Information)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    Level = 4
} -MaxEvents 10
```

**Event Log Message Format:**

The script writes messages to Event Log in key=value format for easy parsing:

**Success message (Event ID 1000):**

```text
Server=MY-MEDOC-SERVER | Status=UPDATE_OK | FromVersion=11.02.183 | ToVersion=11.02.184 | UpdateStarted=28.10.2025 05:15:23 | UpdateCompleted=28.10.2025 05:17:20 | Duration=117 | CheckTime=28.10.2025 12:33:45
```

**Failure message (Event ID 1302):**

```text
Server=MY-MEDOC-SERVER | Status=UPDATE_FAILED | FromVersion=11.02.183 | ToVersion=11.02.184 | UpdateStarted=28.10.2025 05:15:23 | MarkerV=False | MarkerC=True | OpFound=True | Reason=Missing required markers: Version confirmation | CheckTime=28.10.2025 12:33:45
```

**No update message (Event ID 1001):**

```text
Server=MY-MEDOC-SERVER | Status=NO_UPDATE | CheckTime=28.10.2025 12:33:45
```

**Check not reliable message (Event ID 1205 and other check errors):**

```text
Server=MY-MEDOC-SERVER | Status=CHECK_NOT_RELIABLE | Reason=Unknown update record in Planner=10001_2025-10-28.log: 00000010 WARNING Planner Example text ezvit.11.02.183-11.02.184.upd | CheckTime=28.10.2025 12:33:45
```

**Event ID Reference:**

For the complete and authoritative Event ID reference table, see
[SECURITY.md - Event ID Reference](SECURITY.md#event-id-reference). The Event ID enum is
centralized in the codebase (`lib/MedocUpdateCheck.psm1`) to ensure consistency across all
Event Log entries and function return values.

**Quick Reference for Common Events:**

| Event ID | Meaning | Action |
|---|---|---|
| **1000** | ✅ Update successful - Both markers confirmed | Monitor daily - normal |
| **1001** | ℹ️ No update detected since checkpoint | Check next scheduled run |
| **1100-1199** | Configuration errors (missing keys, invalid values) | Fix Config.ps1, compare with template |
| **1200-1299** | Filesystem/environment errors (missing or unknown logs, directory issues) | Verify paths and permissions. For 1205, also check the M.E.Doc log names and format |
| **1302** | Update validation failures (missing required markers) | Review M.E.Doc update logs |
| **1400-1401** | Telegram notification errors | Verify credentials and network |
| **1500** | Checkpoint file write failed | Check disk space and permissions |
| **1900** | Unexpected error | Check script logs for details |

**Troubleshooting:**

- **1000-1001**: Normal operation. Events appear regularly per schedule.
- **1100-1199**: Config incomplete. Compare Config.ps1 with Config.template.ps1.
- **1200-1204**: File access issues. Verify MedocLogsPath and ProgramData permissions.
- **1205**: The Planner logs show no fresh update check, or an unknown update record. Check that M.E.Doc ran its update check and
  did not change its logs.
- **1302**: Update validation failed. Review M.E.Doc server logs (Planner log and update log — either `update_*.log` or `update=PID_*.log`).
- **1400-1401**: Telegram issues. Verify bot token, chat ID, and network connectivity.
- **1500+**: Disk space or permission issues. Check ProgramData directory.

See [SECURITY.md - Monitoring Strategy](SECURITY.md#monitoring-strategy) for detailed troubleshooting by Event ID.

### 8. Telegram Integration Test

Test Telegram notification (requires valid credentials):

```powershell
# Before testing, ensure your custom config has valid Telegram credentials

# Run the script with server's hostname
.\Run.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"

# Check if message was received on Telegram
# (Manually verify the message appears in Telegram)

# Check Event Log for success (PowerShell 7+)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    ID = 1000
} -MaxEvents 1
```

### 9. Configuration Validation Test

Test that missing configuration is caught:

```powershell
# Test with incomplete config
$badConfig = @{
    ServerName = "TestServer"
    MedocLogsPath = "C:\nonexistent"
}

Invoke-MedocUpdateCheck -Config $badConfig
# Should error and log event ID 1100 (missing required config key)
```

### 10. Task Scheduler Setup Test

Test automated Task Scheduler setup:

```powershell
# Run setup script as Administrator
cd C:\Script\MedocUpdateCheck
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"

# Verify task was created
Get-ScheduledTask -TaskName "M.E.Doc Update Check"

# Check task properties
Get-ScheduledTask -TaskName "M.E.Doc Update Check" | Select-Object *
Get-ScheduledTask -TaskName "M.E.Doc Update Check" | Get-ScheduledTaskInfo

# Run task manually to test
Start-ScheduledTask -TaskName "M.E.Doc Update Check"
```

### 11. Credential Setup and Certificate Validation Test

Test the credential encryption setup and certificate validation logic:

```powershell
# Test credential setup (interactive - prompts for input)
cd C:\Script\MedocUpdateCheck
.\utils\Setup-Credentials.ps1

# Verify encrypted credentials file was created
Test-Path "$env:ProgramData\MedocUpdateCheck\credentials\telegram.cms"
# Should return $true

# Check certificate was created in LocalMachine store
Get-ChildItem -Path "Cert:\LocalMachine\My" | Where-Object {
    $_.Subject -eq "CN=M.E.Doc Update Check Credential Encryption"
}
# Should show certificate with subject matching the expected value

# Verify certificate has proper CMS properties
$cert = Get-ChildItem -Path "Cert:\LocalMachine\My" | Where-Object {
    $_.Subject -eq "CN=M.E.Doc Update Check Credential Encryption"
} | Sort-Object NotAfter -Descending | Select-Object -First 1

# Check certificate properties
$cert.Subject              # Should be "CN=M.E.Doc Update Check Credential Encryption"
$cert.NotAfter             # Should be ~5 years from creation date
$cert.Thumbprint           # Should be displayed
$cert.PrivateKey           # Should be accessible (not null)
$cert.PublicKey            # Should be RSA 2048-bit
```

**Testing Certificate Upgrade Scenario (Old Certificates):**

```powershell
# This tests the automatic certificate validation and regeneration
# (Advanced - simulates upgrading from older release)

# The Get-MedocCredentialCertificate function automatically:
# 1. Checks certificate expiration (regenerates if < 30 days left)
# 2. Verifies private key is accessible
# 3. Validates Document Encryption EKU is present (OID: 1.3.6.1.4.1.311.80.1)
# 4. Validates KeyEncipherment key usage is present
# 5. Regenerates if any requirements are missing

# To test upgrade scenario:
# 1. Create an old certificate without proper EKU/KeyUsage
# 2. Run Setup-Credentials.ps1 again
# 3. Verify it detects missing requirements and regenerates new certificate
# 4. Verify new certificate has all proper CMS properties

# Watch for a warning like:
# "Existing certificate doesn't meet CMS encryption requirements (missing: ...). Creating new certificate..."
```

**Testing Credential Decryption:**

```powershell
# Test that credentials can be decrypted using the helper script
$credPath = "$env:ProgramData\MedocUpdateCheck\credentials\telegram.cms"

# Call the script with the call operator (&)
$creds = & ".\utils\Get-TelegramCredentials.ps1" -Path $credPath

# Verify credentials were decrypted
$creds.BotToken    # Should contain bot token
$creds.ChatId      # Should contain chat ID

# These values should match what was encrypted during Setup-Credentials
```

---

## Script Validation with Validate-Scripts.ps1

**Purpose:** Validate PowerShell scripts for syntax errors and code quality issues before running tests or committing code.

**Location:** `utils/Validate-Scripts.ps1`

### Quick Start

```powershell
# Validate syntax, and code quality if PSScriptAnalyzer is installed
./utils/Validate-Scripts.ps1

# Validate syntax only (faster)
./utils/Validate-Scripts.ps1 -SkipAnalyzer

# Show detailed output including AST types and analyzer details
./utils/Validate-Scripts.ps1 -Verbose

# Exclude additional files (regular expressions, not wildcards)
./utils/Validate-Scripts.ps1 -ExcludePattern '\.backup$', '[\\/]archive[\\/]'
```

### What It Validates

#### Syntax Validation (Always Runs)

- PowerShell parsing errors (missing brackets, invalid keywords, syntax mistakes)
- Uses PowerShell's built-in parser (100% accurate)
- No false positives

#### Code Quality Analysis (Optional)

- Runs automatically if PSScriptAnalyzer module is installed
- Flags best practice violations, security issues, style inconsistencies
- Can be skipped with `-SkipAnalyzer` for faster validation
- Configured to accept expected warnings (e.g., `Write-Host` in CLI utilities)

### Output Examples

```text
Scanning for PowerShell scripts...
Found N script(s)

Validating syntax...
✓ lib/MedocUpdateCheck.psm1
...

Validation Summary:
  ✓ Syntax Passed:  N
  ✗ Syntax Failed:  0
  ⚠️ Analyzer Issues:
      • Errors:      0
      • Warnings:    N

All validations passed! ✅
```

The analyzer part appears only if PSScriptAnalyzer is installed. Warnings do not fail the validation.

### Pre-Commit Validation Workflow

Before committing code changes:

```powershell
# Step 1: Validate syntax
./utils/Validate-Scripts.ps1

# Step 2: Run tests
./tests/Run-Tests.ps1

# Step 3: (If passing) commit changes
git add .
git commit -m "Your commit message"
```

### Integration with CI/CD

GitHub Actions automatically runs this validation in `.github/workflows/tests.yml`:

- Validates all scripts before tests
- Ensures only syntactically correct code reaches test suite
- Provides early feedback on syntax errors

**See Also:** [AGENTS-TESTING.md](AGENTS-TESTING.md)

---

## Automated Testing with Pester

### Installation

Install Pester if not already installed:

```powershell
Install-Module Pester -Force -SkipPublisherCheck
```

### Test Setup & Module-Driven Enums

The test file uses `using module "..\lib\MedocUpdateCheck.psm1"` at the top to import the module at compile time. This is **critical** because:

1. **Enum Type Safety** - Ensures the `MedocEventId` enum is available for type assertions in tests
2. **Keeps Enums in Sync** - Tests automatically use the latest enum definitions from the module
3. **Prevents Drift** - If EventIDs are added/changed in the module, tests fail immediately rather than silently using stale values
4. **Single Source of Truth** - EventID definitions live in one place (the module), tests
   automatically reflect changes

#### How It Works

The `using module` directive (different from `Import-Module`) imports the module at **Pester
compile time** before any tests run. This makes the `MedocEventId` enum type available for
use throughout the test file:

```powershell
# At the top of MedocUpdateCheck.Tests.ps1
using module "..\lib\MedocUpdateCheck.psm1"

# Later in tests, directly reference enum values
$result.ErrorId | Should -Be ([MedocEventId]::Success)        # Type-safe
$result.ErrorId | Should -Be ([MedocEventId]::UpdateValidationFailed)  # Auto-validates against actual enum
```

The `Import-Module` in `BeforeAll` is separate and necessary for runtime function calls.

#### Why This Matters

- **If `using module` is removed:** Tests will fail immediately with "Cannot find type [MedocEventId]" error
- **If EventIDs change in the module:** All affected tests will fail during the run, preventing silent test invalidation
- **If new EventIDs are added:** Tests can be written using the new values without manual synchronization

**Don't optimize this away** - The duplicate `Import-Module` in `BeforeAll` is intentional (one
for compile-time types via `using`, one for runtime module functions). Both are required.

### Running All Tests

```powershell
./tests/Run-Tests.ps1
```

### Running Specific Test Groups

Run only Test-UpdateOperationSuccess tests:

```powershell
Invoke-Pester -Path "tests/MedocUpdateCheck.Tests.ps1" -Output Detailed `
    -FullNameFilter "*Test-UpdateOperationSuccess*"
```

### Running with Output

Generate a JUnit report (as in CI):

```powershell
$c = New-PesterConfiguration
$c.Run.Path = 'tests'
$c.TestResult.Enabled = $true
$c.TestResult.OutputFormat = 'JUnitXml'
$c.TestResult.OutputPath = 'tests/junit-results.xml'
Invoke-Pester -Configuration $c
```

### Test Coverage

#### Using Run-Tests.ps1 Test Runner (Recommended)

The project includes a test runner script that matches CI/CD behavior with coverage reporting:

**Basic test run:**

```powershell
./tests/Run-Tests.ps1
```

**With code coverage measurement:**

```powershell
./tests/Run-Tests.ps1 -Coverage
```

This displays:

- Test summary (Passed/Failed/Skipped counts)
- Code coverage percentage for production code (lib/ + Run.ps1)
- Color-coded coverage status:
  - 🟢 Green: 80%+ (excellent)
  - 🟡 Yellow: 60-79% (good)
  - 🔴 Red: <60% (needs improvement)

**With coverage and verbose output:**

```powershell
./tests/Run-Tests.ps1 -Coverage -Verbose
```

**Filter tests and measure coverage:**

```powershell
./tests/Run-Tests.ps1 -Coverage -Filter "*UpdateOperation*"
```

**Parameters:**

- `-Coverage` - Enable code coverage measurement
- `-Verbose` - Show detailed test output
- `-Filter "pattern"` - Run only tests matching pattern (use wildcards: `*` for any chars, `?` for single char, or exact match)
- `-PassThru` - Return test results object for further processing

#### Direct Pester Invocation

For advanced usage, call Pester directly:

```powershell
$results = Invoke-Pester -Path "tests/MedocUpdateCheck.Tests.ps1" -PassThru
$results.Failed
```

### Event Log Verification in Tests

Most tests check the returned `ErrorId` / `EventId`. Some contexts mock `Write-EventLogEntry` and also check how often and with which
Event ID it is called. Other tests call the real function, which prints a warning on macOS/Linux and writes to the Application log on
Windows.

To check an Event Log entry in a new test, capture the call with a mock:

```powershell
BeforeEach {
    $script:capturedLogEvents = @()
    Mock -CommandName Write-EventLogEntry -ModuleName MedocUpdateCheck -MockWith {
        $script:capturedLogEvents += [pscustomobject]@{ Message = $Message; EventType = $EventType; EventId = $EventId }
    }
}
```

### Platform-Specific Tests (Windows-Only Features)

#### About Platform-Specific Tests

The project includes tests for Windows-only features that are intentionally skipped on
macOS/Linux. This reflects the reality that while core update detection logic is
cross-platform, some operational features (credential encryption, task scheduling) depend on
Windows APIs.

Run `./tests/Run-Tests.ps1` for current numbers. A few tests are skipped on each platform. No failure is expected on any
platform: investigate every failed test.

#### Known Issues: Pester InModuleScope Mocking on Windows

Three error-handling tests are skipped on Windows, because Pester throws `ParameterBindingException` when it mocks functions
inside `InModuleScope` there:

- "Should warn when creating source fails"
- "Should warn when event log handle creation fails"
- "Should fail when checkpoint directory cannot be created"

The first two are defined only on Windows, so they currently run on no platform. The third runs on macOS/Linux.

Background: Pester issues [#1554](https://github.com/pester/Pester/issues/1554),
[#1308](https://github.com/pester/Pester/issues/1308) and [#305](https://github.com/pester/Pester/issues/305).

#### What Has No Automated Test

- **Credential encryption and certificates:** the tests in `tests/Utilities.Tests.ps1` check formats and constants only. They do
  not run `Setup-Credentials.ps1` or `Get-TelegramCredentials.ps1`.
- **Task Scheduler:** the tests check constants and strings. They do not create a task.
- **`Run.ps1`:** no test runs it.

Check these manually on Windows (see the manual tests above).

#### Adding New Platform-Specific Tests

When adding tests for Windows-only features:

1. **Use conditional skip syntax:**

   ```powershell
   It "Should do something Windows-specific" -Skip:(-not $IsWindows) {
       # Test code here - skipped on non-Windows
   }
   ```

2. **Add documentation explaining why:**

   ```powershell
   Describe "Windows-Only Feature Tests" {
       # PLATFORM COMPATIBILITY: Windows only
       # This feature uses Windows-specific API that doesn't exist on other platforms
       # Reason: [Explain which APIs/features are Windows-only]

       It "Should test the feature" -Skip:(-not $IsWindows) {
           # Test
       }
   }
   ```

3. **Check both platforms:** run the tests locally, then check the skipped tests in the CI results (Windows)

## Test Data

Test data directories are provided in `tests/test-data/`. Each contains M.E.Doc logs in Windows-1251 encoding:

- **success-both-markers** - Update completes with both V and C markers present
- **failure-missing-version-marker** - Version marker missing (operation completed but version not confirmed)
- **failure-missing-completion-marker** - Completion marker missing (operation incomplete)
- **failure-no-update-detected** - M.E.Doc checked for updates and found none (needs `-CheckTime`, see below)
- **failure-no-update-log** - Planner shows update trigger but update_*.log file is missing (treated as FAILED)
- **failure-trailing-incomplete** - A completed update followed by one that never finishes (treated as FAILED)
- **success-planner-multi-file** - Old `Planner.log` plus newer `Planner=PID` files
- **success-new-format** - Update completes using the multi-phase log format (`update=PID_YYYY-MM-DD.log`)
- **success-new-format-with-extraction** - Multi-phase update with extraction step
- **success-new-format-multiple-files** - Multi-phase update producing multiple log files

These directories use realistic M.E.Doc log format with Windows-1251 encoding and Ukrainian
messages. See `tests/test-data/README.md` for detailed documentation of each scenario.

`NoUpdate` needs a fresh M.E.Doc check result, and these logs are old. Pass `-CheckTime` with a time soon after the last log entry, or
create logs with times relative to now, as in the "Logs That Cannot Be Trusted" tests.

### Test Artifacts Cleanup

`AfterAll` deletes the folders listed in `$script:tempDirectories`. If your test creates files, create a folder under
`[System.IO.Path]::GetTempPath()` and add it to that list. Do not create files in `tests/test-data/`.

## Continuous Integration

To integrate testing into your CI/CD pipeline (GitHub Actions, Azure Pipelines, etc.):

```powershell
# Example CI/CD script
$ErrorActionPreference = "Stop"
Install-Module Pester -Force
$c = New-PesterConfiguration
$c.Run.Path = 'tests'
$c.Run.PassThru = $true
$c.TestResult.Enabled = $true
$c.TestResult.OutputFormat = 'JUnitXml'
$c.TestResult.OutputPath = 'results.xml'
$results = Invoke-Pester -Configuration $c
exit $results.FailedCount
```

## Test Categories

### Unit Tests

- `Test-UpdateOperationSuccess` - Log parsing and update detection
- `Write-EventLogEntry` - Event logging
- Parameter validation
- Error handling

### Integration Tests

- `Invoke-MedocUpdateCheck` - Full workflow
- Configuration validation
- File operations
- External dependencies (Telegram API)

### Manual Tests

- Module loading
- Configuration files
- Task Scheduler integration
- Event Log verification
- Telegram notifications

## Get-WinEvent Examples

**View all recent events:**

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
} -MaxEvents 20
```

**View success and no-update events (Level 4):**

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    Level = 4
} -MaxEvents 10
```

**View only errors (Level 2):**

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    Level = 2
} -MaxEvents 20
```

**View specific event ID (e.g., 1000 = success):**

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    ID = 1000
} -MaxEvents 5
```

**View events from last 24 hours:**

```powershell
$yesterday = (Get-Date).AddDays(-1)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    StartTime = $yesterday
}
```

**Event Level Reference:**

| Level | Meaning | Used by script |
|-------|---------|---|
| 2 | Error | ✅ Error events |
| 3 | Warning | ⚠️ Warning events |
| 4 | Information | ✅ Success and no-update events |

## Troubleshooting Tests

### Test Execution Issues

If tests fail to run:

```powershell
# Verify Pester is installed
Get-Module Pester -ListAvailable

# Update Pester
Update-Module Pester

# Run with ExecutionPolicy Bypass
pwsh -NoProfile -ExecutionPolicy Bypass -File ./tests/Run-Tests.ps1
```

### Module Import Issues

If module fails to import during tests:

```powershell
# Clear any cached modules
Remove-Module MedocUpdateCheck -ErrorAction SilentlyContinue

# Verify module syntax
./utils/Validate-Scripts.ps1 -SkipAnalyzer

# Check module file
Get-Content ".\lib\MedocUpdateCheck.psm1" -Head 20
```

### Log File Issues

If sample logs aren't found:

```powershell
# Verify test-data directory exists
Test-Path "tests/test-data/"

# List available test logs
Get-ChildItem "tests/test-data/" -Recurse -Filter "*.log"

# Create missing logs manually if needed
```

## Performance Testing

To measure script performance:

```powershell
# Time the update check function
$timer = Measure-Command {
    Test-UpdateOperationSuccess -MedocLogsPath ".\tests\test-data\success-both-markers"
}
$timer.TotalMilliseconds   # Should be < 100ms for typical logs

# Time full workflow
$timer = Measure-Command {
    .\Run.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"
}
$timer.TotalSeconds        # Should be < 5 seconds
```

## Adding New Tests

To add tests for new functionality:

1. Add test data to `tests/test-data/`
2. Add test cases to `tests/MedocUpdateCheck.Tests.ps1`
3. Follow Pester conventions (Describe, Context, It blocks)
4. Run tests locally before committing
5. Verify all tests pass: `Invoke-Pester`

Example adding a test:

```powershell
Describe "New Feature - Unit Tests" {
    Context "Specific scenario" {
        It "Should do something specific" {
            # Arrange
            $expected = "something"

            # Act
            $result = Some-Command

            # Assert
            $result | Should -Be $expected
        }
    }
}
```

## Best Practices

✅ **DO:**

- Run tests before deploying to production
- Keep test data realistic and varied
- Use meaningful test names
- Test both success and failure scenarios
- Document manual testing procedures

❌ **DON'T:**

- Use real Telegram credentials in tests
- Use real server log files for testing
- Skip testing error scenarios
- Leave test failures unresolved
- Commit tests that use absolute paths

## Test Coverage Analysis

### Measuring Coverage

Run the tests with coverage to see current numbers:

```powershell
./tests/Run-Tests.ps1 -Coverage
```

#### Code Coverage Metrics (Production vs Setup Code)

Coverage is measured for `lib/` and `Run.ps1` only. `utils/` is not measured. No test runs `Run.ps1`, which lowers the total.

### Breakdown by Component Type

| Component | Type | Testability | Notes |
|-----------|------|-------------|-------|
| **lib/MedocUpdateCheck.psm1** | Production | ✅ Fully tested | Core business logic (log parsing, update detection) |
| **lib/ConfigValidation.psm1** | Production | ✅ Fully tested | Configuration validation functions |
| **Run.ps1** | Production | ⚠️ Indirect | Entry point (no test runs it) |
| **Production Code Average** | - | **✅ Excellent** | Run `./tests/Run-Tests.ps1` to check current % |
| **utils/Setup-Credentials.ps1** | Setup Tool | ❌ Not testable | Interactive CLI + Windows certificates (requires manual testing) |
| **utils/Setup-ScheduledTask.ps1** | Setup Tool | ❌ Not testable | Admin-only task creation (system-level operation) |
| **utils/Get-TelegramCredentials.ps1** | Helper | ⚠️ Indirect | Decryption helper (tests check formats only) |
| **utils/Validate-Config.ps1** | Wrapper | ⚠️ Indirect | Validation wrapper (lib functions are tested) |
| **utils/Validate-Scripts.ps1** | Meta-tool | ❌ Not testable | Syntax validator (validates other code) |
| **configs/Config.template.ps1** | Template | ❌ N/A | Template file (not executable code) |

### Why Utils Have 0% Coverage (By Design)

Setup and utility scripts are **intentionally excluded** from CI/CD coverage metrics.
Here's detailed technical analysis of why they can't be unit-tested with Pester:

#### 1. Setup-Credentials.ps1 (Interactive Setup Tool)

**What it does:**

- Creates self-signed X.509 certificate in Windows LocalMachine store
- Prompts user interactively for Telegram bot token and chat ID
- Encrypts credentials using CMS (Cryptographic Message Syntax)
- Writes encrypted file with restricted permissions

**Why it CAN'T be easily tested:**

- ❌ Requires Administrator privileges (blocked in sandboxes/CI runners)
- ❌ Interactive user input (Read-Host prompts - can't mock reliably)
- ❌ Creates real Windows certificates (persists in system, requires cleanup)
- ❌ Uses CMS encryption (.NET crypto APIs - can't safely mock)
- ❌ Modifies file permissions (system state change, requires admin)
- ❌ Windows-specific (certificate stores don't exist on Linux/macOS)

**Why this can't be "easily implemented":**

- Would need full Windows environment with certificate infrastructure
- Mocking .NET Security.Cryptography is complex and fragile
- CI/CD runners can't have admin privileges (security risk)
- Mocks would be so extensive they'd test the mocks, not the code
- Cleanup would be complicated (removing test certs, permissions)

#### 2. Setup-ScheduledTask.ps1 (Admin Task Creation)

**What it does:**

- Creates Windows Task Scheduler job for automated updates
- Requires Administrator elevation check
- Sets execution context to SYSTEM user
- Configures PowerShell 7 as execution engine

**Why it CAN'T be easily tested:**

- ❌ Requires Administrator context (gates entire function)
- ❌ Creates Task Scheduler jobs (system-level operation, not sandboxable)
- ❌ Task Scheduler uses COM objects (Windows-specific, hard to mock)
- ❌ Cleanup requires deleting tasks (side effects on system)
- ❌ Only runs on Windows (CI/CD may use Linux runners)
- ❌ Behavior varies by Windows version (XP, 7, 10, 11, Server editions)

**Why this can't be "easily implemented":**

- Would need to mock Windows.System.Diagnostics.ScheduledTask COM objects
- COM mocking is fragile and version-dependent
- Requires actual admin elevation (security concern for CI/CD)
- Task creation persists on disk (cleanup failures leave artifacts)
- Testing on Linux/macOS impossible (platform-specific feature)

#### 3. Validate-Scripts.ps1 (Meta-Analysis Tool)

**What it does:**

- Scans all .ps1 and .psm1 files in project
- Uses PowerShell AST parser to check syntax without executing
- Optionally runs PSScriptAnalyzer for code quality
- Reports errors/warnings to console

**Why it CAN'T be easily tested:**

- ❌ Purpose is to ANALYZE OTHER CODE (not business logic)
- ❌ Heavily file I/O bound (reads entire project file tree)
- ❌ Works on current file structure (tests need fake file trees)
- ❌ Output is console formatting (testing output is brittle)
- ❌ Tool validates ITSELF - circular testing dependency

**Why this can't be "easily implemented":**

- Tool is itself a meta-validation script (part of CI pipeline, not production)
- Unit testing validators is lower priority than production logic
- Would require creating fake file trees for test scenarios
- Testing console output is fragile (formatting-dependent)

#### 4. Get-TelegramCredentials.ps1 (Credential Helper)

**What it does:**

- Reads encrypted CMS credential file from disk
- Decrypts using LocalMachine certificate's private key
- Returns plain-text credentials as hashtable

**Why it CAN'T be easily tested:**

- ❌ Depends on production certificate (created by Setup-Credentials.ps1)
- ❌ Reads real filesystem file (production path in $env:ProgramData)
- ❌ Decrypts actual CMS messages (can't mock .NET crypto safely)
- ❌ Works only with SYSTEM user + LocalMachine cert (context-specific)
- ❌ File permissions are production-specific

**Why this can't be "easily implemented":**

- Would need real credential file + valid certificate to decrypt
- Can't mock Unprotect-CmsMessage safely (it's .NET framework call)
- Testing requires encrypted test credentials (circular dependency)
- Better tested indirectly: mock credential loading at higher level

#### 5. Validate-Config.ps1 (Validation Wrapper)

**What it does:**

- Orchestration script that calls lib/ConfigValidation.psm1 functions
- Validates configuration file syntax and values
- Outputs results with colored console formatting

**Why it CAN'T be easily tested:**

- ❌ Wrapper script around lib functions (not core logic)
- ❌ Heavy console I/O formatting (colored output, status messages)
- ❌ File system dependent (reads actual config files)
- ❌ Exit codes signal success/failure (testing exit codes is brittle)

**Why this can't be "easily implemented":**

- The REAL validation logic is already tested in lib/ConfigValidation.psm1
- Wrapper just orchestrates: call functions → format output → exit
- Testing would duplicate lib/ConfigValidation tests + console tests
- Low value: if lib is tested, wrapper works (just a CLI layer)

### Alternative Validation for Utils

Since unit testing isn't practical, utils are validated through:

- ✅ Syntax validation (Validate-Scripts.ps1 ensures no parsing errors)
- ✅ Code quality analysis (PSScriptAnalyzer checks best practices)
- ✅ Code review (manual inspection during PR review)
- ✅ Manual testing (user testing on actual Windows before deployment)

### What Is Not Tested Automatically

- Real Telegram delivery, scheduled task execution, certificates and credential encryption
- `Run.ps1` and the scripts in `utils/`
- Large log files, network timeouts and parallel runs

Test these manually on Windows before you deploy to an important server.

## Message Format Reference

The script uses a dual-format message system to optimize for different destinations:

### Telegram Messages (Human-Readable Format)

Messages sent to Telegram use emoji and structured text for quick visual scanning:

#### Telegram Success Example

```text
✅ UPDATE OK | MY-MEDOC-SERVER
Version: 11.02.183 → 11.02.184
Started: 28.10.2025 05:15:23
Completed: 28.10.2025 05:17:20
Duration: 1 min 57 sec
Checked: 28.10.2025 12:33:45
```

For an update started by hand, the line is `Version: 184`, because the logs do not name the old version. If the log does not confirm a
new version, it is `Version: unknown`.

#### Telegram Failure Example

```text
❌ UPDATE FAILED | MY-MEDOC-SERVER
Version: 11.02.183 → 11.02.184
Started: 28.10.2025 11:32:14
Failed at: 28.10.2025 11:47:15
Reason: Missing required markers: Version confirmation
Checked: 28.10.2025 11:50:06
```

#### Telegram No Update Example

```text
ℹ️ NO UPDATE | MY-MEDOC-SERVER
Checked: 28.10.2025 12:33:45
```

#### Telegram Check Not Reliable Example

```text
⚠️ CHECK NOT RELIABLE | MY-MEDOC-SERVER
Reason: No M.E.Doc update check result in the Planner logs for the last 25 hours (last one: 27.10.2025 05:00:02). M.E.Doc did not finish its update check, or its logs changed.
Checked: 28.10.2025 12:33:45
```

### Event Log Messages (Structured Format)

Messages written to Windows Event Log use key=value format for machine-readability and compliance:

#### Event Log Success Example

```text
Server=MY-MEDOC-SERVER | Status=UPDATE_OK | FromVersion=11.02.183 | ToVersion=11.02.184 | UpdateStarted=28.10.2025 05:15:23 | UpdateCompleted=28.10.2025 05:17:20 | Duration=117 | CheckTime=28.10.2025 12:33:45
```

For an update started by hand: `FromVersion=N/A | ToVersion=184`.

#### Event Log Failure Example

```text
Server=MY-MEDOC-SERVER | Status=UPDATE_FAILED | FromVersion=11.02.183 | ToVersion=11.02.184 | UpdateStarted=28.10.2025 11:32:14 | MarkerV=False | MarkerC=True | OpFound=True | Reason=Missing required markers: Version confirmation | CheckTime=28.10.2025 11:50:06
```

#### Event Log No Update Example

```text
Server=MY-MEDOC-SERVER | Status=NO_UPDATE | CheckTime=28.10.2025 12:33:45
```

#### Telegram Warning Line Example

If the result has a `Warning`, the message gets one extra line before `Checked`. The Event Log message gets `Warning=...` before
`CheckTime`.

```text
ℹ️ NO UPDATE | MY-MEDOC-SERVER
⚠️ No M.E.Doc update check result between 26.10.2025 05:00 and 28.10.2025 05:00. Check the M.E.Doc version by hand.
Checked: 28.10.2025 12:33:45
```

#### Event Log Check Not Reliable Example

```text
Server=MY-MEDOC-SERVER | Status=CHECK_NOT_RELIABLE | Reason=Unknown update record in Planner=10001_2025-10-28.log: 00000010 WARNING Planner Example text ezvit.11.02.183-11.02.184.upd | CheckTime=28.10.2025 12:33:45
```

### Return Status Objects & EventID Handling

All major functions return status objects (hashtables) with consistent structure:

#### Status Object Structure

Every call to `Test-UpdateOperationSuccess` returns an object with these fields:

- **`Status`** (string): One of `"Success"`, `"Failed"`, `"NoUpdate"`, or `"Error"`
- **`ErrorId`** (MedocEventId enum): Numeric ID for categorizing the result (1000-1900+)
- **Additional fields** (vary by status):
  - Success and Failed: `Success`, `FromVersion`, `ToVersion`, `TargetVersion` (last part only, e.g. `"186"`), `UpdateTime`,
    `MarkerVersionConfirm`, `MarkerCompletionMarker`, `OperationFound`, `Reason`, `CheckpointTime`, `Warning`.
    For an update started by hand, `FromVersion` is `$null`, and `ToVersion` is the last part of the version or `"unknown"`
  - NoUpdate: `Message`, `CheckpointTime`, `Warning`
  - Error: `Message` explaining what went wrong

`Invoke-MedocUpdateCheck` returns an object with `Outcome` (`Success`, `NoUpdate`, `UpdateFailed` or `Error`), `EventId`,
`NotificationSent` and `UpdateResult`.

#### EventID Reference (MedocEventId Enum)

The module uses a centralized enum for event categorization. Use these IDs when querying Event Log or understanding return values:

| Category | EventID | Enum Member | Meaning |
|----------|---------|-------------|---------|
| **Success** | 1000 | `Success` | Update completed successfully |
| **Normal** | 1001 | `NoUpdate` | No update detected (informational) |
| **Configuration** | 1100 | `ConfigMissingKey` | Configuration key missing |
| **Configuration** | 1101 | `ConfigInvalidValue` | Configuration value invalid |
| **Environment** | 1200 | `PlannerLogMissing` | Planner log not found (neither `Planner.log` nor `Planner=PID_YYYY-MM-DD.log`) |
| **Environment** | 1201 | `UpdateLogMissing` | Update log not found (neither `update_YYYY-MM-DD.log` nor `update=PID_YYYY-MM-DD.log`) |
| **Environment** | 1202 | `LogsDirectoryMissing` | Logs directory disappeared during the run (a wrong path gives 1101) |
| **Environment** | 1203 | `CheckpointDirCreationFailed` | Failed to create checkpoint directory |
| **Environment** | 1204 | `EncodingError` | Log file could not be read |
| **Environment** | 1205 | `PlannerLogUnrecognized` | No fresh M.E.Doc update check result, or an unknown update record |
| **Validation** | 1302 | `UpdateValidationFailed` | Missing required markers (version or completion) |
| **Notification** | 1400 | `TelegramAPIError` | Telegram reported a failure without an HTTP error (rare) |
| **Notification** | 1401 | `TelegramSendError` | Network error, or Telegram rejected the request (bad token or chat ID) |
| **Checkpoint** | 1500 | `CheckpointWriteError` | Failed to write checkpoint file |
| **General** | 1900 | `GeneralError` | Unexpected error (catch-all) |

#### Example: Using EventID in Queries

```powershell
# View successful updates only (EventID 1000)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    ID = 1000  # Success
} -MaxEvents 10

# View validation failures (EventID 1302)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    ID = 1302  # UpdateValidationFailed (missing markers)
} -MaxEvents 10

# View no-update events (EventID 1001 - informational, not errors)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    ID = 1001  # NoUpdate
} -MaxEvents 10
```

### Version Parsing

`Test-UpdateOperationSuccess` reads the versions from the update file name in the Planner logs. The names use a standard format with hyphen as separator:

- **Format**: `ezvit.{FromVersion}-{ToVersion}.upd`
- **Example**: `ezvit.11.02.183-11.02.184.upd` → FromVersion: `11.02.183`, ToVersion: `11.02.184`

The Planner logs do not name an update started by hand. Its version comes from the update log (`Версія програми - 184`), which only
has the last part.

See `Test-UpdateOperationSuccess` in [lib/MedocUpdateCheck.psm1](lib/MedocUpdateCheck.psm1).

## Event Log Query Examples

Use these PowerShell commands to view and troubleshoot messages written to Windows Event Log. All examples require PowerShell 7+ (Get-WinEvent).

### View Recent Events (Last 20)

Most useful for checking recent activity:

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
} -MaxEvents 20
```

### View Only Success Events

To see only successful updates:

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    ID = 1000
} -MaxEvents 20
```

### View Only Error Events

To see only errors or failures:

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    Level = 2  # Error level
} -MaxEvents 20
```

### View Specific Event ID

To see specific event type (replace 1000 with needed ID):

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    ID = 1000
} -MaxEvents 1
```

### View Events from Last Hour

To see events from the last 60 minutes:

```powershell
$oneHourAgo = (Get-Date).AddHours(-1)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    StartTime = $oneHourAgo
} -MaxEvents 20
```

### View Events from Specific Date

To see events from a specific date:

```powershell
$date = Get-Date "2025-10-28"
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    StartTime = $date
    EndTime = $date.AddDays(1)
} -MaxEvents 20
```

## Message Formatting

The project provides message formatting functions for Telegram and Event Log output.

### Format-UpdateTelegramMessage

Generates human-readable Telegram messages with emoji support and full version/timestamp information.

**Success Output:**

```text
✅ UPDATE OK | MY-MEDOC-SERVER
Version: 11.02.185 → 11.02.186
Started: 23.10.2025 05:00:00
Completed: 23.10.2025 05:45:23
Duration: 45 min 23 sec
Checked: 28.10.2025 22:33:26
```

**Failure Output (shows which validations failed):**

```text
❌ UPDATE FAILED | MY-MEDOC-SERVER
Version: 11.02.185 → 11.02.186
Started: 23.10.2025 05:00:00
Failed at: 23.10.2025 05:25:15
Reason: Missing required markers: Version confirmation
Checked: 28.10.2025 22:33:26
```

**No Update Output:**

```text
ℹ️ NO UPDATE | MY-MEDOC-SERVER
Checked: 28.10.2025 22:33:26
```

### Format-UpdateEventLogMessage

Generates structured key=value messages for Event Log and SIEM tool integration.

**Success Output:**

```text
Server=MY-MEDOC-SERVER | Status=UPDATE_OK | FromVersion=11.02.185 | ToVersion=11.02.186 | UpdateStarted=23.10.2025 05:00:00 | UpdateCompleted=23.10.2025 05:45:23 | Duration=2723 | CheckTime=28.10.2025 22:33:26
```

**Failure Output (includes validation flag details):**

```text
Server=MY-MEDOC-SERVER | Status=UPDATE_FAILED | FromVersion=11.02.185 | ToVersion=11.02.186 | UpdateStarted=23.10.2025 05:00:00 | MarkerV=False | MarkerC=True | OpFound=True | Reason=Missing required markers: Version confirmation | CheckTime=28.10.2025 22:33:26
```

---

## Checkpoint Filtering: How Duplicate Prevention Works

### Overview

The checkpoint mechanism prevents duplicate Telegram notifications when running the update
check multiple times per day. Each update is reported once. Later runs send `NO UPDATE`. A failed update is reported again only when
there is something new: it finished later, or M.E.Doc or a person tried again.

### Checkpoint Mechanism

1. The first run has no checkpoint, so it reads all log entries.
2. Each run looks only for updates since the time in the checkpoint file. For the update logs, the time of the last record of an
   update counts. So an update that was still running at the last check is found again when it has finished.
3. Each check sends the Telegram message, then saves how far the logs were understood: one second after the last M.E.Doc check
   result or the last record of the reported update, whichever is later. The time of the run does not matter.
4. The checkpoint does not move if the check fails or the message is not delivered, and it stops before an unknown update record.
   A period without a result longer than 1.5 times `MaxUpdateCheckAgeHours` is named in the message. After that the checkpoint moves past it.
5. A checkpoint in the future (wrong server clock) is ignored with a warning.

If Telegram cannot be reached, is overloaded or has a server error, the script tries again after 10, 30 and 60 seconds. If all
attempts fail, it logs Event ID 1401 and does not change the checkpoint, so the next run reports the same update.

### Example Scenario

| Run | Log contains | Checkpoint before | Telegram message | Checkpoint after |
|---|---|---|---|---|
| 23.10.2025 10:00 | Update from 05:00 to 05:04 | None | `UPDATE OK` | 23.10.2025 05:04:01 |
| 23.10.2025 11:00 | The same update | 23.10.2025 05:04:01 | `NO UPDATE` | 23.10.2025 05:04:01 |
| 24.10.2025 10:00 | New update at 05:00, failed at 05:01 | 23.10.2025 05:04:01 | `UPDATE FAILED` | 24.10.2025 05:01:01 |
| 25.10.2025 10:00 | Repeated by hand on 24.10.2025 from 12:00 to 12:05, quiet night | 24.10.2025 05:01:01 | `UPDATE OK` | 25.10.2025 05:00:01 |
| 26.10.2025 10:00 | Nothing new | 25.10.2025 05:00:01 | `CHECK NOT RELIABLE` | 25.10.2025 05:00:01 |

### Configuration

The checkpoint location is configurable:

```powershell
# Default: Uses $env:ProgramData\MedocUpdateCheck\checkpoints\
$config = @{
    ServerName    = "MyServer"
    MedocLogsPath = "C:\M.E.Doc\logs"
    # LastRunFile not specified → automatic checkpoint location
    BotToken      = "..."
    ChatId        = "..."
}

# Custom: Specify exact checkpoint file location
$config = @{
    ServerName    = "MyServer"
    MedocLogsPath = "C:\M.E.Doc\logs"
    LastRunFile   = "D:\Backups\MedocCheck_LastRun.txt"  # Explicit path
    BotToken      = "..."
    ChatId        = "..."
}
```

### Checkpoint File Format

The checkpoint file is simple text containing a single timestamp:

```text
28.10.2025 05:00:01
```

- Format: `dd.MM.yyyy HH:mm:ss`
- Updated after the Telegram message is sent, if the logs have a new M.E.Doc check result or update (see [Checkpoint Mechanism](#checkpoint-mechanism))
- Created automatically on first run
- Can be manually deleted to force reprocessing of old updates

---

## Configuration Validation Reference

The main configuration parameters are validated before processing. This table shows the rules and recovery strategies.

| Parameter | Rule | Recovery |
|-----------|------|----------|
| **ServerName** | Non-empty, max 255 chars, letters, digits, underscore, dash and space only | Edit config file, ensure valid hostname |
| **MedocLogsPath** | Directory must exist and be readable | Verify M.E.Doc is installed, check path permissions |
| **BotToken** | `<up to 10 digits>:<35 or more letters, digits, _ or ->` | Regenerate token from BotFather, check formatting |
| **ChatId** | Numeric (integer, positive or negative) | Get the numeric chat ID (see SECURITY.md); `@username` is not accepted |
| **EncodingCodePage** | 1251, 65001 or 1200 | Other values give a warning, and 1251 is used |
| **MaxUpdateCheckAgeHours** | Whole number from 1 to 720 | Other values give a warning, and 25 is used |
| **LastRunFile** | Parent directory created if missing | Check disk space, verify permissions on parent directory |
| **EventLogSource** | Not validated (optional, has default) | Use default "M.E.Doc Update Check" or custom name |

### Event Log Entry IDs for Validation Failures

When a validation error occurs, the function logs a specific Event ID:

| Issue | Event ID | Level | Action Required |
|-------|----------|-------|-----------------|
| Missing config key | 1100 | Error | Add missing key to config |
| Invalid config value | 1101 | Error | Fix the value (see validation table above) |
| Invalid EncodingCodePage | 1101 | Warning | Falls back to default 1251 automatically |
| Invalid MaxUpdateCheckAgeHours | 1101 | Warning | Falls back to default 25 automatically |
| Logs directory missing | 1101 | Error | Install M.E.Doc or verify path |
| Checkpoint dir creation failed | 1203 | Error | Check disk permissions and free space |

### Testing Configuration Validation

Test your configuration locally before deployment:

```powershell
# Import module
Import-Module "./lib/MedocUpdateCheck.psm1" -Force

# Test basic config
$testConfig = @{
    ServerName    = "TEST-SERVER"
    MedocLogsPath = "C:\M.E.Doc\logs"
    BotToken      = "123456789:ABCDEFGHijklmnopqrstuvwxyz123456789"
    ChatId        = "12345"
}

# MedocLogsPath must exist. The run contacts Telegram and fails there with this fake token (Event ID 1401)
Invoke-MedocUpdateCheck -Config $testConfig

# If you see "Missing required config key" or similar, fix the config
```

---

## Test Scenarios: Real-World Workflows

Expected behavior in common situations:

| Situation | Telegram message | Event ID | Exit code |
|---|---|---|---|
| First run, both markers found | `UPDATE OK` | 1000 | 0 |
| No new update since the checkpoint | `NO UPDATE` | 1001 | 0 |
| Update started by hand, both markers found | `UPDATE OK` | 1000 | 0 |
| Failed update succeeded after the last check | `UPDATE OK` | 1000 | 0 |
| Update found, a marker is missing | `UPDATE FAILED` with the reason | 1302 | 2 |
| Update found, no update log | `UPDATE FAILED` with the reason | 1201 | 2 |
| Logs folder does not exist | `CHECK NOT RELIABLE` with the reason | 1101 | 1 |
| Logs folder has no Planner log | `CHECK NOT RELIABLE` with the reason | 1200 | 1 |
| A Planner log cannot be read, or an update log and nothing else shows an update | `CHECK NOT RELIABLE` with the reason | 1204 | 1 |
| No fresh M.E.Doc check result, or changed logs | `CHECK NOT RELIABLE` with the reason | 1205 | 1 |
| Changed Planner logs, but the update log shows an update | `UPDATE OK` or `UPDATE FAILED` with a `⚠️` line | 1000 or 1302 | 0 or 2 |
| Checkpoint folder cannot be created | `CHECK NOT RELIABLE` with the reason | 1203 | 1 |
| Wrong server name or Telegram settings | None | 1100 or 1101 | 1 |
| Telegram is unreachable or rejects the request | None | 1401 | 1 |

---

## Warning vs Error Event Log Entries

- **Error (Level 2):** the check failed, or the update failed. Needs attention.
- **Warning (Level 3):** an invalid `EncodingCodePage` or `MaxUpdateCheckAgeHours` (Event ID 1101). The run continues with the
  default.
- **Information (Level 4):** Event IDs 1000 and 1001. No action needed.

For the meaning of each Event ID, see [SECURITY.md - Event ID Reference](SECURITY.md#event-id-reference).

**Show errors only:**

```powershell
Get-WinEvent -FilterHashtable @{
    LogName      = "Application"
    ProviderName = "M.E.Doc Update Check"
    Level        = 2  # Error
}
```

**Show all events:**

```powershell
Get-WinEvent -FilterHashtable @{
    LogName      = "Application"
    ProviderName = "M.E.Doc Update Check"
} | Format-Table TimeCreated, LevelDisplayName, Id, Message
```

---

## See Also

- [Pester Documentation](https://pester.dev/)
- [PowerShell Testing Best Practices](https://learn.microsoft.com/en-us/powershell/scripting/learn/ps101/09-functions)
- [lib/MedocUpdateCheck.psm1](lib/MedocUpdateCheck.psm1) - Module source code
- [README.md](README.md) - User documentation
- [CONTRIBUTING.md](CONTRIBUTING.md) - Developer guidelines
