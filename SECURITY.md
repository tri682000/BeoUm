# Security Policy

## Reporting a vulnerability

Do **not** open a public issue for a security problem.

Use GitHub's private vulnerability reporting for this repo (Security → Report a vulnerability). If that button is missing, private reporting is not enabled yet — open an issue titled "Please enable private vulnerability reporting" with no details in the body. The maintainer will enable it, and you can then report privately. (GitHub has no private messaging, so there is no other way to reach the maintainer without making the details public.) Give enough detail to reproduce the problem once you have a private channel, and allow time for a fix before disclosing it publicly.

Maintainers: keep private vulnerability reporting enabled in the repo settings (Settings → Code security → Private vulnerability reporting), and keep secret scanning with push protection on.

## What this repo is

A setup guide and two PowerShell scripts that give an AI SSH access to a Windows PC. The scripts run as Administrator. Treat them accordingly: read the files before running them, and to pin a version, check out a commit you have reviewed (for example `git checkout <commit>`). Review any pull request that touches `scripts/` line by line.

## Scope

- The scripts in `scripts/` and the steps in `docs/connect-muse-to-pc.md`.
- Out of scope: Tailscale itself, OpenSSH itself, and the AI's own infrastructure.
