# Contributing

Thanks for helping improve this setup. Keep it practical: every change should make the setup faster or more reliable on a real Windows PC.

## Guidelines

- **Test on a real PC.** Don't submit a step or a script change you haven't run yourself.
- **Keep it do-it-yourself.** Prefer clear steps and scripts the user can run themselves over anything that needs the AI to do it for them.
- **Record dead ends.** If a route fails (a tool, a setting, a script), note it in the relevant guide so the next person doesn't repeat it.
- **Don't commit secrets or personal data.** No private keys, passwords, tokens, or personal addresses — and no real IPs, usernames, hostnames, tailnet names (`*.ts.net`), emails or phone numbers in examples either. Use placeholders: `100.x.y.z` for a Tailscale IP and `your.username` for a username. A real IP or username in an example is a leak, even if it looks harmless.
- **Scripts get a line-by-line review.** Any pull request that touches `scripts/` is reviewed line by line before merging. These scripts run as Administrator on someone's PC — read every line.
- **Maintainers: keep secrets out of the repo.** Turn on secret scanning with push protection for this repo (Settings → Code security → Secret scanning). It is free for public repos and blocks accidental pushes of keys and tokens. Consider adding gitleaks as a pre-commit hook for a second layer.
- **Don't paste real output into issues.** Don't paste real output from `tailscale ip`, `whoami` or `ipconfig` into issues or pull requests — it contains real IPs and usernames. Use placeholders.
- **Report security problems privately.** Do not open a public issue for a vulnerability. See [SECURITY.md](SECURITY.md) for how to report it.
- **Keep it focused.** This repo is only about connecting Muse to a PC. Other projects (e.g. Civil 3D MCP) live in their own repos.

## How to contribute

1. Fork the repo and create a branch.
2. Make your change (guide text and/or script).
3. Test it end-to-end on a Windows PC if it touches setup steps.
4. Open a pull request describing what you changed and what you tested.
