# Testing Guide for Agents

Complete testing instructions and best practices for the M.E.Doc Update Check project,
including test data, Pester syntax, enum usage, and validation procedures.

## Running Tests

### All Tests

```powershell
./tests/Run-Tests.ps1
```

### Specific Test File

```powershell
Invoke-Pester -Path tests/MedocUpdateCheck.Tests.ps1 -PassThru
```

### Single Test by Pattern

```powershell
Invoke-Pester -Path tests/MedocUpdateCheck.Tests.ps1 `
  -FullNameFilter "*should detect successful update*"
```

## Test Coverage

**Current Status:** Run `./tests/Run-Tests.ps1` to verify test coverage (output shows
"Tests Passed: X")

Breakdown by category:

- **Unit Tests:** Message formatting, checkpoint operations, log parsing, encoding,
  error handling
- **Integration Tests:** 2-marker validation, configuration validation, module exports,
  Invoke-MedocUpdateCheck workflows

**Expected Results:**

- Run `./tests/Run-Tests.ps1` for current pass/fail/skip counts on your platform.
- A few tests are skipped on each platform. No failure is expected: investigate every failed test.

## Known Issues

Three error-handling tests are skipped on Windows (`-Skip:$IsWindows`) because of a Pester limitation with mocks inside
`InModuleScope`. Two of them are defined only on Windows, so they run on no platform. See
[TESTING.md](TESTING.md#known-issues-pester-inmodulescope-mocking-on-windows).

## Test Data & Encoding

All test data files in `tests/test-data/` are **Windows-1251 encoded** (required for M.E.Doc
Cyrillic log support).

### Test Data Structure

Each test scenario consists of a directory with `Planner.log` and optionally
`update_YYYY-MM-DD.log` (legacy single-phase format) or
`update=PID_YYYY-MM-DD.log` (multi-phase format since 17.02.2026):

```text
success-both-markers/                  - Both V and C markers present → SUCCESS
failure-missing-version-marker/        - C present, V missing → FAILED
failure-missing-completion-marker/     - V present, C missing (incomplete) → FAILED
failure-no-update-detected/            - No operation found → NO UPDATE (pass -CheckTime, old logs give 1205)
failure-no-update-log/                 - Planner shows update, no update log found (neither update_*.log nor update=*_*.log) → FAILED (UpdateLogMissing)
failure-trailing-incomplete/           - Completed update followed by one that never finishes → FAILED
success-new-format*/                   - Multi-phase update=PID files (three folders) → SUCCESS
success-planner-multi-file/            - Old Planner.log plus newer Planner=PID files → SUCCESS
```

### If Modifying Test Data

1. Create files with proper Windows-1251 encoding using PowerShell:

   ```powershell
   $encoding = [System.Text.Encoding]::GetEncoding(1251)
   $text = "Your content here"
   [System.IO.File]::WriteAllBytes($Path, $encoding.GetBytes($text))
   ```

2. Include both a Planner log (`Planner.log` or `Planner=*_*.log`) and update log(s) (`update_*.log` or `update=*_*.log`) for functional tests
3. Ensure Cyrillic characters are properly encoded
4. Re-run tests to verify: `./tests/Run-Tests.ps1`

## Test Assertions

**Pester:** 5 or later

**Syntax Details:**

```powershell
# Property existence check
($result.Keys -contains "Success") | Should -Be $true

# Boolean assertion
$result.Success | Should -Be $true

# String contains
$output | Should -Match "pattern"
```

## Test Artifact Cleanup (AfterAll)

`AfterAll` in `tests/MedocUpdateCheck.Tests.ps1` deletes the folders listed in `$script:tempDirectories`. If your test creates
files, create a folder under the system temp path and register it. Do not create files in `tests/test-data/`.

```powershell
$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("medoc-test-{0}" -f [guid]::NewGuid())
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
$script:tempDirectories += $tempDir
```

## Variable Scoping in Tests

A variable set in `BeforeAll` can be read in `It` without a prefix. Use `$script:` when an `It` or `BeforeEach` block must change
the value. This project uses `$script:` everywhere for consistency:

```powershell
BeforeAll {
    $script:testDataDir = "tests/test-data"
}

It "should parse log" {
    $logsDir = "$script:testDataDir/success-both-markers"
}
```

## Using Enums in Tests

The MedocEventId enum is defined in the module for centralized event ID management. To use
enum values in tests, follow this pattern:

### Step 1: Import Module at Compile Time

At the very top of the test file (before any other code), add the `using module` directive:

```powershell
# Import module at compile time to make enum types available
using module "..\lib\MedocUpdateCheck.psm1"

BeforeAll {
    # Import the module at runtime for function calls
    $modulePath = Join-Path $PSScriptRoot "..\lib\MedocUpdateCheck.psm1"
    Import-Module $modulePath -Force
}
```

**Why two imports?**

- **`using module`** (compile-time) - Makes `MedocEventId` enum type available for assertions
- **`Import-Module` in BeforeAll** (runtime) - Loads actual functions for testing
- Both are required; do not remove either one

This pattern ensures:

1. Enum types are available during test compilation for type-safe assertions
2. Module functions are loaded and ready for test execution
3. Tests fail immediately if enum values drift from actual code

### Step 2: Reference Enum Values Directly in Tests

Use the enum values directly in test assertions and when creating test data:

```powershell
# In test assertions
$result.ErrorId | Should -Be ([MedocEventId]::NoUpdate)

# In mock/test data creation
@{
    Status  = "NoUpdate"
    ErrorId = [MedocEventId]::NoUpdate
    Message = "No update operation found in logs"
}

# When comparing with Event Log integers
$eventRecord.EventId | Should -Be ([int][MedocEventId]::Success)
```

### Step 3: Available Enum Values

All `MedocEventId` enum members can be referenced:

```powershell
[MedocEventId]::Success                     # 1000 - Update successful
[MedocEventId]::NoUpdate                    # 1001 - No update detected
[MedocEventId]::ConfigMissingKey            # 1100 - Missing config key
[MedocEventId]::ConfigInvalidValue          # 1101 - Invalid config value
[MedocEventId]::PlannerLogMissing           # 1200 - Planner log not found (neither Planner.log nor Planner=*_*.log)
[MedocEventId]::UpdateLogMissing            # 1201 - update log not found (neither update_*.log nor update=*_*.log)
[MedocEventId]::LogsDirectoryMissing        # 1202 - Logs directory disappeared during the run (a wrong path gives 1101)
[MedocEventId]::CheckpointDirCreationFailed # 1203 - Checkpoint dir creation failed
[MedocEventId]::EncodingError               # 1204 - Log file could not be read
[MedocEventId]::PlannerLogUnrecognized      # 1205 - No fresh M.E.Doc check result, or an unknown update record
[MedocEventId]::UpdateValidationFailed      # 1302 - Update validation failed (missing markers)
[MedocEventId]::TelegramAPIError            # 1400 - Telegram reported a failure without an HTTP error
[MedocEventId]::TelegramSendError           # 1401 - Telegram message send failed (network, bad token or chat ID)
[MedocEventId]::CheckpointWriteError        # 1500 - Checkpoint write failed
[MedocEventId]::GeneralError                # 1900 - Unexpected error
```

### Why Use Enums Instead of Hardcoding Numbers?

- **Maintainability**: If event ID values change, all tests automatically use the new values
- **Documentation**: Enum names self-document what each ID represents
- **Check the name**: A mistyped member name gives `$null`, not an error

## Setup Commands for CI/CD

**Note for Agents:** These commands are executed by GitHub Actions in a clean Windows sandbox
environment, NOT on local development machines. Do NOT execute these without user permission.

### GitHub Actions CI/CD Setup (Automatic)

The `.github/workflows/tests.yml` handles all setup automatically:

```powershell
# These run in clean Windows sandbox - no local system pollution
# Tests run on the PowerShell 7 of the runner. Pester has a fixed version, PSScriptAnalyzer is installed only if missing
Install-Module Pester -RequiredVersion <version> -Force -SkipPublisherCheck
Install-Module PSScriptAnalyzer -Force
```

Local tests should use the same major version of Pester as the workflow (ask the user before you install it). Pester 5 and 6 handle a
call without a matching mock differently, so a test can pass with one version and fail with the other.

**Environment:** Clean Windows runner with PowerShell 7+, discarded after workflow completion.

### Local Development (Requires User Decision & PowerShell 7+)

**IMPORTANT:** Local testing requires PowerShell 7 or later. Verify your PowerShell version:

```powershell
# Check your PowerShell version
$PSVersionTable.PSVersion
# Expected output: 7.x or higher
```

If user requests local testing, suggest running this (requires user approval):

```powershell
# BEFORE suggesting, ask user permission
# "Would you like to install Pester and PSScriptAnalyzer locally for testing?"

# Only if user approves:
Install-Module Pester -Force -SkipPublisherCheck
Install-Module PSScriptAnalyzer -Force

# Then run tests:
./tests/Run-Tests.ps1
```

**Environment:** User's local Windows system with PowerShell 7+ - test before committing.

### Checking Existing Installation

Before suggesting installation, check if modules are available:

```powershell
# Check Pester
if (Get-Module -ListAvailable -Name Pester) {
    Write-Host "Pester already installed"
} else {
    Write-Host "Pester not found - user should install if testing locally"
}

# Check PSScriptAnalyzer
if (Get-Module -ListAvailable -Name PSScriptAnalyzer) {
    Write-Host "PSScriptAnalyzer already installed"
} else {
    Write-Host "PSScriptAnalyzer not found - optional for development"
}
```

## Syntax Validation

**All code changes must be validated with PowerShell 7 before committing.** This ensures
compatibility and catches syntax errors.

**IMPORTANT:** There are TWO types of validation tools with different purposes:

| Tool | Purpose | Required? | What It Checks |
|------|---------|-----------|---|
| **Validate-Scripts.ps1** | Syntax checking | ✅ Always | Catches parsing errors, missing brackets, invalid keywords |
| **PSScriptAnalyzer** | Code quality | ⚠️ Recommended | Best practices, style, security, performance |

### 1. Validate PowerShell Version

Always use PowerShell 7+ for validation:

```powershell
pwsh -NoProfile -Command '$PSVersionTable.PSVersion'
# Expected output: 7.x or higher
```

### 2. Syntax Validation (Required)

**Use the built-in validation utility - ALWAYS RUN THIS:**

```powershell
# Validates all .ps1 and .psm1 files in the project for syntax errors
# Safe: Does NOT execute any code
pwsh ./utils/Validate-Scripts.ps1

# With verbose output
pwsh ./utils/Validate-Scripts.ps1 -Verbose
```

#### What Validate-Scripts.ps1 Checks

- ✓ Valid PowerShell syntax (no parsing errors)
- ✓ Balanced brackets, quotes, parentheses
- ✓ Valid keywords (cmdlet names are not checked)
- ✓ All files scan from project root
- ✓ No false positives (uses PowerShell's internal parser)

### 3. Code Quality (PSScriptAnalyzer)

**Optional but highly recommended for production code:**

```powershell
# Check if PSScriptAnalyzer is installed
if (Get-Module -ListAvailable -Name PSScriptAnalyzer) {
    pwsh -NoProfile -Command {
        Import-Module PSScriptAnalyzer -Force
        $issues = Invoke-ScriptAnalyzer -Path './lib' -Recurse
        if ($issues) {
            Write-Host "⚠️ PSScriptAnalyzer issues found:"
            $issues | Format-Table
        } else {
            Write-Host "✓ No PSScriptAnalyzer issues"
        }
    }
} else {
    Write-Host "PSScriptAnalyzer not installed. Install with:"
    Write-Host "  pwsh -Command 'Install-Module PSScriptAnalyzer -Force'"
}
```

#### What PSScriptAnalyzer Checks

- ⚠️ Code style (naming conventions, spacing)
- ⚠️ Best practices (deprecated cmdlets, unsafe patterns)
- ⚠️ Security (hardcoded credentials, eval usage)
- ⚠️ Performance (inefficient loops, unnecessary conversions)

#### Expected Warnings in This Project

**These warnings are acceptable and expected** - they do not indicate problems:

| Warning | Where | Why It Occurs | Why It's OK |
|---------|-------|---|---|
| **PSAvoidUsingWriteHost** | `tools/dev/` scripts, `Utilities.Tests.ps1` | CLI utilities and tests use `Write-Host` for colored output | `Write-Host` is necessary for interactive status messages with colors and formatting |
| **PSUseBOMForUnicodeEncodedFile** | Multiple files | Files contain non-ASCII characters (Cyrillic comments/text) | PowerShell 7 reads UTF-8 without a BOM |
| **PSReviewUnusedParameter** | Test mock functions | Mock functions must accept parameters for signature compatibility | Parameters must match function being mocked even if unused |
| **PSUseShouldProcessForStateChangingFunctions** | MedocUpdateCheck.psm1 | `New-OutcomeObject` and `New-EventLogHandle` only create objects in memory | Helper functions don't need ShouldProcess support |

**CI/CD Behavior:**

- **Local validation** (`./utils/Validate-Scripts.ps1`): Only fails on **Errors**, not warnings
- **GitHub Actions** (`Run PSScriptAnalyzer` step): Same behavior - only fails on **Errors**,
  not warnings
- **Test files**: excluded from the analyzer in GitHub Actions, included in the local validation

**Note:** PSScriptAnalyzer is designed for library code. This project uses CLI utilities that
legitimately need direct console control for user interaction. All warnings are style-related
and do not affect functionality or security.

### 4. Complete Pre-commit Validation Workflow

Run this before committing changes:

```powershell
# After making code changes:

# 1. Verify PowerShell 7+
Write-Host "Step 1: Checking PowerShell version..."
pwsh -NoProfile -Command '$PSVersionTable.PSVersion'

# 2. Validate syntax (REQUIRED - always run)
Write-Host "`nStep 2: Validating script syntax..."
pwsh ./utils/Validate-Scripts.ps1

# 3. Run unit tests
Write-Host "`nStep 3: Running unit tests..."
./tests/Run-Tests.ps1

# 4. Check code quality (optional but recommended)
Write-Host "`nStep 4: Checking code quality..."
if (Get-Module -ListAvailable -Name PSScriptAnalyzer) {
    pwsh -NoProfile -Command {
        Import-Module PSScriptAnalyzer -Force
        Invoke-ScriptAnalyzer -Path './lib' -Recurse
    }
} else {
    Write-Host "PSScriptAnalyzer not installed (optional)"
}

# If all pass, commit
Write-Host "`n✅ All validations passed! Ready to commit."
git add .
git commit -m "Your commit message"
```

### Validation Checklist

- ✓ PowerShell 7+ is being used
- ✓ All scripts have valid syntax (Validate-Scripts.ps1)
- ✓ All tests pass (./tests/Run-Tests.ps1)
- ⚠️ Code quality passes (PSScriptAnalyzer - optional)
- ⚠️ All scripts include `#Requires -Version 7.0` (check it yourself)

## Common Testing Pitfalls

### Pitfall 1: DateTime Parameter with Null

**Problem:**

```powershell
function Get-Updates([datetime]$SinceTime = $null) { }
# Error: Cannot convert null to type System.DateTime
```

**Solution:**

```powershell
# Remove type constraint - let logic handle null check
function Get-Updates($SinceTime) {
    if ($SinceTime -and $SinceTime -gt [datetime]::MinValue) {
        # Filter by date
    }
}
```

### Pitfall 2: Changes to Test Variables Are Lost

**Problem:** a value assigned inside `It` or `BeforeEach` without a prefix is local to that block.

**Solution:** use the `$script:` prefix (see "Variable Scoping in Tests").

### Pitfall 3: Old Test Logs Give Event ID 1205

**Problem:** `NoUpdate` needs a fresh M.E.Doc check result, and the files in `tests/test-data/` are old.

**Solution:** pass a time soon after the last log entry, or create logs with times relative to now:

```powershell
$result = Test-UpdateOperationSuccess -MedocLogsPath $logsDir -CheckTime $script:noUpdateCheckTime
```

`Invoke-MedocUpdateCheck` always uses the current time. Mock `Get-Date` in the module to run it on old logs.

### Pitfall 4: Test Data Encoding Mismatch

**Problem:**

```powershell
# Test data encoding issue: logs must be Windows-1251
$result = Test-UpdateOperationSuccess -MedocLogsPath "success-both-markers"
# If encoding is wrong, patterns won't match
```

**Solution:**

```powershell
# Ensure test data directories use Windows-1251 encoding
# In tests, create files with proper encoding
$result = Test-UpdateOperationSuccess -MedocLogsPath "success-both-markers"

# To fix test file encoding to Windows-1251 (PowerShell native - all platforms):
$encoding = [System.Text.Encoding]::GetEncoding(1251)
$content = Get-Content -Path sample-log.txt -Raw
[System.IO.File]::WriteAllBytes("sample-log.txt", $encoding.GetBytes($content))
```

**Alternative for macOS/Linux (if iconv is available):**

```bash
iconv -f UTF-8 -t WINDOWS-1251 sample-log.txt > sample-log.txt.tmp && mv sample-log.txt.tmp sample-log.txt
```

**Why PowerShell is preferred:** Works on all platforms (Windows, macOS, Linux) without
external tool dependencies. The iconv approach requires the tool to be installed on the system.

### Pitfall 5: Event Log Access on macOS/Linux

**Problem:**

```powershell
# This warns on non-Windows systems
Write-EventLogEntry -Message "Test"
# WARNING: Could not write to Event Log
```

**Expected Behavior:** Warnings are normal and expected on non-Windows. Tests continue
normally. This is not an error.

### Pitfall 6: Pester Assertion Syntax

**Problem:**

```powershell
$result | Should -HaveKey "Success"  # Wrong syntax
# Error: ParameterBindingException
```

**Solution:**

```powershell
($result.Keys -contains "Success") | Should -Be $true  # Correct
```

---

**For more information:**

- See [AGENTS-CODE-STANDARDS.md](AGENTS-CODE-STANDARDS.md) for code style and language features
- See [AGENTS-SECURITY.md](AGENTS-SECURITY.md) for testing security practices
