# Connect Muse to any Windows PC (SSH over Tailscale)

Lets Muse (your personal AI, running on its own VM) log in to a Windows PC over SSH so it can run commands, open apps, and work with you on that PC — without locking your screen.

## Before you start

- A Windows PC with admin rights. Windows 10 (version 1809 or later) or Windows 11.
- A Tailscale account. The PC and Muse must be on the same tailnet.
- Your AI's SSH **public** key (see Step 3). Never share the private key.
- About 10 minutes.

### How Muse joins your tailnet

Muse runs on its own virtual machine, not on your PC. For Muse to reach the PC over Tailscale, Muse's VM must be a node on the same tailnet as the PC. You authorise that in your Tailscale admin console — for example by sharing the tailnet with Muse's node, or by giving Muse an auth key to join. The exact step depends on how your Muse is set up; the point is that **you** put Muse on the tailnet, Muse cannot join it by itself. Once Muse is on the tailnet, it reaches the PC at its `100.x.x.x` Tailscale IP. (Muse's own network routes that connection through its egress proxy — that is Muse's side, you don't need to do anything about it.)

### Get this repo onto the PC

Clone it, or download the ZIP from GitHub and extract it:

```powershell
git clone https://github.com/tri682000/BeoUm.git
```

Windows blocks scripts downloaded from the internet. Unblock them first, and run PowerShell with the execution policy bypassed for the script (the default `Restricted` policy will refuse to run it):

```powershell
Get-ChildItem -Path .\BeoUm -Recurse | Unblock-File
powershell -ExecutionPolicy Bypass -File .\BeoUm\scripts\Install-MuseSshAccess.ps1 -PublicKey "ssh-ed25519 AAAA... your-key-comment"
```

## Step 1 — Install Tailscale

1. Download Tailscale for Windows: https://tailscale.com/download/windows
2. Install it and sign in with your Tailscale account.
3. Note the PC's Tailscale IP. Open the Tailscale app, or run `tailscale ip` in PowerShell. It looks like `100.x.x.x`. Keep it — you will give it to Muse in Step 6.

## Step 2 — Install OpenSSH Server

Open **PowerShell as Administrator** and run:

```powershell
Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
Start-Service sshd
Set-Service sshd -StartupType Automatic
```

Or run the script (it does Steps 2–5 for you). If you downloaded the repo as a ZIP, unblock the scripts first (see "Get this repo onto the PC" above), then run it with the execution policy bypassed:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\Install-MuseSshAccess.ps1 -PublicKey "ssh-ed25519 AAAA... your-key-comment"
```

## Step 3 — Add the AI's public key (so it can log in without a password)

First, get the AI's SSH public key. It is a single line starting with `ssh-ed25519` and ending with a comment. **Ask Muse for it** — for example: "Muse, what's your SSH public key?" Muse will give you the one line to use.

Only generate a new keypair if Muse doesn't already have one, and generate it **on Muse's side** (ask Muse to generate it). Do **not** run `ssh-keygen` on the PC — if you do, the private key stays on the PC and Muse can never log in with it. If you do need the command, it is:

```bash
ssh-keygen -t ed25519 -C "muse-vm-to-desktop"
# The public key is in ~/.ssh/id_ed25519.pub — copy that one line.
# Run this on Muse's side, not on the PC.
```

Put the public key in **both** of these files (admin accounts use the second one):

- `C:\Users\<your-username>\.ssh\authorized_keys`
- `C:\ProgramData\ssh\administrators_authorized_keys`

In admin PowerShell. This **appends** the key (it never replaces the file, so other keys already there are kept):

```powershell
$key = "ssh-ed25519 AAAA... your-key-comment"
New-Item -ItemType Directory -Force -Path "$env:USERPROFILE\.ssh" | Out-Null
if (-not (Test-Path "$env:USERPROFILE\.ssh\authorized_keys") -or -not ((Get-Content "$env:USERPROFILE\.ssh\authorized_keys" -Raw) -match [regex]::Escape($key))) {
    $key | Out-File -FilePath "$env:USERPROFILE\.ssh\authorized_keys" -Encoding ascii -Append
}
New-Item -ItemType Directory -Force -Path "C:\ProgramData\ssh" | Out-Null
if (-not (Test-Path "C:\ProgramData\ssh\administrators_authorized_keys") -or -not ((Get-Content "C:\ProgramData\ssh\administrators_authorized_keys" -Raw) -match [regex]::Escape($key))) {
    $key | Out-File -FilePath "C:\ProgramData\ssh\administrators_authorized_keys" -Encoding ascii -Append
}
```

(Or just run the install script — it does the same append-and-dedupe for you.)

## Step 4 — Lock down the key file permissions (SSH refuses the key if this is skipped)

In the same admin PowerShell:

```powershell
icacls "$env:USERPROFILE\.ssh\authorized_keys" /inheritance:r /grant "SYSTEM:(F)" /grant "${env:USERNAME}:(F)"
icacls "C:\ProgramData\ssh\administrators_authorized_keys" /inheritance:r /grant "SYSTEM:(F)" /grant "Administrators:(F)"
```

## Step 5 — Restart SSH and check it

```powershell
Restart-Service sshd
```

The firewall rule **"OpenSSH SSH Server (sshd)"** is created automatically and should be enabled. The SSH listener is on port 22.

To check the setup worked, run the test script:

```powershell
.\scripts\Test-MuseSshAccess.ps1
```

It checks the SSH service, the key files and their permissions, the firewall rule, and your Tailscale IP, and prints a pass/fail summary.

## Step 6 — Tell Muse and test

Tell Muse these two things:

1. The PC's Tailscale IP (from Step 1, e.g. `100.x.x.x`).
2. Your Windows username.

For example: "My PC is at 100.x.y.z, username your.username. Please test the SSH connection."

Muse will test the connection. If it works, Muse can now run commands on the PC.

**Use a local Windows account if you can.** A local account works straight away. A domain account does NOT accept the bare username — the SSH log says "Invalid user `<name>`". For a domain account, give Muse the full UPN instead (find it with `whoami /upn`, e.g. `user@domain.com`), or use a local account.

A Microsoft account (you sign in with an Outlook/Hotmail address) uses the form `MicrosoftAccount\you@outlook.com` as the SSH username, and an Entra ID (Azure AD) account uses `AzureAD\you@domain.com` or its UPN. Key authentication on Microsoft-account and Entra logins is commonly reported as problematic — if it fails, a local account is the reliable fallback.

## Reconnecting after the PC is off

Tailscale and the SSH service start automatically when the PC boots. So after the PC is off, just turn it on and connect it to the internet — Muse can then connect the same way as before. No setup to redo.

Muse cannot wake a PC that is off. The PC must be on for Muse to connect.

A few things can silently break access after it was working — check these if Muse suddenly can't connect:

- **Tailscale must connect before login.** In the Tailscale app, enable "Run unattended" (Preferences → Run unattended) so Tailscale connects even when no one is logged in. Without it, a reboot that stops at the login screen (for example after a Windows Update) leaves Tailscale disconnected.
- **Node-key expiry.** Tailscale node keys expire after 180 days by default. In the Tailscale admin console, disable key expiry for this PC (or re-authenticate when it expires) or access will stop with no warning.
- **Sleep and hibernate.** If the PC sleeps or hibernates, Tailscale and SSH stop responding until it wakes. Set the power plan so the PC doesn't sleep while you expect Muse to reach it, or wake it first.

## Security — read this before you start

This setup gives Muse a shell on your PC. Be clear-eyed about what that means:

- **A key in `administrators_authorized_keys` is full admin.** Anyone (or any AI) with the matching private key can run anything as Administrator on this PC. Only add a key you trust, and only for an AI you trust.
- **Prefer a standard account if you can.** If Muse only needs to run commands as a normal user, add the key to that user's `authorized_keys` only (not the administrators file) and skip the admin file entirely. The install script adds the key to both files; for a standard account, add it to the user file only.
- **Scope the firewall rules to Tailscale.** Windows creates its own rule as well as the `OpenSSH SSH Server (sshd)` rule, and both allow port 22 on any network by default, including LAN and public Wi-Fi. Scope every port 22 rule to the Tailscale ranges so SSH is only reachable over the tailnet — the IPv4 range `100.64.0.0/10` **and** Tailscale's IPv6 range `fd7a:115c:a1e0::/48` (without the IPv6 range, port 22 stays open on IPv6). The install script does this for you; if you followed the manual steps instead, run:

  ```powershell
  Set-NetFirewallRule -DisplayName "OpenSSH SSH Server (sshd)" -RemoteAddress '100.64.0.0/10','fd7a:115c:a1e0::/48'
  Set-NetFirewallRule -DisplayName "OpenSSH-Server-In-TCP" -RemoteAddress '100.64.0.0/10','fd7a:115c:a1e0::/48'
  ```

  If the second rule does not exist on your PC, that command will say so — that is fine. Do not rely on display names alone to find the rules (they are localized on non-English Windows); the install script and the test script find every port 22 rule by its port instead. The test script warns you if any port 22 rule is still open to everywhere.
- **Limit Muse in Tailscale.** In the Tailscale admin console you can add an ACL that lets Muse's node reach only this PC on port 22, and nothing else on your tailnet.
- **Turn off password login.** Once key login works, set `PasswordAuthentication no` in `C:\ProgramData\ssh\sshd_config` and restart sshd, so no one can guess a password to get in. **Important:** `sshd_config` ends with a `Match Group administrators` block — a setting added after that block only applies inside it, so it would not turn password login off. Put `PasswordAuthentication no` above the `Match` line. Before you change it, back the file up (`Copy-Item C:\ProgramData\ssh\sshd_config C:\ProgramData\ssh\sshd_config.bak`), and if you edit it with PowerShell write it without a BOM (`Set-Content -Encoding ascii`), because a BOM can break the config. After editing, validate it with `sshd -t` before restarting sshd — a bad config locks you out. Then verify it took effect with `sshd -T | findstr passwordauthentication` (it should print `passwordauthentication no`). Test key login in a new session before closing your current one, so you are never locked out.
- **Turn on secret scanning.** On GitHub, enable secret scanning with push protection for this repo (Settings → Code security → Secret scanning). It is free for public repos and blocks accidental pushes of keys and tokens. The `.gitignore` already excludes common key files; consider adding gitleaks as a pre-commit hook for a second layer.

## Revoke / uninstall

To remove Muse's access completely:

```powershell
# 1. Remove the key from both files (delete the ssh-ed25519 line for Muse).
# 2. Stop and disable the SSH service:
Stop-Service sshd
Set-Service sshd -StartupType Disabled
# 3. Remove the firewall rules (by display name and by rule name — the
# built-in rule's name is OpenSSH-Server-In-TCP):
Remove-NetFirewallRule -DisplayName "OpenSSH SSH Server (sshd)"
Remove-NetFirewallRule -DisplayName "OpenSSH-Server-In-TCP"
Remove-NetFirewallRule -Name "OpenSSH-Server-In-TCP"
# 4. Optional: uninstall Tailscale, or remove Muse's node from your tailnet in the Tailscale admin console.
```

## Notes and lessons learned

- **Muse tunnels through its own proxy.** Direct SSH from Muse's VM is blocked by the network; Muse routes through its egress proxy. That's Muse's side — you don't need to do anything.
- **GUI apps launched from SSH run hidden.** They run in session 0 and you can't see them. To show a window to you, Muse launches it via a scheduled task (`schtasks`). For example, to open Notepad visibly: `schtasks /create /tn "MuseShowNotepad" /tr "notepad.exe" /sc once /st 00:00 /f` then `schtasks /run /tn "MuseShowNotepad"` — the task runs in your session so you can see it. That's normal.
- **Don't use RDP as the working route.** RDP locks your screen (one interactive session). SSH + scheduled tasks lets Muse work WITH you on the same PC without locking it or stealing your cursor.
- **Don't use Quick Assist, TeamViewer, AnyDesk, Chrome Remote Desktop, or RustDesk** for this — in our setup they were all tried and blocked or failed. Your environment may differ, but they did not work for us.
- **The iPhone cannot be remote-controlled like a PC** (Apple doesn't allow it). The Muse app on the phone is the route for phone work.

## Troubleshooting

- **SSH says "Invalid user".** You are using a domain account with the bare username. Use the full UPN instead (see Step 6), or use a local account.
- **SSH refuses the key / "Permission denied (publickey)".** The key file permissions are wrong, or the key is in the wrong file. Re-run the install script (it sets both files and locks the permissions down), then run the test script to see what's wrong.
- **Muse can't reach the PC.** Make sure the PC is on, Tailscale is running and says Connected, and the IP you gave Muse is current. Run `tailscale ip` and compare.
- **The SSH service won't start.** Make sure you ran PowerShell as Administrator. Check with `Get-Service sshd` — it should say Running, and its StartupType should be Automatic.
- **The firewall blocks SSH.** The rules "OpenSSH SSH Server (sshd)" and "OpenSSH-Server-In-TCP" should exist and be enabled. Re-run the install script, or check with `Get-NetFirewallRule -DisplayName "OpenSSH SSH Server (sshd)"`.
