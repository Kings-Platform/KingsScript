# KingsScript

![Language](https://img.shields.io/badge/language-Bash-blue?logo=gnubash)
![macOS](https://img.shields.io/badge/macOS-000000?logo=apple&logoColor=white)
[![License](https://img.shields.io/badge/license-GPL--3.0-brightgreen)](./LICENSE)

</br>

Personal scripts behind a single command, `kings`: a generic core, plus one **layer** per company
or project.

- Improve reuse: logs, prints, secrets and cache live in the core, and every layer uses them.
- Improve portability: company-specific scripts stay in their own repo, plugged in when needed.

#### Index

- [Requirements](#requirements)
- [Install](#install)
- [Structure](#structure)
- [Commands](#commands)
- [Layers](#layers)
  - [Git hooks](#git-hooks)
  - [Checkup](#checkup)
  - [Schedule](#schedule)
- [Core library](#core-library)
- [For AI agents](#for-ai-agents)
- [Contributing](#contributing)
- [Author](#author)

## Requirements

| Tool | Version |
|---|---|
| ![macOS](https://img.shields.io/badge/macOS-000000?logo=apple&logoColor=white) | Any recent |
| ![Bash](https://img.shields.io/badge/Bash-4EAA25?logo=gnubash&logoColor=white) | 3.2, the system `/bin/bash` |
| ![Git](https://img.shields.io/badge/Git-F05032?logo=git&logoColor=white) | Any |

Some commands need more — each one says so when it's missing:

| Tool | Used by |
|---|---|
| `gh` (logged in) | `git-prreview`, `signing-key publish`, `ci-secret` (`github-webhook` also needs the scope `admin:org_hook`) |
| `swiftformat` | `git-swiftformatstaged` |
| Xcode | `xcode-*`, `disk` (simulators; optional) |
| `jq` | `slack-test`, `agent-token` |
| `openssl`, `curl`, `xxd` | `agent-token` |
| `openssl` with Ed25519 (`brew install openssl@3`; macOS's own is LibreSSL), `xxd` | `signing-key` |
| `tmux` | `ai-session`, `ai-resume` |
| Python 3 | `graph`, `docs-check`, `user-flow`, `site-icon`, `ai-update`, `mail`, `chrome` (plus a Google Cloud OAuth client, see [its README](Scripts/Mail/Gmail/)) |
| Graphify | `graph` |
| Node 20+ and `npm install --prefix Scripts/Design/Figma` | `fig-*` |
| ImageMagick, plus Chrome or `rsvg-convert` for SVG icons | `site-icon` |
| draw.io desktop app (`/Applications/draw.io.app`, or `KINGS_DRAWIO`) | `user-flow` |
| Node, `pnpm`, `jq` and an OpenDesign checkout | `open-design` |
| `ffmpeg`, Python 3 on Apple silicon (MLX Whisper) | `video-edit` |

## Install

```bash
# Clone anywhere — the repo stays there, the installer only records its path
git clone https://github.com/Kings-Platform/KingsScript.git

# Install: ~/.kingsScripts, the kings command, git hooks and a block in ~/.zshrc
./KingsScript/install/install.sh

# Load it in the current terminal and check
source ~/.zshrc
kings help

# Register the layers this machine uses
kings layer add /path/to/some-layer
```

> [!NOTE]
> Run the install again after moving the repo. To remove it: `./KingsScript/install/uninstall.sh`
> (add `--purge` to also delete `~/.kingsScripts`).

## Structure

**Repo:**

| Folder | What it is |
|---|---|
| [`Scripts/main.sh`](Scripts/main.sh) | Dispatcher — core commands first, then each layer |
| [`Scripts/Core/`](Scripts/Core/) | Shared library (see [Core library](#core-library)) |
| [`Scripts/Kings/`](Scripts/Kings/) | Commands that manage `kings` itself |
| `Scripts/<Area>/<Subject>/` | Every other command, one folder per subject — with a `README.md` when it needs one |
| [`install/`](install/) | Install and uninstall |
| [`templates/layer/`](templates/layer/) | Starting point for a new layer |

**Machine** (`~/.kingsScripts/`, never committed):

| Path | What it is |
|---|---|
| `bin/kings` | The command |
| `config.env` | Machine settings, loaded by every command — see [`config.example.env`](install/config.example.env) |
| `layers` | Registered layers, one path per line |
| `cache.txt` | `key=value` state shared by every command |
| `logs/` | One `YYYY-MM-DD.log` per day — past months zipped as `YYYY-MM.zip` |
| `git-hooks/` | Global git hooks, all forwarding to the layers |
| `backup/` | `.zshrc` copies taken by the installer |
| `checkup.lock` | Held while `kings checkup` runs, so two terminals don't run it at once |
| `schedules/` | `kings schedule` jobs: `<name>.env` settings, `logs/<name>/` run logs, and per job `.last` (last result), `.lock` (held while running), `.again` (triggered while running) and `.paused` (a run stopped by the usage limit: its ref and when it resumes) |
| `venvs/` | Python virtualenvs of the commands that need one (`mail`, `video-edit`) |
| `ai-sessions.tsv` | Sessions recorded by `ai-session`, read by `ai-resume` |

## Commands

**Kings:**

| Command | What it does |
|---|---|
| `kings help` | Lists every command: core first, then each layer |
| `kings layer list \| add \| remove \| create` | Manages the layers of this machine |
| `kings hooks on \| off \| status` | Turns every layer's git hooks on or off |
| `kings checkup [--force]` | Runs the periodic tasks now |
| `kings secret set \| delete \| status <NAME>` | Keeps secrets in the Keychain — `set` asks for the value |
| `kings schedule add \| list \| run \| trigger \| resume \| check \| logs \| enable \| disable \| remove \| sync \| export` | Runs a script or a Claude prompt at a fixed time of day (or every N minutes, or on demand), through launchd; `sync` takes the jobs from an outside source |
| `kings agent-token [owner] [--fresh]` | Prints a GitHub App installation token for the Kings Agent app, so `GH_TOKEN="$(kings agent-token)" gh pr create` is authored by the bot; owner defaults to the `origin` remote's, the token is cached in `$KINGS_HOME` until 5 minutes before it expires. Needs the secrets `KINGS_AGENT_APP_ID` and `KINGS_AGENT_PRIVATE_KEY` |
| [`kings signing-key create \| show \| publish \| backup <name>`](Scripts/Kings/SigningKey/) | Manages the Ed25519 keys that sign app releases: `create [--repo owner/repo]` makes one key pair, keeps the private key in the Keychain and prints the public one; `show` prints it again; `publish --repo` sends the private key to a GitHub Actions secret on stdin (asks before replacing one; `--yes`); `backup` puts it on the clipboard for a password manager. The flow, the reserve key and rotation are in its README |

**Tools:**

| Area | Command | What it does |
|---|---|---|
| [Git](Scripts/Git/) | `git-swiftformatstaged` | Formats the staged `.swift` files and stages them again — partially staged files are skipped |
| | `git-prreview <PR>` | PR review comments as a markdown table |
| | `git-deletebranch [branch]` | Deletes a local branch, the current one by default |
| | [`ci-secret anthropic-key \| claude-token \| github-webhook`](Scripts/Git/CiSecret/) | Stores CI secrets in the GitHub orgs of `config.env`: the first two take the value from the clipboard (or from the Keychain when it's empty), keep it in the Keychain, clear the clipboard and set the org secret `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN`; `github-webhook` generates a secret, puts it in the Keychain and in a Cloudflare worker, and creates or updates each org's "Workflow runs" webhook. Values travel on stdin only; settings in its README |
| [Xcode](Scripts/Xcode/) | `xcode-simulator [device]` | Opens the Simulator, booting the device if given |
| | `xcode-deeplink <url>` | Opens a URL in the booted simulator |
| [Mac](Scripts/Mac/Disk/) | [`disk <access\|scan\|check>`](Scripts/Mac/Disk/) | What fills the disk, read-only: `access` says whether Full Disk Access is on and for which app, `scan` measures the known places, simulators, projects with their git state and big files, `check` takes a last look at a path before it is deleted (in use, changed today, unsaved work) |
| [Slack](Scripts/Slack/Test/) | `slack-test [channel]` | Reads and posts in a channel to check a Slack app |
| [Installers](Scripts/Installers/) | `install-tabby` | Installs Tabby without admin rights |
| | `install-gem <gem> [version]` | Installs a Ruby gem without admin rights |
| [AI](Scripts/AI/) | [`graph`](Scripts/AI/Graph/) | Queries the repo's Graphify dependency graph |
| | [`docs-check`](Scripts/AI/DocsCheck/) | Finds broken links, anchors and orphan pages in docs |
| | [`ai-update [--auto]`](Scripts/AI/Update/ai-update.sh) | Updates the installed Claude Code plugins — pulls marketplaces that are local clones first |
| | [`ai-session <name> [--dir DIR] [--resume ID]`](Scripts/AI/Session/ai-session.sh) | Starts a Claude Code session in a detached tmux session with Remote Control on (new, or `--resume` an existing one); refuses a name already in use. Each session is recorded for `ai-resume`: in `$KINGS_HOME/ai-sessions.tsv`, or in the command `KINGS_AI_SESSION_SOURCE` names in `config.env` (a layer that keeps them in a table, for instance — its contract is at the top of [registry.sh](Scripts/AI/Session/registry.sh)), with the file as its offline copy. Auto-update is off in these sessions (`DISABLE_AUTOUPDATER=1`): a long-lived session reinstalls the binary on every check, which breaks scheduled jobs; update once a day instead |
| | [`ai-resume [--restart] [name...]`](Scripts/AI/Session/ai-resume.sh) | Brings back the sessions `ai-session` recorded — same tmux name, conversation and Remote Control title; all of them without names. `--restart` also restarts the idle ones still running (a session that lost its sign-in keeps running with Remote Control off); busy ones are left alone. `--forget <name>` drops one from the record. A session the source lists without an id starts as a new conversation |
| [Design](Scripts/Design/Figma/) | `fig-parse <file.fig>` | Extracts layout, colors and text from a Figma file |
| | `fig-check [file.fig]` | Regression check of `fig-parse` |
| | [`site-icon <url>`](Scripts/Design/SiteIcon/site-icon.sh) | Saves the icon a site shows in the browser tab as a transparent PNG (`--size`, `--out`, `--name`; `--list` shows the candidates, `--source` picks one) |
| | [`user-flow <check\|screens\|draw\|paths\|version>`](Scripts/Design/UserFlow/) | Draws a user flow from one JSON file as a draw.io diagram and PNG, checks it, and draws each test scenario's path |
| | [`open-design <start\|stop\|status\|update\|run\|projects>`](Scripts/Design/OpenDesign/open-design.sh) | Drives a local OpenDesign checkout: `start [--web]` and `stop` the daemon (or web UI), `status` with how far the repo is behind origin, `update` (pull, install, rebuild the daemon, restart), `projects`, and `run --project <name\|id> --prompt <file>` which sends the prompt, waits for the agent and prints its reply and the files it wrote (`--conversation`, `--new-conversation`, `--timeout`) |
| [Chrome](Scripts/Chrome/History/) | `chrome history-clean [--dry-run] [--quit]` | Removes chosen sites and subjects from Chrome's history on this Mac, from a pattern file you keep (`KINGS_HISTORY_PATTERNS`); the Google account's copy is not touched — details in its README |
| [Mail](Scripts/Mail/Gmail/) | `mail send \| attachments \| auth \| status` | Sends Gmail messages with attachments (or leaves a draft) and downloads attachments, as the account in `config.env` — setup in its README |
| [Media](Scripts/Media/Video/) | `video-edit <inputs>... --name N` | Joins clips in recording order, speeds them up (1.25x) and burns two-line captions transcribed locally — vertical 1080×1920 for Stories and Reels; `--fast` stretches, `--mute`, `--max-length` parts |

Exit codes: `0` success · `1` error · `124` timeout (`kings schedule`) · `127` unknown command.

## Layers

A layer is a separate repo (or folder) with its own commands, git hooks and periodic tasks.
`kings layer create <path>` scaffolds one.

| File | Role |
|---|---|
| `layer.env` | `LAYER_NAME`, shown in `kings help` and in the logs |
| `main.sh` | The layer's commands |
| `hooks/<hook>.sh` | Git hooks (optional) |
| `checkup.sh` | Periodic tasks (optional) |
| `Scripts/` | The scripts themselves |

`main.sh` is a `case` over the command name:

```bash
case "$cmd" in
  help)   printf '  %-34s %s\n' "deploy <env>" "Deploys the app" ;;   # one line per command
  deploy) exec "$LAYER_DIR/Scripts/Deploy/deploy.sh" "$@" ;;
  *)      exit 127 ;;                                                  # not mine: next layer
esac
```

Every command:

- takes input as arguments and never prompts — if it must, its `help` line says so
- prints the result to stdout and messages through `print_*`
- exits `0` or `1` — `127` only means "not mine"

### Git hooks

Every hook of every repo goes through `kings hooks run <hook>`, which:

1. Runs the repo's own `.git/hooks/<hook>` — git skips it when `core.hooksPath` is global
2. Runs each layer's `hooks/<hook>.sh`, unless `kings hooks off`

Hooks run in all repos, so a project-specific one checks `git config --get remote.origin.url`
first and exits `0` elsewhere.

### Checkup

Each new terminal runs `kings checkup` in the background. `checkup.sh` registers the tasks:

```bash
checkup_task cleanup weekly "$LAYER_DIR/Scripts/Cleanup/cleanup.sh"   # daily | weekly | monthly
```

A task runs at most once per period, counting only successful runs. The core has two:

| Task | Period | What it does |
|---|---|---|
| `log-archive` | Monthly | Zips last month's logs |
| `ai-update` | Daily | `kings ai-update --auto` — skips a marketplace clone that isn't clean and on its default branch, and notifies when a plugin was updated |

### Schedule

`kings checkup` runs when a terminal opens; `kings schedule` runs a job at a fixed time of day with every terminal closed, through a launchd agent per job.

```bash
kings schedule add backup --at 14:00 --script "kings some-command"                  # a shell command, no AI
kings schedule add digest --at 15:00 --days weekdays --ai @/path/prompt.md          # a headless Claude Code prompt
kings schedule list                    # name, time, kind, on/off, result of the last run
kings schedule run digest              # run it now (log in $KINGS_HOME/schedules/logs/digest/)
kings schedule add apply --on-demand --ai @/path/apply.md --no-retry               # no time: started by `trigger`
kings schedule trigger apply           # start it now through launchd, as a scheduled run, and return at once
kings schedule resume digest           # continue a run the usage limit paused, through launchd
kings schedule check digest            # start it through launchd, as the schedule would (a real run)
kings schedule sync --dry-run          # what syncing with KINGS_SCHEDULE_SOURCE would change
kings schedule export                  # an `add` line per job, to recreate them elsewhere
```

| Option | Meaning |
|---|---|
| `--at HH:MM[,HH:MM...]` | 24h time; several times, comma-separated (`--at 07:00,14:30`), run the same job at each one |
| `--every MINUTES` | Instead of `--at`: run every N minutes (launchd `StartInterval`); `--days` doesn't apply |
| `--on-demand` | Instead of `--at`/`--every`: no time at all. The job runs when `kings schedule trigger <name>` starts it — from another job's `--on-finish` hook, for instance, to chain a second job after the first — with everything a scheduled run has (hooks, banner, retry). A trigger while the job is running doesn't start a second copy: the job runs once more when the current run ends |
| `--days` | `daily` (default), `weekdays` or a list such as `mon,wed,fri`. Ignored with `--every`; rejected with `--on-demand` |
| `--script <command>` / `--ai <prompt or @file>` | What runs. A prompt starting with `@` is read from that file on every run |
| `--model`, `--permission-mode`, `--claude-args` | For `--ai`: model (default `sonnet`), Claude Code permission mode and extra flags (e.g. `--allowedTools ...`) |
| `--workdir`, `--timeout` | Where it runs, and the limit in seconds (AI jobs default to 3600; exit 124 when hit) |
| `--notify` | A command run after a scheduled run that succeeded; the last line it prints becomes a Notification Center banner titled with the job's name. Use it instead of asking an `--ai` job to notify: a headless Claude session can't reach Notification Center |
| `--on-start`, `--on-finish` | Commands run before and after every run (scheduled or `run`), e.g. to open and close a report page. They get `KINGS_JOB_NAME`, `KINGS_JOB_STATUS` (`running` — `resuming` on a resumed run —, then `ok`, `failed` or `paused`), `KINGS_JOB_EXIT`, `KINGS_JOB_LOG`, `KINGS_RESUME` (`1` on a resumed run) and, when paused, `KINGS_JOB_RESUME_AT` (`HH:MM`, empty when it resumes only by hand). The start hook's last output line reaches the job itself and the finish hook as `KINGS_JOB_REF`. A failing hook is logged and never fails the job |
| `--no-retry` | Never retry a failed scheduled run — for a job that isn't safe to run twice (one that sends something, for instance) |
| `--replace` | Overwrite a job with the same name |

- Jobs live in `$KINGS_HOME/schedules/`, never in the repo, so a layer's private jobs stay private.
- The agent calls `kings schedule run <name> --scheduled` with the `PATH` the job was added with. A failure shows a macOS notification; the last 30 logs per job are kept.
- A scheduled run that fails is tried once more 5 minutes later, in the same log (a timeout, exit 124, is not retried); only a second failure notifies. `kings schedule run` by hand doesn't retry. A job that may be retried should be safe to run twice; one that isn't takes `--no-retry`. `KINGS_SCHEDULE_RETRY_DELAY` (seconds) overrides the pause, for testing.
- **Usage limit.** An `--ai` run that ends on Claude Code's "You've hit your … limit · resets 3:50pm" is **paused**, not failed. A headless run that hits the limit while waiting for background agents doesn't end by itself, so the log is checked every minute while the job runs and the run is stopped a minute after that line shows up (`KINGS_SCHEDULE_LIMIT_POLL` and `KINGS_SCHEDULE_LIMIT_GRACE`, in seconds, override both for testing); a run stopped by hand with the line in its log is paused too. Only the `--timeout` itself makes exit 124. A paused run gets no retry (it would hit the same limit), the finish hook gets `paused`, `list` shows when it resumes, and a banner says so. When the message gives a time of day, a one-shot launchd agent (`<label>.resume`) calls `kings schedule resume <name>` 5 minutes after it; a weekly limit (a date) waits for a `resume` by hand. The resumed run skips nothing the job's own prompt doesn't: it runs the same prompt, prefixed with a line saying it resumes a run, with `KINGS_RESUME=1` and the paused run's `KINGS_JOB_REF` (the start hook gets it with `resuming` and may answer another; no answer keeps it). So the job's prompt says how to continue from what the stopped run left on disk. A new run of the job drops a pause it finds.
- **Report written, run still open.** A job writes `$KINGS_HOME/reports/$KINGS_JOB_REF.json` as its last step. An `--ai` run that doesn't end 5 minutes after that file's last change (an agent left in the background) is stopped and counts as **ok**, with a warning in its log, so its finish hook runs instead of waiting for the `--timeout` and failing. It is checked every minute; `KINGS_SCHEDULE_REPORT_GRACE` (seconds) overrides the 5 minutes, for testing.
- **Actions auto mode couldn't check.** Claude skips them, finishes the job and still exits 1, with `[auto_mode_unchecked]` as its last line. A run that ends like that after its answer is **ok**, with a warning in its log, and isn't retried: failed means the run itself broke, timed out or never finished.
- `--ai` jobs run the installed `claude` with auto-update off (`DISABLE_AUTOUPDATER=1`): a run whose executable is replaced mid-way loses its macOS file permissions. Never a copy of the binary: macOS ties the `~/Documents` permission to the executable's path, so a copy at a new path stops on a permission prompt.
- `--ai` jobs use the interactive login, the only one that reaches the claude.ai connectors (Gmail, Calendar, Notion). Its OAuth session can expire while nobody is at the machine; the run then fails at start and is retried once with the secret `CLAUDE_CODE_OAUTH_TOKEN` when it is set (`claude setup-token`, then `kings secret set CLAUDE_CODE_OAUTH_TOKEN`), which signs in but has no connectors.
- If the Mac sleeps at the scheduled time, launchd runs the job when it wakes. It can't wake the Mac: that takes `sudo pmset repeat wakeorpoweron ...`.
- macOS blocks launchd from reading `~/Documents`, `~/Desktop` and `~/Downloads` unless `/bin/bash` has Full Disk Access (System Settings › Privacy & Security). `add` warns when KingsScript lives there; `check` proves the job starts.
- **Jobs from a source.** `KINGS_SCHEDULE_SOURCE` in `config.env` names a command that keeps the jobs elsewhere (a layer that reads a table, for instance). `kings schedule sync` makes the local jobs match it: adds, updates, turns on/off and removes the jobs the source manages, and never touches jobs added by hand. Run it on an interval (`kings schedule add schedule-sync --every 15 --script "kings schedule sync"`). The command answers three calls:

  | Call | Answer |
  |---|---|
  | `<source> jobs <dir>` | One `<name>.env` per job in `<dir>`, with the `JOB_*` settings of the job files (`JOB_KIND`, `JOB_TIME`, `JOB_DAYS`, `JOB_COMMAND` or `JOB_PROMPT`, `JOB_MODEL`, `JOB_CLAUDE_ARGS`, `JOB_WORKDIR`, `JOB_TIMEOUT`, `JOB_ENABLED`, `JOB_NOTIFY`, `JOB_ON_START`, `JOB_ON_FINISH`, `JOB_RETRY`). An on-demand job has empty `JOB_TIME` and `JOB_EVERY`; `JOB_RETRY=0` is `--no-retry`. Non-zero exit = unreachable: the local jobs stay as they are |
  | `<source> enabled <name>` | `1` or `0`, checked before every scheduled run, so turning a job off at the source takes effect at once; anything else lets it run |
  | `<source> result <name> <ok\|failed\|paused> <time> <seconds>` | Called after every run, to show the outcome at the source; its output goes to the run's log |

  The source is the place to decide what a job may run: `sync` applies whatever it is given. An empty answer while managed jobs exist removes nothing. A job that is running is left for the next sync, because reloading its agent would stop the run. `enable`/`disable` on a managed job last only until the next sync.
- `KINGS_LAUNCH_AGENTS` (agents folder) and `KINGS_SCHEDULE_NO_LOAD=1` (skip launchctl) exist for testing.

## Core library

Loaded with `. "$KINGS_CORE/<module>.sh"`.

| Module | Functions |
|---|---|
| `print.sh` | `print_info`, `print_title`, `print_success`, `print_warn`, `print_error` — stderr and log |
| `log.sh` | `log <message>`, `log_run <cmd>` (output to the log only), `log_file` |
| `secrets.sh` | `secret_get <NAME>` — env var first, then Keychain; `secret_set`, `secret_delete`, `secret_source` |
| `cache.sh` | `cache_get`, `cache_set`, `cache_unset` |
| `notify.sh` | `notify_banner`, `notify_alert`, `notify_dialog` |
| `zshrc.sh` | `zshrc_set_block <name> <content>`, `zshrc_remove_block`, `zshrc_has_block` — named blocks in `~/.zshrc` |
| `timer.sh` | `timer_elapsed` — `HH:MM:SS` since the script started |
| `layers.sh` | `layers_list`, `layer_name`, `layer_is_valid` |
| `venv.sh` | `ensure_venv <dir> <requirements.txt> <what>` — a Python virtualenv, rebuilt when the requirements change |
| `git.sh` | `default_branch [repo]` — the branch `origin/HEAD` points to, `main` when unknown |

Layer scripts also get `KINGS_CORE`, `KINGS_ROOT`, `KINGS_HOME`, `KINGS_CMD` and everything in
`config.env`. Log lines look like:

```
[2026-09-29 14:03:12] [acme:deploy #48213] Deploying to staging
```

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

## Contributing

Script structure, rules and how to test: [CONTRIBUTING.md](CONTRIBUTING.md).

</br>

---

## Author

<table>
    <tr>
        <td align="center">
            <a href="https://github.com/Gui25Reis">
                <img src="https://avatars1.githubusercontent.com/u/48360732" width="100px;" alt="Gui Reis's profile picture at GitHub"/><br>
                <sub>
                    <b>Gui Reis</b>
                </sub>
            </a>
        </td>
    </tr>
</table>
