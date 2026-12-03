#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Gives Muse (your AI) SSH access to this Windows PC over Tailscale.

.DESCRIPTION
    Installs OpenSSH Server, adds the AI's SSH public key to the
    authorized_keys file that applies to the target account, locks
    down the key file permissions, and restarts the SSH service.
    Admin accounts use administrators_authorized_keys; standard
    accounts use their own authorized_keys. Only the file that
    applies is written, so the key is not granted to every admin
    account on the PC.

    Safe to re-run: it adds the key only if it is not already there,
    so it will not wipe other keys.

    Everything that can fail is validated before anything is
    installed or started: if a check fails, the script stops while
    SSH is still off and the firewall is still as it was, so a
    half-finished run never leaves SSH running and unscoped.

    Run this in PowerShell as Administrator. See
    docs/connect-muse-to-pc.md for the full guide.

.PARAMETER PublicKey
    The AI's SSH public key, one line, starting with "ssh-ed25519".
    This is the PUBLIC key only - never pass a private key here.

.PARAMETER UserName
    The Windows user to grant access to. Defaults to the current user.
    For a domain account, pass the full UPN (e.g. user@domain.com);
    the bare username is rejected by OpenSSH for domain accounts.

.PARAMETER StandardUser
    Only add the key to the user's own authorized_keys file, not to
    administrators_authorized_keys. Use this to force the standard
    path when the admin check cannot tell (for example a domain
    account the local group lookup cannot resolve). Normally you do
    not need it: the script already writes only the file that
    applies to -UserName.

.PARAMETER AdministratorUser
    Only add the key to administrators_authorized_keys, not to the
    user's own authorized_keys file. Use this to force the admin
    path when the admin check cannot tell. Pass only one of
    -StandardUser or -AdministratorUser.

.PARAMETER DisablePasswordAuth
    Also turn off password login (PasswordAuthentication no in
    sshd_config), using the same safe edit as the guide's Security
    section: the setting goes at the top of the file, above the
    Match block, and the config is validated with sshd -t before
    sshd is restarted. Use this on a second run, after key login
    has been confirmed to work - not at first install, when key
    login is still untested. Password login only matters for SSH;
    it does not affect signing in to Windows. Without this switch,
    password login stays on and you turn it off by hand (see the
    guide).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-MuseSshAccess.ps1 -PublicKey "ssh-ed25519 AAAA... muse-vm-to-desktop"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/=]+( .+)?$')]
    [string]$PublicKey,

    [string]$UserName = $env:USERNAME,

    [switch]$StandardUser,

    [switch]$AdministratorUser,

    [switch]$DisablePasswordAuth
)

$ErrorActionPreference = 'Stop'

# The public key must be exactly one line. A key with a line break (or
# key options such as command= / from=) must never be written to
# authorized_keys. ValidatePattern above already requires the ssh- form;
# this rejects any embedded newline outright.
if ($PublicKey -match "[\r\n]") {
    throw "PublicKey must be a single line. It contains a line break."
}

function Add-KeyIfMissing {
    param([string]$Path, [string]$Key)
    New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
    if (Test-Path $Path) {
        $existing = Get-Content $Path -Raw -ErrorAction SilentlyContinue
        if ($existing -and $existing -match [regex]::Escape($Key.Trim())) {
            Write-Host "Key already present in $Path - skipping." -ForegroundColor DarkGray
            return
        }
    }
    # If the file exists and its last line has no trailing newline, start
    # the new key on a fresh line. Otherwise the new key is glued onto the
    # previous key and both break.
    $prefix = ''
    if ((Test-Path $Path) -and (Get-Item $Path).Length -gt 0 -and ((Get-Content $Path -Raw) -notmatch "\r?\n$")) {
        $prefix = [Environment]::NewLine
    }
    Add-Content -Path $Path -Value ($prefix + $Key) -Encoding ascii
    Write-Host "Key added to $Path" -ForegroundColor Cyan
}

# Validate everything first, before installing or starting anything.
# If any of these throws, SSH is still off and nothing has changed,
# so a half-finished run can never leave sshd running and unscoped.
if ($StandardUser -and $AdministratorUser) {
    throw "Pass only one of -StandardUser or -AdministratorUser."
}

# Resolve the user's profile path (works for local and domain accounts).
# Note: no ?. operator here - this script must parse on Windows
# PowerShell 5.1, which does not have it.
$profileItem = Get-Item "C:\Users\$UserName" -ErrorAction SilentlyContinue
if (-not $profileItem -and $UserName -match '@') {
    # A UPN (user@domain.com) is not a folder name. The profile folder
    # is usually the short name (user), so try that.
    $shortName = ($UserName -split '@')[0]
    $profileItem = Get-Item "C:\Users\$shortName" -ErrorAction SilentlyContinue
}
$profilePath = if ($profileItem) { $profileItem.FullName } else { $null }
if (-not $profilePath) {
    # A named -UserName that does not resolve must stop here. Falling
    # back to the current user's profile would write the key into the
    # wrong profile, and the icacls grant for -UserName would fail.
    if ($PSBoundParameters.ContainsKey('UserName')) {
        throw "Profile for '$UserName' not found under C:\Users. Check the username and re-run."
    }
    # No -UserName was passed, so the target is the current user.
    $profilePath = $env:USERPROFILE
    Write-Host "Could not resolve the profile; using $profilePath." -ForegroundColor Yellow
}

$userSshDir   = Join-Path $profilePath '.ssh'
$userAuthKeys = Join-Path $userSshDir 'authorized_keys'
$adminAuthKeys = 'C:\ProgramData\ssh\administrators_authorized_keys'

# Work out which key file applies to the target account, before
# anything is installed. OpenSSH reads
# administrators_authorized_keys for admins and the user's own
# authorized_keys for standard accounts - and the admin file applies to
# every admin on the PC, not just -UserName. So never write both.
# Determine whether -UserName is an admin from the local
# Administrators group (SID S-1-5-32-544). Compare SIDs for local
# accounts; fall back to name matching for domain accounts.
# Get-LocalGroupMember fails on PCs where the group contains Entra
# (AzureAD) or orphaned members, so fall back to ADSI, which lists
# the members without resolving each one. If the check still cannot
# tell, stop instead of writing both: a key in the admin file works
# for every admin on the PC.
$targetSid = (Get-LocalUser $UserName -ErrorAction SilentlyContinue).SID.Value
$adminMembers = Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction SilentlyContinue
$targetIsAdmin = $null
if ($adminMembers) {
    if ($targetSid) {
        $targetIsAdmin = ($adminMembers.SID.Value -contains $targetSid)
    } else {
        # Domain account: Get-LocalUser cannot resolve it, and the group
        # lists members as DOMAIN\user. Match by the short name (the part
        # before @ in a UPN, or after \ in DOMAIN\user).
        $shortName = ($UserName -split '@')[0] -replace '^.*\\', ''
        $targetIsAdmin = ($adminMembers | Where-Object { $_.Name -eq $UserName -or $_.Name -like "*\$shortName" }).Count -gt 0
    }
} else {
    try {
        # Resolve the group's name from its SID first: "Administrators"
        # is localized on non-English Windows, so the English name
        # fails there. The SID is the same in every locale.
        $adminGroupName = ([Security.Principal.SecurityIdentifier]'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value -replace '^.*\\', ''
        $adminGroup = [ADSI]"WinNT://./$adminGroupName,group"
        $adminNames = @($adminGroup.Members() | ForEach-Object { $_.GetType().InvokeMember('Name', 'GetProperty', $null, $_, $null) })
    } catch {
        $adminNames = @()
    }
    if ($adminNames.Count -gt 0) {
        $shortName = ($UserName -split '@')[0] -replace '^.*\\', ''
        $targetIsAdmin = ($adminNames -contains $UserName) -or ($adminNames -contains $shortName)
    }
}
if ($AdministratorUser) { $targetIsAdmin = $true }
if ($StandardUser) { $targetIsAdmin = $false }
if ($targetIsAdmin -eq $true) {
    $keyFile = $adminAuthKeys
} elseif ($targetIsAdmin -eq $false) {
    $keyFile = $userAuthKeys
} else {
    throw "Cannot tell if '$UserName' is an administrator. Re-run with -StandardUser if it is a standard account, or -AdministratorUser if it is an administrator account."
}

Write-Host "Installing OpenSSH Server..." -ForegroundColor Cyan
Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 | Out-Null

# Scope the firewall rules to Tailscale only, before sshd starts, so
# SSH is never reachable from the LAN or public Wi-Fi. Find every
# inbound Allow rule on port 22 and scope it - don't rely on display
# names, which are localized, and don't assume there is only one
# rule. There is usually one built-in rule (name
# OpenSSH-Server-In-TCP), plus any rules created by hand. Scope both
# the IPv4 range (100.64.0.0/10) and Tailscale's IPv6 range
# (fd7a:115c:a1e0::/48), or port 22 stays open on IPv6.
# Only Allow rules are scoped: scoping a Block rule would narrow
# the block. Best effort: a rule that cannot be scoped is reported,
# not fatal. If no rule exists at all, the caller creates a scoped
# one (see below).
# Returns $true if it found (and scoped) at least one rule, $false
# if there was no inbound port 22 rule at all. The caller prints
# the "not found" message once, so it never appears twice.
function Scope-Port22ToTailscale {
    Write-Host "Scoping firewall rules to Tailscale only..." -ForegroundColor Cyan
    $tailscaleRanges = @('100.64.0.0/10', 'fd7a:115c:a1e0::/48')
    $port22Rules = Get-NetFirewallRule -Direction Inbound -ErrorAction SilentlyContinue | Where-Object {
        ($_.Action -eq 'Allow') -and (($_ | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue).LocalPort -contains '22')
    }
    foreach ($r in $port22Rules) {
        try {
            Set-NetFirewallRule -Name $r.Name -RemoteAddress $tailscaleRanges -ErrorAction Stop
            Write-Host "Scoped '$($r.DisplayName)' to Tailscale." -ForegroundColor DarkGray
        } catch {
            Write-Host "Could not scope firewall rule '$($r.DisplayName)': $_" -ForegroundColor Yellow
        }
    }
    return [bool]$port22Rules
}
$scopedBeforeStart = Scope-Port22ToTailscale

Write-Host "Starting SSH service..." -ForegroundColor Cyan
Start-Service sshd
Set-Service sshd -StartupType Automatic
# The built-in rule may only be created at first service start, so
# scope again now in case it was not there before.
$scopedAfterStart = Scope-Port22ToTailscale
if (-not $scopedBeforeStart -and -not $scopedAfterStart) {
    # No inbound port 22 rule exists at all, so SSH would have no
    # allow rule and the test script's firewall check would fail.
    # Create one, scoped to Tailscale only - never open to the world.
    Write-Host "No inbound port 22 firewall rule found, so creating a scoped one..." -ForegroundColor Yellow
    try {
        New-NetFirewallRule -Name OpenSSH-Server-In-TCP -DisplayName 'OpenSSH SSH Server (sshd)' -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -RemoteAddress '100.64.0.0/10','fd7a:115c:a1e0::/48' -ErrorAction Stop | Out-Null
        Write-Host "Created firewall rule 'OpenSSH SSH Server (sshd)' scoped to Tailscale." -ForegroundColor DarkGray
    } catch {
        Write-Host "Could not create the firewall rule: $_" -ForegroundColor Yellow
    }
}

Write-Host "Adding public key..." -ForegroundColor Cyan
if ($StandardUser) {
    Write-Host "StandardUser: skipping the administrators file." -ForegroundColor DarkGray
} elseif ($targetIsAdmin) {
    Write-Host "'$UserName' is an administrator, so the key goes in the administrators file only." -ForegroundColor DarkGray
} else {
    Write-Host "'$UserName' is a standard user, so the key goes in the user file only." -ForegroundColor DarkGray
}
Add-KeyIfMissing -Path $keyFile -Key $PublicKey

Write-Host "Locking down key file permissions..." -ForegroundColor Cyan
# Use SIDs, not names, for the built-in accounts: "SYSTEM" and
# "Administrators" are localized on non-English Windows and icacls
# fails there. *S-1-5-18 is Local System, *S-1-5-32-544 is the
# Administrators group. The user's own account name resolves in any
# locale, so it stays a name.
# icacls does not trip $ErrorActionPreference, so check $LASTEXITCODE.
# Lock down only the file the key went into.
if ($keyFile -eq $userAuthKeys) {
    icacls $userAuthKeys /inheritance:r /grant "*S-1-5-18:(F)" /grant "${UserName}:(F)" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls failed on $userAuthKeys (exit code $LASTEXITCODE)." }
}
if ($keyFile -eq $adminAuthKeys) {
    icacls $adminAuthKeys /inheritance:r /grant "*S-1-5-18:(F)" /grant "*S-1-5-32-544:(F)" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "icacls failed on $adminAuthKeys (exit code $LASTEXITCODE)." }
}

Write-Host "Restarting SSH service..." -ForegroundColor Cyan
Restart-Service sshd

if ($DisablePasswordAuth) {
    # Turn off password login, using the same safe edit as the guide's
    # Security section: remove any existing PasswordAuthentication
    # line, then put the setting at the top of the file, above the
    # Match block at the end (a setting after Match only applies
    # inside it). Back up first, and validate with sshd -t before
    # restarting - a bad config stops sshd from starting, so restore
    # the pre-edit config and stop if validation fails.
    Write-Host "Turning off password login..." -ForegroundColor Cyan
    $cfg = 'C:\ProgramData\ssh\sshd_config'
    # Back up only once: on a re-run, .bak must stay the original
    # config, so the guide's Revoke step can restore it.
    if (-not (Test-Path "$cfg.bak")) { Copy-Item $cfg "$cfg.bak" }
    # Keep the pre-edit config in memory: restoring .bak on failure
    # would put back the original default config, which silently
    # turns password login back on if an earlier run had turned it
    # off. Restore what was there before this run instead.
    $before = Get-Content $cfg -Raw
    $text = $before -replace '(?m)^#?[ \t]*PasswordAuthentication[ \t]+\w+\r?\n', ''
    Set-Content $cfg -Value ("PasswordAuthentication no`r`n" + $text) -Encoding ascii -NoNewline
    $sshdExe = "$env:WINDIR\System32\OpenSSH\sshd.exe"
    if (-not (Test-Path $sshdExe)) {
        Set-Content $cfg -Value $before -Encoding ascii -NoNewline
        throw "sshd.exe not found at $sshdExe, so the new config could not be validated. The pre-edit config has been restored."
    }
    & $sshdExe -t
    if ($LASTEXITCODE -ne 0) {
        Set-Content $cfg -Value $before -Encoding ascii -NoNewline
        throw "sshd_config failed validation (sshd -t exit code $LASTEXITCODE). The pre-edit config has been restored."
    }
    Restart-Service sshd
    Write-Host "Password login is off (PasswordAuthentication no)." -ForegroundColor DarkGray
}

# Tailscale check - warn, don't fail. Muse needs the PC on the same tailnet.
# Tailscale is not on PATH in this session if it was installed after
# PowerShell was opened, so fall back to the default install location.
$tailscaleExe = $null
$tailscaleCmd = Get-Command tailscale -ErrorAction SilentlyContinue
if ($tailscaleCmd) { $tailscaleExe = $tailscaleCmd.Source }
if (-not $tailscaleExe) {
    $candidate = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
    if (Test-Path $candidate) { $tailscaleExe = $candidate }
}
if (-not $tailscaleExe) {
    Write-Host ""
    Write-Host "Tailscale does not seem to be installed. Install it from https://tailscale.com/download/windows and sign in, then run 'tailscale ip' to get this PC's Tailscale IP." -ForegroundColor Yellow
} else {
    # Do not call .Trim() on the result directly: when Tailscale is not
    # connected the pipeline returns $null, and .Trim() on $null throws
    # under $ErrorActionPreference = 'Stop'.
    $ip = & $tailscaleExe ip --ipv4 2>$null | Select-Object -First 1
    if ($ip) {
        $ip = $ip.Trim()
        Write-Host ""
        Write-Host "This PC's Tailscale IP is: $ip" -ForegroundColor Green
    } else {
        Write-Host ""
        Write-Host "Tailscale is installed but not connected. Open the Tailscale app and make sure it says Connected, then run 'tailscale ip'." -ForegroundColor Yellow
    }
}

Write-Host ""
Write-Host "Done. Muse can now SSH in as '$UserName'." -ForegroundColor Green
Write-Host "Tell Muse this PC's Tailscale IP and the username '$UserName' so it can test the connection."
Write-Host "To check the setup, run: powershell -ExecutionPolicy Bypass -File .\scripts\Test-MuseSshAccess.ps1"
