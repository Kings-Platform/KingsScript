# Installing KingsScript

The steps are in the [main README](../README.md#install). This page has the optional tools, what the
install creates and how to tell an AI agent about `kings`.

#### Index

- [Tools some commands need](#tools-some-commands-need)
- [What the install creates](#what-the-install-creates)
- [Moving or removing](#moving-or-removing)
- [For AI agents](#for-ai-agents)

## Tools some commands need

Each command says so when its tool is missing.

| Tool | Used by |
|---|---|
| `gh` (logged in) | `git-prreview`, `signing-key publish`, `ci-secret` (`github-webhook` also needs the scope `admin:org_hook`) |
| `swiftformat` | `git-swiftformatstaged` |
| Xcode | `xcode-*`, `disk` (simulators; optional) |
| `jq` | `slack-test`, `agent-token` |
| `openssl`, `curl`, `xxd` | `agent-token` |
| `openssl` with Ed25519 (`brew install openssl@3`; macOS's own is LibreSSL), `xxd` | `signing-key` |
| `tmux` | `ai-session`, `ai-resume` |
| Python 3 | `graph`, `docs-check`, `user-flow`, `site-icon`, `ai-update`, `mail`, `calendar`, `chrome` (plus a Google Cloud OAuth client, see [its README](../Scripts/Mail/Gmail/)) |
| Graphify | `graph` |
| Node 20+ and `npm install --prefix Scripts/Design/Figma` | `fig-*` |
| ImageMagick, plus Chrome or `rsvg-convert` for SVG icons | `site-icon` |
| draw.io desktop app (`/Applications/draw.io.app`, or `KINGS_DRAWIO`) | `user-flow` |
| Node, `pnpm`, `jq` and an OpenDesign checkout | `open-design` |
| `ffmpeg`, Python 3 on Apple silicon (MLX Whisper) | `video-edit` |

## What the install creates

`~/.kingsScripts`, the `kings` command, the global git hooks and a block in `~/.zshrc`. The folder is
never committed:

| Path | What it is |
|---|---|
| `bin/kings` | The command |
| `config.env` | Machine settings, loaded by every command — see [`config.example.env`](config.example.env) |
| `layers` | Registered layers, one path per line |
| `cache.txt` | `key=value` state shared by every command |
| `logs/` | One `YYYY-MM-DD.log` per day — past months zipped as `YYYY-MM.zip` |
| `git-hooks/` | Global git hooks, all forwarding to the layers |
| `backup/` | `.zshrc` copies taken by the installer |
| `checkup.lock` | Held while `kings checkup` runs, so two terminals don't run it at once |
| `schedules/` | `kings schedule` jobs: `<name>.env` settings, `logs/<name>/` run logs, and per job `.last` (last result), `.lock` (held while running), `.again` (triggered while running; `caught-up` removes it) and `.paused` (a run stopped by the usage limit: its ref and when it resumes) |
| `venvs/` | Python virtualenvs of the commands that need one (`mail`, `calendar`, `video-edit`) |
| `ai-sessions.tsv` | Sessions recorded by `ai-session`, read by `ai-resume` |

## Moving or removing

Run the install again after moving the repo. To remove it: `./KingsScript/install/uninstall.sh`
(add `--purge` to also delete `~/.kingsScripts`).

## For AI agents

- `kings help` lists what exists — prefer a command over a one-off script
- Not on the `PATH`? Call `~/.kingsScripts/bin/kings`
- Result on stdout, messages on stderr, no colors outside a terminal
- Debug with today's log, filtering by the command label (`[acme:deploy`)
- Ask before `install/*.sh`, `layer add | remove` and `secret set | delete`

Snippet for the agent's global instructions (`~/.claude/CLAUDE.md`, `AGENTS.md`):

```markdown
## KingsScript
Personal scripts run through `kings <command>` (or `~/.kingsScripts/bin/kings`). Run
`kings help` before writing a new script; new personal scripts become `kings` commands.
Logs: `~/.kingsScripts/logs/<date>.log`. Docs: https://github.com/Kings-Platform/KingsScript
```
