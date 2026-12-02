#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Checks that Muse's SSH access to this Windows PC is set up correctly.

.DESCRIPTION
    Verifies the OpenSSH Server service, the authorized_keys file
    that applies to this account and its permissions, the firewall
    rule, the SSH listener on port 22, and Tailscale, then prints a
    pass/fail summary. Run it after Install-MuseSshAccess.ps1,
    or any time the connection stops working.

    Run this in PowerShell as Administrator. See
    docs/connect-muse-to-pc.md for the full guide.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Test-MuseSshAccess.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'
$failures = 0

function Test-Step {
    param([string]$Name, [scriptblock]$Check, [string]$Fix)
    try {
        $ok = & $Check
    } catch {
        $ok = $false
    }
    if ($ok) {
        Write-Host "[PASS] $Name" -ForegroundColor Green
    } else {
        $script:failures++
        Write-Host "[FAIL] $Name" -ForegroundColor Red
        if ($Fix) { Write-Host "       Fix: $Fix" -ForegroundColor Yellow }
    }
}

Write-Host "Checking Muse SSH access..." -ForegroundColor Cyan
Write-Host ""

Test-Step -Name "OpenSSH Server is installed" -Check {
    $cap = Get-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 -ErrorAction SilentlyContinue
    $cap -and $cap.State -eq 'Installed'
} -Fix "Run .\scripts\Install-MuseSshAccess.ps1 -PublicKey `"ssh-ed25519 ...`""

Test-Step -Name "SSH service (sshd) is running" -Check {
    (Get-Service sshd -ErrorAction SilentlyContinue).Status -eq 'Running'
} -Fix "Run: Start-Service sshd"

Test-Step -Name "SSH service starts automatically" -Check {
    (Get-Service sshd -ErrorAction SilentlyContinue).StartType -eq 'Automatic'
} -Fix "Run: Set-Service sshd -StartupType Automatic"

# OpenSSH reads administrators_authorized_keys for admin accounts and
# the user's own authorized_keys for standard accounts. The key only
# needs to be in the file that applies to the account Muse logs in
# as — requiring it in both files fails valid setups either way.
$userAuthKeys  = "$env:USERPROFILE\.ssh\authorized_keys"
$adminAuthKeys = 'C:\ProgramData\ssh\administrators_authorized_keys'

function Test-KeyPresent {
    param([string]$Path)
    (Test-Path $Path) -and ((Get-Content $Path -Raw) -match '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/=]+')
}

# Check the key file that applies to this account. OpenSSH reads
# administrators_authorized_keys for admin accounts and the user's own
# authorized_keys for standard accounts — checking the wrong file gives a
# false pass (sshd ignores the user file for admins).
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
$keyFile = if ($isAdmin) { $adminAuthKeys } else { $userAuthKeys }

Test-Step -Name "Public key is in $keyFile" -Check {
    Test-KeyPresent $keyFile
} -Fix "Run the install script with your AI's public key."

Test-Step -Name "Key file permissions are locked down ($keyFile)" -Check {
    if (-not (Test-Path $keyFile)) { return $false }
    $acl = Get-Acl $keyFile
    # Inheritance must be disabled, and only SYSTEM, Administrators,
    # and the owning account may have access. Anything broader (for
    # example Everyone) makes OpenSSH refuse the key.
    # Compare SIDs, not names: "Administrators" and "SYSTEM" are
    # localized on non-English Windows, SIDs are not.
    if (-not $acl.AreAccessRulesProtected) { return $false }
    $userSid = ([Security.Principal.WindowsIdentity]::GetCurrent()).User.Value
    $allowedSids = @('S-1-5-18', 'S-1-5-32-544', $userSid)
    $bad = @($acl.Access | Where-Object {
        try {
            $sid = $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value
        } catch {
            $sid = $null
        }
        ($null -eq $sid) -or ($allowedSids -notcontains $sid)
    })
    ($bad.Count -eq 0) -and ($acl.Access.Count -ge 1)
} -Fix "Re-run the install script — it locks the permissions down. Wrong permissions are the most common cause of 'Permission denied (publickey)'."

Test-Step -Name "SSH is listening on port 22" -Check {
    $null -ne (Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue)
} -Fix "Check sshd is running and the firewall rule allows port 22."

Test-Step -Name "Firewall rule 'OpenSSH SSH Server (sshd)' is enabled" -Check {
    $rule = Get-NetFirewallRule -DisplayName "OpenSSH SSH Server (sshd)" -ErrorAction SilentlyContinue
    $rule -and ($rule.Enabled -eq 'True')
} -Fix "Re-run the install script, or enable the rule in Windows Defender Firewall."

# A warning flags a hardening gap without failing the run. An unscoped
# port 22 rule does not break the connection, but it leaves SSH reachable
# from any network, not just Tailscale. Check every inbound rule on port
# 22 (there can be more than one, and display names are localized), and
# require both the IPv4 and the IPv6 Tailscale ranges.
# Windows may return an IPv4 range in mask form (100.64.0.0/255.192.0.0)
# instead of CIDR form (100.64.0.0/10) — accept both.
$ipv4Forms = @('100.64.0.0/10', '100.64.0.0/255.192.0.0')
$ipv6Forms = @('fd7a:115c:a1e0::/48')
$unscopedPort22 = @()
$port22Rules = Get-NetFirewallRule -Direction Inbound -ErrorAction SilentlyContinue | Where-Object {
    ($_ | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue).LocalPort -contains '22'
}
foreach ($r in $port22Rules) {
    if ($r.Enabled -ne 'True') { continue }
    $addr = (Get-NetFirewallAddressFilter -AssociatedNetFirewallRule $r -ErrorAction SilentlyContinue).RemoteAddress
    $hasIPv4 = ($ipv4Forms | Where-Object { $addr -contains $_ }).Count -gt 0
    $hasIPv6 = ($ipv6Forms | Where-Object { $addr -contains $_ }).Count -gt 0
    if (-not ($hasIPv4 -and $hasIPv6)) { $unscopedPort22 += $r.DisplayName }
}
if ($unscopedPort22.Count -gt 0) {
    Write-Host "[WARN] Port 22 is open to networks other than Tailscale ($($unscopedPort22 -join ', '))" -ForegroundColor Yellow
    Write-Host "       Scope every port 22 rule to Tailscale: Set-NetFirewallRule -Name '<rule>' -RemoteAddress '100.64.0.0/10','fd7a:115c:a1e0::/48'. See the guide's Security section." -ForegroundColor Yellow
}

# Warn if password login is still on. Key-only is the secure setting;
# a password that can be guessed is the weak point once the key is in place.
$sshdT = (& sshd -T 2>$null)
if ($sshdT -and ($sshdT -match '(?i)^passwordauthentication\s+yes')) {
    Write-Host "[WARN] Password login is still enabled (passwordauthentication yes)." -ForegroundColor Yellow
    Write-Host "       Set 'PasswordAuthentication no' in C:\ProgramData\ssh\sshd_config (above the Match block), run 'sshd -t', then restart sshd. See the guide's Security section." -ForegroundColor Yellow
}

$tailscale = Get-Command tailscale -ErrorAction SilentlyContinue
Test-Step -Name "Tailscale is installed" -Check {
    $null -ne $tailscale
} -Fix "Install it from https://tailscale.com/download/windows and sign in."

if ($tailscale) {
    $ip = (& tailscale ip --ipv4 2>$null | Select-Object -First 1)
    if ($ip) { $ip = $ip.Trim() }
    Test-Step -Name "Tailscale is connected (has an IP)" -Check {
        -not [string]::IsNullOrWhiteSpace($ip)
    } -Fix "Open the Tailscale app and make sure it says Connected."
    Test-Step -Name "Tailscale status is healthy" -Check {
        $status = (& tailscale status 2>$null) -join "`n"
        $status -and ($status -notmatch 'Logged out|Needs login|stopped')
    } -Fix "Run 'tailscale up' or sign in again in the Tailscale app."
    if ($ip) {
        # The SSH username depends on the account type. A domain
        # account does NOT accept the bare name — give Muse the UPN.
        $upn = (& whoami /upn 2>$null)
        if ($upn) { $upn = $upn.Trim() }
        $sshUser = if ($upn -and $upn -ne $env:USERNAME) { $upn } else { $env:USERNAME }
        Write-Host ""
        Write-Host "This PC's Tailscale IP is: $ip" -ForegroundColor Green
        Write-Host "Give this IP and the SSH username '$sshUser' to Muse so it can test the connection."
        if ($upn -and $upn -ne $env:USERNAME) {
            Write-Host "Note: this is a domain account, so the UPN (not the bare username) is the SSH login." -ForegroundColor Yellow
        }
        # A Microsoft or Entra account is not a local account, and whoami
        # /upn does not return a usable login for it. The bare username
        # will not work — warn and show what whoami reports.
        if ($env:USERDOMAIN -ne $env:COMPUTERNAME) {
            $who = (& whoami 2>$null)
            if ($who) { $who = $who.Trim() }
            Write-Host "Note: this is not a local account (whoami reports: $who)." -ForegroundColor Yellow
            Write-Host "For a Microsoft account the SSH username is 'MicrosoftAccount\<your email>'; for Entra ID use 'AzureAD\<your email>' or the UPN. See the guide, Step 6." -ForegroundColor Yellow
        }
    }
}

Write-Host ""
if ($failures -eq 0) {
    Write-Host "All checks passed. Muse should be able to connect." -ForegroundColor Green
} else {
    Write-Host "$failures check(s) failed. Fix the items above, then run this script again." -ForegroundColor Red
}
