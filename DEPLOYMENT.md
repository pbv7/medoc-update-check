# Deployment Checklist for M.E.Doc Update Check

This document provides a step-by-step checklist for deploying M.E.Doc Update Check to production servers.

**Related Documentation:**

- **Quick overview?** See [README.md](README.md)
- **Security & credentials details?** See [SECURITY.md](SECURITY.md)
- **Testing & validation?** See [TESTING.md](TESTING.md)
- **Troubleshooting?** See [README.md - Troubleshooting](README.md#troubleshooting) and [SECURITY.md - Event ID Reference](SECURITY.md#event-id-reference)

---

## 1. Getting the Code

### ☐ Download Latest Release

Visit the [Latest Release page](https://github.com/pbv7/medoc-update-check/releases/latest) and download the ZIP file.

**You can download either:**

- **On target server** (for single server deployment) → extract to `C:\Apps\medoc-update-check`
- **On your workstation** (for multi-server deployment) → extract locally, then copy to servers in Step 1

---

## 2. Pre-Deployment Requirements

**Complete these steps BEFORE deploying to any server.**

### ☐ 2.1 Telegram Bot & Chat ID Setup

You need a Telegram bot token and chat ID for notifications.

#### Create Telegram Bot

```powershell
# Instructions:
# 1. Open Telegram → Search for @BotFather
# 2. Send: /newbot
# 3. Follow prompts to create bot
# 4. Copy Bot Token (format: 123456:ABCD...)
# 5. Save to secure location (NOT in code or configs)
```

#### Get Telegram Chat ID

```powershell
# Instructions:
# 1. Send a test message to your bot
# 2. Visit: https://api.telegram.org/bot{YOUR_BOT_TOKEN}/getUpdates
# 3. Find: "chat":{"id":YOUR_CHAT_ID}
# 4. Save Chat ID (positive for private, negative for channel)
```

**References:**

- See [SECURITY.md - Telegram Bot Token](SECURITY.md#1-telegram-bot-token) for detailed instructions
- See [README.md - Getting Telegram Credentials](README.md#getting-telegram-credentials) for visual guide
- See [SECURITY.md - Telegram Chat ID](SECURITY.md#2-telegram-chat-id) for detailed instructions

### ☐ 2.2 Environment Checklist

Verify your environment meets requirements:

- ☐ Windows Server (2016 or later)
- ☐ PowerShell 7.0 or later installed

**Check PowerShell version:**

```powershell
pwsh -Command '$PSVersionTable.PSVersion'
# Expected output: 7.x or higher
```

If not installed, follow [Microsoft's Installation Guide](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows).

- ☐ Access to M.E.Doc logs directory on target server
- ☐ Network access to Telegram API (api.telegram.org)
- ☐ Administrator access to target server (for setup only)

### ☐ 2.3 Task Scheduler Principal

For automated scheduling, the script runs as:

- **SYSTEM user** (Recommended)
  - No credential management needed
  - Works for local log file access on the server
  - Highest privilege level for Task Scheduler

---

## 3. Single Server Deployment

Follow these steps sequentially for each server.

### ☐ Step 1: Get Files to Target Server

Choose the method that matches where you downloaded in Section 1:

#### If Downloaded on Target Server

Files should already be at `C:\Apps\medoc-update-check` - skip to verification below.

#### If Downloaded on Local Workstation

Copy files to target server:

```powershell
# From your local machine, copy to target server via network share
robocopy "C:\Apps\medoc-update-check" "\\TARGET_SERVER\C$\Apps\medoc-update-check" /E

# Or use RDP/File Explorer to copy manually
```

**Verify files copied correctly:**

- ☐ `Run.ps1` exists
- ☐ `lib\MedocUpdateCheck.psm1` exists
- ☐ `configs\Config.template.ps1` exists
- ☐ `utils\Setup-Credentials.ps1` exists
- ☐ `utils\Setup-ScheduledTask.ps1` exists

**References:**

- See [README.md - Quick Start - Step 1](README.md#1-get-the-code)

### ☐ Step 2: Setup Credentials Securely

Run on the target server as Administrator:

```powershell
# Open PowerShell 7 (pwsh) as Administrator

# Allow the scripts in this window only (the server's policy stays unchanged)
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

cd C:\Apps\medoc-update-check

# Interactive mode (prompts for credentials)
.\utils\Setup-Credentials.ps1

# OR non-interactive mode
.\utils\Setup-Credentials.ps1 -BotToken "YOUR_BOT_TOKEN" -ChatId "YOUR_CHAT_ID"
```

Repeat the `Set-ExecutionPolicy` line in every new window before you run a script from the steps below. Without it, Windows can
refuse to start the script ("not digitally signed"). Keep `-Scope Process`, or the change applies to the whole server.

#### Verify Setup

- ☐ Script completes without errors
- ☐ Certificate created: `Cert:\LocalMachine\My` (CN=M.E.Doc Update Check Credential Encryption)
- ☐ File created: `$env:ProgramData\MedocUpdateCheck\credentials\telegram.cms`
- ☐ Output shows "✅ Credentials Setup Complete!"

#### What It Does

- ✅ Creates self-signed certificate in LocalMachine store (if missing)
- ✅ Encrypts credentials with CMS using certificate public key
- ✅ Works with SYSTEM user in Task Scheduler
- ✅ Restricts file permissions (SYSTEM + Administrators only)

**References:**

- See [SECURITY.md - Secure Credential Storage](SECURITY.md#secure-credential-storage-system-user-compatible)
- See [README.md - Quick Start - Step 2](README.md#2-setup-credentials-system-user-compatible)

### ☐ Step 3: Configure Server Settings

Run on the target server as Administrator:

Copy and customize the config template for your server:

```powershell
# Change to the medoc-update-check folder
cd C:\Apps\medoc-update-check

# Copy the template using your server's hostname automatically
# No need to manually type your server name - it uses $env:COMPUTERNAME
cp configs\Config.template.ps1 "configs\Config-$env:COMPUTERNAME.ps1"
```

**Now edit the config file** `configs\Config-$env:COMPUTERNAME.ps1` and update:

```powershell
# Update this line with actual path to M.E.Doc logs directory
MedocLogsPath = "D:\MedocSRV\LOG"  # ← Change this to your actual logs path

# Optional: Set custom server name (if not using auto-detect)
# Uncomment and modify:
# $serverName = "MY_CUSTOM_SERVER_NAME"

# Leave credentials as-is (auto-loaded from encrypted file)
# DO NOT edit BotToken or ChatId here
```

#### How It Works

The `$env:COMPUTERNAME` variable automatically gets your server's hostname, so the config filename will match your server name:

- If server name is `MAINOFFICE-01` → creates `Config-MAINOFFICE-01.ps1`
- If server name is `WAREHOUSE-DB` → creates `Config-WAREHOUSE-DB.ps1`
- If server name is `BRANCH-02` → creates `Config-BRANCH-02.ps1`

This automatically creates descriptive filenames that identify which config belongs to which server without manual typing.

#### Configuration Verification

- ☐ MedocLogsPath is correct
- ☐ Path is accessible from SYSTEM user context
- ☐ File contains no plain text credentials

#### ServerName Options

- ☐ Auto-detect from `$env:COMPUTERNAME` (default)
- ☐ Auto-detect from `$env:MEDOC_SERVER_NAME` if set
- ☐ Explicit override in config (uncomment line)

**References:**

- See [SECURITY.md - Server Name Configuration Strategy](SECURITY.md#server-name-configuration-strategy)
- See [README.md - Quick Start - Step 3](README.md#3-configure-for-your-servers)

### ☐ Step 4: Test Manually

Run the script as Administrator to verify it works:

```powershell
cd C:\Apps\medoc-update-check
.\Run.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"
```

#### Expected Results

- ☐ Script runs without errors
- ☐ Telegram message received in your chat
- ☐ Event Log entry created (Event ID 1000 = success, or 1001 for no update)
- ☐ The message is not `CHECK NOT RELIABLE`

#### Troubleshooting Steps

- If no Telegram message: Check Event Log for errors (Event ID 1400-1401 for Telegram errors)
- If the message is `CHECK NOT RELIABLE`: See [README.md - "CHECK NOT RELIABLE" Message](README.md#check-not-reliable-message)
- If credential error: Verify Setup-Credentials.ps1 completed successfully
- For complete EventID reference, see [SECURITY.md - Event ID Reference](SECURITY.md#event-id-reference)
- See [README.md - Troubleshooting](README.md#troubleshooting)

#### Verify Event Log

```powershell
# Check for successful message send (PowerShell 7+)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
} -MaxEvents 1
```

**References:**

- See [README.md - Manual Testing](README.md#manual-testing)
- See [README.md - Troubleshooting](README.md#troubleshooting)

### ☐ Step 5: Create Scheduled Task

Run as Administrator:

**Note:** PowerShell 7+ is required (verified in Section 2.2). The setup script will automatically detect and use PowerShell 7+.

#### Setup Command

```powershell
cd C:\Apps\medoc-update-check

# Automated setup (runs as SYSTEM user with highest privileges)
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"

# Optional: Specify custom execution time
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1" -ScheduleTime "14:30"
```

#### Task Verification

- ☐ Output shows "✅ Task Scheduler Setup Complete!"
- ☐ Task appears in Task Scheduler
- ☐ Task is scheduled for correct time

#### Task Details

- ✅ Daily scheduled task
- ✅ Runs at specified time (default: 08:00)
- ✅ Runs as SYSTEM user with highest privileges
- ✅ Starts as soon as possible if the scheduled time was missed (for example, the server was off)

**References:**

- See [README.md - Multiple Servers Setup](README.md#multiple-servers-setup)

### ☐ Step 6: Final Verification

#### Verify Task Scheduler Configuration

```powershell
# 1. Find the task "M.E.Doc Update Check"
# 2. Right-click → Properties → Check all settings
# 3. Right-click → Run to test immediately
```

#### Check Event Log

After running the task, wait 30 seconds then verify the script executed:

```powershell
# View all recent events from M.E.Doc Update Check
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
} -MaxEvents 3
```

#### Example: Event ID 1000 (Successful Update)

If an update WAS detected, you'll see Event ID 1000:

```text
TimeCreated  : 10/28/2025 08:05:23 AM
ProviderName : M.E.Doc Update Check
Id           : 1000
LevelDisplayName : Information
Message      : Server=MY-MEDOC-SERVER | Status=UPDATE_OK | FromVersion=11.02.183 | ToVersion=11.02.184 | UpdateStarted=28.10.2025 05:15:23 | UpdateCompleted=28.10.2025 05:17:20 | Duration=117 | CheckTime=28.10.2025 08:05:23
```

#### Success Indicators

- ☐ Task Scheduler task is created and configured
- ☐ Event Log shows entry from M.E.Doc Update Check (Event ID 1000, 1001, or error codes 1100+)
- ☐ Event message contains correct server name
- ☐ For updates: Event ID 1000 shows UPDATE_OK status with version details

**References:**

- See [README.md - Example Telegram Messages](README.md#example-telegram-messages)

---

## 4. Multiple Servers Deployment

### ☐ Repeat Single Server Steps for Each Server

For each additional server, repeat all steps from Section 3:

1. ☐ Copy files to the server
2. ☐ Run Setup-Credentials.ps1 on the server
3. ☐ Create and customize Config file (automatic naming with `$env:COMPUTERNAME`)
4. ☐ Test manually on the server
5. ☐ Create scheduled task on the server

### ☐ Optional: Stagger Execution Times

If monitoring multiple servers, stagger task execution to avoid simultaneous API calls. Choose times at least two hours after
M.E.Doc's own nightly update check:

```powershell
# Server 1 at 08:00 AM
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-MainOffice.ps1" -ScheduleTime "08:00"

# Server 2 at 08:05 AM
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-Warehouse.ps1" -ScheduleTime "08:05"

# Server 3 at 08:10 AM
.\utils\Setup-ScheduledTask.ps1 -ConfigPath ".\configs\Config-Branch.ps1" -ScheduleTime "08:10"
```

These commands run on separate servers. If one server runs several configs, also give each task its own `-TaskName` and each
config its own `$serverName` (see [README.md - Same Folder, Multiple Configs](README.md#same-folder-multiple-configs-recommended)).

**References:**

- See [README.md - Deploying to Multiple Servers](README.md#deploying-to-multiple-servers)

---

## 5. Post-Deployment Monitoring

### ☐ Daily: Monitor Telegram Messages

Daily checks:

- ☐ Verify daily notifications arrive
- ☐ Check for update status (success/failure/no updates)
- ☐ Act on `CHECK NOT RELIABLE`: until it is fixed, updates are not monitored
- ☐ Look for unusual patterns or missing days

### ☐ Weekly: Check Event Log

Review recent events from all monitored servers:

```powershell
# Get all events from last 7 days
$sevenDaysAgo = (Get-Date).AddDays(-7)
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    StartTime = $sevenDaysAgo
} -MaxEvents 100

# Get only errors (if any) - Level 2 = Error
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    Level = 2
} -MaxEvents 20
```

For detailed Event Log query guidance, see [TESTING.md - Event Log Test](TESTING.md#7-event-log-test).

#### What to Look For

- ☐ One event per scheduled run: Event ID 1001 on normal days, 1000 after a confirmed update
- ☐ No error Event IDs in unexpected patterns
- ☐ Checkpoint files updated daily in ProgramData (they stay unchanged after `CHECK NOT RELIABLE`)
- ☐ See [SECURITY.md - Event ID Reference](SECURITY.md#event-id-reference) for complete monitoring strategy

### ☐ Monthly: Review Configuration

Verify everything is still configured correctly:

```powershell
# Verify credentials file still exists (CMS encrypted)
Test-Path "$env:ProgramData\MedocUpdateCheck\credentials\telegram.cms"

# Verify checkpoint files (created automatically)
Get-Item "$env:ProgramData\MedocUpdateCheck\checkpoints\last_run_*"
```

### ☐ Quarterly: Test Failure Scenarios

Verify alerting works by testing failure conditions:

- ☐ Block Telegram API → Event ID 1401 and exit code 1 after up to 4 minutes (the script retries)
- ☐ Point `MedocLogsPath` in a test config to an empty folder → `CHECK NOT RELIABLE` in Telegram, Event ID 1200 and
  exit code 1

A Telegram failure cannot be reported in Telegram. Watch the Event Log or the exit code.

**References:**

- See [README.md - Troubleshooting](README.md#troubleshooting)
- See [SECURITY.md - Audit Trail & Event Log Monitoring](SECURITY.md#audit-trail--event-log-monitoring)

### ☐ Credential Rotation (If Needed)

If bot token needs rotation:

```powershell
# 1. Create new bot in Telegram BotFather
# 2. Run Setup-Credentials.ps1 with new token
.\utils\Setup-Credentials.ps1 -BotToken "NEW_TOKEN" -ChatId "YOUR_CHAT_ID" -Force

# 3. Delete old bot from BotFather
# 4. Verify next scheduled run sends message
```

**References:**

- See [SECURITY.md - Secret Rotation](SECURITY.md#secret-rotation)

---

## 6. Reference Sections

### Exit Codes for Task Scheduler Alerts

`Run.ps1` returns distinct exit codes for monitoring and automation:

#### Exit Code Reference

- **0** — Update check completed normally (Success or NoUpdate)
  - Routine operation, no action required
  - Logs written to Event Log with info level

- **1** — Operational or configuration error
  - Configuration validation failed (missing required keys, invalid values)
  - File system error (logs directory missing, checkpoint write failed)
  - Planner logs too old or not recognized (Event ID 1205)
  - Telegram transport error (API unreachable, invalid credentials)
  - Requires investigation and remediation

- **2** — Update detected but validation failed
  - Update found in the Planner logs or in the update logs
  - One or more required markers missing, version mismatch, or no update log found
  - Critical condition requiring immediate investigation
  - May indicate incomplete update or infrastructure issue

#### Recommended Alerting Strategy

- Alert on exit codes 1 and 2
- Do not restart automatically on exit code 2: the failed update was already reported. A rerun reports `UPDATE OK` if the update
  has succeeded since then, otherwise `NO UPDATE`
- After exit code 1 a rerun is safe: the checkpoint did not move, so an update is still reported (only after Event ID 1500 the
  message can repeat)
- Exit code 0 is expected for normal operations (Success or NoUpdate)
- See [README.md - Exit Codes](README.md#exit-codes) for user-focused documentation
- For full API details, see `Get-ExitCodeForOutcome` in [lib/MedocUpdateCheck.psm1](lib/MedocUpdateCheck.psm1)

### Troubleshooting Quick Links

| Problem | Reference |
|---|---|
| No Telegram messages | [README.md - No Messages in Telegram](README.md#no-messages-in-telegram) |
| Script won't run from Task Scheduler | [README.md - Script Won't Run from Task Scheduler](README.md#script-wont-run-from-task-scheduler) |
| "CHECK NOT RELIABLE" message | [README.md - "CHECK NOT RELIABLE" Message](README.md#check-not-reliable-message) |
| Wrong update status reported | [README.md - Wrong Update Status Reported](README.md#wrong-update-status-reported) |
| Module load errors | [README.md - Module Load Errors](README.md#module-load-errors) |
| Credential errors | [SECURITY.md - Sensitive Data Status](SECURITY.md#sensitive-data-status) |

### Documentation Map

| Document | Purpose | Link |
|---|---|---|
| **README.md** | Quick start and basic configuration | [Full deployment guide](README.md) |
| **SECURITY.md** | Credential management and security | [Security procedures](SECURITY.md) |
| **TESTING.md** | Testing procedures and validation | [Testing guide](TESTING.md) |
| **CONTRIBUTING.md** | Code standards for developers | [Contributing guide](CONTRIBUTING.md) |
| **AGENTS.md** | AI agent instructions | [Agent guide](AGENTS.md) |

### Deployment Success Checklist

#### All Tasks Complete When

- ☐ All pre-deployment steps completed (Telegram bot, chat ID)
- ☐ Files copied to server
- ☐ Credentials setup completed and verified
- ☐ Configuration file updated with correct paths
- ☐ Manual test successful (Telegram message received)
- ☐ Scheduled task created and configured
- ☐ Final verification passed
- ☐ Event Log shows Event ID 1000 (update confirmed) or 1001 (no update)

#### Ready for Production When

- ☐ 3 consecutive daily runs with successful messages
- ☐ No errors in Event Log
- ☐ Checkpoint files auto-created in ProgramData
- ☐ Server name displays correctly in Telegram messages
- ☐ Update detection working (verified with real M.E.Doc update)

---

## Support & Questions

For help with specific issues, refer to:

- **Installation issues**: See [README.md - Quick Start](README.md#quick-start)
- **Security concerns**: See [SECURITY.md](SECURITY.md)
- **Credential problems**: See [SECURITY.md - Credentials You Need to Provide](SECURITY.md#credentials-you-need-to-provide)
- **Testing & validation**: See [TESTING.md](TESTING.md)
- **API/Event Log details**: See [README.md - Error Handling](README.md#error-handling)

---

**Authors:** See [README.md](README.md#authors) for list of authors and contributors

**License:** See [LICENSE](LICENSE) file for details

**Note:** For release versions and history, check git tags: `git tag -l` or `git describe --tags`
