<#
.SYNOPSIS
    Configuration template for M.E.Doc Update Check

.DESCRIPTION
    Server-specific settings. Copy this file, rename it, and customize for your server.

    Shows all available configuration options with explanations.

    Single Server (recommended):
        cp configs\Config.template.ps1 "configs\Config-$env:COMPUTERNAME.ps1"
        .\Run.ps1 -ConfigPath ".\configs\Config-$env:COMPUTERNAME.ps1"

    Multiple Servers (e.g., monitoring from central location):
        cp configs\Config.template.ps1 "configs\Config-MainServer.ps1"
        cp configs\Config.template.ps1 "configs\Config-BackupServer.ps1"
        .\Run.ps1 -ConfigPath ".\configs\Config-MainServer.ps1"
        .\Run.ps1 -ConfigPath ".\configs\Config-BackupServer.ps1"
        Set a unique $serverName in each file: configs with the same name share one checkpoint, and updates are missed.

.NOTES
    - Use Setup-Credentials.ps1 to store BotToken and ChatId securely. Credentials are encrypted with
      CMS (Cryptographic Message Syntax) using LocalMachine certificate and are auto-loaded below.
      Do not put credentials in this file.
    - Do not edit this template directly. Create a copy for each server you want to monitor.
    - Each server needs its own config file with unique settings.
    - Configuration is sourced by Run.ps1 and provides server-specific values to the module.
#>

# PSScriptAnalyzer: Suppressing unused variable warning - sourced by Run.ps1
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
param()

# ==================== SERVER NAME CONFIGURATION ====================
# Server name displayed in Telegram messages and Event Log
#
# Priority (first match wins):
# 1. Explicit override (uncomment below if you need custom name)
# 2. $env:MEDOC_SERVER_NAME environment variable (if set by admin/automation)
# 3. $env:COMPUTERNAME - Windows hostname (fallback, automatic)
#
# Example:
#   - Auto-detect: Uses "SERVER-01" (from Windows hostname)
#   - Override: Set $serverName = "Production Database Server" for custom name
#
$serverName = if ($env:MEDOC_SERVER_NAME) {
    $env:MEDOC_SERVER_NAME
} else {
    $env:COMPUTERNAME  # Falls back to Windows hostname
}

# Uncomment to override with explicit name:
# $serverName = "MY_SERVER_NAME"

# ==================== TELEGRAM CREDENTIALS ====================
# IMPORTANT: Use Setup-Credentials.ps1 to store credentials securely
# Credentials are encrypted with CMS (Cryptographic Message Syntax) using LocalMachine certificate

# Load encrypted credentials from shared helper
$telegramCredsPath = "$env:ProgramData\MedocUpdateCheck\credentials\telegram.cms"
$telegramCreds = & "$PSScriptRoot\..\utils\Get-TelegramCredentials.ps1" -Path $telegramCredsPath

# Build configuration
$config = @{
    # Display name for this server (auto-detected or explicit)
    ServerName = $serverName

    # Path to M.E.Doc logs directory (contains the Planner and update log files)
    # IMPORTANT: This must be the DIRECTORY, not a file path
    # The system automatically searches for Planner and update logs in this directory
    # Supports both classic (Planner.log, update_YYYY-MM-DD.log) and new
    # (Planner=PID_YYYY-MM-DD.log, update=PID_YYYY-MM-DD.log) formats
    MedocLogsPath = "D:\MedocSRV\LOG"

    # Telegram Bot API token (from encrypted credentials file)
    BotToken = $telegramCreds.BotToken

    # Telegram Chat ID or Channel ID (from encrypted credentials file)
    ChatId = $telegramCreds.ChatId

    # ==================== OPTIONAL SETTINGS ====================

    # Checkpoint file path (stores up to what time the logs were checked, so each update is reported once)
    # DEFAULT: Auto-generated in $env:ProgramData\MedocUpdateCheck\checkpoints\
    #   - Filename: last_run_{SANITIZED_SERVERNAME}.txt
    #   - Example: last_run_SERVER-01.txt
    # OPTIONAL: Set custom location (uncomment to use):
    # LastRunFile = "$env:ProgramData\MedocUpdateCheck\checkpoints\last_run_custom.txt"
    # RECOMMENDATION: Leave commented to use auto-generated checkpoint file

    # Log file encoding code page (for reading M.E.Doc logs)
    # IMPORTANT: M.E.Doc uses Windows-1251 (Cyrillic) encoding
    # DEFAULT: 1251 (Windows-1251 / Cyrillic)
    # Alternative values:
    #   - 1200 = UTF-16 LE (Windows Unicode native)
    #   - 65001 = UTF-8 (Unicode text)
    # CHANGE ONLY IF: Your M.E.Doc installation uses different encoding
    EncodingCodePage = 1251

    # How old the newest M.E.Doc update check result may be, in hours
    # M.E.Doc checks for updates every night and logs the result. Without a fresh result the script
    # sends "CHECK NOT RELIABLE" instead of "NO UPDATE"
    # DEFAULT: 25 (one day plus a small reserve)
    # CHANGE ONLY IF: M.E.Doc on this server checks for updates less than once a day
    # MaxUpdateCheckAgeHours = 25

    # Event Log source name (for Windows Event Viewer)
    # DEFAULT: "M.E.Doc Update Check"
    # CHANGE ONLY IF: You want different Event Log source name
    # RECOMMENDATION: Keep default unless you have specific requirements
    EventLogSource = "M.E.Doc Update Check"
}
