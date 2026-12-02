# Security Policy

## Reporting a vulnerability

Do **not** open a public issue for a security problem.

Use GitHub's private vulnerability reporting for this repo (Security → Report a vulnerability), or contact the maintainer privately. Give enough detail to reproduce the problem, and allow time for a fix before disclosing it publicly.

## What this repo is

A setup guide and two PowerShell scripts that give an AI SSH access to a Windows PC. The scripts run as Administrator. Treat them accordingly: read them before running them, pin to a tagged release, and review any pull request that touches `scripts/` line by line.

## Scope

- The scripts in `scripts/` and the steps in `docs/connect-muse-to-pc.md`.
- Out of scope: Tailscale itself, OpenSSH itself, and the AI's own infrastructure.
