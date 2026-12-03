# BeoUm

**BeoUm** (Vietnamese for "little fat one" — the name of Terry's personal AI assistant) is a setup guide for connecting **Muse** to a Windows PC over SSH, so Muse can run commands and work with you on that PC — without locking your screen.

Muse ([muse.ai](https://muse.ai)) is Meta's personal AI agent — your own AI that runs on its own virtual machine and works for you. (Muse is rolling out in the US first, so availability may vary.) This repo is a repeatable, do-it-yourself setup. Run the script or follow the guide, on any Windows PC. It packages a working install, including the dead ends to skip.

## Who is this for?

Anyone using Muse who wants it to work on their Windows PC — run commands, open apps, and work with you on the same PC at the same time.

## What Muse can do once connected

- Run commands and scripts on the PC.
- Open apps and files for you (launched so you can see them on your own screen).
- Work with you on the same PC, without locking your screen or stealing your cursor.

Muse connects over SSH. It does **not** use RDP as the working route, because RDP locks your screen.

## Quick start

Get the repo onto the PC first. Windows does not ship with Git — install Git for Windows, or download the ZIP from GitHub instead. On the PC, in **PowerShell as Administrator**:

```powershell
cd $HOME
git clone --branch v1.0.0 https://github.com/tri682000/BeoUm.git
cd BeoUm
```

(A ZIP extracts to a folder named `BeoUm-main`, not `BeoUm` — `cd` into that folder instead: `cd BeoUm-main`. Elevated PowerShell often starts in `C:\Windows\system32`, so `cd $HOME` first keeps the clone out of there. The `--branch v1.0.0` pins the clone to the v1.0.0 release, so you get the reviewed version, not whatever is newest on `main`.) Then:

```powershell
# Unblock the downloaded scripts (Windows blocks scripts from the internet).
# Only needed for a ZIP download - files from git clone are not marked:
Get-ChildItem -Recurse -File | Unblock-File
# 1. Install Tailscale, sign in, note the PC's Tailscale IP (100.x.x.x).
# 2. Install OpenSSH Server and add your AI's public key:
powershell -ExecutionPolicy Bypass -File .\scripts\Install-MuseSshAccess.ps1 -PublicKey "ssh-ed25519 AAAA... your-key-comment"
```

The installer restarts SSH itself, so no separate restart is needed. Then tell Muse the PC's Tailscale IP and your Windows username, and ask it to test the connection. (Ask Muse for its SSH public key first if you don't have it — see the guide, Step 3.)

See [docs/connect-muse-to-pc.md](docs/connect-muse-to-pc.md) for the full step-by-step guide, and run the test script to check the setup worked:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\Test-MuseSshAccess.ps1
```

## What you need

- A Windows PC with admin rights. Windows 10 (version 1809 or later) or Windows 11.
- A Tailscale account. The PC and Muse must be on the same tailnet — you authorise Muse's node to join it in the Tailscale admin console (see the guide).
- Your AI's SSH **public** key. Never share the private key. Ask Muse for its public key if you don't have it.

## Reconnecting

Tailscale (if "Run unattended" is on) and the SSH service start automatically when the PC boots. So after the PC is off, just turn it on and connect it to the internet — Muse can then connect the same way as before. No setup to redo, as long as the three points in the guide hold.

Muse cannot wake a PC that is off. The PC must be on for Muse to connect.

For Tailscale to connect before anyone logs in (for example after a reboot that stops at the login screen), enable "Run unattended" in the Tailscale app. See [Reconnecting after the PC is off](docs/connect-muse-to-pc.md#reconnecting-after-the-pc-is-off) in the guide for the full list of things that can silently break access.

## Repo structure

```
BeoUm/
├── README.md
├── LICENSE
├── CONTRIBUTING.md
├── SECURITY.md
├── .gitignore
├── docs/
│   └── connect-muse-to-pc.md      # SSH over Tailscale, step by step
└── scripts/
    ├── Install-MuseSshAccess.ps1  # OpenSSH Server + public key + permissions
    └── Test-MuseSshAccess.ps1     # Check the setup worked
```

## Notes

- **Use a local Windows account if you can.** A local account works straight away. A domain account does NOT accept the bare username for SSH — use the full UPN (find it with `whoami /upn`, e.g. `user@domain.com`). See the guide.
- **GUI apps launched over SSH run hidden.** They run in a separate session and you can't see them. To show a window to you, Muse launches it via a scheduled task. That's normal.
- **Don't use RDP as the working route.** RDP locks your screen (one interactive session). SSH + scheduled tasks lets Muse work WITH you on the same PC.
- **Don't use Quick Assist, TeamViewer, AnyDesk, Chrome Remote Desktop, or RustDesk** for this — in our setup they were all tried and blocked or failed. Your environment may differ, but they did not work for us.
- **Security:** this gives Muse a shell on your PC, and a key in the administrators file means full admin. Read the Security and Revoke/Uninstall sections in the guide before you start.

## Troubleshooting

- **SSH says "Invalid user".** You are using a domain account with the bare username. Use the full UPN instead (see above), or use a local account.
- **SSH refuses the key.** The key file permissions are wrong. Re-run the install script — it locks the permissions down. Or run the test script to see what's wrong.
- **Muse can't reach the PC.** Make sure Tailscale is running and says Connected, and that the PC is on. Run `tailscale ip` and check the IP matches the one you gave Muse.

## Credits

- Tailscale: https://tailscale.com

## License

MIT — see [LICENSE](LICENSE).
