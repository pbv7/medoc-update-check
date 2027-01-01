# M.E.Doc Update Status Check

[![Automated Tests](https://github.com/pbv7/medoc-update-check/actions/workflows/tests.yml/badge.svg)](https://github.com/pbv7/medoc-update-check/actions/workflows/tests.yml)

Automated script to monitor M.E.Doc server updates and send Telegram notifications.

## ⚠️ PowerShell 7+ Required

**This tool requires PowerShell 7.0 or later.** PowerShell 5.1 is not supported.

**Why?** The scripts use PowerShell 7 syntax and cmdlets that Windows PowerShell 5.1 does not have.

**Installation:** Follow Microsoft's official [PowerShell Installation Guide](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows).

**Verify installation:**

```powershell
pwsh -Command '$PSVersionTable.PSVersion'
# Expected output: 7.x or higher
```

In Windows PowerShell 5.1 the scripts stop with a `#Requires` version error. Run them in `pwsh`.

## ⚠️ Testing & Platform Support Note

**Intended Platform:** Windows (M.E.Doc servers in production)

**Development & Testing:** Primarily on macOS and Linux with cross-platform PowerShell 7

**Testing Coverage:**

- ✅ Automated tests run on Windows (GitHub Actions)
- ⚠️ Limited testing on real servers (production usage only on developer's servers)
- ⚠️ Windows-specific features (Event Log, Task Scheduler) need broader user validation

**If you use this on Windows servers:** Please report any issues you encounter.
Windows-specific behavior (Event Log integration, Task Scheduler execution, SYSTEM user
context, CMS certificate handling) may benefit from additional testing in your environment
before wide deployment.

See [TESTING.md - Platform Support](TESTING.md) for detailed notes on cross-platform behavior.

---

## 📚 Documentation Map

This project has comprehensive documentation. Choose your entry point based on your role:

| Your Role | Start Here | Learn |
|-----------|-----------|-------|
| **Want to deploy quickly?** | [DEPLOYMENT.md](DEPLOYMENT.md) | Step-by-step setup guide with all deployment options |
| **Want to test changes?** | [TESTING.md](TESTING.md) | Test procedures, message formats, test data |
| **Want to contribute code?** | [CONTRIBUTING.md](CONTRIBUTING.md) | Development guidelines, commit standards, testing |
| **Concerned about security?** | [SECURITY.md](SECURITY.md) | Credential handling, Event Log, best practices |
| **AI coding agent?** | [AGENTS.md](AGENTS.md) | Quick reference (also [CLAUDE.md](CLAUDE.md)/[GEMINI.md](GEMINI.md)) + 5 specialized guides |
| **Need quick overview?** | [README.md](README.md) (you are here) | Project overview, features, example messages |

### AI Agent Guides (For Claude, Gemini, Copilot, Cursor, Codeium, etc.)

Start with [AGENTS.md](AGENTS.md) (or [CLAUDE.md](CLAUDE.md)/[GEMINI.md](GEMINI.md) aliases), then navigate to
specialized guides as needed:

- **[AGENTS-CODE-STANDARDS.md](AGENTS-CODE-STANDARDS.md)** - Code style, naming conventions,
  PS7+ features, removed cmdlets
- **[AGENTS-TESTING.md](AGENTS-TESTING.md)** - Testing procedures, Pester syntax, enum usage
- **[AGENTS-SECURITY.md](AGENTS-SECURITY.md)** - Security best practices, PII concerns,
  credential handling
- **[AGENTS-DOCUMENTATION.md](AGENTS-DOCUMENTATION.md)** - Documentation maintenance, avoiding
  stale docs
- **[AGENTS-TOOLS-AND-WORKFLOW.md](AGENTS-TOOLS-AND-WORKFLOW.md)** - Tool selection, git
  workflow, CI/CD

---

## Quick Start

For complete step-by-step deployment instructions, see [DEPLOYMENT.md](DEPLOYMENT.md).

### 1. Get the Code

Choose one method:

- **Download:** Get the ZIP from [Latest Release](https://github.com/pbv7/medoc-update-check/releases/latest)
- **Copy from local machine:** Use robocopy or RDP file transfer

See [DEPLOYMENT.md - Getting the Code](DEPLOYMENT.md#1-getting-the-code) for details.

### 2. Setup Credentials (SYSTEM User Compatible)

**IMPORTANT:** Store sensitive credentials (BotToken, ChatId) securely. Credentials are
encrypted with CMS (Cryptographic Message Syntax) using a self-signed LocalMachine
certificate and can be read by SYSTEM user in Task Scheduler.

Open PowerShell 7 (`pwsh`) as Administrator on the target server:

```powershell
# Allow the scripts in this window only (the server's policy stays unchanged)
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

cd C:\Apps\medoc-update-check
.\utils\Setup-Credentials.ps1
```

This will:

- ✅ Create self-signed certificate in LocalMachine store (if missing)
- ✅ Prompt for Bot Token and Chat ID
- ✅ Encrypt credentials using CMS with 2048-bit RSA key
- ✅ Save to `$env:ProgramData\MedocUpdateCheck\credentials\telegram.cms`
- ✅ Restrict file permissions (SYSTEM + Administrators only)
- ✅ Replace the certificate if it expires within 30 days (checked only when you run this script)

**Non-interactive setup** (for scripted deployment):

```powershell
.\utils\Setup-Credentials.ps1 -BotToken "123456:ABC..." -ChatId "-1001234567890"
```

### 3. Configure for Your Servers

Choose the number of servers you need to monitor:

#### Single Server Setup

Copy and edit the template with your actual server hostname:

```powershell
# Copy using your server's hostname automatically
cp configs/Config.template.ps1 "configs/Config-$env:COMPUTERNAME.ps1"
```

The config file includes:

- **Hybrid ServerName auto-detection** (uses environment variable or computer name)
- **Automatic credential loading** from encrypted credentials file

```powershell
# ServerName auto-detection (default, recommended)
# Priority (first match wins):
# 1. Explicit override (uncomment if you need custom name):
# $serverName = "MY_SERVER_NAME"
# 2. $env:MEDOC_SERVER_NAME environment variable (if set by admin/automation)
# 3. $env:COMPUTERNAME - Windows hostname (fallback)

# Credentials are automatically loaded from encrypted CMS file:
# $env:ProgramData\MedocUpdateCheck\credentials\telegram.cms
```

Minimal config needed:

```powershell
$telegramCredsPath = "$env:ProgramData\MedocUpdateCheck\credentials\telegram.cms"
$telegramCreds = & "$PSScriptRoot\..\utils\Get-TelegramCredentials.ps1" -Path $telegramCredsPath

$config = @{
    ServerName = $env:COMPUTERNAME  # Auto-detected
    MedocLogsPath = "D:\MedocSRV\LOG"  # Directory containing the Planner and update log files
    BotToken = $telegramCreds.BotToken  # Loaded from encrypted file
    ChatId = $telegramCreds.ChatId      # Loaded from encrypted file

    # Optional: checkpoint file location
    # If not specified, uses $env:ProgramData\MedocUpdateCheck\checkpoints\
    # LastRunFile = "$env:ProgramData\MedocUpdateCheck\checkpoints\last_run_server01.txt"
}
```

#### Multiple Servers Setup

For each server you want to monitor:

1. **Copy template with server hostname:**

   ```powershell
   # Copy using your server's hostname automatically
   cp configs/Config.template.ps1 "configs/Config-$env:COMPUTERNAME.ps1"
   ```

2. **Edit with your server settings:**

   ```powershell
   # Edit: MedocLogsPath (path to M.E.Doc logs directory), any server-specific options
   ```

3. **Create Task Scheduler task:**

   ```powershell
   .\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"
   ```

Repeat for each server. Example:

```powershell
# Server 1 - On MAINOFFICE server:
cp configs/Config.template.ps1 "configs/Config-$env:COMPUTERNAME.ps1"
# ... edit the config file ...
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"

# Server 2 - On WAREHOUSE server:
cp configs/Config.template.ps1 "configs/Config-$env:COMPUTERNAME.ps1"
# ... edit the config file ...
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"
```

Each server needs:

- Its own config file (copy from template, customize)
- A separate Task Scheduler task that calls the specific config
- (Checkpoint files are auto-created in: `$env:ProgramData\MedocUpdateCheck\checkpoints\`)

For detailed Task Scheduler setup, see [DEPLOYMENT.md - Step 5: Create Scheduled Task](DEPLOYMENT.md#-step-5-create-scheduled-task).

## Configuration

Each server config is created by copying `configs/Config.template.ps1` and customizing it for your server.

### Required Settings

| Setting | Description | Example |
|---------|-------------|---------|
| `ServerName` | Display name in Telegram messages | `"YOUR_SERVER_NAME"` |
| `MedocLogsPath` | Path to M.E.Doc logs directory | `"D:\MedocSRV\LOG"` (contains the Planner and update log files) |
| `BotToken` | Telegram bot API token from BotFather | `"NUMERIC_ID:ALPHANUMERIC_TOKEN"` (keep private!) |
| `ChatId` | Telegram chat or channel ID | `"YOUR_CHAT_ID_HERE"` (positive or negative number) |

### Optional Settings

| Setting | Default | Description |
|---------|---------|-------------|
| `LastRunFile` | Auto-generated | Checkpoint file path for tracking processed updates (prevents duplicate notifications). If not provided, auto-generated in `$env:ProgramData\MedocUpdateCheck\checkpoints\last_run_SANITIZED_SERVERNAME.txt` |
| `EncodingCodePage` | 1251 | Log file encoding (1251=Windows-1251, 65001=UTF-8) |
| `MaxUpdateCheckAgeHours` | 25 | How old the newest M.E.Doc update check result in the logs may be. Increase it only if M.E.Doc on this server checks for updates less than once a day |
| `EventLogSource` | "M.E.Doc Update Check" | Windows Event Log source name |

### LastRunFile Auto-Generation

When `LastRunFile` is not specified, the script automatically generates the checkpoint filename by sanitizing the `ServerName`:

- **Sanitization Rule:** Letters (including Cyrillic), digits, underscores and hyphens are kept; spaces are replaced with underscores
  - Example: `MEDOC-SRV01` → `last_run_MEDOC-SRV01.txt` (hyphen preserved)
  - Example: `MAIN OFFICE` → `last_run_MAIN_OFFICE.txt` (space replaced)
  - Example: `СервМедок` (Cyrillic) → `last_run_СервМедок.txt` (kept)
- **Allowed in `ServerName`:** letters, digits, underscores, hyphens and spaces. Other characters (such as `@` or `#`) are
  rejected with Event ID 1101

- **Directory (Windows):** `$env:ProgramData\MedocUpdateCheck\checkpoints\`
  - Default: `C:\ProgramData\MedocUpdateCheck\checkpoints\`
- **Directory (Linux/macOS):**
  - `$XDG_DATA_HOME/MedocUpdateCheck/checkpoints/` if XDG_DATA_HOME is set
  - Otherwise: `$HOME/.local/share/MedocUpdateCheck/checkpoints/`
- **Auto-created:** Directory and file are automatically created on first run
- **Permissions (Windows):** Inherited from `$env:ProgramData` (the script does not restrict them)

## Getting Telegram Credentials

For comprehensive instructions on obtaining and securely storing Telegram credentials, see [SECURITY.md - Credentials You Need to Provide](SECURITY.md#credentials-you-need-to-provide).

### 1. Create Bot with BotFather

- Open Telegram and find [@BotFather](https://t.me/botfather)
- Send `/newbot`
- Follow instructions to create bot
- Copy the **Bot Token** (format: `NUMERIC_ID:ALPHANUMERIC_TOKEN` - KEEP THIS PRIVATE!)

### 2. Get Chat ID

#### Option A: Private Chat

- Send message to your bot
- Visit: `https://api.telegram.org/bot{YOUR_BOT_TOKEN}/getUpdates`
- Look for `"chat":{"id":YOUR_CHAT_ID}` in the response

#### Option B: Channel/Group

- Add bot to channel/group as administrator
- Send message to channel
- Visit: `https://api.telegram.org/bot{YOUR_BOT_TOKEN}/getUpdates`
- Channel ID format: negative number (e.g., `-1001234567890`)
- Copy the chat ID from the response

**Next:** Use `Setup-Credentials.ps1` to securely encrypt these values (see [SECURITY.md](SECURITY.md#secure-credential-storage-system-user-compatible))

## Error Handling

### Console Errors (when run manually)

```powershell
# Run with your config using server's hostname
.\Run.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"
```

The exit code is in `$LASTEXITCODE` (see [Exit Codes](#exit-codes)).

### Windows Event Log (when run from Task Scheduler)

Check results and errors are written to Windows Event Log. View events in Event Viewer:

```text
Event Viewer → Windows Logs → Application → Filter by Source: "M.E.Doc Update Check"
```

If the exit code is 1 and there is no event, the script stopped before the module was loaded (for example, the config file
was not found). Run `Run.ps1` manually to see the error.

**Event ID Reference:**

For complete Event ID reference with troubleshooting steps, see [SECURITY.md - Event ID Reference](SECURITY.md#event-id-reference).

**Event ID Categories:**

- **1000-1099** - Normal flow (success, no update)
- **1100-1199** - Configuration errors (missing keys, invalid values)
- **1200-1299** - Environment/filesystem errors (missing or unknown logs, directory issues)
- **1300-1399** - Update validation failures (missing markers)
- **1400-1499** - Notification errors (Telegram API, send failures)
- **1500-1599** - Checkpoint/state persistence errors
- **1900+** - Unexpected/general errors

### PowerShell Event Log Queries

For comprehensive Event Log query examples (view recent, errors, specific dates, etc.), see [TESTING.md - Event Log Query Examples](TESTING.md#event-log-query-examples).

## Deploying to Multiple Servers

### Same Folder, Multiple Configs (Recommended)

When monitoring multiple M.E.Doc servers from one location:

```powershell
# Copy folder once to shared location or local folder
robocopy "C:\Source\MedocUpdateCheck" "\\YOUR_SERVER_NAME\C$\Script\MedocUpdateCheck" /E
```

**Set a unique `$serverName` in each config.** The checkpoint file is named after it, so configs with the same name share one
checkpoint and updates are missed.

Then create one Task Scheduler task per config, each with its own `-TaskName`. Choose a time at least two hours after M.E.Doc's own
nightly update check. An earlier run can report an update as failed because it is still in progress (the next run then sends
`UPDATE OK`), and can notice a missed M.E.Doc check only a day later:

```powershell
# Task 1: Main Office at 08:00
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-MainOffice.ps1" -TaskName "M.E.Doc Check - MainOffice" -ScheduleTime "08:00"

# Task 2: Warehouse at 08:05
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-Warehouse.ps1" -TaskName "M.E.Doc Check - Warehouse" -ScheduleTime "08:05"
```

### Each Server on Its Own Computer

Copy the entire folder to each server and use the default config:

```powershell
# Copy to MainOffice server
robocopy "C:\Source\MedocUpdateCheck" "\\MAINOFFICE\C$\Script\MedocUpdateCheck" /E

# Copy to Warehouse server
robocopy "C:\Source\MedocUpdateCheck" "\\WAREHOUSE\C$\Script\MedocUpdateCheck" /E

# On each server, copy Config.template.ps1 to Config-$env:COMPUTERNAME.ps1 (automatic hostname) and customize
# Then create one Task Scheduler task per server using the customized config
```

### Future - Refactor to Shared Module

When ready to manage code from one location:

- Place the `lib/` folder (both modules) on SMB share
- Each server keeps `Run.ps1`, `configs/` and `utils/`
- Module references network path
- Single code update affects all servers

## Troubleshooting

### "Not Digitally Signed" Error

Windows blocks unsigned scripts that you start by hand. The scheduled task is not affected. Allow them in the current window only:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
```

Keep `-Scope Process`: without it, the command changes the policy for the whole server. A policy set through Group Policy overrides it.

### Script Won't Run from Task Scheduler

- ✓ Check that `$env:ProgramData\MedocUpdateCheck\checkpoints\last_run_<ServerName>.txt` can be written
- ✓ Check log file path is accessible from that server
- ✓ Check bot token and chat ID are correct
- ✓ Run task as SYSTEM or elevated account

### No Messages in Telegram

- Re-run `Setup-Credentials.ps1` if the bot token or chat ID may be wrong
- Check chat ID is correct (test manually with curl or Postman)
- Verify bot has permission to send messages to the chat/channel
- Check Windows Event Log for errors (see SECURITY.md - Event ID Reference for complete list)
- Test API manually: Replace `{YOUR_BOT_TOKEN}` and `{YOUR_CHAT_ID}` with actual values:

  ```bash
  curl https://api.telegram.org/bot{YOUR_BOT_TOKEN}/sendMessage -d chat_id={YOUR_CHAT_ID} -d text="test"
  ```

### "CHECK NOT RELIABLE" Message

Read the reason in the message first. See [Example Telegram Messages](#example-telegram-messages) for what it means. Then:

- Event ID 1101 or 1200: check that `MedocLogsPath` exists and holds the Planner logs
- Event ID 1204: check that SYSTEM can read the log files. If an update log cannot be repaired, check the M.E.Doc version by hand and
  set the checkpoint as shown below
- Event ID 1205 once: M.E.Doc missed its nightly update check. Check its Planner
- Event ID 1205 every day: open the newest log in `MedocLogsPath` and compare its name and lines with
  [Log File Requirements](#log-file-requirements). If M.E.Doc checks for updates less than once a day on this server, increase
  `MaxUpdateCheckAgeHours`
- "Unknown update record" in the reason: check the M.E.Doc version by hand. If everything is fine, set the checkpoint to the
  current time. The script then ignores this record:

  ```powershell
  Get-Date -Format 'dd.MM.yyyy HH:mm:ss' | Set-Content "$env:ProgramData\MedocUpdateCheck\checkpoints\last_run_<ServerName>.txt"
  ```

### Wrong Update Status Reported

- Check log file path is correct
- Check log file encoding matches (1251 vs 65001)
- Manually review the newest `Planner=PID_YYYY-MM-DD.log` (or `Planner.log` on older M.E.Doc versions) in `D:\MedocSRV\LOG`

### Module Load Errors

- Ensure `lib` folder exists with `MedocUpdateCheck.psm1` and `ConfigValidation.psm1`
- Check file is not corrupted
- Try: `Import-Module ".\lib\MedocUpdateCheck.psm1" -Force`

## Manual Testing

```powershell
# Navigate to script folder
cd "C:\Script\MedocUpdateCheck"

# Test configuration loads correctly
. ".\configs\Config-$env:COMPUTERNAME.ps1"
$config

# Test module loads
Import-Module ".\lib\MedocUpdateCheck.psm1" -Force
Get-Module MedocUpdateCheck

# Test update check function (2-marker validation)
Test-UpdateOperationSuccess -MedocLogsPath "D:\MedocSRV\LOG"

# Run entire check with server's hostname
.\Run.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"

# Check Event Log (PowerShell 7+)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
} -MaxEvents 5
```

## Log File Requirements

### Expected Log Format

M.E.Doc writes two kinds of logs: Planner logs and update execution logs.

#### Planner Log (Update Planning Log)

M.E.Doc uses two naming conventions for Planner logs:

- **Legacy (single file):** `Planner.log`
- **Multi-file (since ~03.04.2026):** `Planner=PID_YYYY-MM-DD.log` — separate file per process

The old `Planner.log` can stay on disk after the switch. The script reads both formats and uses the newest update trigger.

Legacy format, 4-digit year (DD.MM.YYYY):

```text
dd.MM.yyyy H:mm:ss Event Text
24.09.2025 5:00:00 Нові оновлення відсутні
25.09.2025 5:00:00 Завантаження оновлення ezvit.11.02.183-11.02.184.upd
25.09.2025 5:07:12 Операція виконана успішно
```

Multi-file format, 2-digit year (DD.MM.YY) with milliseconds, thread ID, level and source:

```text
dd.MM.yy HH:mm:ss.mmm XXXXXXXX LEVEL Planner Event Text
20.11.25 05:10:00.200 00000010 WARNING Planner Перевірка оновлення
20.11.25 05:10:04.300 00000010 WARNING Planner Завантаження оновлення ezvit.11.02.186-11.02.187.upd
```

A file stays open past midnight, so it can also hold lines from the day after the date in its name.

M.E.Doc checks for updates once a day and logs the result: a downloaded `.upd` package, or `Нові оновлення відсутні` ("no new
updates"). The script reports `NO UPDATE` only if it finds such a result that is fresh enough. Otherwise it reports
`CHECK NOT RELIABLE`, because a new log name, format, encoding or text would otherwise look like a quiet day.

#### Update Execution Log

M.E.Doc uses two naming conventions for update execution logs:

- **Legacy (single-phase):** `update_YYYY-MM-DD.log` — one file per update
- **Multi-phase (since ~17.02.2026):** `update=PID_YYYY-MM-DD.log` — separate file per phase (Extraction, Self-update, Upgrade)

The `Find-UpdateLogFile` function handles discovery of both formats with automatic fallback.

M.E.Doc writes every update to these logs, whoever started it. So the script also finds updates that the Planner logs do not name:
updates started by hand, and updates that finished after an earlier check.

```text
dd.MM.yy H:mm:ss.mmm XXXXXXXX LEVEL Message
25.09.25 11:32:14.150 00000001 INFO    IsProcessCheckPassed DI: True, AI: True
25.09.25 11:45:15.200 00000001 INFO    Службу ZvitGrp запущено з підвищенням прав
25.09.25 11:47:15.300 00000001 INFO    Версія програми - 184
```

**Timestamp format:** 2-digit year (DD.MM.YY) with milliseconds
**Log fields:** 2-digit year, milliseconds, 8-digit ID, log level, message

**Note:** Only the legacy `Planner.log` uses 4-digit years. `Planner=PID` files and update execution
logs use 2-digit years (25.09.2025 and 25.09.25 both mean 25 September 2025).

### Encoding

- Default: Windows-1251 (Cyrillic)
- Override in Config.ps1 if different

## Example Telegram Messages

Telegram messages use English with structured data for clarity and international compatibility. Emoji provide quick visual status indication.

For detailed message format examples, see [TESTING.md - Message Format Reference](TESTING.md#message-format-reference).

### ✅ Update Successful

```text
✅ UPDATE OK | MY-MEDOC-SERVER
Version: 11.02.183 → 11.02.184
Started: 28.10.2025 05:15:23
Completed: 28.10.2025 05:17:20
Duration: 1 min 57 sec
Checked: 28.10.2025 12:33:45
```

An update started by hand is reported too. M.E.Doc does not log its old version, so the message shows only the last part of the new
one, for example `Version: 184`.

Each update is reported once. If there were several updates since the last check, only the newest one is reported.

### ❌ Update Failed

When update validation fails (missing required markers), Telegram notification shows:

```text
❌ UPDATE FAILED | MY-MEDOC-SERVER
Version: 11.02.183 → 11.02.184
Started: 28.10.2025 11:32:14
Failed at: 28.10.2025 11:47:15
Reason: Missing required markers: Version confirmation
Checked: 28.10.2025 11:50:06
```

The reason explains which markers were missing:

- "Missing required markers: Version confirmation" - Update completed but version confirmation not found
- "Missing required markers: Completion marker" - Update operation did not finish properly
- "Update log file not found (...)" - M.E.Doc downloaded the update, but no log of the upgrade exists

If the update succeeds later, the next check sends `UPDATE OK`. It does not matter whether M.E.Doc finished it or somebody repeated it
by hand. Without a new attempt, the next check does not repeat `UPDATE FAILED`.

A failed update that was started by hand shows `Version: unknown`, because M.E.Doc does not log which version it tried to install. An
update started by hand that ends on the version you already had counts as failed too.

Windows Event Log receives additional details with marker status for automated alerting.

### ℹ️ No Updates

```text
ℹ️ NO UPDATE | MY-MEDOC-SERVER
Checked: 28.10.2025 12:33:45
```

### ⚠️ Check Not Reliable

```text
⚠️ CHECK NOT RELIABLE | MY-MEDOC-SERVER
Reason: No M.E.Doc update check result in the Planner logs for the last 25 hours (last one: 27.10.2025 05:00:02). M.E.Doc did not finish its update check, or its logs changed.
Checked: 28.10.2025 12:33:45
```

The script cannot say whether M.E.Doc was updated. Typical reasons:

- M.E.Doc did not check for updates, or its check failed: open M.E.Doc and check the version and the Planner
- M.E.Doc changed its log names or format: the script needs an update. The message names new files that look like Planner logs
- The logs folder is missing or cannot be read

The message repeats until M.E.Doc logs a result that the script understands. Until then the checkpoint does not move, so updates from
this period are still found if the script is fixed first.

If M.E.Doc logs a normal result again by itself, the next message names the unclear period once in an extra `⚠️` line. Check the
M.E.Doc version by hand then, because the script does not look at this period again:

```text
ℹ️ NO UPDATE | MY-MEDOC-SERVER
⚠️ No M.E.Doc update check result between 26.10.2025 05:00 and 28.10.2025 05:00. Check the M.E.Doc version by hand.
Checked: 28.10.2025 12:33:45
```

`UPDATE OK` and `UPDATE FAILED` also get an extra `⚠️` line if other log records are missing or unclear, or if another update log cannot
be read. For example, M.E.Doc changed its Planner logs, but the update log still shows a finished update.

## Module Functions

The M.E.Doc Update Check module exports these functions for use in custom scripts:

### Core Functions

**`Test-UpdateOperationSuccess`** - Analyzes M.E.Doc logs to determine if an update succeeded

Returns status object with fields:

- `Status`: "Success", "Failed", "NoUpdate", or "Error"
- `ErrorId`: MedocEventId enum value (1000-1900+) for categorizing the result
- For **Success/Failed**: Includes version info, timestamps, marker detection results, and reason text. For an update started by hand,
  `FromVersion` is `$null` and `ToVersion` is only the last part of the version, or `unknown`
- For **NoUpdate**: Status + ErrorId + message
- For **Success/Failed/NoUpdate**: `CheckpointTime`, the `-SinceTime` value for the next check, and `Warning` if some log records are
  missing or unclear
- For **Error**: Status + ErrorId + error Message

Supports checkpoint filtering (`-SinceTime` parameter) to avoid processing same updates twice. `-CheckTime` sets the time to
compare the logs with (default: now), which is needed for old logs.

**`Invoke-MedocUpdateCheck`** - Main orchestration function

- Calls Test-UpdateOperationSuccess to get update status
- Formats messages for Telegram and Event Log based on status
- Sends the Telegram notification (up to 4 attempts if Telegram cannot be reached), then saves the checkpoint
- If the check fails, sends `CHECK NOT RELIABLE` with the reason and keeps the checkpoint
- Writes to Windows Event Log with appropriate EventId (using MedocEventId enum)
- Returns an object with `Outcome` ("Success", "NoUpdate", "UpdateFailed" or "Error"), `EventId`, `NotificationSent` and `UpdateResult`

### Formatting Functions

**`Format-UpdateTelegramMessage`** - Creates Telegram notification text based on status

Returns based on status:

- **Success**: `✅ UPDATE OK | ServerName\nVersion: X → Y\nStarted: time\nCompleted: time\nDuration: X min Y sec\nChecked: time`
- **NoUpdate**: `ℹ️ NO UPDATE | ServerName\nChecked: time` (informational, not an error)
- **Failed**: `❌ UPDATE FAILED | ServerName\nVersion: X → Y\nStarted: time\nFailed at: time\nReason: [reason]\nChecked: time`
- **Error**, an unknown status or `$null`: `⚠️ CHECK NOT RELIABLE | ServerName\nReason: [reason]\nChecked: time`
- If the old version is not known: `Version: Y`
- If the result has a `Warning`: an extra line `⚠️ [warning]` before `Checked`

**`Format-UpdateEventLogMessage`** - Creates Event Log entry text based on status

Returns key=value format based on status:

- **Success**: `Server=X | Status=UPDATE_OK | FromVersion=X | ToVersion=Y | UpdateStarted=time | UpdateCompleted=time | Duration=X | CheckTime=time`
- **NoUpdate**: `Server=X | Status=NO_UPDATE | CheckTime=time`
- **Failed**: `Server=X | Status=UPDATE_FAILED | FromVersion=X | ToVersion=Y | UpdateStarted=time | MarkerV=... |
  MarkerC=... | OpFound=... | Reason=[reason] | CheckTime=time`
- **Error**, an unknown status or `$null`: `Server=X | Status=CHECK_NOT_RELIABLE | Reason=[reason] | CheckTime=time`
- If the result has a `Warning`: an extra field `Warning=[warning]` before `CheckTime`

Errors in the server name or the Telegram settings are logged as plain text and cannot be sent to Telegram.

### Utility Functions

**`Get-VersionInfo`** - Extracts version information from M.E.Doc logs

- Parses version strings like "11.02.185-11.02.186.upd"
- Returns object with FromVersion and ToVersion properties

**`Write-EventLogEntry`** - Writes messages to Windows Event Log with structured EventId

- Accepts Message (required) and EventId (MedocEventId enum value preferred, defaults to 1000)
- Creates event source if missing (requires admin)
- Logs with appropriate level (Information/Warning/Error)
- Respects platform limitations (non-Windows systems safely skip Event Log)
- EventLog entries use centralized MedocEventId enum for consistent event filtering and monitoring

### Event ID Reference (Quick Lookup)

All Event Log entries use standardized EventIDs for monitoring and troubleshooting. For complete details, see [SECURITY.md - Event ID Reference](SECURITY.md#event-id-reference):

**Quick Reference:**

| ID | Status | Meaning |
|---|---|---|
| **1000** | ✅ Info | Update completed successfully |
| **1001** | ℹ️ Info | No update detected (normal) |
| **1100-1101** | ❌ Error | Configuration errors (1101 is a warning for an invalid `EncodingCodePage` or `MaxUpdateCheckAgeHours`) |
| **1200-1205** | ❌ Error | Filesystem/environment errors, including logs that are not understood (1205) |
| **1302** | ❌ Error | Update validation failures |
| **1400-1401** | ❌ Error | Telegram/notification errors |
| **1500** | ❌ Error | Checkpoint write failed |
| **1900** | ❌ Error | Unexpected/general error |

**For detailed explanations and troubleshooting steps for each EventID, see [SECURITY.md - Event ID Reference](SECURITY.md#event-id-reference).**

---

## Features

- ✅ Analyzes M.E.Doc log files
- ✅ Determines update success/failure
- ✅ Sends Telegram notifications
- ✅ Checkpoint-based filtering (avoids duplicates)
- ✅ Windows Event Log integration
- ✅ Graceful error handling
- ✅ Configurable encoding (Windows-1251, UTF-8, etc.)
- ✅ Single-server deployment model
- ✅ Ready for SMB-based shared module (future iteration)

## Documentation

For different audiences, see:

- **[DEPLOYMENT.md](DEPLOYMENT.md)** - Step-by-step deployment checklist for production (start
  here!)
- **[SECURITY.md](SECURITY.md)** - Security procedures, credential management, and best
  practices
- **[TESTING.md](TESTING.md)** - How to run tests and validate the system
- **[CONTRIBUTING.md](CONTRIBUTING.md)** - How to contribute to this project (code standards,
  testing, documentation, git practices - for developers and community members)

## Version & Release History

For detailed release notes and version history, check [GitHub Releases](https://github.com/pbv7/medoc-update-check/releases).

View available versions:

```powershell
# See all released versions
git tag -l

# See current version
git describe --tags
```

---

## Glossary

Common terms used throughout this project and documentation:

- **M.E.Doc** - Ukrainian enterprise accounting and tax software (target application being monitored)

- **Server / Target Server** - Windows server running M.E.Doc software that we monitor for updates

- **Update** - M.E.Doc software version change (e.g., from version 11.02.183 to 11.02.184)

- **Event Log / Application Event Log** - Windows Application Event Log where script writes status messages (viewable in Event Viewer)

- **Telegram** - Messaging platform used to send notifications about updates (separate from Event Log)

- **Telegram Message** - Human-readable notification sent via Telegram with emoji and structured text (e.g., "✅ UPDATE OK")

- **Event Log Message** - Structured key=value format message written to Windows Event Log (machine-readable, for compliance)

- **Update Check Result** - Line in the Planner log that M.E.Doc writes after its own nightly check for updates: a downloaded
  package or "no new updates". The script needs a fresh one to report `NO UPDATE`

- **Checkpoint / Checkpoint File** - Stores the time up to which the M.E.Doc logs were checked and reported to Telegram, to
  prevent duplicate notifications and missed updates

- **Config File** - Server-specific configuration file (Config-ComputerName.ps1) containing
  server name and log path; Telegram credentials are loaded from the encrypted file

- **CMS / Cryptographic Message Syntax** - Certificate-based encryption method used to encrypt
  Telegram credentials at machine level (supported by Windows Task Scheduler SYSTEM user)

- **Self-signed Certificate** - X.509 certificate generated locally for encrypting
  credentials; stored in LocalMachine certificate store with 5-year validity and
  NonExportable private key

- **Task Scheduler** - Windows service that runs this script on a schedule (daily, weekly, etc.)

- **SYSTEM User** - Special Windows account used by Task Scheduler for running scheduled tasks with elevated permissions

- **Windows-1251 Encoding** - Cyrillic character encoding used by M.E.Doc logs (not UTF-8)

- **PowerShell 7+** - Modern PowerShell version (required, not PowerShell 5.1)

- **Get-WinEvent** - PowerShell 7+ cmdlet for reading Event Log (replacement for deprecated Get-EventLog)

---

## Authors

- **Bohdan Potishuk** - Lead developer
- **Dmytro Kravchuk** - Co-author

## License

This project is licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE) file for details.

This project includes a [NOTICE](NOTICE) file with additional information about dependencies and credits.

### Exit Codes

`Run.ps1` returns exit codes for Task Scheduler alerting:

- **0** — Update check completed normally (Success or NoUpdate)
- **1** — Operational or configuration error
- **2** — Update detected but validation failed

Operators should configure alerts on exit codes 1 and 2. For detailed documentation, see [DEPLOYMENT.md - Exit Codes for Task Scheduler Alerts](DEPLOYMENT.md#exit-codes-for-task-scheduler-alerts).
