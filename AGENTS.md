# AI Agent Guide

Quick-start reference for AI agents working on the M.E.Doc Update Check project. This file
provides essential context and links to specialized guides to help AI coding agents (Claude,
Gemini, GitHub Copilot, Cursor, Codeium, etc.) work effectively on this codebase.

**File:** AGENTS.md, the shared guide for all agents. [CLAUDE.md](CLAUDE.md) and [GEMINI.md](GEMINI.md) only point here.

**For humans:** See [README.md](README.md) for project overview and [CONTRIBUTING.md](CONTRIBUTING.md)
for contribution guidelines.

## Project Overview

**Project:** M.E.Doc Update Check

**Purpose:** Automated script to monitor M.E.Doc server updates and send Telegram notifications

**Language:** PowerShell 7+ (Windows native)

**Scope:** Windows-only, enterprise M.E.Doc server monitoring

**Authors:** See [README.md](README.md#authors) for list of authors and contributors

**License:** See [LICENSE](LICENSE) file for details

### Key Constraints

- **Requires PowerShell 7.0 or later** (modern, cross-platform, actively maintained by Microsoft)
- Cyrillic text support required: **Windows-1251 encoding** for M.E.Doc logs (not UTF-8)
- No external dependencies beyond PowerShell built-ins and standard modules
- CI runs the tests on Windows through GitHub Actions

## 2-Marker Update Detection System

The system validates M.E.Doc server updates by checking for **2 critical markers** in the update logs.
Since ~17.02.2026, M.E.Doc uses a multi-phase update format with separate log files per phase
(`update=PID_YYYY-MM-DD.log` for Extraction, Self-update, Upgrade), replacing the older single-file
format (`update_YYYY-MM-DD.log`). The `Find-UpdateLogFile` function handles discovery with fallback
from old to new format.

### Core Concept

Update success requires BOTH markers to be present in the update log (whether single-file or
multi-phase):

- **Marker V (Version):** Pattern `Версія програми - {TARGET_VERSION}` confirms version matches expected
- **Marker C (Completion):** Pattern `Завершення роботи, операція "Оновлення"` confirms operation finished

**Classification:**

- ✅ **SUCCESS:** Both markers V AND C present
- ❌ **FAILED:** Either marker V OR C missing (including incomplete/aborted operation blocks)
- ℹ️ **NO UPDATE:** No update since the last check, and the Planner logs have a fresh result of M.E.Doc's own update check
- ⚠️ **ERROR:** No such fresh result, or an unknown `.upd` record. Sent to Telegram as `CHECK NOT RELIABLE`

Never return NO UPDATE only because nothing was found: a changed log name, format or encoding looks the same as a quiet day.

### Search Strategy

When logs contain multiple updates, only the last operation is evaluated (`Find-LastUpdateOperation`):

1. Find the last start marker: `Початок роботи, операція "Оновлення"`
2. Look for a completion marker after it: `Завершення роботи, операція "Оновлення"`
3. If found, check for V and C markers in the block between the two
4. If not found, the block runs to the end of the log and is incomplete → FAILED
5. If there is no start marker → FAILED

Search for the start marker first. Searching for the completion marker first skips a trailing incomplete
operation and reports the previous update as SUCCESS.

The Planner logs only name updates started by M.E.Doc's nightly check. `Get-NewestUpdateOperation` therefore also
searches the update logs for the newest operation since the checkpoint, whoever started it. This finds updates started
by hand and failed updates that succeeded later. The newest operation wins.

An operation counts by the time of its last record. The checkpoint must move past that time once it is reported,
otherwise the same update is reported again on every run.

### Marker V: Version Confirmation

- **Pattern:** `Версія програми - {TARGET_VERSION}`
- **Example:** `Версія програми - 186` confirms v11.02.186
- **Location:** Final section of update log files (`update_*.log` or `update=PID_*.log`)
- **Reliability:** Consistently present in successful updates, absent in failures

### Marker C: Update Operation Completion

- **Pattern:** `Завершення роботи, операція "Оновлення"`
- **Example:** `23.10.25 10:48:38.100 00000004 INFO    Завершення роботи, операція "Оновлення"`
- **Location:** Final operation marker
- **Reliability:** Indicates operation block completed

### Classification Matrix

| V | C | Result | Meaning |
|---|---|--------|---------|
| ✓ | ✓ | SUCCESS | Update verified with correct version |
| ✗ | ✓ | FAILED | Operation completed but version not confirmed |
| ✗ | ✗ | FAILED | Operation incomplete or missing completion marker |
| (N/A) | (N/A) | NO UPDATE | Fresh M.E.Doc check result in the Planner logs, no update |
| (N/A) | (N/A) | ERROR | No fresh M.E.Doc check result, or an unknown update record |

### Outcomes & Event IDs

- **SUCCESS** (1000): Both markers present, also for an update started by hand
- **FAILED** (1302): Missing marker(s) in the newest operation
- **FAILED** (1201): Update triggered in `Planner.log`, but no update log contains the upgrade operation
- **NO UPDATE** (1001): Fresh M.E.Doc check result, no update
- **ENCODING ERROR** (1204): A Planner log cannot be read, or an update log and nothing else shows an update
- **PLANNER LOG UNRECOGNIZED** (1205): No fresh M.E.Doc check result, or an unknown update record

## Project Structure

```text
medoc-update-check/
├── Run.ps1                          # Universal entry point (DO NOT EDIT per-server)
├── lib/
│   ├── MedocUpdateCheck.psm1        # Core module: update detection, Telegram, Event Log
│   └── ConfigValidation.psm1        # Shared config validators, used by the core module and utils/
├── configs/
│   └── Config.template.ps1          # Template with all configuration options documented
├── utils/
│   ├── Get-TelegramCredentials.ps1  # Reads the encrypted Telegram credentials
│   ├── Setup-Credentials.ps1        # Credential encryption helper
│   ├── Setup-ScheduledTask.ps1      # Task Scheduler automation helper
│   ├── Validate-Config.ps1          # Checks a config file without running the monitor
│   └── Validate-Scripts.ps1         # PowerShell syntax validator
├── tests/
│   ├── Run-Tests.ps1                # Test runner
│   ├── MedocUpdateCheck.Tests.ps1   # Pester test cases
│   ├── Utilities.Tests.ps1          # Pester tests for utility functions and deployment helpers
│   └── test-data/                   # Test data (Windows-1251 encoded, single & multi-phase logs)
├── tools/dev/                       # Developer utilities for filtering M.E.Doc logs
├── docs/analysis/                   # Rationale behind the detection algorithm
├── .github/
│   └── workflows/
│       └── tests.yml                # GitHub Actions CI/CD
├── AGENTS.md                        # This file
├── AGENTS-*.md                      # Specialized agent guides (linked below)
├── CLAUDE.md                        # Points to AGENTS.md
├── GEMINI.md                        # Points to AGENTS.md
├── README.md                        # Human-focused project overview
├── DEPLOYMENT.md                    # Step-by-step deployment procedures
├── CONTRIBUTING.md                  # Human contribution guidelines
├── SECURITY.md                      # Security best practices
├── TESTING.md                       # Human-focused testing guide
├── CODE_OF_CONDUCT.md               # Community guidelines
├── LICENSE                          # Apache 2.0 license
└── NOTICE                           # Attribution
```

## Quick Start for Agents

### 1. Code Standards & Conventions

PowerShell coding style, naming conventions, language features, and removed cmdlets to avoid.

**→ See [AGENTS-CODE-STANDARDS.md](AGENTS-CODE-STANDARDS.md)**

Key points:

- Use PowerShell 7+ modern features (ternary operator, string interpolation, `::new` syntax)
- **NEVER** use removed PS7+ cmdlets: `Get-EventLog`, `Get-WmiObject`, `PSScheduledJob`
- Use `$env:` variables for paths, never hardcode `C:\ProgramData`
- All comments in English
- **CRITICAL:** `Planner.log` uses a 4-digit year (`\d{4}`). `Planner=PID_YYYY-MM-DD.log` (its
  replacement since ~03.04.2026, one file per process) and update log files use 2-digit
  (`\d{2}`). Update logs may be `update_YYYY-MM-DD.log` (old) or `update=PID_YYYY-MM-DD.log`
  (new multi-phase)

### 2. Testing

Test data, Pester syntax, enum usage, and validation procedures.

**→ See [AGENTS-TESTING.md](AGENTS-TESTING.md)**

Key points:

- Add `using module "..\lib\MedocUpdateCheck.psm1"` at top of test files to access enums
- Use `[MedocEventId]::Success` (not hardcoded event ID numbers)
- Test data in `tests/test-data/` is Windows-1251 encoded (NOT UTF-8)
- Use `$script:` scope for BeforeAll variables in Pester
- Run `./tests/Run-Tests.ps1` before committing

### 3. Security & Credentials

PII concerns, credential handling, and security practices.

**→ See [AGENTS-SECURITY.md](AGENTS-SECURITY.md)**

Key points:

- **NEVER** commit real Telegram tokens, chat IDs, server names, or IP addresses
- Use `utils/Setup-Credentials.ps1` for encrypted CMS credentials
- Certificates must meet CMS requirements: Document Encryption EKU, KeyEncipherment usage
- No hardcoded paths (use `$env:ProgramData`, `$env:COMPUTERNAME`, etc.)
- Pre-commit security checklist included

### 4. Documentation Maintenance

Single-source-of-truth principles, avoiding stale documentation, and avoiding duplication.

**→ See [AGENTS-DOCUMENTATION.md](AGENTS-DOCUMENTATION.md)**

Key points:

- **NEVER** hardcode dynamic values (test counts, line counts, versions)
- **Always** reference instead (e.g., "Run `./tests/Run-Tests.ps1` to verify test coverage")
- Reference authors from README.md, license from LICENSE file, versions from git tags
- Avoid line number references in documentation (use function/section names instead)
- Pre-commit documentation checklist included

### 5. Tools & Workflow

Tool selection hierarchy, git workflow, CI/CD setup, and agent interaction guidelines.

**→ See [AGENTS-TOOLS-AND-WORKFLOW.md](AGENTS-TOOLS-AND-WORKFLOW.md)**

Key points:

- Use agent tools first (Read, Grep, Glob), then project tools, then remote CLI, then ask
  for local installation
- All changes go through feature/fix branches with PR-based workflow (no direct main commits)
- Use Conventional Commits format: `<type>(<scope>): <subject>`
- **NEVER** include agent attribution banners in commits
- Complete markdown linting before submitting

## Exit Code Semantics

The `Invoke-MedocUpdateCheck` function returns structured results mapped to exit codes:

- **0** — Normal completion (Success or NoUpdate)
- **1** — Error (configuration, I/O, Telegram issues, logs too old or not understood)
- **2** — UpdateFailed (validation failure)

## Common Pitfalls

### Do's

- Keep update-check logic in `lib/MedocUpdateCheck.psm1` and config validators in `lib/ConfigValidation.psm1`
- Use `Verb-Noun` naming convention
- Test data files are Windows-1251 encoded
- Use `$script:` scope in Pester BeforeAll blocks
- Document why, not what
- Run `./tests/Run-Tests.ps1` to validate work
- Check markdown before submitting changes
- Follow branch strategy (feature/fix branches from main)
- Ask user before installing modules locally
- Use `utils/Setup-Credentials.ps1` for credential encryption
- Implement hybrid ServerName detection (env var or fallback)
- Ensure all credential handling works with SYSTEM user
- **Add `using module` at top of test files to access enum types**
- **Use enum values directly in tests: `[MedocEventId]::Success`** (not hardcoded numbers)

### Don'ts

- Don't use `[datetime]$parameter = $null` (type conversion error)
- Don't commit real credentials or secrets
- Don't edit `Run.ps1` for per-server customization
- Don't assume UTF-8 for M.E.Doc logs
- Don't use deprecated Pester syntax (`-HaveKey`)
- Don't skip markdown linting before submitting
- Don't commit test data in UTF-8 format
- Don't forget blank lines before headings/lists in markdown
- Don't auto-install modules without user permission
- Don't store plain text credentials in config files
- Don't hardcode ServerName in code or configs
- Don't use user-key encryption for credentials (won't work with SYSTEM user)

## Quick Reference: What Agents Should Know

### When Modifying Event ID Logic

Event IDs are centralized in the `MedocEventId` enum in `lib/MedocUpdateCheck.psm1`:

1. **Add new Event IDs to enum first** (in the `MedocEventId` enum definition)
2. **Use enum value in code** instead of hardcoded numbers
3. **Update Test-UpdateOperationSuccess** if function returns new Status/ErrorId combinations
4. **Document in SECURITY.md** - Update Event ID reference tables
5. **Update README.md** - Ensure Event ID range list is complete
6. **Add test case** in `tests/MedocUpdateCheck.Tests.ps1`
7. **Run validation:** `pwsh ./utils/Validate-Scripts.ps1` && `./tests/Run-Tests.ps1`
8. **Verify consistency** across all files

### Validation Before Committing

```powershell
# Step 1: Syntax validation (REQUIRED)
pwsh ./utils/Validate-Scripts.ps1

# Step 2: Run tests
./tests/Run-Tests.ps1

# Step 3: Check markdown
npx markdownlint-cli2 *.md

# Step 4: Code quality (optional)
if (Get-Module -ListAvailable -Name PSScriptAnalyzer) {
    pwsh -NoProfile -Command {
        Import-Module PSScriptAnalyzer -Force
        Invoke-ScriptAnalyzer -Path './lib' -Recurse
    }
}
```

## Links & Resources

**Specialized Agent Guides:**

- [AGENTS-CODE-STANDARDS.md](AGENTS-CODE-STANDARDS.md) - Code style and conventions
- [AGENTS-TESTING.md](AGENTS-TESTING.md) - Testing practices and procedures
- [AGENTS-SECURITY.md](AGENTS-SECURITY.md) - Security and credentials
- [AGENTS-DOCUMENTATION.md](AGENTS-DOCUMENTATION.md) - Documentation maintenance
- [AGENTS-TOOLS-AND-WORKFLOW.md](AGENTS-TOOLS-AND-WORKFLOW.md) - Tools and git workflow

**Human Documentation:**

- [README.md](README.md) - Project overview
- [CONTRIBUTING.md](CONTRIBUTING.md) - Contribution guidelines
- [TESTING.md](TESTING.md) - Testing guide (human-focused)
- [SECURITY.md](SECURITY.md) - Security best practices
- [LICENSE](LICENSE) - Apache 2.0 license

---

**For help or feedback:** Check the main project repository or contact maintainers via
[README.md](README.md#authors)

**Note:** For the latest version, check the git commit history
