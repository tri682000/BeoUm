#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Checks that Muse's SSH access to this Windows PC is set up correctly.

.DESCRIPTION
    Verifies the OpenSSH Server service, the authorized_keys file
    that applies to the account Muse logs in as and its permissions,
    the firewall rule, the SSH listener on port 22, and Tailscale,
    then prints a pass/fail summary. Run it after
    Install-MuseSshAccess.ps1, or any time the connection stops working.

    Run this in PowerShell as Administrator. By default it tests the
    account you are running as; pass -UserName to test a different
    account (for example a standard account Muse logs in as). See
    docs/connect-muse-to-pc.md for the full guide.

.PARAMETER UserName
    The Windows account Muse logs in as. Defaults to the current user.
    The key file that applies depends on this account: admin accounts
    use administrators_authorized_keys, standard accounts use their own
    authorized_keys.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Test-MuseSshAccess.ps1
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Test-MuseSshAccess.ps1 -UserName "standarduser"
#>
[CmdletBinding()]
param(
    [string]$UserName = $env:USERNAME
)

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
} -Fix "Run: powershell -ExecutionPolicy Bypass -File .\scripts\Install-MuseSshAccess.ps1 -PublicKey `"ssh-ed25519 ...`""

Test-Step -Name "SSH service (sshd) is running" -Check {
    (Get-Service sshd -ErrorAction SilentlyContinue).Status -eq 'Running'
} -Fix "Run: Start-Service sshd"

Test-Step -Name "SSH service starts automatically" -Check {
    (Get-Service sshd -ErrorAction SilentlyContinue).StartType -eq 'Automatic'
} -Fix "Run: Set-Service sshd -StartupType Automatic"

# OpenSSH reads administrators_authorized_keys for admin accounts and
# the user's own authorized_keys for standard accounts. The key only
# needs to be in the file that applies to the account Muse logs in
# as - requiring it in both files fails valid setups either way.
# Resolve the target user's profile path. Do not use $env:USERPROFILE:
# that is the elevated admin's profile, not necessarily the account
# Muse logs in as. A UPN (user@domain.com) is not a folder name, so
# try the short name too.
$profileItem = Get-Item "C:\Users\$UserName" -ErrorAction SilentlyContinue
if (-not $profileItem -and $UserName -match '@') {
    $shortName = ($UserName -split '@')[0]
    $profileItem = Get-Item "C:\Users\$shortName" -ErrorAction SilentlyContinue
}
if ($profileItem) {
    $profilePath = $profileItem.FullName
} elseif ($PSBoundParameters.ContainsKey('UserName')) {
    # A named -UserName that does not resolve must stop here. Falling
    # back to the current user's profile would test the wrong account.
    throw "Profile for '$UserName' not found under C:\Users. Check the username and re-run."
} else {
    $profilePath = $env:USERPROFILE
}
$userAuthKeys  = Join-Path $profilePath '.ssh\authorized_keys'
$adminAuthKeys = 'C:\ProgramData\ssh\administrators_authorized_keys'

# Is the target user an administrator? Do not use the current identity:
# the script requires elevation, so it is always an admin and that check
# can never pick the user file. Check whether -UserName is in the local
# Administrators group (SID S-1-5-32-544) instead. Compare SIDs for
# local accounts; fall back to name matching for domain accounts.
# Get-LocalGroupMember fails on PCs where the group contains Entra
# (AzureAD) or orphaned members, so fall back to ADSI, which lists
# the members without resolving each one. If the group cannot be
# listed at all, the key is accepted in either file (see below) rather
# than failing an admin whose lookup failed.
$targetSid = (Get-LocalUser $UserName -ErrorAction SilentlyContinue).SID.Value
$adminMembers = Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction SilentlyContinue
$isAdmin = $false
$adminLookupFailed = $false
if ($adminMembers) {
    if ($targetSid) {
        $isAdmin = ($adminMembers.SID.Value -contains $targetSid)
    } else {
        # Domain account: the group lists members as DOMAIN\user. Match
        # by the short name (before @ in a UPN, or after \ in DOMAIN\user).
        $shortName = ($UserName -split '@')[0] -replace '^.*\\', ''
        $isAdmin = ($adminMembers | Where-Object { $_.Name -eq $UserName -or $_.Name -like "*\$shortName" }).Count -gt 0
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
        $isAdmin = ($adminNames -contains $UserName) -or ($adminNames -contains $shortName)
    } else {
        $adminLookupFailed = $true
    }
}
$keyFile = if ($isAdmin) { $adminAuthKeys } else { $userAuthKeys }

function Test-KeyPresent {
    param([string]$Path)
    # (?m) makes ^ match at the start of any line, not just the start of
    # the file. Without it a key on line 2 (or after a blank line or
    # comment) gives a false FAIL.
    (Test-Path $Path) -and ((Get-Content $Path -Raw) -match '(?m)^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/=]+')
}

if ($adminLookupFailed) {
    Write-Host "Note: could not list the Administrators group, so the key is accepted in either key file." -ForegroundColor Yellow
    if (Test-KeyPresent $userAuthKeys) { $keyFile = $userAuthKeys }
    elseif (Test-KeyPresent $adminAuthKeys) { $keyFile = $adminAuthKeys }
    else { $keyFile = $userAuthKeys }
}

Test-Step -Name "Public key is in $keyFile" -Check {
    if ($adminLookupFailed) {
        (Test-KeyPresent $userAuthKeys) -or (Test-KeyPresent $adminAuthKeys)
    } else {
        Test-KeyPresent $keyFile
    }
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
    # The file may list SYSTEM, Administrators, and the account it
    # belongs to. Use the target user's SID, not the current user's:
    # the script runs elevated, so the current user is an admin even
    # when testing a standard account. Get-LocalUser cannot resolve
    # a domain or Entra account, so resolve the SID from the account
    # name instead - without it, a domain account falls back to the
    # elevated user's SID and gives a false FAIL.
    $allowedSids = @('S-1-5-18', 'S-1-5-32-544')
    if (-not $targetSid) {
        try { $targetSid = ([Security.Principal.NTAccount]$UserName).Translate([Security.Principal.SecurityIdentifier]).Value } catch { $targetSid = $null }
    }
    if ($targetSid) { $allowedSids += $targetSid } else { $allowedSids += ([Security.Principal.WindowsIdentity]::GetCurrent()).User.Value }
    $bad = @($acl.Access | Where-Object {
        try {
            $sid = $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value
        } catch {
            $sid = $null
        }
        ($null -eq $sid) -or ($allowedSids -notcontains $sid)
    })
    ($bad.Count -eq 0) -and ($acl.Access.Count -ge 1)
} -Fix "Re-run the install script - it locks the permissions down. Wrong permissions are the most common cause of 'Permission denied (publickey)'."

Test-Step -Name "SSH is listening on port 22" -Check {
    $null -ne (Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue)
} -Fix "Check sshd is running and the firewall rule allows port 22."

Test-Step -Name "Firewall allows inbound SSH (port 22)" -Check {
    # Find the rule by port, not by name: the built-in rule may have
    # been removed or renamed while a custom rule on port 22 works.
    # Display names are localized on non-English Windows, so do not
    # rely on them either.
    $rules = @(Get-NetFirewallRule -Direction Inbound -ErrorAction SilentlyContinue | Where-Object {
        ($_.Action -eq 'Allow') -and ($_.Enabled -eq 'True') -and (($_ | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue).LocalPort -contains '22')
    })
    $rules.Count -gt 0
} -Fix "Re-run the install script, or enable the SSH rule in Windows Defender Firewall."

# A warning flags a hardening gap without failing the run. An unscoped
# port 22 rule does not break the connection, but it leaves SSH reachable
# from any network, not just Tailscale. Check every inbound rule on port
# 22 (there can be more than one, and display names are localized), and
# require both the IPv4 and the IPv6 Tailscale ranges.
# Windows may return an IPv4 range in mask form (100.64.0.0/255.192.0.0)
# instead of CIDR form (100.64.0.0/10) - accept both.
$ipv4Forms = @('100.64.0.0/10', '100.64.0.0/255.192.0.0')
$ipv6Forms = @('fd7a:115c:a1e0::/48')
$unscopedPort22 = @()
$port22Rules = Get-NetFirewallRule -Direction Inbound -ErrorAction SilentlyContinue | Where-Object {
    ($_.Action -eq 'Allow') -and (($_ | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue).LocalPort -contains '22')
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
# Use the full path: sshd may not be on PATH if the shell predates the install.
$sshdExe = "$env:WINDIR\System32\OpenSSH\sshd.exe"
$sshdT = $null
if (Test-Path $sshdExe) { $sshdT = & $sshdExe -T 2>$null }
if ($sshdT -and ($sshdT -match '(?i)^passwordauthentication\s+yes')) {
    Write-Host "[WARN] Password login is still enabled (passwordauthentication yes)." -ForegroundColor Yellow
    Write-Host "       Set 'PasswordAuthentication no' in C:\ProgramData\ssh\sshd_config (above the Match block), run 'sshd -t', then restart sshd. See the guide's Security section." -ForegroundColor Yellow
}

# Tailscale is not on PATH in this session if it was installed after
# PowerShell was opened, so fall back to the default install location.
$tailscaleExe = $null
$tailscaleCmd = Get-Command tailscale -ErrorAction SilentlyContinue
if ($tailscaleCmd) { $tailscaleExe = $tailscaleCmd.Source }
if (-not $tailscaleExe) {
    $candidate = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
    if (Test-Path $candidate) { $tailscaleExe = $candidate }
}
Test-Step -Name "Tailscale is installed" -Check {
    $null -ne $tailscaleExe
} -Fix "Install it from https://tailscale.com/download/windows and sign in."

if ($tailscaleExe) {
    $ip = (& $tailscaleExe ip --ipv4 2>$null | Select-Object -First 1)
    if ($ip) { $ip = $ip.Trim() }
    Test-Step -Name "Tailscale is connected (has an IP)" -Check {
        -not [string]::IsNullOrWhiteSpace($ip)
    } -Fix "Open the Tailscale app and make sure it says Connected."
    Test-Step -Name "Tailscale status is healthy" -Check {
        $status = (& $tailscaleExe status 2>$null) -join "`n"
        $status -and ($status -notmatch 'Logged out|Needs login|stopped')
    } -Fix "Run 'tailscale up' or sign in again in the Tailscale app."
    if ($ip) {
        # The SSH username depends on the account type. A domain
        # account does NOT accept the bare name - give Muse the UPN.
        # whoami reports the elevated account, not -UserName, so only
        # use it when testing the current user. Otherwise print
        # -UserName as given.
        if ($UserName -eq $env:USERNAME) {
            $upn = (& whoami /upn 2>$null)
            if ($upn) { $upn = $upn.Trim() }
            $sshUser = if ($upn -and $upn -ne $env:USERNAME) { $upn } else { $env:USERNAME }
        } else {
            $upn = $null
            $sshUser = $UserName
        }
        Write-Host ""
        Write-Host "This PC's Tailscale IP is: $ip" -ForegroundColor Green
        Write-Host "Give this IP and the SSH username '$sshUser' to Muse so it can test the connection."
        if ($upn -and $upn -ne $env:USERNAME) {
            Write-Host "Note: this is a domain account, so the UPN (not the bare username) is the SSH login." -ForegroundColor Yellow
        }
        # A Microsoft or Entra account is not a local account, and whoami
        # /upn does not return a usable login for it. The bare username
        # may not work. Detect the account type from the local user's
        # PrincipalSource. (Checking $env:USERDOMAIN against
        # $env:COMPUTERNAME does not work here: on a Microsoft-account
        # PC they are equal, so that check never fires.)
        $principalSource = (Get-LocalUser $UserName -ErrorAction SilentlyContinue).PrincipalSource
        if ($principalSource -eq 'MicrosoftAccount') {
            Write-Host "Note: this is a Microsoft account. The SSH username may need the form 'MicrosoftAccount\<your email>' instead of the bare username. If login fails, check the OpenSSH/Operational log (see the guide, Troubleshooting)." -ForegroundColor Yellow
        } elseif ($principalSource -eq 'AzureAD') {
            Write-Host "Note: this is an Entra ID account. The SSH username may need the form 'AzureAD\<your email>' or the UPN instead of the bare username. If login fails, check the OpenSSH/Operational log (see the guide, Troubleshooting)." -ForegroundColor Yellow
        }
    }
}

Write-Host ""
if ($failures -eq 0) {
    Write-Host "All checks passed. Muse should be able to connect." -ForegroundColor Green
} else {
    Write-Host "$failures check(s) failed. Fix the items above, then run this script again." -ForegroundColor Red
}
