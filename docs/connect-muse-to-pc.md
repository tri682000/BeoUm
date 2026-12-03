# Connect Muse to any Windows PC (SSH over Tailscale)

Lets Muse (your personal AI, running on its own VM) log in to a Windows PC over SSH so it can run commands, open apps, and work with you on that PC — without locking your screen.

## Before you start

- A Windows PC with admin rights. Windows 10 (version 1809 or later) or Windows 11.
- A Tailscale account. The PC and Muse must be on the same tailnet.
- Your AI's SSH **public** key (see Step 3). Never share the private key.
- Read the Security section (near the end of this guide) before you start — this setup gives Muse a shell on your PC, so know what that means first.
- Skim `scripts/Install-MuseSshAccess.ps1` before you run it — it runs as Administrator, so know what it does first.
- About 10 minutes.

### How Muse joins your tailnet

Muse runs on its own virtual machine, not on your PC. For Muse to reach the PC over Tailscale, Muse's VM must be a node on the same tailnet as the PC. You authorise that in your Tailscale admin console — for example by sharing this PC with Muse's Tailscale account (node sharing), or by giving Muse a one-time, expiring, tagged auth key to join. The exact step depends on how your Muse is set up; the point is that **you** put Muse on the tailnet, Muse cannot join it by itself. Once Muse is on the tailnet, it reaches the PC at its `100.x.x.x` Tailscale IP. (Muse's own network routes that connection through its egress proxy — that is Muse's side, you don't need to do anything about it.)

### Get this repo onto the PC

Clone it, or download the ZIP from GitHub and extract it. Windows does not ship with Git — install Git for Windows, or use the ZIP. On the PC, in **PowerShell as Administrator**:

```powershell
cd $HOME
git clone https://github.com/tri682000/BeoUm.git
cd BeoUm
```

(A ZIP extracts to a folder named `BeoUm-main`, not `BeoUm` — `cd` into that folder instead: `cd BeoUm-main`. Elevated PowerShell often starts in `C:\Windows\system32`, so `cd $HOME` first keeps the clone out of there. This clones `main`, which has the latest fixes.)

Windows blocks scripts downloaded from the internet. Unblock them first (the default `Restricted` execution policy will refuse to run a blocked script). Only needed if you downloaded the ZIP — `git clone` does not mark files as downloaded, so they don't need unblocking:

```powershell
Get-ChildItem -Recurse -File | Unblock-File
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

Or run the script (it does Steps 2–5 for you). If you downloaded the repo as a ZIP, unblock the scripts first (see "Get this repo onto the PC" above), then run it with the execution policy bypassed (get the key from Step 3 first):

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

Which file the key goes in depends on the account type:

- **Administrator account** → `C:\ProgramData\ssh\administrators_authorized_keys` only. OpenSSH ignores the user file for admins. Note that this file applies to **every** admin account on the PC, not just yours — a key here works for any admin.
- **Standard account** → `C:\Users\<standard-username>\.ssh\authorized_keys` only.

A standard user cannot run an elevated script themselves, so an admin has to do this step for them. The install script does it for you — run it as Administrator with `-UserName <standard-username>` (it writes only the file that applies). If you are doing it by hand, an admin runs one of these blocks in admin PowerShell. Use the **standard user's** profile path (`C:\Users\<standard-username>`), not the admin's (`$env:USERPROFILE` is the admin's profile when elevated). This **appends** the key (it never replaces the file, so other keys already there are kept). If the file's last line has no trailing newline, start the new key on a fresh line first, or the new key is glued onto the previous one and both break.

**Administrator account** (the key goes in the admin file only):

```powershell
$key = "ssh-ed25519 AAAA... your-key-comment"
New-Item -ItemType Directory -Force -Path "C:\ProgramData\ssh" | Out-Null
if (-not (Test-Path "C:\ProgramData\ssh\administrators_authorized_keys") -or -not ((Get-Content "C:\ProgramData\ssh\administrators_authorized_keys" -Raw) -match [regex]::Escape($key))) {
    $prefix = ''
    if ((Test-Path "C:\ProgramData\ssh\administrators_authorized_keys") -and (Get-Item "C:\ProgramData\ssh\administrators_authorized_keys").Length -gt 0 -and ((Get-Content "C:\ProgramData\ssh\administrators_authorized_keys" -Raw) -notmatch "\r?\n$")) { $prefix = [Environment]::NewLine }
    Add-Content -Path "C:\ProgramData\ssh\administrators_authorized_keys" -Value ($prefix + $key) -Encoding ascii
}
```

**Standard account** (replace `<standard-username>` with the standard user's name; the key goes in that user's file only):

```powershell
$key = "ssh-ed25519 AAAA... your-key-comment"
$standardUser = "<standard-username>"
New-Item -ItemType Directory -Force -Path "C:\Users\$standardUser\.ssh" | Out-Null
$authKeys = "C:\Users\$standardUser\.ssh\authorized_keys"
if (-not (Test-Path $authKeys) -or -not ((Get-Content $authKeys -Raw) -match [regex]::Escape($key))) {
    $prefix = ''
    if ((Test-Path $authKeys) -and (Get-Item $authKeys).Length -gt 0 -and ((Get-Content $authKeys -Raw) -notmatch "\r?\n$")) { $prefix = [Environment]::NewLine }
    Add-Content -Path $authKeys -Value ($prefix + $key) -Encoding ascii
}
```

(Or just run the install script — it does the same append-and-dedupe for you.)

## Step 4 — Lock down the key file permissions (SSH refuses the key if this is skipped)

In the same admin PowerShell. Lock down only the file the key went into. Use SIDs, not names, for the built-in accounts — "SYSTEM" and "Administrators" are localized on non-English Windows and icacls fails there. `*S-1-5-18` is Local System, `*S-1-5-32-544` is the Administrators group. Your own account name resolves in any locale, so it stays a name. For a standard account, use that user's profile path (`C:\Users\<standard-username>`), not `$env:USERPROFILE` (which is the admin's profile when elevated):

```powershell
# Administrator account:
icacls "C:\ProgramData\ssh\administrators_authorized_keys" /inheritance:r /grant "*S-1-5-18:(F)" /grant "*S-1-5-32-544:(F)"
# Standard account (replace <standard-username>):
icacls "C:\Users\<standard-username>\.ssh\authorized_keys" /inheritance:r /grant "*S-1-5-18:(F)" /grant "<standard-username>:(F)"
```

## Step 5 — Restart SSH and check it

```powershell
Restart-Service sshd
```

The firewall rule **"OpenSSH SSH Server (sshd)"** is created automatically and should be enabled. The SSH listener is on port 22. By default that rule allows port 22 on any network, including LAN and public Wi-Fi — scope it to Tailscale only (see the Security section for why), using the rule *name*, not the display name:

```powershell
Set-NetFirewallRule -Name "OpenSSH-Server-In-TCP" -RemoteAddress '100.64.0.0/10','fd7a:115c:a1e0::/48'
```

To check the setup worked, run the test script. Use the execution-policy bypass — running it plainly fails under the default `Restricted` policy:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\Test-MuseSshAccess.ps1
```

It checks the SSH service, the key files and their permissions, the firewall rule, and your Tailscale IP, and prints a pass/fail summary.

## Step 6 — Tell Muse and test

Tell Muse these two things:

1. The PC's Tailscale IP (from Step 1, e.g. `100.x.x.x`).
2. Your Windows username.

For example: "My PC is at 100.x.y.z, username your.username. Please test the SSH connection."

Muse will test the connection. If it works, Muse can now run commands on the PC.

**Use a local Windows account if you can.** A local account works straight away. A domain account does NOT accept the bare username — the SSH log says "Invalid user `<name>`". For a domain account, give Muse the full UPN instead (find it with `whoami /upn`, e.g. `user@domain.com`), or use a local account.

A Microsoft account (you sign in with an Outlook/Hotmail address) may need the form `MicrosoftAccount\you@outlook.com` as the SSH username, and an Entra ID (Azure AD) account may need `AzureAD\you@domain.com` or its UPN. Key authentication on Microsoft-account and Entra logins is commonly reported as problematic — if it fails, check the OpenSSH/Operational log (see Troubleshooting) and use a local account as the reliable fallback.

## Reconnecting after the PC is off

Tailscale (if "Run unattended" is on) and the SSH service start automatically when the PC boots. So after the PC is off, just turn it on and connect it to the internet — Muse can then connect the same way as before. No setup to redo, as long as the three points below hold.

Muse cannot wake a PC that is off. The PC must be on for Muse to connect.

A few things can silently break access after it was working — check these if Muse suddenly can't connect:

- **Tailscale must connect before login.** In the Tailscale app, enable "Run unattended" (Preferences → Run unattended) so Tailscale connects even when no one is logged in. Without it, a reboot that stops at the login screen (for example after a Windows Update) leaves Tailscale disconnected.
- **Node-key expiry.** Tailscale node keys expire after 180 days by default. In the Tailscale admin console, disable key expiry for this PC (or re-authenticate when it expires) or access will stop with no warning.
- **Sleep and hibernate.** If the PC sleeps or hibernates, Tailscale and SSH stop responding until it wakes. Set the power plan so the PC doesn't sleep while you expect Muse to reach it, or wake it first.

## Security — read this before you start

This setup gives Muse a shell on your PC. Be clear-eyed about what that means:

- **A key in `administrators_authorized_keys` is full admin.** Anyone (or any AI) with the matching private key can run anything as Administrator on this PC. Only add a key you trust, and only for an AI you trust.
- **Prefer a standard account if you can.** If Muse only needs to run commands as a normal user, add the key to that user's `authorized_keys` only (not the administrators file) and skip the admin file entirely. The install script writes only the file that applies to `-UserName` by default. If it cannot tell whether the account is an admin, it stops and asks you to re-run with `-StandardUser` (standard account) or `-AdministratorUser` (admin account) — it never writes the key to both files.
- **Scope the firewall rules to Tailscale.** There is usually one built-in rule for SSH (rule name `OpenSSH-Server-In-TCP`, display name `OpenSSH SSH Server (sshd)`), plus any rules you created yourself. By default it allows port 22 on any network, including LAN and public Wi-Fi. Scope every port 22 rule to the Tailscale ranges so SSH is only reachable over the tailnet — the IPv4 range `100.64.0.0/10` **and** Tailscale's IPv6 range `fd7a:115c:a1e0::/48` (without the IPv6 range, port 22 stays open on IPv6). The install script does this for you; if you followed the manual steps instead, run (using the rule *name*, not the display name — display names are localized on non-English Windows):

  ```powershell
  Set-NetFirewallRule -Name "OpenSSH-Server-In-TCP" -RemoteAddress '100.64.0.0/10','fd7a:115c:a1e0::/48'
  ```

  That scopes only the built-in rule. If you created other port 22 rules yourself, scope those too — this finds every inbound Allow rule on port 22 by its port (display names are localized, so it does not rely on them) and scopes them all:

  ```powershell
  Get-NetFirewallRule -Direction Inbound | Where-Object { $_.Action -eq 'Allow' -and (($_ | Get-NetFirewallPortFilter).LocalPort -contains '22') } | Set-NetFirewallRule -RemoteAddress '100.64.0.0/10','fd7a:115c:a1e0::/48'
  ```

  Do not rely on display names alone to find the rules; the install script and the test script find every port 22 rule by its port instead. The test script warns you if any port 22 rule is still open to everywhere.
- **Limit Muse in Tailscale.** In the Tailscale admin console you can add an ACL rule that lets Muse's node reach only this PC on port 22. This is a rule to merge into your tailnet policy, not a restriction on its own: Tailscale ACLs are additive, so the "only this PC" effect only holds once the policy no longer contains Tailscale's default allow-all rule — remove that default only after adding rules that keep your own devices reachable. For example, if Muse's node is tagged `tag:muse` and this PC is tagged `tag:pc`:

  ```json
  {
    "tagOwners": {
      "tag:muse": ["autogroup:admin"],
      "tag:pc": ["autogroup:admin"]
    },
    "acls": [
      { "action": "accept", "src": ["tag:muse"], "dst": ["tag:pc:22"] }
    ]
  }
  ```

  Tags need owners (the `tagOwners` section), or the policy is rejected. `tag:muse` only works if Muse's node is in your tailnet (the auth-key route). If you shared this PC with Muse's Tailscale account instead (node sharing), Muse is a shared-in user, not a tagged node — use `autogroup:shared` as the source, which covers everyone you have shared a node with: `"src": ["autogroup:shared"]`. You can also use the recipient's email address as `src`. Replace the tags with your own. See the Tailscale docs on ACLs and tags for the full syntax.
- **Turn off password login.** Once key login works, set `PasswordAuthentication no` in `C:\ProgramData\ssh\sshd_config` and restart sshd, so no one can guess a password to get in. Or re-run the installer with `-DisablePasswordAuth`, which does the same edit for you — do this on a **second** run, after you have confirmed key login works, not at first install. Password login only matters for SSH; it does not affect signing in to Windows, so turning it off cannot lock you out of the PC. **Important:** `sshd_config` ends with a `Match Group administrators` block — a setting added after that block only applies inside it, so it would not turn password login off. Put `PasswordAuthentication no` above the `Match` line. Before you change it, back the file up and use a concrete edit (this removes any existing `PasswordAuthentication` line and puts the setting at the top of the file, where sshd reads it first):

  ```powershell
  $cfg = 'C:\ProgramData\ssh\sshd_config'
  if (-not (Test-Path "$cfg.bak")) { Copy-Item $cfg "$cfg.bak" }
  # Remove any existing PasswordAuthentication line, then put the setting
  # at the top of the file. The default Match block at the end of the
  # file only sets AuthorizedKeysFile, so this applies to everyone.
  # Do not set PasswordAuthentication again inside a Match block - a
  # Match-block value overrides the global one for matching connections.
  $text = (Get-Content $cfg -Raw) -replace '(?m)^#?[ \t]*PasswordAuthentication[ \t]+\w+\r?\n', ''
  Set-Content $cfg -Value ("PasswordAuthentication no`r`n" + $text) -Encoding ascii -NoNewline
  ```

  Writing with `-Encoding ascii` avoids a BOM, which can break the config. After editing, validate it with `& "$env:WINDIR\System32\OpenSSH\sshd.exe" -t` before restarting sshd — a bad config stops sshd from starting (SSH access only, not Windows sign-in). (Use the full path: in a shell opened before the install, bare `sshd` is not on PATH and fails.) Then verify it took effect with `& "$env:WINDIR\System32\OpenSSH\sshd.exe" -T | findstr passwordauthentication` (it should print `passwordauthentication no`; `sshd -T` on its own shows the global settings and does not evaluate Match blocks). Test key login in a new session before closing your current one, so you are never locked out.

- **Limit the key to Tailscale addresses (optional, manual only).** You can prefix the key line in `authorized_keys` with `from="100.64.0.0/10,fd7a:115c:a1e0::/48"` so the key only works when the connection comes from a Tailscale address. The install script does not do this — its key validation rejects key options — so add the prefix by hand after running the installer.

## Revoke / uninstall

To remove Muse's access completely:

```powershell
# 1. Remove the key from the authorized_keys file(s) - check all
# three files, since an older setup may have put it in more than
# one, and a standard account's key lives in that user's own file.
# The key's comment is 'muse-vm-to-desktop' (see Step 3) - remove
# the line containing it. If your key has a different comment, use
# that instead of 'muse-vm-to-desktop'.
$f = 'C:\ProgramData\ssh\administrators_authorized_keys'
if (Test-Path $f) { $kept = @(Get-Content $f | Where-Object { $_ -notmatch 'muse-vm-to-desktop' }); Set-Content $f -Value $kept -Encoding ascii }
$f = "$env:USERPROFILE\.ssh\authorized_keys"
if (Test-Path $f) { $kept = @(Get-Content $f | Where-Object { $_ -notmatch 'muse-vm-to-desktop' }); Set-Content $f -Value $kept -Encoding ascii }
# If a standard account was set up, its key is in that user's file,
# not the admin's - remove it there too (replace <standard-username>).
# Stopping sshd alone is not enough: the key is still there if sshd
# is ever re-enabled.
$f = "C:\Users\<standard-username>\.ssh\authorized_keys"
if (Test-Path $f) { $kept = @(Get-Content $f | Where-Object { $_ -notmatch 'muse-vm-to-desktop' }); Set-Content $f -Value $kept -Encoding ascii }
# Check the key is really gone - these should print nothing:
Select-String 'muse' 'C:\ProgramData\ssh\administrators_authorized_keys' -ErrorAction SilentlyContinue
Select-String 'muse' "$env:USERPROFILE\.ssh\authorized_keys" -ErrorAction SilentlyContinue
Select-String 'muse' "C:\Users\<standard-username>\.ssh\authorized_keys" -ErrorAction SilentlyContinue
# If you changed sshd_config, restore the backup to turn password
# login back on: Copy-Item 'C:\ProgramData\ssh\sshd_config.bak' 'C:\ProgramData\ssh\sshd_config' -Force, then Restart-Service sshd.
# 2. Stop and disable the SSH service:
Stop-Service sshd
Set-Service sshd -StartupType Disabled
# 3. Remove the firewall rule (by name — the built-in rule's name is
# OpenSSH-Server-In-TCP):
Remove-NetFirewallRule -Name "OpenSSH-Server-In-TCP" -ErrorAction SilentlyContinue
# 4. Optional: uninstall Tailscale, or remove Muse's node from your tailnet in the Tailscale admin console.
```

## Notes and lessons learned

- **Muse tunnels through its own proxy.** Direct SSH from Muse's VM is blocked by the network; Muse routes through its egress proxy. That's Muse's side — you don't need to do anything.
- **GUI apps launched from SSH run hidden.** They run in session 0 and you can't see them. To show a window to you, Muse launches it via a scheduled task (`schtasks`). For example, to open Notepad visibly: `schtasks /create /tn "MuseShowNotepad" /tr "notepad.exe" /sc once /st 00:00 /it /f` then `schtasks /run /tn "MuseShowNotepad"` — the `/it` makes it run in your session so you can see it. Delete it afterwards with `schtasks /delete /tn "MuseShowNotepad" /f`. The window only appears if the account Muse logs in as is the same account logged on at the console. That's normal.
- **Don't use RDP as the working route.** RDP locks your screen (one interactive session). SSH + scheduled tasks lets Muse work WITH you on the same PC without locking it or stealing your cursor.
- **Don't use Quick Assist, TeamViewer, AnyDesk, Chrome Remote Desktop, or RustDesk** for this — in our setup they were all tried and blocked or failed. Your environment may differ, but they did not work for us.
- **The iPhone cannot be remote-controlled like a PC** (Apple doesn't allow it). The Muse app on the phone is the route for phone work.

## Troubleshooting

- **SSH says "Invalid user".** You are using a domain account with the bare username. Use the full UPN instead (see Step 6), or use a local account.
- **SSH refuses the key / "Permission denied (publickey)".** The key file permissions are wrong, or the key is in the wrong file. Re-run the install script (it adds the key to the file that applies and locks the permissions down), then run the test script to see what's wrong. To see why logins are refused, check the SSH log: `Get-WinEvent -LogName OpenSSH/Operational -MaxEvents 30`.
- **Muse can't reach the PC.** Make sure the PC is on, Tailscale is running and says Connected, and the IP you gave Muse is current. Run `tailscale ip` and compare.
- **The SSH service won't start.** Make sure you ran PowerShell as Administrator. Check with `Get-Service sshd` — it should say Running, and its StartupType should be Automatic.
- **Installing OpenSSH Server fails with 0x800f0954.** On domain PCs that get Windows updates from WSUS, `Add-WindowsCapability` can fail with this error because the feature files are not on WSUS. Install OpenSSH Server another way instead — for example from the Windows ISO (mount it and use DISM with the image as the source), or the group-policy setting that downloads optional features from Windows Update instead of WSUS — then re-run the install script.
- **The firewall blocks SSH.** The built-in rule (name `OpenSSH-Server-In-TCP`, display name `OpenSSH SSH Server (sshd)`) should exist and be enabled. Re-run the install script, or check with `Get-NetFirewallRule -Name "OpenSSH-Server-In-TCP"`.
