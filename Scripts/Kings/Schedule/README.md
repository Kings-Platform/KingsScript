# kings schedule

`kings checkup` runs when a terminal opens; `kings schedule` runs a job at a fixed time of day with every terminal closed, through a launchd agent per job.

#### Index

- [Usage](#usage)
- [Options](#options)
- [How it behaves](#how-it-behaves)
- [Jobs from a source](#jobs-from-a-source)

## Usage

```bash
kings schedule add backup --at 14:00 --script "kings some-command"                  # a shell command, no AI
kings schedule add digest --at 15:00 --days weekdays --ai @/path/prompt.md          # a headless Claude Code prompt
kings schedule list                    # name, time, kind, on/off, result of the last run
kings schedule run digest              # run it now (log in $KINGS_HOME/schedules/logs/digest/)
kings schedule add apply --on-demand --ai @/path/apply.md --no-retry               # no time: started by `trigger`
kings schedule trigger apply           # start it now through launchd, as a scheduled run, and return at once
kings schedule caught-up apply         # said by the running job before it reads its input again: no extra run
kings schedule resume digest           # continue a run the usage limit paused, through launchd
kings schedule check digest            # start it through launchd, as the schedule would (a real run)
kings schedule sync --dry-run          # what syncing with KINGS_SCHEDULE_SOURCE would change
kings schedule export                  # an `add` line per job, to recreate them elsewhere
```

## Options

| Option | Meaning |
|---|---|
| `--at HH:MM[,HH:MM...]` | 24h time; several times, comma-separated (`--at 07:00,14:30`), run the same job at each one |
| `--every MINUTES` | Instead of `--at`: run every N minutes (launchd `StartInterval`); `--days` doesn't apply |
| `--on-demand` | Instead of `--at`/`--every`: no time at all. The job runs when `kings schedule trigger <name>` starts it — from another job's `--on-finish` hook, for instance, to chain a second job after the first — with everything a scheduled run has (hooks, banner, retry). A trigger while the job is running doesn't start a second copy: the job runs once more when the current run ends. A job that works through a growing list avoids that extra run: before each new look at the list it calls `kings schedule caught-up <name>`, which drops the triggers left until then. Call it before reading, never after: an item that arrives later leaves a new trigger |
| `--days` | `daily` (default), `weekdays` or a list such as `mon,wed,fri`. Ignored with `--every`; rejected with `--on-demand` |
| `--script <command>` / `--ai <prompt or @file>` | What runs. A prompt starting with `@` is read from that file on every run |
| `--model`, `--permission-mode`, `--claude-args` | For `--ai`: model (default `sonnet`), Claude Code permission mode and extra flags (e.g. `--allowedTools ...`) |
| `--workdir`, `--timeout` | Where it runs, and the limit in seconds (AI jobs default to 3600; exit 124 when hit) |
| `--notify` | A command run after a scheduled run that succeeded; the last line it prints becomes a Notification Center banner titled with the job's name. Use it instead of asking an `--ai` job to notify: a headless Claude session can't reach Notification Center |
| `--on-start`, `--on-finish` | Commands run before and after every run (scheduled or `run`), e.g. to open and close a report page. They get `KINGS_JOB_NAME`, `KINGS_JOB_STATUS` (`running` — `resuming` on a resumed run —, then `ok`, `failed` or `paused`), `KINGS_JOB_EXIT`, `KINGS_JOB_LOG`, `KINGS_RESUME` (`1` on a resumed run) and, when paused, `KINGS_JOB_RESUME_AT` (`HH:MM`, empty when it resumes only by hand). The start hook's last output line reaches the job itself and the finish hook as `KINGS_JOB_REF`. A failing hook is logged and never fails the job |
| `--no-retry` | Never retry a failed scheduled run — for a job that isn't safe to run twice (one that sends something, for instance) |
| `--replace` | Overwrite a job with the same name |

## How it behaves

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
- `KINGS_LAUNCH_AGENTS` (agents folder) and `KINGS_SCHEDULE_NO_LOAD=1` (skip launchctl) exist for testing.

## Jobs from a source

`KINGS_SCHEDULE_SOURCE` in `config.env` names a command that keeps the jobs elsewhere (a layer that reads a table, for instance). `kings schedule sync` makes the local jobs match it: adds, updates, turns on/off and removes the jobs the source manages, and never touches jobs added by hand. Run it on an interval (`kings schedule add schedule-sync --every 15 --script "kings schedule sync"`). The command answers three calls:

| Call | Answer |
|---|---|
| `<source> jobs <dir>` | One `<name>.env` per job in `<dir>`, with the `JOB_*` settings of the job files (`JOB_KIND`, `JOB_TIME`, `JOB_DAYS`, `JOB_COMMAND` or `JOB_PROMPT`, `JOB_MODEL`, `JOB_CLAUDE_ARGS`, `JOB_WORKDIR`, `JOB_TIMEOUT`, `JOB_ENABLED`, `JOB_NOTIFY`, `JOB_ON_START`, `JOB_ON_FINISH`, `JOB_RETRY`). An on-demand job has empty `JOB_TIME` and `JOB_EVERY`; `JOB_RETRY=0` is `--no-retry`. Non-zero exit = unreachable: the local jobs stay as they are |
| `<source> enabled <name>` | `1` or `0`, checked before every scheduled run, so turning a job off at the source takes effect at once; anything else lets it run |
| `<source> result <name> <ok\|failed\|paused> <time> <seconds>` | Called after every run, to show the outcome at the source; its output goes to the run's log |

The source is the place to decide what a job may run: `sync` applies whatever it is given. An empty answer while managed jobs exist removes nothing. A job that is running is left for the next sync, because reloading its agent would stop the run. `enable`/`disable` on a managed job last only until the next sync.
