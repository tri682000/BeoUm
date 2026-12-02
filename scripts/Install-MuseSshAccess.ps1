#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Gives Muse (your AI) SSH access to this Windows PC over Tailscale.

.DESCRIPTION
    Installs OpenSSH Server, adds the AI's SSH public key to both
    authorized_keys locations, locks down the key file permissions,
    and restarts the SSH service.

    Safe to re-run: it adds the key only if it is not already there,
    so it will not wipe other keys.

    Run this in PowerShell as Administrator. See
    docs/connect-muse-to-pc.md for the full guide.

.PARAMETER PublicKey
    The AI's SSH public key, one line, starting with "ssh-ed25519".
    This is the PUBLIC key only — never pass a private key here.

.PARAMETER UserName
    The Windows user to grant access to. Defaults to the current user.
    For a domain account, pass the full UPN (e.g. user@domain.com);
    the bare username is rejected by OpenSSH for domain accounts.

.EXAMPLE
    .\Install-MuseSshAccess.ps1 -PublicKey "ssh-ed25519 AAAA... muse-vm-to-desktop"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^ssh-(ed25519|rsa|ecdsa) [A-Za-z0-9+/=]+( .+)?$')]
    [string]$PublicKey,

    [string]$UserName = $env:USERNAME
)

$ErrorActionPreference = 'Stop'

function Add-KeyIfMissing {
    param([string]$Path, [string]$Key)
    New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
    if (Test-Path $Path) {
        $existing = Get-Content $Path -Raw -ErrorAction SilentlyContinue
        if ($existing -and $existing -match [regex]::Escape($Key.Trim())) {
            Write-Host "Key already present in $Path — skipping." -ForegroundColor DarkGray
            return
        }
    }
    $Key | Out-File -FilePath $Path -Encoding ascii -Append
    Write-Host "Key added to $Path" -ForegroundColor Cyan
}

Write-Host "Installing OpenSSH Server..." -ForegroundColor Cyan
Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 | Out-Null

Write-Host "Starting SSH service..." -ForegroundColor Cyan
Start-Service sshd
Set-Service sshd -StartupType Automatic

# Resolve the user's profile path (works for local and domain accounts).
$profilePath = (Get-Item "C:\Users\$UserName" -ErrorAction SilentlyContinue)?.FullName
if (-not $profilePath) {
    # Fall back to the current user's profile.
    $profilePath = $env:USERPROFILE
    Write-Host "Could not resolve profile for '$UserName'; using $profilePath." -ForegroundColor Yellow
}

$userSshDir   = Join-Path $profilePath '.ssh'
$userAuthKeys = Join-Path $userSshDir 'authorized_keys'
$adminAuthKeys = 'C:\ProgramData\ssh\administrators_authorized_keys'

Write-Host "Adding public key..." -ForegroundColor Cyan
Add-KeyIfMissing -Path $userAuthKeys -Key $PublicKey
Add-KeyIfMissing -Path $adminAuthKeys -Key $PublicKey

Write-Host "Locking down key file permissions..." -ForegroundColor Cyan
icacls $userAuthKeys /inheritance:r /grant "SYSTEM:(F)" /grant "${UserName}:(F)" | Out-Null
icacls $adminAuthKeys /inheritance:r /grant "SYSTEM:(F)" /grant "Administrators:(F)" | Out-Null

Write-Host "Restarting SSH service..." -ForegroundColor Cyan
Restart-Service sshd

# Tailscale check — warn, don't fail. Muse needs the PC on the same tailnet.
$tailscale = Get-Command tailscale -ErrorAction SilentlyContinue
if (-not $tailscale) {
    Write-Host ""
    Write-Host "Tailscale does not seem to be installed. Install it from https://tailscale.com/download/windows and sign in, then run 'tailscale ip' to get this PC's Tailscale IP." -ForegroundColor Yellow
} else {
    $ip = (& tailscale ip --ipv4 2>$null | Select-Object -First 1).Trim()
    if ($ip) {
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
Write-Host "To check the setup, run: .\scripts\Test-MuseSshAccess.ps1"
