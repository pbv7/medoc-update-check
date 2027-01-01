# Security & Credentials Guide

## PowerShell 7+ Requirement

**This project requires PowerShell 7.0 or later.**

### Why PowerShell 7+?

1. **Compatibility**: The scripts use PowerShell 7 syntax and do not run in Windows PowerShell 5.1
2. **Maintenance**: New PowerShell features go only into PowerShell 7+
3. **Best Practices**: Enforces modern security patterns (CMS encryption, secure credential handling)
4. **Performance**: Faster startup and execution times

### Verify PowerShell Version

```powershell
pwsh -Command '$PSVersionTable.PSVersion'
# Expected: 7.x or higher
```

### Installation

Follow Microsoft's official
[PowerShell Installation Guide](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows).

### Event Log Monitoring

This project uses `.NET classes` for Event Log integration, which works with PowerShell 7+ and is required by Task Scheduler automation.

To view Event Log entries, use `Get-WinEvent`:

```powershell
# ✅ PowerShell 7+ - works on Windows Server
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
} -MaxEvents 10
```

See [TESTING.md - Get-WinEvent Examples](TESTING.md#get-winevent-examples) for comprehensive examples.

---

## Secure Credential Storage (SYSTEM User Compatible)

**IMPORTANT:** Credentials (BotToken, ChatId) should NEVER be stored in plain text in config
files. This project uses CMS (Cryptographic Message Syntax) encryption with a self-signed
LocalMachine certificate for secure storage compatible with Task Scheduler running as SYSTEM
user.

### How It Works

1. **Admin runs setup** (once per server):

   ```powershell
   cd C:\Script\MedocUpdateCheck
   .\utils\Setup-Credentials.ps1
   ```

2. **Script automatically**:
   - Searches for existing credential encryption certificate in `Cert:\LocalMachine\My`
   - **Validates certificate meets CMS requirements** (upgrade scenario):
     - Has Document Encryption EKU (OID: 1.3.6.1.4.1.311.80.1)
     - Has KeyEncipherment key usage
     - If either requirement is missing (e.g., certificate from earlier release), generates new certificate
   - Checks certificate expiration and auto-rotates if expiring (< 30 days)
   - Creates new self-signed certificate if missing (subject: `CN=M.E.Doc Update Check Credential Encryption`)
   - Certificate has 5-year validity and NonExportable private key
   - Encrypts credentials using certificate's public key (CMS format)
   - Stores encrypted credentials in: `$env:ProgramData\MedocUpdateCheck\credentials\telegram.cms`
   - Sets restrictive file permissions (SYSTEM + Administrators only)

3. **Config file loads credentials** automatically:
   - `Config.template.ps1` and custom config files read encrypted credentials automatically
   - Decrypts CMS message using certificate's private key from LocalMachine store
   - Never exposes plain text tokens in config
   - Works when running as SYSTEM in Task Scheduler

### Why CMS Encryption with Self-Signed Certificate?

| Method | User Context | Works with SYSTEM | Key Protection | SYSTEM Accessible |
|--------|---|---|---|---|
| Environment variables | User | ❌ No (user-specific) | None | ❌ No |
| SecureString (user-key) | User | ❌ No (user-specific) | User DPAPI | ❌ No |
| DPAPI (LocalMachine) | Machine | ✅ Yes | Machine DPAPI | ✅ Yes |
| **CMS with LocalMachine cert** | Machine | ✅ **YES** | **Certificate key** | ✅ **YES** |
| Plain text | Any | N/A | None | ❌ Insecure |

**CMS encryption with LocalMachine certificate** is superior because:

- Works with SYSTEM user in Task Scheduler
- Uses machine's certificate (accessible by all local system services and administrators)
- Provides encryption at rest (credentials encrypted on disk)
- Private key is NonExportable (cannot be extracted or stolen)
- Maintains file-level permissions for access control
- Certificate provides audit trail (creation, expiration, thumbprint)
- Supports certificate rotation and renewal

### Certificate Specifications

| Property | Value | Purpose |
|----------|-------|---------|
| **Subject** | `CN=M.E.Doc Update Check Credential Encryption` | Identifies certificate purpose |
| **Store Location** | `Cert:\LocalMachine\My` | Accessible by SYSTEM user |
| **Lifetime** | 5 years | Manageable rotation cycle |
| **Key Algorithm** | RSA 2048-bit | Industry standard, strong encryption |
| **Key Export Policy** | NonExportable | Prevents private key extraction |
| **Key Usage** | DataEncipherment, KeyEncipherment | Both required for CMS compatibility |
| **Extended Key Usage (EKU)** | Document Encryption (1.3.6.1.4.1.311.80.1) | Automatically set by DocumentEncryptionCert type |
| **Type** | Self-signed | No PKI infrastructure needed |

### CMS Security Threat Model & Risk Assessment

#### Threats Mitigated ✅

| Threat | Attack Scenario | CMS Protection |
|--------|---|---|
| **Credential file theft** | Attacker obtains `.cms` file from disk | ✅ Encrypted; useless without private key |
| **Plain text exposure** | Credentials visible in config files | ✅ Never exposed; decrypted only in memory |
| **Network interception** | Credentials captured during transmission | ✅ N/A; credentials only in memory on local machine |
| **User-scope DPAPI compromise** | CurrentUser DPAPI key is compromised | ✅ Uses LocalMachine scope, different key |
| **Private key theft (remote)** | Attacker tries to copy key from network | ✅ NonExportable prevents export |
| **Unauthorized decryption** | Non-admin user tries to read credentials | ✅ Certificate private key in LocalMachine store; user cannot access |

#### Residual Risks ⚠️ (Acceptable)

| Risk | Why It Occurs | Impact | Mitigation | Acceptance |
|------|---|---|---|---|
| **Local admin decrypts** | Admin has access to LocalMachine store | High | Restrict admin accounts; audit Event Log | ✅ Yes: Admins manage the system anyway |
| **Full machine compromise** | Attacker gains SYSTEM privileges | Very High | Only way to access is full machine takeover | ✅ Yes: Assume machine is trusted |
| **Certificate lost/deleted** | Admin accidentally deletes certificate | Medium | Document certificate recovery procedures | ✅ Yes: Can recreate from new cert |
| **Certificate expires (5 years)** | Lifetime ends; key becomes unusable | Medium | Document renewal procedures; set alerts | ✅ Yes: 5 years is reasonable rotation cycle |
| **Certificate on disk** | If disk is forensically analyzed | Very High | Use full-disk encryption, TPM, SecureBoot | ✅ Yes: Enterprise servers use encryption |

#### Why CMS is Sufficient for This Project

✅ **Protects against** the most common real-world threats:

- Credential file theft from disk
- Exposure via config file review
- Compromise via plain text storage
- Non-admin user access

✅ **Aligns with** Windows security best practices:

- Used by SQL Server, IIS, Exchange for credential storage
- Standard approach for service credentials
- Leverages built-in Windows cryptography

✅ **Works perfectly with** Task Scheduler SYSTEM context:

- LocalMachine certificate store readable by SYSTEM
- No special permissions or service accounts needed
- Simple, maintainable, enterprise-standard

⚠️ **Does NOT protect against**:

- Full machine compromise (acceptable; assume machine is trusted)
- Local administrator access (acceptable; admins manage the system)
- Forensic disk analysis of encrypted files (acceptable; enterprise disks use full encryption)

#### Threat Classification

| Threat Class | Coverage | Risk Level |
|---|---|---|
| **Accidental exposure** (config review, logs, etc.) | ✅ Protected | Low |
| **Malware on machine** (reads memory, not disk) | ✅ Partially protected | Medium |
| **Administrative tampering** | ⚠️ Not protected | Requires trust model acceptance |
| **Full machine compromise** | ⚠️ Not protected | Requires physical security |

**Conclusion:** CMS encryption provides industry-standard security sufficient for server-side
credential storage in enterprise environments where physical and administrative security are
assumed.

### Certificate Lifecycle Management

`Setup-Credentials.ps1` checks the certificate and replaces it when needed. Scheduled runs only decrypt the credentials: they
never check or renew the certificate.

**Certificate Validation Checks:**

When an administrator runs `Setup-Credentials.ps1`, the script checks these requirements:

1. **Not Expired** - Certificate must have a valid NotAfter date
2. **Not Expiring Soon** - Certificates expiring within 30 days trigger automatic renewal
3. **Has Document Encryption EKU** - Extended Key Usage OID: `1.3.6.1.4.1.311.80.1` (required by CMS standard)
4. **Has KeyEncipherment Usage** - Key usage must include `KeyEncipherment` (new certificates also get `DataEncipherment`)

**Automatic Regeneration Scenarios:**

If any check fails, `Setup-Credentials.ps1` automatically regenerates a new certificate with:

- **When:** Expiring soon (<30 days), missing EKU, missing KeyEncipherment, or inaccessible private key
- **How:** New self-signed certificate created in `Cert:\LocalMachine\My` with proper CMS extensions
- **Why:** Old certificates from v1.x releases may lack proper EKU/KeyEncipherment. Rather than fail silently, the script detects and fixes this automatically
- **Result:** New certificate has 5-year validity, and the credentials you enter are encrypted with it

**Example Output During Regeneration:**

```text
WARNING: Existing certificate doesn't meet CMS encryption requirements (missing: Document Encryption EKU (1.3.6.1.4.1.311.80.1), KeyEncipherment key usage). Creating new certificate...
✓ Created new certificate (Thumbprint: <THUMBPRINT>)
  Valid until: <DATE>
```

**For Administrators:**

- Re-run `Setup-Credentials.ps1` before the certificate expires and enter the bot token and chat ID again
- The script prints why it replaced a certificate
- If you see regeneration messages, it's expected behavior during upgrades (v1.x → v2.0+)

---

## Task Scheduler Principal Configuration

This project currently supports running scheduled tasks as **SYSTEM user** (the Windows SYSTEM account, not a username/password credential).

### SYSTEM User (Recommended - Local Log Files)

**When to use:**

- M.E.Doc log file is **local** on the same server (most common)
- Simple deployment with minimal credential management
- Each server runs its own independent scheduled task

**How it works:**

- Task Scheduler runs script under SYSTEM security context
- Script reads local M.E.Doc log files with full access
- Certificate-based encryption (CMS) enables credential access without passwords
- PowerShell 7+ executes with SYSTEM privileges

**Security characteristics:**

- ✅ Highest privilege on local machine (can read all local files)
- ✅ No credential rotation needed (SYSTEM account is persistent)
- ✅ Certificate encryption provides per-machine credential isolation
- ✅ Credentials stored securely in LocalMachine certificate store (readable by SYSTEM)
- ⚠️ No access to network shares by default (in a domain, SYSTEM connects as the computer account, which needs its own permissions)
- ⚠️ Broadest privilege scope on local machine

**Credentials required:** None at Task Scheduler level (machine context)

---

### Future Options (Planned)

When the project adds support for remote log file monitoring or multi-server scenarios, additional principals may be documented:

- **Group Managed Service Account (gMSA)** - For domain scenarios
- **Specific domain user** - For network share access
- **Local service account** - For reduced privilege scenarios

**Current Status:** Only SYSTEM user is supported. Use [DEPLOYMENT.md](DEPLOYMENT.md#-step-5-create-scheduled-task) for setup instructions.

---

## Server Name Configuration Strategy

ServerName is used in Telegram and Event Log messages to identify which M.E.Doc server sent
the notification. The script uses intelligent detection with multiple strategies.

### Strategy 1: Default Auto-Detection (Recommended)

**When to use:** Most common scenario - monitoring each server independently

**How it works:**

1. Checks if `$env:MEDOC_SERVER_NAME` environment variable is set (by admin/automation)
2. Falls back to Windows hostname: `$env:COMPUTERNAME`
3. No configuration change needed

**Example:**

```powershell
# No changes required - just run the script
# Telegram will show: "MY-MEDOC-SERVER" (Windows hostname)
```

**Best for:**

- Single-purpose monitoring servers
- Each server has unique Windows hostname
- Minimal configuration

### Strategy 2: Environment Variable (Multi-Server from Central Location)

**When to use:** Running monitor from one central location for multiple M.E.Doc servers

**How it works:**

Set `$env:MEDOC_SERVER_NAME` before running the script

**Example:**

```powershell
# Running from central location for multiple servers
# Each server needs its own config, because MedocLogsPath is different
$env:MEDOC_SERVER_NAME = "MY-MEDOC-SERVER"
& "\\central\share\MedocUpdate\Run.ps1" -ConfigPath ".\configs\Config-Server1.ps1"

# Later, for different server:
$env:MEDOC_SERVER_NAME = "MEDOC-SRV02"
& "\\central\share\MedocUpdate\Run.ps1" -ConfigPath ".\configs\Config-Server2.ps1"
```

**Best for:**

- Central monitoring automation
- Multiple servers with same script
- Dynamic server identification

### Strategy 3: Explicit Override (Advanced)

**When to use:** Special naming convention or legacy setup requiring manual name

**How it works:**

Edit your config file to explicitly set ServerName

**Example:**

```powershell
# In Config-MY-MEDOC-SERVER.ps1 (or any config file):
$serverName = "CustomName-Office1"
```

**Best for:**

- Custom server naming schemes
- Legacy system integration
- Special naming requirements

**⚠️ When NOT to use:** Only if auto-detection doesn't work for you

---

**Summary:**

- **Default:** Auto-detects from `$env:MEDOC_SERVER_NAME` → `$env:COMPUTERNAME` (an explicit `$serverName` wins over both)
- **Use env var:** When monitoring multiple servers from one location
- **Override:** Only when auto-detection doesn't fit your setup

---

## Windows-1251 Encoding (Cyrillic Support)

This project handles M.E.Doc log files using Windows-1251 encoding (CP1251) for Cyrillic
characters. Understanding this is important for troubleshooting and testing.

### Why Windows-1251?

M.E.Doc is Ukrainian enterprise accounting software. Its log files use Windows-1251 encoding
(not UTF-8) to properly represent Cyrillic (Ukrainian) text. Examples from logs:

- `Завантаження оновлення` (Update download)
- `Помилка при оновленні` (Update error)
- `Успішне оновлення` (Successful update)

**If encoding is wrong:** Cyrillic text appears garbled (boxes, question marks, mojibake) and script cannot parse log entries.
The script then reports `CHECK NOT RELIABLE` (Event ID 1205).

### When You Need to Know This

**For Production Use:**

- Log files are read with the `EncodingCodePage` from the config (default: 1251)
- No special configuration needed if logs are in Windows-1251

**For Testing:**

- Test data files MUST be Windows-1251 encoded (not UTF-8)
- Mismatch causes test failures and false negatives

**For Custom Development:**

- When creating test files or log samples, ensure Windows-1251 encoding
- When modifying scripts that read logs, pass the encoding explicitly (`-Encoding 1251`): the PowerShell 7 default is UTF-8

### Checking File Encoding

**On Windows:**

```powershell
# Check if file is Windows-1251
$file = "log.txt"
Get-Content -Path $file -Encoding 1251 -TotalCount 5
# If Cyrillic text displays correctly → encoding is correct

# Check with BOM/encoding info (PowerShell 7+)
Get-Content -Path $file -Encoding UTF8 -TotalCount 5
# If Cyrillic text looks broken → file is NOT UTF-8 (probably Windows-1251)
```

**On Linux/Mac (if testing):**

```bash
# Check encoding (file cannot name Windows-1251; it prints "ISO-8859 text" or similar)
file log.txt

# Convert to Windows-1251
iconv -f UTF-8 -t WINDOWS-1251 input.txt > output.txt

# Verify conversion
iconv -f WINDOWS-1251 -t UTF-8 output.txt | head
```

### Converting Test Data

If you create test data in UTF-8 and need to convert:

```bash
# Step 1: Create or edit file in UTF-8
vim test-data.txt

# Step 2: Convert to Windows-1251
iconv -f UTF-8 -t WINDOWS-1251 test-data.txt > test-data-cp1251.txt

# Step 3: Verify it worked (convert back and check)
iconv -f WINDOWS-1251 -t UTF-8 test-data-cp1251.txt | head

# Step 4: Replace original
mv test-data-cp1251.txt test-data.txt
```

### Troubleshooting Encoding Issues

**Symptom:** Test fails or script doesn't parse log entries

**Check:**

1. Is the file Windows-1251 encoded?

   ```powershell
   Get-Content -Path $file -Encoding 1251 -TotalCount 5  # Should show Cyrillic correctly
   ```

2. If showing garbage characters → file is wrong encoding

**Fix:**

Convert file to Windows-1251 (using iconv command above)

### Configuration

In config files, encoding is configured via:

```powershell
# Default when the setting is missing: 1251 (Windows-1251)

# Or explicitly specify:
# EncodingCodePage = 1251  # Windows-1251
# EncodingCodePage = 65001 # UTF-8 (NOT recommended for M.E.Doc logs)
```

---

## Sensitive Data Status

All real credentials have been replaced with placeholder values in the repository.

### What Was Changed

| Item | Original | Replacement | Location |
|------|----------|-------------|----------|
| **Bot Token** | Real Telegram token | Never committed | Setup-Credentials.ps1 |
| **Chat ID** | Real Telegram chat ID | Never committed | Setup-Credentials.ps1 |
| **Server Names** | Example: MEDOC-SRV01 | Auto-detected or template | Config.template.ps1 |
| **File Paths** | Real paths | Placeholder paths | README.md examples |
| **Version Numbers** | Real versions (ezvit.11.02...) | Generic version format | README.md examples |

---

## Credentials You Need to Provide

### 1. Telegram Bot Token

**What it is:** API authentication token from Telegram BotFather

**Format:** `NUMERIC_ID:ALPHANUMERIC_TOKEN`

**Example (DO NOT USE):** `123456789:ABCdefGHIjklMNOpqrsTUVwxyz1234567890`

**How to get:**

1. Open Telegram → [@BotFather](https://t.me/botfather)
2. Send `/newbot` command
3. Follow prompts to create new bot
4. Copy the token provided
5. **KEEP THIS PRIVATE!** This is like a password

**Where to put:** Use `Setup-Credentials.ps1` (NOT in the config file)

```powershell
# SECURE: Use setup utility (stores encrypted)
.\utils\Setup-Credentials.ps1

# When prompted, enter your bot token
# It will be encrypted and saved securely
```

**DON'T do this (insecure):**

```powershell
# ❌ WRONG - Never put tokens in plain text config files
BotToken = "YOUR_BOT_TOKEN"  # INSECURE!
```

---

### 2. Telegram Chat ID

**What it is:** Unique identifier for the chat/channel to receive notifications

**Why it's encrypted (PII):** Chat ID is Personally Identifiable Information (PII) because it
uniquely identifies a person, organization, or group receiving notifications. Encrypting it
alongside the bot token (sensitive credential) protects against unauthorized access to
sensitive communication channels.

**Format:**

- Private chat: Positive number (e.g., `123456789`)
- Channel/Group: Negative number (e.g., `-1001234567890`)

**How to get (Recommended Method):**

The **getUpdates API method** works for all types of chats (private, group, or channel):

1. Send a test message to your bot or channel
2. Visit this URL (replace with your actual token):

   ```text
   https://api.telegram.org/bot{YOUR_BOT_TOKEN}/getUpdates
   ```

3. Look for the response containing: `"chat":{"id":YOUR_CHAT_ID}`
4. Copy the ID value (can be positive or negative)

**For Channels (Advanced Alternative):**

If you're having trouble with the API method for channels, you can also inspect the
browser:

1. Open your channel in Telegram Web
2. Check the URL: `https://web.telegram.org/k/?tgaddr=tg://resolve?domain=CHANNEL_NAME`
3. Right-click → Inspect → Network tab
4. Search network requests for `chat_id`

**Note:** The API method (getUpdates) is more reliable and works universally for all chat
types. Use the browser inspector only if the API method doesn't work for your specific
channel.

**Where to put:** Use `Setup-Credentials.ps1` (NOT in the config file)

```powershell
# SECURE: Use setup utility (stores encrypted)
.\utils\Setup-Credentials.ps1

# When prompted, enter your chat ID
# It will be encrypted and saved securely
```

---

### 3. Server-Specific Settings

These are not sensitive and are set in config files:

| Setting | Description | Example | Auto-Detect |
|---------|-------------|---------|---|
| `ServerName` | Display name in messages | `"MY_SERVER"` | ✅ Yes (hybrid) |
| `MedocLogsPath` | Path to M.E.Doc logs directory | `"D:\MedocSRV\LOG"` | ❌ No |
| `LastRunFile` | Checkpoint location | Auto-created in ProgramData | ✅ Yes (auto) |
| `MaxUpdateCheckAgeHours` | Age limit for the M.E.Doc update check result | `25` | ✅ Yes (default) |

---

## Security Best Practices

### ✅ DO

- ✅ Store config files (`configs\Config-<name>.ps1`) in a **secure location** on the server
- ✅ Restrict file permissions on config files (readable only by SYSTEM and necessary accounts)
- ✅ Use **separate Telegram bot** per environment if possible
- ✅ Review audit logs in **Event Viewer** regularly
- ✅ Rotate Telegram bot token periodically (create new bot if compromised)
- ✅ Use **strong passwords** for server accounts running the task
- ✅ Enable **Windows Event Log** monitoring for errors

### ❌ DON'T

- ❌ Commit real credentials to git (this repo has placeholders)
- ❌ Share config files via email or unsecured channels
- ❌ Log credentials in Event Log (script doesn't, but verify before customizing)
- ❌ Expose bot token in script output or error messages
- ❌ Use same bot token across multiple environments
- ❌ Store credentials in script comments
- ❌ Leave bot token visible in Task Scheduler job definition

---

## File Permissions

### Recommended Permissions on Config Files

**Windows Server (NTFS):**

```text
SYSTEM: Full Control
Administrators: Modify
Everyone: No Access
```

**Command to set permissions:**

```powershell
# As Administrator
$path = "C:\Script\MedocUpdateCheck\configs\Config-$env:COMPUTERNAME.ps1"

# Remove inherited permissions
icacls $path /inheritance:r

# Add SYSTEM: Full Control
icacls $path /grant:r "SYSTEM:(F)"

# Add Administrators: Modify
icacls $path /grant:r "BUILTIN\Administrators:(M)"

# Verify
icacls $path
```

---

## Secret Rotation

### If Bot Token Is Compromised

1. **Immediately** create new bot with BotFather
2. Delete old bot with BotFather
3. Store the new token: `.\utils\Setup-Credentials.ps1 -BotToken "<TOKEN>" -ChatId "<CHAT_ID>" -Force`
4. Test by running `Run.ps1` manually (each run loads the current credentials)

### If Chat ID Becomes Invalid

1. Leave old chat/channel
2. Get new Chat ID
3. Store it: `.\utils\Setup-Credentials.ps1 -BotToken "<TOKEN>" -ChatId "<CHAT_ID>" -Force`
4. Test by running script manually

---

## Audit Trail & Event Log Monitoring

Check results and errors are written to Windows Event Log with specific Event IDs. If the exit code is 1 and there is no event,
the script stopped before the module was loaded: run `Run.ps1` manually to see the error.

The module uses a centralized `MedocEventId` enum (defined in `lib/MedocUpdateCheck.psm1`) to
ensure consistency across all Event Log entries and function return values. This enum defines
all possible event IDs and their meanings.

### Event ID Reference

Event IDs are organized by category for easy filtering and monitoring in Windows Event Viewer. These correspond to the `MedocEventId` enum values:

#### Normal Flow (1000-1099)

| ID | Level | Scenario | Meaning | Action |
|---|---|---|---|---|
| **1000** | Info | ✅ Success | Both required markers (V and C) confirmed, also for an update started by hand or repeated after a failure | Monitor daily - normal |
| **1001** | Info | ℹ️ No Update | M.E.Doc checked for updates and found none since the checkpoint | Check next run |

#### Configuration Errors (1100-1199)

| ID | Level | Scenario | Meaning | Action |
|---|---|---|---|---|
| **1100** | Error | ❌ Missing Key | Required config key absent | Compare your config with Config.template.ps1 |
| **1101** | Error | ❌ Invalid Value | Invalid configuration value, including a `MedocLogsPath` that does not exist (Warning for an invalid `EncodingCodePage` or `MaxUpdateCheckAgeHours`: the run continues with the default) | Verify config key values |

#### Environment/Filesystem Errors (1200-1299)

| ID | Level | Scenario | Meaning | Action |
|---|---|---|---|---|
| **1200** | Error | ❌ Planner Log Missing | No `Planner.log` or `Planner=PID_YYYY-MM-DD.log` in M.E.Doc logs directory | Verify MedocLogsPath in config |
| **1201** | Error | ❌ Update Log Missing | Update log not found (neither update_YYYY-MM-DD.log nor update=PID_YYYY-MM-DD.log) after update trigger | Check M.E.Doc logs directory |
| **1202** | Error | ❌ Logs Dir Missing | M.E.Doc logs directory disappeared during the run (rare; a wrong path gives 1101) | Verify MedocLogsPath in config |
| **1203** | Error | ❌ Checkpoint Dir Failed | Cannot create checkpoint directory in ProgramData | Check ProgramData permissions |
| **1204** | Error | ❌ Encoding Error | Log file cannot be read (a wrong code page gives 1205) | Check file permissions and locks |
| **1205** | Error | ❌ Planner Log Not Recognized | No fresh M.E.Doc update check result in the Planner logs, or an update record with an unknown text or version | Check that M.E.Doc ran its update check, then compare its log names and format with the README |

#### Update Validation Failures (1300-1399)

| ID | Level | Scenario | Meaning | Action |
|---|---|---|---|---|
| **1302** | Error | ❌ Failed | The newest update failed or did not finish (missing markers), whoever started it | Verify update log (update_YYYY-MM-DD.log or update=PID_YYYY-MM-DD.log) contains both version and completion markers |

#### Notification Errors (1400-1499)

| ID | Level | Scenario | Meaning | Action |
|---|---|---|---|---|
| **1400** | Error | ❌ Telegram API Error | Telegram answered without an HTTP error but reported a failure (rare) | Check the error text in the event |
| **1401** | Error | ❌ Telegram Send Failed | Network error, or Telegram rejected the request (wrong token, wrong chat ID, rate limit) | Check the error text, network and credentials. The next run reports the update again |

#### Checkpoint/State Errors (1500-1599)

| ID | Level | Scenario | Meaning | Action |
|---|---|---|---|---|
| **1500** | Error | ❌ Checkpoint Write Failed | Message sent, but the checkpoint file was not saved, so the next run may repeat the message | Check disk space and ProgramData permissions |

#### Unexpected Errors (1900+)

| ID | Level | Scenario | Meaning | Action |
|---|---|---|---|---|
| **1900** | Error | ❌ General Error | Unexpected/unhandled exception | Check script logs for details |

### Monitoring Strategy

**Daily checks** - Look for one event per scheduled run:

- **1001** on normal days (no update since the last check)
- **1000** after a confirmed update

Most errors also reach Telegram: a failed update (1201, 1302) as `UPDATE FAILED`, and a failed check (a wrong `MedocLogsPath`, 1200,
1202-1205, 1900) as `CHECK NOT RELIABLE`. Errors in the server name, the Telegram settings, Telegram itself and the checkpoint file
(1500) are only in the Event Log.

**Alert on errors** - Event IDs 1100+:

Configuration errors (1100-1199):

- **1100** - Config missing key: Compare your config with the template
- **1101** - Invalid config value: Verify config settings, including that `MedocLogsPath` exists

Filesystem errors (1200-1299):

- **1200** - Planner log missing (neither format found): Verify MedocLogsPath in config
- **1201** - Update log missing (neither update_YYYY-MM-DD.log nor update=PID_YYYY-MM-DD.log found): Check M.E.Doc logs directory
- **1202** - Logs directory disappeared during the run: Verify MedocLogsPath in config
- **1203** - Checkpoint dir creation failed: Check ProgramData permissions
- **1204** - Log file cannot be read: Check file permissions and locks
- **1205** - Planner logs not recognized or too old: Check the M.E.Doc Planner, then its log names and format

Update validation failures (1300-1399):

- **1302** - Update validation failed: Verify update log contains both version confirmation marker
  (`Версія програми - {VERSION}`) and completion marker
  (`Завершення роботи, операція "Оновлення"`)

Notification errors (1400-1499):

- **1400** - Telegram reported a failure without an HTTP error: Check the error text in the event
- **1401** - Telegram send error: Check network, bot token, chat ID and rate limits

Checkpoint errors (1500-1599):

- **1500** - Checkpoint write failed: Check disk space and ProgramData permissions

Unexpected errors (1900+):

- **1900** - General error: Check logs and script execution details

**Normal patterns** - Event ID 1001:

- M.E.Doc checked for updates and found none (normal, not an error)
- Continue monitoring on next scheduled run

**Query recent events (PowerShell 7+):**

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
} -MaxEvents 50
```

**Query only errors (PowerShell 7+):**

```powershell
Get-WinEvent -FilterHashtable @{
    LogName = 'Application'
    ProviderName = 'M.E.Doc Update Check'
    Level = 2
} -MaxEvents 20
```

For more Event Log query examples, see [TESTING.md - Event Log Test](TESTING.md#7-event-log-test).

---

## Environment-Specific Configurations

### Development (if testing)

- Use test bot from BotFather
- Send messages to your private chat
- Safe to share code without your config files

### Production

- Use dedicated production bot
- Send to production channel/chat
- **NEVER** share your config files or `telegram.cms`
- Store in secure location with restricted permissions

---

## Deploying Securely

When copying to new servers:

```powershell
# 1. Copy everything EXCEPT server configs
robocopy "C:\Script\MedocUpdateCheck" "\\TARGET-SERVER\C$\Script\MedocUpdateCheck" /E /XF "Config-*.ps1"

# 2. On the target server, run Setup-Credentials.ps1, then create the config from the template
# (Don't copy sensitive files across the network)

# 3. Set restrictive permissions
Invoke-Command -ComputerName TARGET-SERVER {
    $path = "C:\Script\MedocUpdateCheck\configs\Config-$env:COMPUTERNAME.ps1"
    icacls $path /inheritance:r
    icacls $path /grant:r "SYSTEM:(F)" "BUILTIN\Administrators:(M)"
}
```

---

## Repository Status

✅ **This repository contains NO real credentials**

- All Telegram tokens are placeholders
- All Chat IDs are placeholders
- All file paths are examples
- All server names are examples
- Safe to commit and share

**When customizing:**

1. Edit your config on the target server
2. Never commit edited configs to git
3. Keep these lines in `.gitignore`:

```gitignore
configs/Config-*.ps1
!configs/Config.template.ps1
last_run_*.txt
*.log
*.cms
*.pfx
```

---

## Contact & Support

For security concerns or credential issues:

1. Check Event Log first (Event Viewer)
2. Review your config for invalid values
3. Test Telegram API manually with credentials
4. Check firewall/proxy doesn't block api.telegram.org
