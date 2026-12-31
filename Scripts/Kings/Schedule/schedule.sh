#!/bin/bash
# `kings schedule add|list|run|trigger|caught-up|resume|check|logs|enable|disable|remove|sync|export`: jobs that run at a fixed
# time of day (or every N minutes) through launchd, so they fire with every terminal closed. A job is either a
# shell command (`--script`) or a headless Claude Code prompt (`--ai`). An `--on-demand` job has no time: it runs
# when something calls `trigger` (another job's hook, for instance), through launchd like a scheduled run. A run
# that is about to read its input again calls `caught-up`, so the triggers it already answers start no other run.
#
# A job lives in $KINGS_HOME/schedules/<name>.env (outside the repo) and has a launchd agent
# generated from it in ~/Library/LaunchAgents. The agent only calls `kings schedule run <name>`,
# so a job always runs with the same environment, logs and failure notification.
#
# macOS (TCC) blocks launchd jobs from reading ~/Documents, ~/Desktop and ~/Downloads unless
# /bin/bash has Full Disk Access. `add` warns when the scripts live there and `check` proves the
# job starts under launchd; granting the access is a manual step in System Settings.
#
# An --ai run that stops on the plan's usage limit is paused, not failed: the finish hook gets KINGS_JOB_STATUS=paused,
# and `resume` (by hand, or a one-shot launchd agent at the reset time the limit message gives) runs the job again
# with the same KINGS_JOB_REF and KINGS_RESUME=1, so the job continues its run instead of starting over.
#
# KINGS_SCHEDULE_SOURCE (config.env) names a command that keeps the jobs somewhere else, e.g. a table a
# layer reads; `sync` makes the local jobs match it. The source's contract is in the README ("Jobs from a source").
#
# KINGS_LAUNCH_AGENTS overrides the agents folder and KINGS_SCHEDULE_NO_LOAD=1 skips launchctl:
# both exist so the command can be tested without touching the real login session.

SCHEDULE_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCHEDULE_SCRIPT_DIR/../../Core/print.sh"
. "$SCHEDULE_SCRIPT_DIR/../../Core/notify.sh"
. "$SCHEDULE_SCRIPT_DIR/../../Core/secrets.sh"

SCHEDULE_DIR="$KINGS_HOME/schedules"
AGENTS_DIR="${KINGS_LAUNCH_AGENTS:-$HOME/Library/LaunchAgents}"
LABEL_PREFIX="com.kings.schedule"
MAIN_SH="$KINGS_ROOT/Scripts/main.sh"
KEEP_LOGS=30
RETRY_DELAY="${KINGS_SCHEDULE_RETRY_DELAY:-300}"
# How often a running --ai job's log is checked for the usage-limit line, and how long Claude gets to exit by itself
LIMIT_POLL="${KINGS_SCHEDULE_LIMIT_POLL:-60}"
LIMIT_GRACE="${KINGS_SCHEDULE_LIMIT_GRACE:-60}"
# How long (seconds) a run whose report is already written may go on before it is stopped.
REPORT_GRACE="${KINGS_SCHEDULE_REPORT_GRACE:-300}"

usage() {
  print_error "Usage: kings schedule add <name> (--at HH:MM[,HH:MM...] [--days daily|weekdays|mon,wed,...] | --every MINUTES | --on-demand) (--script <command> | --ai <prompt|@file>) [--model M] [--permission-mode P] [--claude-args '...'] [--workdir DIR] [--timeout SECONDS] [--notify <command>] [--on-start <command>] [--on-finish <command>] [--no-retry] [--replace]"
  print_error "       kings schedule list | run <name> | trigger <name> | caught-up <name> | resume <name> | check <name> | logs <name> [--list] | enable <name> | disable <name> | remove <name>"
  print_error "       kings schedule sync [--dry-run] | export"
  exit 1
}

# Job names are file and launchd label parts, so they stay simple. The letters are spelled out: a range like
# a-z follows the locale's collation in bash 3.2 and would accept uppercase under en_US.UTF-8.
require_valid_name() {
  case "$1" in
    "" | -* | *[!abcdefghijklmnopqrstuvwxyz0123456789-]*)
      print_error "Invalid job name '$1' (lowercase letters, digits and dashes)"
      exit 1
      ;;
  esac
}

require_job() {
  require_valid_name "$1"
  [ -f "$(job_file "$1")" ] && return
  print_error "No job named '$1' (see 'kings schedule list')"
  exit 1
}

job_file() { printf '%s/%s.env' "$SCHEDULE_DIR" "$1"; }
last_file() { printf '%s/%s.last' "$SCHEDULE_DIR" "$1"; }
lock_dir() { printf '%s/%s.lock' "$SCHEDULE_DIR" "$1"; }
again_file() { printf '%s/%s.again' "$SCHEDULE_DIR" "$1"; }
paused_file() { printf '%s/%s.paused' "$SCHEDULE_DIR" "$1"; }
resume_file() { printf '%s/%s.resume' "$SCHEDULE_DIR" "$1"; }
log_dir() { printf '%s/logs/%s' "$SCHEDULE_DIR" "$1"; }
job_label() { printf '%s.%s' "$LABEL_PREFIX" "$1"; }
plist_file() { printf '%s/%s.plist' "$AGENTS_DIR" "$(job_label "$1")"; }
resume_label() { printf '%s.%s.resume' "$LABEL_PREFIX" "$1"; }
resume_plist() { printf '%s/%s.plist' "$AGENTS_DIR" "$(resume_label "$1")"; }

# Sets HOUR and MINUTE from "H:MM" / "HH:MM"; anything else is an error.
parse_time() {
  case "$1" in
    [0-9]:[0-5][0-9] | [0-1][0-9]:[0-5][0-9] | 2[0-3]:[0-5][0-9])
      HOUR=$((10#${1%%:*}))
      MINUTE=$((10#${1##*:}))
      ;;
    *)
      print_error "Invalid time '$1' (use 24h HH:MM)"
      exit 1
      ;;
  esac
}

# The job's times of day, one per line: --at takes one time or several, comma-separated ("07:00,14:30").
job_times() {
  printf '%s\n' "$JOB_TIME" | tr ', ' '\n\n' | grep -v '^$'
}

# Validates every time of --at; parse_time exits on the first invalid one.
check_times() {
  local time
  for time in $(job_times); do parse_time "$time"; done
}

# Prints launchd weekday numbers (Monday=1 ... Sunday=7), one per line; nothing means every day.
weekday_numbers() {
  local day
  case "$1" in
    daily | "") return 0 ;;
    weekdays) printf '%s\n' 1 2 3 4 5 ;;
    *)
      for day in $(printf '%s' "$1" | tr ',' ' '); do
        case "$day" in
          mon) printf '1\n' ;;
          tue) printf '2\n' ;;
          wed) printf '3\n' ;;
          thu) printf '4\n' ;;
          fri) printf '5\n' ;;
          sat) printf '6\n' ;;
          sun) printf '7\n' ;;
          *)
            print_error "Invalid day '$day' (daily, weekdays or mon,tue,wed,thu,fri,sat,sun)"
            exit 1
            ;;
        esac
      done
      ;;
  esac
}

xml_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

# Loads a job's settings into the JOB_* variables.
load_job() {
  clear_job
  # shellcheck source=/dev/null # job file path is only known at runtime
  . "$(job_file "$1")"
}

clear_job() {
  JOB_KIND="" JOB_TIME="" JOB_EVERY="" JOB_DAYS="" JOB_COMMAND="" JOB_PROMPT="" JOB_MODEL="" JOB_PERMISSION=""
  JOB_CLAUDE_ARGS="" JOB_WORKDIR="" JOB_TIMEOUT="" JOB_PATH="" JOB_ENABLED="" JOB_NOTIFY="" JOB_ON_START="" JOB_ON_FINISH=""
  JOB_MANAGED="" JOB_RETRY=""
}

# Writes the settings with %q, so any text round-trips through `.`.
write_job() {
  local file
  file="$(job_file "$1")"
  mkdir -p "$SCHEDULE_DIR"
  {
    printf 'JOB_KIND=%q\n' "$JOB_KIND"
    printf 'JOB_TIME=%q\n' "$JOB_TIME"
    printf 'JOB_EVERY=%q\n' "$JOB_EVERY"
    printf 'JOB_DAYS=%q\n' "$JOB_DAYS"
    printf 'JOB_COMMAND=%q\n' "$JOB_COMMAND"
    printf 'JOB_PROMPT=%q\n' "$JOB_PROMPT"
    printf 'JOB_MODEL=%q\n' "$JOB_MODEL"
    printf 'JOB_PERMISSION=%q\n' "$JOB_PERMISSION"
    printf 'JOB_CLAUDE_ARGS=%q\n' "$JOB_CLAUDE_ARGS"
    printf 'JOB_WORKDIR=%q\n' "$JOB_WORKDIR"
    printf 'JOB_TIMEOUT=%q\n' "$JOB_TIMEOUT"
    printf 'JOB_PATH=%q\n' "$JOB_PATH"
    printf 'JOB_ENABLED=%q\n' "$JOB_ENABLED"
    printf 'JOB_NOTIFY=%q\n' "$JOB_NOTIFY"
    printf 'JOB_ON_START=%q\n' "$JOB_ON_START"
    printf 'JOB_ON_FINISH=%q\n' "$JOB_ON_FINISH"
    printf 'JOB_MANAGED=%q\n' "$JOB_MANAGED"
    printf 'JOB_RETRY=%q\n' "$JOB_RETRY"
  } > "$file"
}

# One <dict> of the calendar trigger; the weekday key only when the job isn't daily.
calendar_entry() {
  printf '    <dict>\n'
  [ -n "$1" ] && printf '      <key>Weekday</key><integer>%s</integer>\n' "$1"
  printf '      <key>Hour</key><integer>%s</integer>\n' "$HOUR"
  printf '      <key>Minute</key><integer>%s</integer>\n' "$MINUTE"
  printf '    </dict>\n'
}

# Generates the launchd agent: a calendar (or interval) trigger that calls `kings schedule run <name>`.
write_plist() {
  local name="$1" plist weekdays day time
  plist="$(plist_file "$name")"
  if [ -z "$JOB_EVERY" ] && [ -n "$JOB_TIME" ]; then
    check_times
    weekdays="$(weekday_numbers "$JOB_DAYS")" || exit 1
  fi
  mkdir -p "$AGENTS_DIR" "$(log_dir "$name")"
  {
    printf '<?xml version="1.0" encoding="UTF-8"?>\n'
    printf '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
    printf '<plist version="1.0">\n<dict>\n'
    printf '  <key>Label</key><string>%s</string>\n' "$(job_label "$name")"
    printf '  <key>ProgramArguments</key>\n  <array>\n'
    printf '    <string>/bin/bash</string>\n    <string>%s</string>\n' "$(xml_escape "$MAIN_SH")"
    printf '    <string>schedule</string>\n    <string>run</string>\n    <string>%s</string>\n    <string>--scheduled</string>\n' "$name"
    printf '  </array>\n'
    printf '  <key>EnvironmentVariables</key>\n  <dict>\n'
    printf '    <key>HOME</key><string>%s</string>\n' "$(xml_escape "$HOME")"
    printf '    <key>KINGS_HOME</key><string>%s</string>\n' "$(xml_escape "$KINGS_HOME")"
    printf '    <key>PATH</key><string>%s</string>\n' "$(xml_escape "$JOB_PATH")"
    printf '  </dict>\n'
    # An on-demand job has no trigger: launchd starts it only through `trigger`
    if [ -n "$JOB_EVERY" ]; then
      printf '  <key>StartInterval</key><integer>%s</integer>\n' "$((JOB_EVERY * 60))"
    elif [ -n "$JOB_TIME" ]; then
      printf '  <key>StartCalendarInterval</key>\n  <array>\n'
      for time in $(job_times); do
        parse_time "$time"
        if [ -z "$weekdays" ]; then
          calendar_entry ""
        else
          for day in $weekdays; do calendar_entry "$day"; done
        fi
      done
      printf '  </array>\n'
    fi
    printf '  <key>StandardOutPath</key><string>%s/launchd.log</string>\n' "$(xml_escape "$(log_dir "$name")")"
    printf '  <key>StandardErrorPath</key><string>%s/launchd.log</string>\n' "$(xml_escape "$(log_dir "$name")")"
    printf '</dict>\n</plist>\n'
  } > "$plist"
  plutil -lint "$plist" > /dev/null || {
    print_error "Generated an invalid plist: $plist"
    exit 1
  }
}

# Registers / unregisters the agent in the login session (a no-op while testing).
launch_load() {
  [ "${KINGS_SCHEDULE_NO_LOAD:-0}" = "1" ] && return 0
  launch_unload "$1"
  launchctl bootstrap "gui/$(id -u)" "$(plist_file "$1")"
}

launch_unload() {
  [ "${KINGS_SCHEDULE_NO_LOAD:-0}" = "1" ] && return 0
  launchctl bootout "gui/$(id -u)/$(job_label "$1")" > /dev/null 2>&1
  return 0
}

is_loaded() {
  [ "${KINGS_SCHEDULE_NO_LOAD:-0}" = "1" ] && return 1
  launchctl print "gui/$(id -u)/$(job_label "$1")" > /dev/null 2>&1
}

# launchd's own "last exit code" for the job: empty if it never ran, 126 when macOS blocked it.
launchd_exit_code() {
  [ "${KINGS_SCHEDULE_NO_LOAD:-0}" = "1" ] && return 0
  launchctl print "gui/$(id -u)/$(job_label "$1")" 2> /dev/null | sed -n 's/^[[:space:]]*last exit code = //p' | grep -v 'never exited' | head -1
}

# True when the scripts launchd must read are in a folder macOS protects.
scripts_in_protected_folder() {
  case "$MAIN_SH" in
    /Users/*/Documents/* | /Users/*/Desktop/* | /Users/*/Downloads/*) return 0 ;;
  esac
  return 1
}

# A successful `check` leaves this marker: the access is granted, so `add` stops warning.
ACCESS_MARKER="$SCHEDULE_DIR/.launchd-access-ok"

warn_if_protected() {
  scripts_in_protected_folder || return 0
  [ -f "$ACCESS_MARKER" ] && return 0
  print_warn "KingsScript lives in a folder macOS protects, so launchd can't run it until /bin/bash has Full Disk Access"
  print_warn "System Settings > Privacy & Security > Full Disk Access > add /bin/bash, then: kings schedule check $1"
}

# Human-readable "14:00 daily" / "09:00 mon,fri" / "every 15m" / "on demand".
describe_when() {
  [ -n "$JOB_EVERY" ] && { printf 'every %sm' "$JOB_EVERY"; return; }
  [ -z "$JOB_TIME" ] && { printf 'on demand'; return; }
  local time
  for time in $(job_times); do
    parse_time "$time"
    printf '%02d:%02d,' "$HOUR" "$MINUTE"
  done | sed 's/,$//'
  printf ' %s' "${JOB_DAYS:-daily}"
}

# Parses `add`'s options into the JOB_* variables; NAME is the first argument.
parse_add_args() {
  clear_job
  JOB_DAYS="daily" JOB_MODEL="sonnet" JOB_WORKDIR="$HOME" JOB_PATH="$PATH" JOB_ENABLED=1
  REPLACE=0 ON_DEMAND=0
  while [ $# -gt 0 ]; do
    # An option that takes a value but has none would make `shift 2` fail and the loop spin forever
    case "$1" in
      --on-demand | --no-retry | --replace) ;;
      *) [ $# -ge 2 ] || usage ;;
    esac
    case "$1" in
      --at) JOB_TIME="$2"; shift 2 ;;
      --every) JOB_EVERY="$2"; shift 2 ;;
      --on-demand) ON_DEMAND=1; shift ;;
      --no-retry) JOB_RETRY=0; shift ;;
      --days) JOB_DAYS="$2"; shift 2 ;;
      --script) JOB_KIND=script; JOB_COMMAND="$2"; shift 2 ;;
      --ai) JOB_KIND=ai; JOB_PROMPT="$2"; shift 2 ;;
      --model) JOB_MODEL="$2"; shift 2 ;;
      --permission-mode) JOB_PERMISSION="$2"; shift 2 ;;
      --claude-args) JOB_CLAUDE_ARGS="$2"; shift 2 ;;
      --workdir) JOB_WORKDIR="$2"; shift 2 ;;
      --timeout) JOB_TIMEOUT="$2"; shift 2 ;;
      --notify) JOB_NOTIFY="$2"; shift 2 ;;
      --on-start) JOB_ON_START="$2"; shift 2 ;;
      --on-finish) JOB_ON_FINISH="$2"; shift 2 ;;
      --replace) REPLACE=1; shift ;;
      *) usage ;;
    esac
  done
  [ -n "$JOB_KIND" ] || usage
  # Exactly one of --at, --every and --on-demand
  [ $(( $([ -n "$JOB_TIME" ] && echo 1 || echo 0) + $([ -n "$JOB_EVERY" ] && echo 1 || echo 0) + ON_DEMAND )) -eq 1 ] || usage
  # An on-demand job has no time for --days to apply to
  if [ "$ON_DEMAND" -eq 1 ]; then
    [ "$JOB_DAYS" = daily ] || usage
    JOB_DAYS=
  fi
  case "$JOB_EVERY" in
    "") ;;
    *[!0-9]* | 0) print_error "--every takes minutes"; exit 1 ;;
    *) JOB_DAYS="" ;;
  esac
  [ -n "$JOB_TIMEOUT" ] || { [ "$JOB_KIND" = ai ] && JOB_TIMEOUT=3600 || JOB_TIMEOUT=0; }
  case "$JOB_TIMEOUT" in
    *[!0-9]*) print_error "--timeout takes seconds"; exit 1 ;;
  esac
  [ -d "$JOB_WORKDIR" ] || { print_error "--workdir does not exist: $JOB_WORKDIR"; exit 1; }
}

schedule_command_add() {
  local name="$1"
  [ $# -ge 1 ] || usage
  shift
  require_valid_name "$name"
  parse_add_args "$@"
  if [ -z "$JOB_EVERY" ] && [ -n "$JOB_TIME" ]; then
    check_times
    weekday_numbers "$JOB_DAYS" > /dev/null || exit 1
  fi
  if [ -f "$(job_file "$name")" ] && [ "$REPLACE" -ne 1 ]; then
    print_error "Job '$name' already exists (use --replace to overwrite)"
    exit 1
  fi
  write_job "$name"
  write_plist "$name"
  launch_load "$name"
  warn_if_protected "$name"
  if [ -z "$JOB_TIME" ] && [ -z "$JOB_EVERY" ]; then
    print_success "Added '$name', on demand ($JOB_KIND): kings schedule trigger $name starts it"
  else
    print_success "Scheduled '$name' at $(describe_when) ($JOB_KIND)"
    print_info "If the Mac is asleep then, launchd runs it as soon as it wakes. Test it now: kings schedule run $name"
  fi
}

schedule_command_list() {
  local file name last_status state at
  printf '%-22s %-16s %-7s %-6s %s\n' NAME WHEN KIND STATE LAST
  for file in "$SCHEDULE_DIR"/*.env; do
    [ -f "$file" ] || continue
    name="$(basename "$file" .env)"
    load_job "$name"
    if [ "$JOB_ENABLED" = 1 ] && { is_loaded "$name" || [ "${KINGS_SCHEDULE_NO_LOAD:-0}" = "1" ]; }; then
      state=on
    else
      state=off
    fi
    last_status="never"
    if [ -f "$(last_file "$name")" ]; then
      last_status="$(sed -n 's/^STATUS=//p' "$(last_file "$name")") $(sed -n 's/^AT=//p' "$(last_file "$name")")"
      at="$(sed -n 's/^RESUME_AT=//p' "$(paused_file "$name")" 2> /dev/null)"
      [ -n "$at" ] && last_status="$last_status, resumes $at"
    elif [ "$(launchd_exit_code "$name")" = "126" ]; then
      last_status="blocked by macOS (kings schedule check $name)"
    fi
    printf '%-22s %-16s %-7s %-6s %s\n' "$name" "$(describe_when)" "$JOB_KIND" "$state" "$last_status"
  done
}

# Only one run of a job at a time; a lock whose process is gone is left over from a crash.
acquire_job_lock() {
  local lock pid
  lock="$(lock_dir "$1")"
  if ! mkdir "$lock" 2> /dev/null; then
    pid="$(cat "$lock/pid" 2> /dev/null)"
    if [ -n "$pid" ] && kill -0 "$pid" 2> /dev/null; then
      print_warn "Job '$1' is already running (pid $pid)"
      exit 0
    fi
    rm -rf "$lock"
    mkdir "$lock" || exit 1
  fi
  printf '%s' "$$" > "$lock/pid"
  trap 'rm -rf "$(lock_dir "$JOB_NAME")"' EXIT
}

# Stops a run: the job's own processes first, then the shell that runs them.
stop_run() {
  pkill -TERM -P "$1" 2> /dev/null
  kill -TERM "$1" 2> /dev/null
}

# Whether the run already wrote its report ($KINGS_HOME/reports/<KINGS_JOB_REF>.json, the last thing a job does)
# and left it alone for REPORT_GRACE seconds. $1 is when the run started: an older file is from before it.
report_settled() {
  local report="$KINGS_HOME/reports/$KINGS_JOB_REF.json" written
  [ -n "$KINGS_JOB_REF" ] && [ -s "$report" ] || return 1
  # GNU stat first: on Linux `stat -f` exists with another meaning.
  written="$(stat -c %Y "$report" 2> /dev/null || stat -f %m "$report" 2> /dev/null)"
  [ -n "$written" ] && [ "$written" -ge "$1" ] && [ $(($(date +%s) - written)) -ge "$REPORT_GRACE" ]
}

# Runs the command in the background and stops it when the timeout passes (exit 124) or, on an --ai job, a
# little after Claude prints the usage-limit line into $logfile: headless Claude keeps waiting for background
# agents the limit already stopped, so without this the run hangs until the timeout. Only the timer's own stop
# is a timeout; any other stop keeps its status, so a run stopped on the limit (by this or by hand) is paused.
# An --ai run whose report is written is finished work: an agent it forgot in the background would hold it until the
# timeout and turn it into a failure, so the same watcher stops it and the run counts as ok.
run_with_timeout() {
  local seconds="$1" pid timer="" watcher="" status fired reported began
  shift
  fired="$(mktemp -u)"
  reported="$(mktemp -u)"
  began="$(date +%s)"
  "$@" &
  pid=$!
  if [ "$seconds" -gt 0 ]; then
    (
      # A sleep the cleanup below killed must not count as the timeout (it would touch $fired before the kill lands).
      sleep "$seconds" || exit 0
      touch "$fired"
      stop_run "$pid"
    ) &
    timer=$!
  fi
  if [ "$JOB_KIND" = ai ]; then
    (
      until usage_limit_reset "$logfile" > /dev/null; do
        if report_settled "$began"; then
          touch "$reported"
          stop_run "$pid"
          exit 0
        fi
        sleep "$LIMIT_POLL" || exit 0
      done
      sleep "$LIMIT_GRACE" || exit 0
      stop_run "$pid"
    ) &
    watcher=$!
  fi
  wait "$pid"
  status=$?
  for w in $timer $watcher; do
    pkill -P "$w" 2> /dev/null
    kill "$w" 2> /dev/null
    wait "$w" 2> /dev/null
  done
  [ -f "$fired" ] && status=124
  if [ -f "$reported" ] && [ "$status" -ne 0 ]; then
    echo "Warning: the report was written but something still ran in the background; stopped, and counted as ok"
    status=0
  fi
  rm -f "$fired" "$reported"
  return "$status"
}

# The job's work, with the PATH it was scheduled with (launchd's own is minimal).
run_job_body() {
  local prompt
  cd "$JOB_WORKDIR" || return 1
  export PATH="$JOB_PATH"
  if [ "$JOB_KIND" = script ]; then
    /bin/bash -c "$JOB_COMMAND"
    return
  fi
  prompt="$JOB_PROMPT"
  case "$prompt" in
    @*) prompt="$(cat "${prompt#@}")" || return 1 ;;
  esac
  if [ "${KINGS_RESUME:-0}" = 1 ]; then
    prompt="KINGS_RESUME=1: this run resumes a run of this job that stopped midway (same KINGS_JOB_REF). Continue that run from where it stopped, as the instructions below say for a resumed run; never start it over.

$prompt"
  fi
  # Headless Claude stops background agents 10 minutes after its last turn; 0 waits for them, and the job's own timeout is the bound.
  export CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS="${CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS:-0}"
  local args=(-p "$prompt" --model "$JOB_MODEL")
  [ -n "$JOB_PERMISSION" ] && args+=(--permission-mode "$JOB_PERMISSION")
  if [ -n "$JOB_CLAUDE_ARGS" ]; then
    # Word splitting on purpose, without globbing
    set -f
    # shellcheck disable=SC2206
    args+=($JOB_CLAUDE_ARGS)
    set +f
  fi
  # The interactive login is tried first: only it reaches the claude.ai connectors (Gmail, Calendar, Notion).
  # Its OAuth session can expire with nobody at the machine; then the run is retried once with the long-lived
  # token (`claude setup-token`), which signs in but has no connectors.
  local output status token
  output="$(mktemp)"
  # Run from the installed binary, never a copy: macOS keys the ~/Documents permission to the executable's path,
  # so a copy at a new path waits on a permission prompt nobody answers. The job itself never updates claude
  # (DISABLE_AUTOUPDATER): an update replaces the binary in place, and a run whose executable is replaced
  # mid-way loses that permission ("Operation not permitted"). Update claude once a day instead, never from inside
  # a long-lived session.
  export DISABLE_AUTOUPDATER=1
  claude "${args[@]}" 2>&1 | tee "$output"
  status=${PIPESTATUS[0]}
  if [ "$status" -ne 0 ] && grep -q "Failed to authenticate" "$output" \
    && token="$(secret_get CLAUDE_CODE_OAUTH_TOKEN 2> /dev/null)"; then
    echo "Login expired; retrying with CLAUDE_CODE_OAUTH_TOKEN (no claude.ai connectors in this run)"
    CLAUDE_CODE_OAUTH_TOKEN="$token" claude "${args[@]}" 2>&1 | tee "$output"
    status=${PIPESTATUS[0]}
  fi
  if [ "$status" -ne 0 ] && only_unchecked_actions "$output"; then
    echo "Warning: the run finished, but Claude skipped the actions listed above; counted as ok"
    status=0
  fi
  rm -f "$output"
  return "$status"
}

# Whether a run ended with its answer and the only error is the list of actions auto mode couldn't check. Claude
# exits 1 for it even when the job did all its work, so the exit status alone would call that run failed (and
# retry it). The line has to be the last one, after an answer: any other ending is a real failure.
only_unchecked_actions() {
  local last
  usage_limit_reset "$1" > /dev/null && return 1
  last="$(grep -v '^[[:space:]]*$' "$1" | tail -1)"
  case "$last" in
    "Error: Auto mode could not check some actions"*"[auto_mode_unchecked]") ;;
    *) return 1 ;;
  esac
  [ "$(grep -vc '^[[:space:]]*$' "$1")" -gt 1 ]
}

# After a scheduled run that succeeded, shows the last line the job's --notify command prints as a banner.
# The banner comes from here, not from the job: a headless Claude session can't reach Notification Center.
notify_job_result() {
  local message
  [ "$scheduled" -eq 1 ] && [ -n "$JOB_NOTIFY" ] || return 0
  message="$(cd "$JOB_WORKDIR" && PATH="$JOB_PATH" /bin/bash -c "$JOB_NOTIFY" 2> /dev/null | tail -n 1)"
  [ -n "$message" ] && notify_banner "$JOB_NAME" "$message"
  return 0
}

# Runs a job's --on-start or --on-finish hook with the run's context in KINGS_JOB_* variables; a hook
# that fails is logged and never fails the job. Prints the hook's last output line.
run_job_hook() {
  local hook="$1" out
  [ -n "$hook" ] || return 0
  out="$(cd "$JOB_WORKDIR" && PATH="$JOB_PATH" KINGS_JOB_NAME="$JOB_NAME" KINGS_JOB_STATUS="$2" \
    KINGS_JOB_EXIT="${3:-}" KINGS_JOB_LOG="$logfile" KINGS_JOB_REF="${KINGS_JOB_REF:-}" \
    KINGS_JOB_RESUME_AT="${KINGS_JOB_RESUME_AT:-}" /bin/bash -c "$hook" 2>> "$logfile" | tail -n 1; exit "${PIPESTATUS[0]}")" \
    || log "schedule $JOB_NAME: hook failed: $hook"
  printf '%s' "$out"
}

# Claude Code ends a run that used up the plan with "You've hit your 5-hour limit · resets 3:50pm (America/Sao_Paulo)".
# Fails when the log has no such line; otherwise prints the reset as HH:MM when it is a time of day (assumed in
# the Mac's time zone), or nothing when it is a date ("resets Dec 3, 9am": a weekly limit, resumed by hand).
usage_limit_reset() {
  local line re='resets ([0-9]{1,2})(:([0-9]{2}))?(am|pm)' hour
  line="$(grep -E "^You've hit your .*limit" "$1" | tail -1)"
  [ -n "$line" ] || return 1
  [[ "$line" =~ $re ]] || return 0
  hour=$((10#${BASH_REMATCH[1]} % 12))
  [ "${BASH_REMATCH[4]}" = pm ] && hour=$((hour + 12))
  printf '%02d:%s' "$hour" "${BASH_REMATCH[3]:-00}"
}

# A one-shot launchd agent that calls `kings schedule resume <name>` at HH:MM. launchd repeats a calendar
# trigger daily, so the resumed run removes it (drop_resume_agent) as soon as it starts.
schedule_resume_agent() {
  local name="$1" plist
  plist="$(resume_plist "$name")"
  HOUR="$((10#${2%%:*}))" MINUTE="$((10#${2##*:}))"
  mkdir -p "$AGENTS_DIR"
  {
    printf '<?xml version="1.0" encoding="UTF-8"?>\n'
    printf '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
    printf '<plist version="1.0">\n<dict>\n'
    printf '  <key>Label</key><string>%s</string>\n' "$(resume_label "$name")"
    printf '  <key>ProgramArguments</key>\n  <array>\n'
    printf '    <string>/bin/bash</string>\n    <string>%s</string>\n' "$(xml_escape "$MAIN_SH")"
    printf '    <string>schedule</string>\n    <string>resume</string>\n    <string>%s</string>\n' "$name"
    printf '  </array>\n'
    printf '  <key>EnvironmentVariables</key>\n  <dict>\n'
    printf '    <key>HOME</key><string>%s</string>\n' "$(xml_escape "$HOME")"
    printf '    <key>KINGS_HOME</key><string>%s</string>\n' "$(xml_escape "$KINGS_HOME")"
    printf '    <key>PATH</key><string>%s</string>\n' "$(xml_escape "$JOB_PATH")"
    printf '  </dict>\n'
    printf '  <key>StartCalendarInterval</key>\n'
    calendar_entry ""
    printf '  <key>StandardOutPath</key><string>%s/launchd.log</string>\n' "$(xml_escape "$(log_dir "$name")")"
    printf '  <key>StandardErrorPath</key><string>%s/launchd.log</string>\n' "$(xml_escape "$(log_dir "$name")")"
    printf '</dict>\n</plist>\n'
  } > "$plist"
  plutil -lint "$plist" > /dev/null || return 1
  [ "${KINGS_SCHEDULE_NO_LOAD:-0}" = "1" ] && return 0
  launchctl bootout "gui/$(id -u)/$(resume_label "$name")" > /dev/null 2>&1
  launchctl bootstrap "gui/$(id -u)" "$plist"
}

drop_resume_agent() {
  [ -f "$(resume_plist "$1")" ] || return 0
  [ "${KINGS_SCHEDULE_NO_LOAD:-0}" = "1" ] || launchctl bootout "gui/$(id -u)/$(resume_label "$1")" > /dev/null 2>&1
  rm -f "$(resume_plist "$1")"
}

# Five minutes after the reset, so the plan is back for sure. A reset that just passed resumes in two minutes; one
# hours "behind" is after midnight, and the agent's calendar trigger already fires at its next occurrence.
resume_time() {
  local at now
  at="$(date -j -f '%H:%M:%S' "$1:00" +%s 2> /dev/null)" || return 1
  at=$((at + 300))
  now="$(date +%s)"
  [ "$at" -le $((now + 60)) ] && [ "$at" -gt $((now - 3600)) ] && at=$((now + 120))
  date -r "$at" +%H:%M
}

# Keeps the newest $KEEP_LOGS run logs of a job.
prune_logs() {
  ls -1t "$(log_dir "$1")"/run-*.log 2> /dev/null | tail -n +$((KEEP_LOGS + 1)) | while IFS= read -r old; do
    rm -f "$old"
  done
}

schedule_command_run() {
  local scheduled=0 logfile started status reset="" result
  JOB_NAME="$1"
  [ "$2" = "--scheduled" ] && scheduled=1
  require_job "$JOB_NAME"
  load_job "$JOB_NAME"
  if [ "$scheduled" -eq 1 ] && [ "$JOB_ENABLED" != 1 ]; then
    log "schedule $JOB_NAME: disabled, skipped"
    exit 0
  fi
  if [ "$scheduled" -eq 1 ] && [ "$(source_enabled "$JOB_NAME")" = 0 ]; then
    log "schedule $JOB_NAME: disabled at the source, skipped"
    exit 0
  fi
  acquire_job_lock "$JOB_NAME"
  mkdir -p "$(log_dir "$JOB_NAME")"
  logfile="$(log_dir "$JOB_NAME")/run-$(date +%Y%m%d-%H%M%S).log"
  started="$(date +%s)"
  print_info "Running '$JOB_NAME' ($JOB_KIND); log: $logfile"
  drop_resume_agent "$JOB_NAME"
  KINGS_RESUME=0
  if [ -f "$(resume_file "$JOB_NAME")" ] && [ -f "$(paused_file "$JOB_NAME")" ]; then
    # Resuming: the start hook gets the paused run's ref and may answer another; nothing means the same one.
    KINGS_RESUME=1
    KINGS_JOB_REF="$(sed -n 's/^REF=//p' "$(paused_file "$JOB_NAME")")"
    export KINGS_JOB_REF
    KINGS_JOB_REF="$(run_job_hook "$JOB_ON_START" resuming)"
    [ -n "$KINGS_JOB_REF" ] || KINGS_JOB_REF="$(sed -n 's/^REF=//p' "$(paused_file "$JOB_NAME")")"
  else
    # The start hook's last line (e.g. a report page id) reaches the job and the finish hook as KINGS_JOB_REF.
    KINGS_JOB_REF="$(run_job_hook "$JOB_ON_START" running)"
  fi
  # A new run supersedes a paused one, and a resumed run owns the pause from here on.
  rm -f "$(resume_file "$JOB_NAME")" "$(paused_file "$JOB_NAME")"
  export KINGS_JOB_REF KINGS_RESUME
  {
    printf '== %s %s\n' "$JOB_NAME" "$(date '+%Y-%m-%d %H:%M:%S')"
    run_with_timeout "${JOB_TIMEOUT:-0}" run_job_body
  } > "$logfile" 2>&1
  status=$?
  # Most scheduled failures are a service down for a moment (an API's 502), so the run is tried once more after
  # a pause. Not after a timeout, which would hold the job for another full timeout, nor for a job that isn't
  # safe to run twice (--no-retry).
  # A usage limit is not a service down for a moment: the run waits for the reset instead (paused below).
  if [ "$status" -ne 0 ] && [ "$status" -ne 124 ] && [ "$scheduled" -eq 1 ] && [ "$JOB_RETRY" != 0 ] \
    && ! usage_limit_reset "$logfile" > /dev/null; then
    {
      printf '== failed (exit %s); retrying in %ss\n' "$status" "$RETRY_DELAY"
      sleep "$RETRY_DELAY"
      printf '== retry %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
      run_with_timeout "${JOB_TIMEOUT:-0}" run_job_body
    } >> "$logfile" 2>&1
    status=$?
  fi
  result="$([ "$status" -eq 0 ] && printf ok || printf failed)"
  if [ "$status" -ne 0 ] && [ "$status" -ne 124 ] && [ "$JOB_KIND" = ai ] && reset="$(usage_limit_reset "$logfile")"; then
    result=paused
    KINGS_JOB_RESUME_AT="$([ -n "$reset" ] && resume_time "$reset")"
    if [ -n "$KINGS_JOB_RESUME_AT" ] && ! schedule_resume_agent "$JOB_NAME" "$KINGS_JOB_RESUME_AT" >> "$logfile" 2>&1; then
      KINGS_JOB_RESUME_AT=""
    fi
    printf 'REF=%s\nAT=%s\nRESUME_AT=%s\n' "$KINGS_JOB_REF" "$(date '+%Y-%m-%d %H:%M')" "$KINGS_JOB_RESUME_AT" \
      > "$(paused_file "$JOB_NAME")"
    export KINGS_JOB_RESUME_AT
  fi
  run_job_hook "$JOB_ON_FINISH" "$result" "$status" > /dev/null
  record_result "$status" "$started" "$logfile" "$result"
  prune_logs "$JOB_NAME"
  if [ "$result" = paused ]; then
    print_warn "'$JOB_NAME' paused on the usage limit; $([ -n "$KINGS_JOB_RESUME_AT" ] && printf 'resumes at %s' "$KINGS_JOB_RESUME_AT" || printf "resume it with 'kings schedule resume %s'" "$JOB_NAME")"
    notify_banner "Kings schedule" "$JOB_NAME paused (usage limit). $([ -n "$KINGS_JOB_RESUME_AT" ] && printf 'Resumes at %s' "$KINGS_JOB_RESUME_AT" || printf 'kings schedule resume %s' "$JOB_NAME")"
    # A trigger that came meanwhile would start a new run over the paused one; the resume covers it.
    rm -f "$(again_file "$JOB_NAME")"
    exit 0
  fi
  if [ "$status" -ne 0 ]; then
    print_error "'$JOB_NAME' failed (exit $status); see 'kings schedule logs $JOB_NAME'"
    [ "$scheduled" -eq 1 ] && notify_banner "Kings schedule" "$JOB_NAME failed (exit $status). kings schedule logs $JOB_NAME"
  else
    notify_job_result
    print_success "'$JOB_NAME' finished"
  fi
  run_again_if_triggered "$scheduled"
  [ "$status" -eq 0 ] && return 0
  # 124 is the documented exit of a run that hit --timeout
  [ "$status" -eq 124 ] && exit 124
  exit 1
}

# A trigger that arrived while the job was running left a marker: the work it asked for may have come after
# the run read its input, so the job runs once more, as a new run with its own hooks and log.
run_again_if_triggered() {
  [ -f "$(again_file "$JOB_NAME")" ] || return 0
  rm -f "$(again_file "$JOB_NAME")"
  rm -rf "$(lock_dir "$JOB_NAME")"
  trap - EXIT
  print_info "'$JOB_NAME' was triggered while running; running it again"
  if [ "$1" -eq 1 ]; then
    exec /bin/bash "$MAIN_SH" schedule run "$JOB_NAME" --scheduled
  fi
  exec /bin/bash "$MAIN_SH" schedule run "$JOB_NAME"
}

# Starts a job now through launchd, as its schedule would (hooks, banner, retry), and returns at once.
# A job already running gets one more run after the current one instead of a second run beside it.
schedule_command_trigger() {
  require_job "$1"
  load_job "$1"
  if [ "$JOB_ENABLED" != 1 ]; then
    print_warn "'$1' is disabled; not started"
    exit 0
  fi
  if job_running "$1"; then
    touch "$(again_file "$1")"
    print_info "'$1' is running; it runs again when this run ends"
    return 0
  fi
  start_through_launchd "$1"
}

# Called by the job itself, before it reads its input again: the triggers left until now are answered by that read,
# so they don't ask for one more run. One that comes after leaves its marker again.
schedule_command_caught_up() {
  require_job "$1"
  if [ -f "$(again_file "$1")" ]; then
    rm -f "$(again_file "$1")" || exit 1
    print_success "'$1' no longer runs again for the triggers left until now"
  else
    print_info "'$1' has no trigger waiting"
  fi
}

# What a scheduled start does, now: launchd runs the job detached from the caller, with its log and hooks.
start_through_launchd() {
  if [ "${KINGS_SCHEDULE_NO_LOAD:-0}" = "1" ]; then
    # Testing mode has no launchd: a detached process stands in for it
    nohup /bin/bash "$MAIN_SH" schedule run "$1" --scheduled > /dev/null 2>&1 &
  else
    is_loaded "$1" || { print_error "'$1' is not loaded in launchd"; exit 1; }
    launchctl kickstart "gui/$(id -u)/$(job_label "$1")" || exit 1
  fi
  print_success "Started '$1' (see 'kings schedule logs $1')"
}

# Starts a paused run again through launchd, with its ref (see the header). The one-shot agent calls it at the
# reset time; by hand it serves a limit with no time of day, or a resume before the agent fires.
schedule_command_resume() {
  require_job "$1"
  load_job "$1"
  if [ ! -f "$(paused_file "$1")" ]; then
    drop_resume_agent "$1"
    print_warn "'$1' has no paused run to resume"
    exit 0
  fi
  refuse_if_running "$1" resume
  touch "$(resume_file "$1")"
  start_through_launchd "$1"
}

# Stores the outcome of the last run (ok, failed or paused), shown by `list`.
record_result() {
  local result="${4:-$([ "$1" -eq 0 ] && printf ok || printf failed)}"
  {
    printf 'STATUS=%s\n' "$result"
    printf 'AT=%s\n' "$(date '+%Y-%m-%d %H:%M')"
    printf 'EXIT=%s\n' "$1"
    printf 'SECONDS=%s\n' "$(($(date +%s) - $2))"
    printf 'LOG=%s\n' "$3"
  } > "$(last_file "$JOB_NAME")"
  # The source shows the outcome too; a source that can't be reached never fails the run.
  [ "$JOB_MANAGED" = 1 ] && source_call result "$JOB_NAME" "$result" \
    "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$(($(date +%s) - $2))" >> "$3" 2>&1
  return 0
}

schedule_command_logs() {
  local latest
  require_job "$1"
  if [ "$2" = "--list" ]; then
    ls -1t "$(log_dir "$1")"/run-*.log 2> /dev/null
    return 0
  fi
  latest="$(ls -1t "$(log_dir "$1")"/run-*.log 2> /dev/null | head -1)"
  if [ -z "$latest" ]; then
    print_warn "'$1' has not run yet"
    return 0
  fi
  printf '# %s\n' "$latest"
  cat "$latest"
}

# Starts the job through launchd, exactly as the schedule would, to prove it can run there.
schedule_command_check() {
  local code waited=0
  require_job "$1"
  refuse_if_running "$1" check
  if ! is_loaded "$1"; then
    print_error "'$1' is not loaded in launchd (disabled, or testing mode)"
    exit 1
  fi
  launchctl kickstart "gui/$(id -u)/$(job_label "$1")" || exit 1
  # A blocked start fails within a second; a started job keeps running or finishes with its own code.
  while [ "$waited" -lt 20 ]; do
    sleep 1
    waited=$((waited + 1))
    code="$(launchd_exit_code "$1")"
    launchctl print "gui/$(id -u)/$(job_label "$1")" 2> /dev/null | grep -q 'state = running' && continue
    [ -n "$code" ] && break
  done
  case "$code" in
    0)
      touch "$ACCESS_MARKER"
      print_success "'$1' ran under launchd (see 'kings schedule logs $1')"
      ;;
    126)
      rm -f "$ACCESS_MARKER"
      print_error "macOS blocked launchd from running the scripts (Operation not permitted)"
      warn_if_protected "$1"
      exit 1
      ;;
    "") print_success "'$1' started under launchd and is still running (see 'kings schedule logs $1')" ;;
    *)
      print_warn "'$1' started under launchd but exited with $code (see 'kings schedule logs $1')"
      exit 1
      ;;
  esac
}

# A managed job's on/off comes from the source: a local change lasts until the next sync.
warn_if_managed() {
  [ "$JOB_MANAGED" = 1 ] && print_warn "'$1' is managed by the source: change it there, or the next sync undoes this"
  return 0
}

schedule_command_enable() {
  require_job "$1"
  load_job "$1"
  JOB_ENABLED=1
  write_job "$1"
  write_plist "$1"
  launch_load "$1"
  print_success "Enabled '$1'"
  warn_if_managed "$1"
}

schedule_command_disable() {
  require_job "$1"
  refuse_if_running "$1" disable
  load_job "$1"
  JOB_ENABLED=0
  write_job "$1"
  launch_unload "$1"
  print_success "Disabled '$1' (kings schedule enable $1 turns it back on)"
  warn_if_managed "$1"
}

schedule_command_remove() {
  require_job "$1"
  refuse_if_running "$1" remove
  launch_unload "$1"
  drop_resume_agent "$1"
  rm -f "$(job_file "$1")" "$(last_file "$1")" "$(plist_file "$1")" "$(again_file "$1")" \
    "$(paused_file "$1")" "$(resume_file "$1")"
  rm -rf "$(log_dir "$1")" "$(lock_dir "$1")"
  print_success "Removed '$1'"
}

# Calls the source command (KINGS_SCHEDULE_SOURCE) with the given arguments; fails when there is none.
source_call() {
  [ -n "$KINGS_SCHEDULE_SOURCE" ] || return 1
  /bin/bash -c "$KINGS_SCHEDULE_SOURCE \"\$@\"" _ "$@"
}

# "0" when the source says a job it manages is off; anything else (on, unknown, unreachable) lets it run.
source_enabled() {
  [ "$JOB_MANAGED" = 1 ] || return 0
  source_call enabled "$1" 2> /dev/null | tail -n 1
}

job_running() {
  local pid
  pid="$(cat "$(lock_dir "$1")/pid" 2> /dev/null)"
  [ -n "$pid" ] && kill -0 "$pid" 2> /dev/null
}

# Unloading or restarting the agent of a running job would stop the run halfway.
refuse_if_running() {
  job_running "$1" || return 0
  print_error "'$1' is running; $2 it after this run ends (see 'kings schedule logs $1')"
  exit 1
}

# The settings that decide what runs and when, normalized (time, order of the days), so equal jobs compare equal.
job_signature() {
  local when days time
  if [ -n "$JOB_EVERY" ]; then
    when="every $JOB_EVERY"
  elif [ -z "$JOB_TIME" ]; then
    when="on demand"
  else
    check_times
    # Captured before sorting: inside a pipeline an invalid day would only fail the pipeline's subshell
    days="$(weekday_numbers "$JOB_DAYS")" || return 1
    when="$(for time in $(job_times); do parse_time "$time"; printf '%02d:%02d\n' "$HOUR" "$MINUTE"; done |
      sort | tr '\n' ',') $(printf '%s\n' "$days" | sort | tr '\n' ',')"
  fi
  printf '%s\n' "$when" "$JOB_KIND" "$JOB_COMMAND" "$JOB_PROMPT" "$JOB_MODEL" "$JOB_PERMISSION" "$JOB_CLAUDE_ARGS" \
    "$JOB_WORKDIR" "${JOB_TIMEOUT:-0}" "$JOB_ENABLED" "$JOB_NOTIFY" "$JOB_ON_START" "$JOB_ON_FINISH" "${JOB_RETRY:-1}"
}

# Prints one change and, unless --dry-run, makes it. "adopt" only marks an identical local job as the
# source's. A running job is left for the next sync: reloading its agent would stop the run.
sync_apply() {
  local action="$1" name="$2" file="$3" path="$4"
  printf '%s %s\n' "$action" "$name"
  SYNC_CHANGES=$((SYNC_CHANGES + 1))
  [ "$SYNC_DRY" -eq 1 ] && return
  if job_running "$name"; then
    print_warn "'$name' is running; left for the next sync"
    return
  fi
  if [ "$action" = remove ]; then
    schedule_command_remove "$name"
    return
  fi
  clear_job
  # shellcheck source=/dev/null # job file path is only known at runtime
  . "$file"
  JOB_PATH="${path:-$PATH}" JOB_MANAGED=1
  if [ ! -d "$JOB_WORKDIR" ]; then
    print_warn "Skipped '$name': workdir does not exist ($JOB_WORKDIR)"
    return
  fi
  write_job "$name"
  [ "$action" = adopt ] && return
  write_plist "$name"
  if [ "$JOB_ENABLED" = 1 ]; then launch_load "$name"; else launch_unload "$name"; fi
}

# Brings one local job in line with the source's copy of it (an .env file the source wrote).
sync_job() {
  local name="$1" file="$2" wanted
  case "$name" in
    "" | -* | *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) print_warn "Skipped '$name': invalid job name"; return ;;
  esac
  # shellcheck source=/dev/null # job file path is only known at runtime
  if ! wanted="$(clear_job; . "$file" && job_signature 2> /dev/null)"; then
    print_warn "Skipped '$name': invalid time or days"
    return
  fi
  if [ ! -f "$(job_file "$name")" ]; then
    sync_apply add "$name" "$file" ""
    return
  fi
  load_job "$name"
  if [ "$(job_signature)" != "$wanted" ]; then
    sync_apply update "$name" "$file" "$JOB_PATH"
  elif [ "$JOB_MANAGED" != 1 ]; then
    sync_apply adopt "$name" "$file" "$JOB_PATH"
  fi
}

# Makes the local jobs match the source (its contract: README, "Jobs from a source"). Only jobs the source
# manages are changed or removed; jobs added by hand stay untouched. When the source can't be read, the last
# synced state stays in force.
schedule_command_sync() {
  local incoming file name managed=0
  SYNC_DRY=0 SYNC_CHANGES=0
  [ "$1" = "--dry-run" ] && SYNC_DRY=1
  if [ -z "$KINGS_SCHEDULE_SOURCE" ]; then
    print_error "No KINGS_SCHEDULE_SOURCE in config.env"
    exit 1
  fi
  incoming="$(mktemp -d)"
  trap 'rm -rf "$incoming"' EXIT
  if ! source_call jobs "$incoming"; then
    print_warn "Couldn't read the jobs from the source; the local jobs stay as they are"
    exit 0
  fi
  for file in "$incoming"/*.env; do
    [ -f "$file" ] || continue
    sync_job "$(basename "$file" .env)" "$file"
  done
  for file in "$SCHEDULE_DIR"/*.env; do
    [ -f "$file" ] || continue
    name="$(basename "$file" .env)"
    [ -f "$incoming/$name.env" ] && continue
    load_job "$name"
    [ "$JOB_MANAGED" = 1 ] && managed=$((managed + 1))
  done
  # An empty answer is more likely a broken source than "delete every job"
  if ! ls "$incoming"/*.env > /dev/null 2>&1 && [ "$managed" -gt 0 ]; then
    print_warn "The source returned no jobs; nothing removed"
    exit 0
  fi
  for file in "$SCHEDULE_DIR"/*.env; do
    [ -f "$file" ] || continue
    name="$(basename "$file" .env)"
    [ -f "$incoming/$name.env" ] && continue
    load_job "$name"
    [ "$JOB_MANAGED" = 1 ] && sync_apply remove "$name"
  done
  if [ "$SYNC_CHANGES" -eq 0 ]; then
    print_info "In sync: nothing to change"
  elif [ "$SYNC_DRY" -eq 1 ]; then
    print_info "$SYNC_CHANGES change(s); nothing applied (--dry-run)"
  else
    print_success "$SYNC_CHANGES change(s) applied"
  fi
}

# Prints an `add` line per job, enough to recreate them on a machine without the source.
schedule_command_export() {
  local file name
  for file in "$SCHEDULE_DIR"/*.env; do
    [ -f "$file" ] || continue
    name="$(basename "$file" .env)"
    load_job "$name"
    printf 'kings schedule add %q' "$name"
    if [ -n "$JOB_EVERY" ]; then
      printf ' --every %q' "$JOB_EVERY"
    elif [ -z "$JOB_TIME" ]; then
      printf ' --on-demand'
    else
      printf ' --at %q --days %q' "$JOB_TIME" "${JOB_DAYS:-daily}"
    fi
    if [ "$JOB_KIND" = script ]; then
      printf ' --script %q' "$JOB_COMMAND"
    else
      printf ' --ai %q --model %q' "$JOB_PROMPT" "$JOB_MODEL"
      [ -n "$JOB_PERMISSION" ] && printf ' --permission-mode %q' "$JOB_PERMISSION"
      [ -n "$JOB_CLAUDE_ARGS" ] && printf ' --claude-args %q' "$JOB_CLAUDE_ARGS"
    fi
    printf ' --workdir %q --timeout %q' "$JOB_WORKDIR" "${JOB_TIMEOUT:-0}"
    [ -n "$JOB_NOTIFY" ] && printf ' --notify %q' "$JOB_NOTIFY"
    [ -n "$JOB_ON_START" ] && printf ' --on-start %q' "$JOB_ON_START"
    [ -n "$JOB_ON_FINISH" ] && printf ' --on-finish %q' "$JOB_ON_FINISH"
    [ "$JOB_RETRY" = 0 ] && printf ' --no-retry'
    printf ' --replace\n'
    [ "$JOB_ENABLED" = 1 ] || printf 'kings schedule disable %q\n' "$name"
  done
}

case "$1" in
  add) shift; schedule_command_add "$@" ;;
  list) schedule_command_list ;;
  run) [ -n "$2" ] || usage; shift; schedule_command_run "$@" ;;
  trigger) [ -n "$2" ] || usage; schedule_command_trigger "$2" ;;
  caught-up) [ -n "$2" ] || usage; schedule_command_caught_up "$2" ;;
  resume) [ -n "$2" ] || usage; schedule_command_resume "$2" ;;
  logs) [ -n "$2" ] || usage; shift; schedule_command_logs "$@" ;;
  check) [ -n "$2" ] || usage; schedule_command_check "$2" ;;
  enable) [ -n "$2" ] || usage; schedule_command_enable "$2" ;;
  disable) [ -n "$2" ] || usage; schedule_command_disable "$2" ;;
  remove) [ -n "$2" ] || usage; schedule_command_remove "$2" ;;
  sync) schedule_command_sync "$2" ;;
  export) schedule_command_export ;;
  *) usage ;;
esac
