# Scripts/Kings/Schedule/schedule.sh: jobs that run through launchd. launchctl, plutil, osascript, claude,
# security and sleep (in `check`) are fakes; KINGS_SCHEDULE_NO_LOAD=1 is the default, so only the tests
# that prove the launchctl calls turn it off. The agents folder lives under the temp HOME.

load ../helpers/common

setup() {
  common_setup
  export KINGS_SCHEDULE_NO_LOAD=1
  export KINGS_SCHEDULE_RETRY_DELAY=0
  export KINGS_SCHEDULE_LIMIT_POLL=1
  export KINGS_SCHEDULE_LIMIT_GRACE=0
  unset KINGS_SCHEDULE_SOURCE
  SCHEDULE_DIR="$KINGS_HOME/schedules"
  AGENTS_DIR="$HOME/Library/LaunchAgents"
  fake_install launchctl
  fake_install plutil
  fake_install osascript
  fake_returns security --exit 1
}

# --- helpers ---------------------------------------------------------------------------------------------

# add_job <name> <options...>: adds a job and stays silent; a failing add fails the test that needs it.
add_job() {
  kings schedule add "$@" > /dev/null 2>&1
}

# job_value <name> <JOB_VAR>: the value stored in the job's file.
job_value() {
  # shellcheck source=/dev/null # the job file only exists at runtime
  (. "$SCHEDULE_DIR/$1.env"; printf '%s' "${!2}")
}

plist_of() {
  printf '%s/com.kings.schedule.%s.plist' "$AGENTS_DIR" "$1"
}

# last_value <name> <KEY>: a field of the job's last-run record.
last_value() {
  sed -n "s/^$2=//p" "$SCHEDULE_DIR/$1.last"
}

latest_log() {
  ls -1t "$SCHEDULE_DIR/logs/$1"/run-*.log | head -1
}

# Marks a job as managed by the source, as sync does.
make_managed() {
  printf 'JOB_MANAGED=1\n' >> "$SCHEDULE_DIR/$1.env"
}

# Pretends a run of the job is in progress: a lock held by a process that is alive (this test).
hold_lock() {
  mkdir -p "$SCHEDULE_DIR/$1.lock"
  printf '%s' "$$" > "$SCHEDULE_DIR/$1.lock/pid"
}

# A detached run (trigger, resume) ends with the .last record and the lock released.
wait_for_run() {
  local i
  for i in $(seq 1 100); do
    [ -f "$SCHEDULE_DIR/$1.last" ] && [ ! -d "$SCHEDULE_DIR/$1.lock" ] && return 0
    sleep 0.1
  done
  return 1
}

# Skips only where the reset-time maths can't run: resume_time uses BSD `date -j`, the macOS one.
require_bsd_date() {
  date -j -f '%H:%M:%S' 00:00:00 +%s > /dev/null 2>&1 || skip "needs the macOS date (-j, -r), as launchd does"
}

# A claude that records what it was given (and the environment it got). With the argument "needs-token" it
# fails to authenticate unless CLAUDE_CODE_OAUTH_TOKEN is set.
install_claude_stub() {
  [ "$1" = needs-token ] && touch "$BATS_TEST_TMPDIR/needs-token"
  rm -f "$FAKE_BIN/claude"
  cat > "$FAKE_BIN/claude" <<STUB
#!/bin/bash
printf 'args=%s autoupdate=%s ceiling=%s token=%s\n' "\$*" "\$DISABLE_AUTOUPDATER" "\$CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS" "\$CLAUDE_CODE_OAUTH_TOKEN" >> "$BATS_TEST_TMPDIR/claude-calls"
if [ -f "$BATS_TEST_TMPDIR/needs-token" ] && [ -z "\$CLAUDE_CODE_OAUTH_TOKEN" ]; then
  printf 'Failed to authenticate\n'
  exit 1
fi
printf 'signed in with the token\n'
STUB
  chmod +x "$FAKE_BIN/claude"
}

# A source command: `jobs <dir>` copies the .env files of $SRC_JOBS (exit $SRC_EXIT), `enabled` answers
# $SRC_ENABLED, `result` is recorded in $SRC_RESULTS.
make_source() {
  export SRC_JOBS="$BATS_TEST_TMPDIR/source-jobs" SRC_RESULTS="$BATS_TEST_TMPDIR/source-results"
  mkdir -p "$SRC_JOBS"
  cat > "$BATS_TEST_TMPDIR/source.sh" <<'SOURCE'
#!/bin/bash
printf '%s\n' "$*" >> "$SRC_RESULTS.calls"
case "$1" in
  jobs) cp "$SRC_JOBS"/*.env "$2"/ 2> /dev/null; exit "${SRC_EXIT:-0}" ;;
  enabled) printf '%s\n' "$SRC_ENABLED"; exit "${SRC_EXIT:-0}" ;;
  result) printf '%s\n' "$*" >> "$SRC_RESULTS" ;;
esac
SOURCE
  chmod +x "$BATS_TEST_TMPDIR/source.sh"
  export KINGS_SCHEDULE_SOURCE="$BATS_TEST_TMPDIR/source.sh"
}

# src_job <name> [KEY=value...]: a job of the source, a script at 07:00 unless overridden.
src_job() {
  local name="$1" pair
  shift
  mkdir -p "$SRC_JOBS"
  {
    printf 'JOB_KIND=script\nJOB_TIME=07:00\nJOB_DAYS=daily\nJOB_MODEL=sonnet\nJOB_COMMAND=%q\n' "echo $name"
    printf 'JOB_WORKDIR=%q\nJOB_ENABLED=1\n' "$HOME"
    for pair in "$@"; do printf '%s\n' "$pair"; done
  } > "$SRC_JOBS/$name.env"
}

# --- usage -----------------------------------------------------------------------------------------------

@test "schedule without a subcommand exits 1 with usage on stderr" {
  # Given no subcommand
  # When
  run -1 --separate-stderr kings schedule
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings schedule add"* ]]
  fake_assert_not_called launchctl
}

@test "schedule unknown subcommand exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings schedule frobnicate
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings schedule add"* ]]
}

@test "schedule subcommands that take a job name exit 1 with usage when it is missing" {
  # Given
  local sub
  for sub in run trigger resume logs check enable disable remove; do
    # When
    run -1 --separate-stderr kings schedule "$sub"
    # Then
    assert_output ""
    [[ "$stderr" == *"Usage: kings schedule add"* ]]
  done
  fake_assert_not_called launchctl
}

@test "schedule subcommands on an invalid job name exit 1 and name the rule" {
  # Given
  local name
  for name in Upper under_score -dash; do
    # When
    run -1 kings schedule run "$name"
    # Then
    assert_output --partial "Invalid job name '$name'"
  done
}

@test "schedule subcommands on an unknown job exit 1" {
  # Given no job
  local sub
  for sub in run trigger resume logs check enable disable remove; do
    # When
    run -1 kings schedule "$sub" ghost
    # Then
    assert_output --partial "No job named 'ghost'"
  done
  fake_assert_not_called launchctl
}

# --- add: usage and validation ---------------------------------------------------------------------------

@test "schedule add without a name exits 1 with usage" {
  # Given
  # When
  run -1 kings schedule add
  # Then
  assert_output --partial "Usage: kings schedule add"
  assert_file_not_exists "$SCHEDULE_DIR/.env"
}

@test "schedule add with an invalid name exits 1 and writes nothing" {
  # Given
  # When
  run -1 kings schedule add Bad_Name --at 07:00 --script "true"
  # Then
  assert_output --partial "Invalid job name 'Bad_Name'"
  assert_dir_not_exists "$SCHEDULE_DIR"
}

@test "schedule add with an unknown option exits 1 with usage and writes nothing" {
  # Given
  # When
  run -1 kings schedule add job --at 07:00 --script "true" --bogus
  # Then
  assert_output --partial "Usage: kings schedule add"
  assert_file_not_exists "$SCHEDULE_DIR/job.env"
}

@test "schedule add with an option missing its value exits 1 with usage" {
  # Given an option that takes a value, as the last argument
  local option
  for option in --at --every --days --script --ai --model --permission-mode --claude-args --workdir --timeout \
    --notify --on-start --on-finish; do
    # When
    run -1 kings schedule add job --on-demand "$option"
    # Then
    assert_output --partial "Usage: kings schedule add"
  done
  assert_file_not_exists "$SCHEDULE_DIR/job.env"
}

@test "schedule add without --script or --ai exits 1 with usage" {
  # Given
  # When
  run -1 kings schedule add job --at 07:00
  # Then
  assert_output --partial "Usage: kings schedule add"
  assert_file_not_exists "$SCHEDULE_DIR/job.env"
}

@test "schedule add without --at, --every or --on-demand exits 1 with usage" {
  # Given
  # When
  run -1 kings schedule add job --script "true"
  # Then
  assert_output --partial "Usage: kings schedule add"
}

@test "schedule add with two of --at, --every and --on-demand exits 1 with usage" {
  # Given
  # When
  run -1 kings schedule add job --at 07:00 --every 5 --script "true"
  # Then
  assert_output --partial "Usage: kings schedule add"
  # When
  run -1 kings schedule add job --at 07:00 --on-demand --script "true"
  # Then
  assert_output --partial "Usage: kings schedule add"
  assert_file_not_exists "$SCHEDULE_DIR/job.env"
}

@test "schedule add --on-demand with --days exits 1 with usage" {
  # Given
  # When
  run -1 kings schedule add job --on-demand --days mon --script "true"
  # Then
  assert_output --partial "Usage: kings schedule add"
}

@test "schedule add --every that is not minutes exits 1" {
  # Given
  local value
  for value in abc 0 1.5 -3; do
    # When
    run -1 kings schedule add job --every "$value" --script "true"
    # Then
    assert_output --partial "--every takes minutes"
  done
  assert_file_not_exists "$SCHEDULE_DIR/job.env"
}

@test "schedule add --timeout that is not seconds exits 1" {
  # Given
  # When
  run -1 kings schedule add job --at 07:00 --script "true" --timeout 5m
  # Then
  assert_output --partial "--timeout takes seconds"
  assert_file_not_exists "$SCHEDULE_DIR/job.env"
}

@test "schedule add --workdir that does not exist exits 1" {
  # Given
  # When
  run -1 kings schedule add job --at 07:00 --script "true" --workdir "$BATS_TEST_TMPDIR/missing"
  # Then
  assert_output --partial "--workdir does not exist: $BATS_TEST_TMPDIR/missing"
  assert_file_not_exists "$SCHEDULE_DIR/job.env"
}

@test "schedule add with an invalid time exits 1 and writes nothing" {
  # Given
  local time
  for time in 24:00 7:60 0700 ab:cd 07:00,25:00; do
    # When
    run -1 kings schedule add job --at "$time" --script "true"
    # Then
    assert_output --partial "Invalid time"
  done
  assert_file_not_exists "$SCHEDULE_DIR/job.env"
  assert_file_not_exists "$(plist_of job)"
}

@test "schedule add with an invalid day exits 1 and writes nothing" {
  # Given
  # When
  run -1 kings schedule add job --at 07:00 --days mon,funday --script "true"
  # Then
  assert_output --partial "Invalid day 'funday'"
  assert_file_not_exists "$SCHEDULE_DIR/job.env"
  assert_file_not_exists "$(plist_of job)"
}

@test "schedule add over an existing job exits 1 and keeps it, --replace overwrites it" {
  # Given
  add_job job --at 07:00 --script "echo first"
  # When
  run -1 kings schedule add job --at 08:00 --script "echo second"
  # Then
  assert_output --partial "Job 'job' already exists (use --replace to overwrite)"
  assert_equal "$(job_value job JOB_COMMAND)" "echo first"
  # When
  run kings schedule add job --at 08:00 --script "echo second" --replace
  # Then
  assert_success
  assert_equal "$(job_value job JOB_COMMAND)" "echo second"
  assert_equal "$(job_value job JOB_TIME)" "08:00"
}

# --- add: what it writes ---------------------------------------------------------------------------------

@test "schedule add --at writes the job, its daily agent and says when it runs" {
  # Given
  # When
  run kings schedule add backup --at 07:05 --script "echo hi"
  # Then
  assert_success
  assert_output --partial "Scheduled 'backup' at 07:05 daily (script)"
  assert_output --partial "kings schedule run backup"
  assert_equal "$(job_value backup JOB_KIND)" "script"
  assert_equal "$(job_value backup JOB_TIME)" "07:05"
  assert_equal "$(job_value backup JOB_DAYS)" "daily"
  assert_equal "$(job_value backup JOB_TIMEOUT)" "0"
  assert_equal "$(job_value backup JOB_ENABLED)" "1"
  assert_equal "$(job_value backup JOB_WORKDIR)" "$HOME"
  assert_file_contains "$(plist_of backup)" "<key>Label</key><string>com.kings.schedule.backup</string>"
  assert_file_contains "$(plist_of backup)" "<string>--scheduled</string>"
  assert_file_contains "$(plist_of backup)" "<key>Hour</key><integer>7</integer>"
  assert_file_contains "$(plist_of backup)" "<key>Minute</key><integer>5</integer>"
  assert_file_contains "$(plist_of backup)" "<key>HOME</key><string>$HOME</string>"
  assert_file_contains "$(plist_of backup)" "<key>KINGS_HOME</key><string>$KINGS_HOME</string>"
  assert_file_contains "$(plist_of backup)" "$SCHEDULE_DIR/logs/backup/launchd.log"
  run grep -c "Weekday" "$(plist_of backup)"
  assert_output "0"
  fake_assert_called plutil "-lint $(plist_of backup)"
  fake_assert_not_called launchctl
}

@test "schedule add with the job's text keeps quotes, spaces and dollars intact" {
  # Given
  local command="echo \"it's \$HOME\" && printf '%s' 'a b'"
  # When
  run kings schedule add quoted --at 07:00 --script "$command"
  # Then
  assert_success
  assert_equal "$(job_value quoted JOB_COMMAND)" "$command"
}

@test "schedule add --at with several times writes one trigger per time, normalized" {
  # Given
  # When
  run kings schedule add twice --at "7:05,14:30" --script "true"
  # Then
  assert_success
  assert_output --partial "at 07:05,14:30 daily"
  run grep -c "<key>Hour</key>" "$(plist_of twice)"
  assert_output "2"
  assert_file_contains "$(plist_of twice)" "<key>Hour</key><integer>7</integer>"
  assert_file_contains "$(plist_of twice)" "<key>Hour</key><integer>14</integer>"
  assert_file_contains "$(plist_of twice)" "<key>Minute</key><integer>30</integer>"
}

@test "schedule add --days weekdays writes one trigger per weekday for each time" {
  # Given
  # When
  run kings schedule add week --at "07:00,12:00" --days weekdays --script "true"
  # Then
  assert_success
  assert_output --partial "at 07:00,12:00 weekdays"
  run grep -c "<key>Weekday</key>" "$(plist_of week)"
  assert_output "10"
  assert_file_contains "$(plist_of week)" "<key>Weekday</key><integer>5</integer>"
}

@test "schedule add --days with day names writes launchd weekday numbers" {
  # Given
  # When
  run kings schedule add days --at 09:00 --days mon,sun --script "true"
  # Then
  assert_success
  assert_output --partial "at 09:00 mon,sun"
  assert_file_contains "$(plist_of days)" "<key>Weekday</key><integer>1</integer>"
  assert_file_contains "$(plist_of days)" "<key>Weekday</key><integer>7</integer>"
  run grep -c "<key>Weekday</key>" "$(plist_of days)"
  assert_output "2"
}

@test "schedule add --every writes an interval in seconds and no calendar trigger" {
  # Given
  # When
  run kings schedule add poll --every 15 --days mon --script "true"
  # Then
  assert_success
  assert_output --partial "Scheduled 'poll' at every 15m (script)"
  assert_file_contains "$(plist_of poll)" "<key>StartInterval</key><integer>900</integer>"
  run grep -c "StartCalendarInterval" "$(plist_of poll)"
  assert_output "0"
  assert_equal "$(job_value poll JOB_DAYS)" ""
}

@test "schedule add --on-demand writes an agent with no trigger" {
  # Given
  # When
  run kings schedule add chain --on-demand --script "true"
  # Then
  assert_success
  assert_output --partial "Added 'chain', on demand (script): kings schedule trigger chain starts it"
  run grep -c -E "StartInterval|StartCalendarInterval" "$(plist_of chain)"
  assert_output "0"
  assert_equal "$(job_value chain JOB_DAYS)" ""
}

@test "schedule add --ai defaults to sonnet and a one-hour timeout, and keeps its options" {
  # Given
  # When
  run kings schedule add digest --at 15:00 --ai "do it" --permission-mode plan --claude-args "--allowedTools Bash" --no-retry
  # Then
  assert_success
  assert_output --partial "(ai)"
  assert_equal "$(job_value digest JOB_KIND)" "ai"
  assert_equal "$(job_value digest JOB_PROMPT)" "do it"
  assert_equal "$(job_value digest JOB_MODEL)" "sonnet"
  assert_equal "$(job_value digest JOB_TIMEOUT)" "3600"
  assert_equal "$(job_value digest JOB_PERMISSION)" "plan"
  assert_equal "$(job_value digest JOB_CLAUDE_ARGS)" "--allowedTools Bash"
  assert_equal "$(job_value digest JOB_RETRY)" "0"
}

@test "schedule add --timeout and --model override the defaults" {
  # Given
  # When
  run kings schedule add digest --at 15:00 --ai "do it" --model opus --timeout 120
  # Then
  assert_success
  assert_equal "$(job_value digest JOB_MODEL)" "opus"
  assert_equal "$(job_value digest JOB_TIMEOUT)" "120"
}

@test "schedule add escapes XML characters of the PATH in the agent" {
  # Given a PATH with characters XML reserves
  export PATH="$PATH:/odd&dir<x>"
  # When
  run kings schedule add esc --at 07:00 --script "true"
  # Then
  assert_success
  assert_file_contains "$(plist_of esc)" "/odd&amp;dir&lt;x&gt;"
}

@test "schedule add with an agent plutil rejects exits 1" {
  # Given
  fake_returns plutil --exit 1
  # When
  run -1 kings schedule add job --at 07:00 --script "true"
  # Then
  assert_output --partial "Generated an invalid plist: $(plist_of job)"
}

@test "schedule add without NO_LOAD replaces the agent in the login session" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  # When
  run kings schedule add job --at 07:00 --script "true"
  # Then
  assert_success
  run fake_calls launchctl
  assert_line --index 0 "bootout gui/$(id -u)/com.kings.schedule.job"
  assert_line --index 1 "bootstrap gui/$(id -u) $(plist_of job)"
}

@test "schedule add warns when KingsScript lives in a folder macOS protects" {
  # Given a checkout under ~/Documents (config.env is read after the repo root is resolved)
  mkdir -p "$KINGS_HOME"
  printf 'KINGS_ROOT=/Users/someone/Documents/KingsScript\n' > "$KINGS_HOME/config.env"
  # When
  run kings schedule add job --at 07:00 --script "true"
  # Then
  assert_success
  assert_output --partial "WARN: KingsScript lives in a folder macOS protects"
  assert_output --partial "kings schedule check job"
  assert_file_contains "$(plist_of job)" "/Users/someone/Documents/KingsScript/Scripts/main.sh"
}

@test "schedule add does not warn once check proved the access, nor outside protected folders" {
  # Given a protected checkout whose access was proved
  mkdir -p "$KINGS_HOME" "$SCHEDULE_DIR"
  printf 'KINGS_ROOT=/Users/someone/Desktop/KingsScript\n' > "$KINGS_HOME/config.env"
  touch "$SCHEDULE_DIR/.launchd-access-ok"
  # When
  run kings schedule add job --at 07:00 --script "true"
  # Then
  refute_output --partial "macOS protects"
  # Given a checkout elsewhere and no marker
  rm "$SCHEDULE_DIR/.launchd-access-ok"
  printf 'KINGS_ROOT=/opt/KingsScript\n' > "$KINGS_HOME/config.env"
  # When
  run kings schedule add other --at 07:00 --script "true"
  # Then
  refute_output --partial "macOS protects"
}

@test "schedule add writes only under KINGS_HOME and the agents folder, never in the repo" {
  # Given
  local before
  before="$(git -C "$REPO_ROOT" status --porcelain)"
  # When
  run kings schedule add job --at 07:00 --script "true"
  # Then
  assert_success
  assert_equal "$(git -C "$REPO_ROOT" status --porcelain)" "$before"
  assert_file_exists "$SCHEDULE_DIR/job.env"
  assert_file_exists "$(plist_of job)"
  assert_file_exists "$AGENTS_DIR/com.kings.schedule.job.plist"
}

# --- list ------------------------------------------------------------------------------------------------

@test "schedule list without jobs prints only the header" {
  # Given no job
  # When
  run kings schedule list
  # Then
  assert_success
  assert_output --regexp '^NAME +WHEN +KIND +STATE +LAST$'
  assert_equal "${#lines[@]}" 1
}

@test "schedule list shows each job's time, kind, state and that it never ran" {
  # Given
  add_job backup --at 07:00 --days mon,fri --script "true"
  add_job poll --every 10 --ai "x"
  add_job chain --on-demand --script "true"
  # When
  run kings schedule list
  # Then
  assert_success
  assert_line --regexp '^backup +07:00 mon,fri +script +on +never$'
  assert_line --regexp '^poll +every 10m +ai +on +never$'
  assert_line --regexp '^chain +on demand +script +on +never$'
}

@test "schedule list shows a disabled job as off" {
  # Given
  add_job backup --at 07:00 --script "true"
  kings schedule disable backup > /dev/null 2>&1
  # When
  run kings schedule list
  # Then
  assert_line --regexp '^backup +07:00 daily +script +off +never$'
}

@test "schedule list shows the last result and, for a paused run, when it resumes" {
  # Given
  add_job okjob --at 07:00 --script "true"
  add_job slept --at 07:00 --script "true"
  printf 'STATUS=ok\nAT=2026-01-02 03:04\nEXIT=0\n' > "$SCHEDULE_DIR/okjob.last"
  printf 'STATUS=paused\nAT=2026-01-02 03:04\nEXIT=1\n' > "$SCHEDULE_DIR/slept.last"
  printf 'REF=r\nRESUME_AT=15:55\n' > "$SCHEDULE_DIR/slept.paused"
  # When
  run kings schedule list
  # Then
  assert_line --regexp '^okjob +07:00 daily +script +on +ok 2026-01-02 03:04$'
  assert_line --regexp '^slept +07:00 daily +script +on +paused 2026-01-02 03:04, resumes 15:55$'
}

@test "schedule list under NO_LOAD never calls launchctl" {
  # Given a job that never ran
  add_job backup --at 07:00 --script "true"
  # When
  run kings schedule list
  # Then
  assert_success
  fake_assert_not_called launchctl
}

@test "schedule list asks launchd whether the agent is loaded" {
  # Given a job added in a real login session
  unset KINGS_SCHEDULE_NO_LOAD
  add_job backup --at 07:00 --script "true"
  # When launchd knows the job
  run kings schedule list
  # Then
  assert_line --regexp '^backup +07:00 daily +script +on +never$'
  # When launchd does not
  fake_returns launchctl --exit 1
  run kings schedule list
  # Then
  assert_line --regexp '^backup +07:00 daily +script +off +never$'
}

@test "schedule list shows a job macOS blocked, from launchd's exit code 126" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job backup --at 07:00 --script "true"
  fake_returns launchctl --stdout "	last exit code = 126"
  # When
  run kings schedule list
  # Then
  assert_line --regexp '^backup .* blocked by macOS \(kings schedule check backup\)$'
}

# --- run: scripts ----------------------------------------------------------------------------------------

@test "schedule run executes the script in its workdir, logs it and records ok" {
  # Given
  mkdir "$BATS_TEST_TMPDIR/work"
  add_job job --at 07:00 --script 'pwd; printf "out-line\n"' --workdir "$BATS_TEST_TMPDIR/work"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_output --partial "Running 'job' (script); log:"
  assert_output --partial "'job' finished"
  assert_file_contains "$(latest_log job)" "== job "
  assert_file_contains "$(latest_log job)" "out-line"
  assert_file_contains "$(latest_log job)" "work"
  assert_equal "$(last_value job STATUS)" "ok"
  assert_equal "$(last_value job EXIT)" "0"
  assert_dir_not_exists "$SCHEDULE_DIR/job.lock"
  fake_assert_not_called osascript
}

@test "schedule run uses the PATH the job was added with" {
  # Given a tool only the add-time PATH can find
  mkdir "$BATS_TEST_TMPDIR/tools"
  printf '#!/bin/bash\nprintf "tool-ran\\n"\n' > "$BATS_TEST_TMPDIR/tools/mytool"
  chmod +x "$BATS_TEST_TMPDIR/tools/mytool"
  PATH="$BATS_TEST_TMPDIR/tools:$PATH" add_job job --at 07:00 --script "mytool"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_file_contains "$(latest_log job)" "tool-ran"
}

@test "schedule run by hand on a failing script exits 1, records failed and never retries or notifies" {
  # Given a script that counts its runs and fails
  add_job job --at 07:00 --script "printf x >> '$BATS_TEST_TMPDIR/count'; exit 3"
  # When
  run -1 kings schedule run job
  # Then
  assert_output --partial "'job' failed (exit 3); see 'kings schedule logs job'"
  assert_equal "$(cat "$BATS_TEST_TMPDIR/count")" "x"
  assert_equal "$(last_value job STATUS)" "failed"
  assert_equal "$(last_value job EXIT)" "3"
  fake_assert_not_called osascript
}

@test "schedule run --scheduled on a failing script retries once, then notifies" {
  # Given
  add_job job --at 07:00 --script "printf x >> '$BATS_TEST_TMPDIR/count'; exit 3"
  # When
  run -1 kings schedule run job --scheduled
  # Then
  assert_equal "$(cat "$BATS_TEST_TMPDIR/count")" "xx"
  assert_file_contains "$(latest_log job)" "== failed (exit 3); retrying in 0s"
  assert_file_contains "$(latest_log job)" "== retry "
  fake_assert_called osascript "- Kings schedule job failed (exit 3). kings schedule logs job"
}

@test "schedule run --scheduled whose retry succeeds ends ok without a failure banner" {
  # Given a script that fails only the first time
  add_job job --at 07:00 --script "[ -f '$BATS_TEST_TMPDIR/seen' ] && exit 0; touch '$BATS_TEST_TMPDIR/seen'; exit 1"
  # When
  run kings schedule run job --scheduled
  # Then
  assert_success
  assert_equal "$(last_value job STATUS)" "ok"
  fake_assert_not_called osascript
}

@test "schedule run --scheduled with --no-retry fails after one attempt" {
  # Given
  add_job job --at 07:00 --no-retry --script "printf x >> '$BATS_TEST_TMPDIR/count'; exit 1"
  # When
  run -1 kings schedule run job --scheduled
  # Then
  assert_equal "$(cat "$BATS_TEST_TMPDIR/count")" "x"
  fake_assert_called osascript "- Kings schedule job failed (exit 1). kings schedule logs job"
}

@test "schedule run that hits --timeout exits 124, records it and is not retried" {
  # Given a script that outlives its timeout
  add_job job --at 07:00 --timeout 1 --script "printf x >> '$BATS_TEST_TMPDIR/count'; sleep 5"
  # When
  run -124 kings schedule run job --scheduled
  # Then
  assert_output --partial "'job' failed (exit 124)"
  assert_equal "$(cat "$BATS_TEST_TMPDIR/count")" "x"
  assert_equal "$(last_value job STATUS)" "failed"
  assert_equal "$(last_value job EXIT)" "124"
  fake_assert_called osascript "- Kings schedule job failed (exit 124). kings schedule logs job"
}

@test "schedule run under the timeout finishes normally" {
  # Given
  add_job job --at 07:00 --timeout 30 --script "true"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_equal "$(last_value job EXIT)" "0"
}

@test "schedule run --scheduled on a disabled job is skipped, by hand it runs" {
  # Given
  add_job job --at 07:00 --script "touch '$BATS_TEST_TMPDIR/ran'"
  kings schedule disable job > /dev/null 2>&1
  # When
  run kings schedule run job --scheduled
  # Then
  assert_success
  assert_file_not_exists "$BATS_TEST_TMPDIR/ran"
  assert_file_not_exists "$SCHEDULE_DIR/job.last"
  assert_file_contains "$(today_log)" "schedule job: disabled, skipped"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_file_exists "$BATS_TEST_TMPDIR/ran"
}

@test "schedule run --scheduled skips a managed job the source turned off" {
  # Given
  make_source
  add_job job --at 07:00 --script "touch '$BATS_TEST_TMPDIR/ran'"
  make_managed job
  export SRC_ENABLED=0
  # When
  run kings schedule run job --scheduled
  # Then
  assert_success
  assert_file_not_exists "$BATS_TEST_TMPDIR/ran"
  assert_file_contains "$(today_log)" "schedule job: disabled at the source, skipped"
  assert_equal "$(cat "$SRC_RESULTS.calls")" "enabled job"
}

@test "schedule run --scheduled runs a managed job the source keeps on, or cannot answer for" {
  # Given
  make_source
  add_job job --at 07:00 --script "printf x >> '$BATS_TEST_TMPDIR/count'"
  make_managed job
  export SRC_ENABLED=1
  # When
  run kings schedule run job --scheduled
  # Then
  assert_success
  # Given a source that is unreachable
  export SRC_ENABLED="" SRC_EXIT=1
  # When
  run kings schedule run job --scheduled
  # Then
  assert_success
  assert_equal "$(cat "$BATS_TEST_TMPDIR/count")" "xx"
}

@test "schedule run of a job added by hand never asks the source" {
  # Given
  make_source
  add_job job --at 07:00 --script "true"
  # When
  run kings schedule run job --scheduled
  # Then
  assert_success
  assert_file_not_exists "$SRC_RESULTS.calls"
}

@test "schedule run of a managed job reports the outcome to the source" {
  # Given
  make_source
  add_job job --at 07:00 --script "true"
  make_managed job
  # When
  run kings schedule run job
  # Then
  assert_success
  run cat "$SRC_RESULTS"
  assert_output --regexp '^result job ok [0-9T:+-]+ [0-9]+$'
}

@test "schedule run while the job is already running warns and exits 0 without a second run" {
  # Given a lock held by a live process
  add_job job --at 07:00 --script "touch '$BATS_TEST_TMPDIR/ran'"
  hold_lock job
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_output --partial "Job 'job' is already running (pid $$)"
  assert_file_not_exists "$BATS_TEST_TMPDIR/ran"
  assert_file_exists "$SCHEDULE_DIR/job.lock/pid"
}

@test "schedule run takes over the lock of a process that is gone" {
  # Given a lock left by a crashed run
  add_job job --at 07:00 --script "touch '$BATS_TEST_TMPDIR/ran'"
  ( : ) &
  local dead=$!
  wait "$dead"
  mkdir -p "$SCHEDULE_DIR/job.lock"
  printf '%s' "$dead" > "$SCHEDULE_DIR/job.lock/pid"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_file_exists "$BATS_TEST_TMPDIR/ran"
  assert_dir_not_exists "$SCHEDULE_DIR/job.lock"
}

@test "schedule run releases the lock after a failure too" {
  # Given
  add_job job --at 07:00 --script "exit 1"
  # When
  run -1 kings schedule run job
  # Then
  assert_dir_not_exists "$SCHEDULE_DIR/job.lock"
}

@test "schedule run keeps only the newest 30 logs of the job" {
  # Given 35 old logs
  add_job job --at 07:00 --script "true"
  mkdir -p "$SCHEDULE_DIR/logs/job"
  local i
  for i in $(seq 10 44); do
    touch -t "2020010100$i" "$SCHEDULE_DIR/logs/job/run-old$i.log"
  done
  # When
  run kings schedule run job
  # Then
  assert_success
  run bash -c "ls '$SCHEDULE_DIR/logs/job'/run-*.log | wc -l | tr -d ' '"
  assert_output "30"
  assert_file_not_exists "$SCHEDULE_DIR/logs/job/run-old10.log"
  assert_file_exists "$SCHEDULE_DIR/logs/job/run-old44.log"
}

# --- run: hooks and notify -------------------------------------------------------------------------------

@test "schedule run hands the start hook's reference to the job and the finish hook" {
  # Given
  add_job job --at 07:00 --on-start "printf 'noise\nREF-1\n'" \
    --on-finish "printf '%s|%s|%s|%s' \"\$KINGS_JOB_NAME\" \"\$KINGS_JOB_STATUS\" \"\$KINGS_JOB_EXIT\" \"\$KINGS_JOB_REF\" > '$BATS_TEST_TMPDIR/finish'" \
    --script "printf '%s|%s' \"\$KINGS_JOB_REF\" \"\$KINGS_RESUME\" > '$BATS_TEST_TMPDIR/body'"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_equal "$(cat "$BATS_TEST_TMPDIR/body")" "REF-1|0"
  assert_equal "$(cat "$BATS_TEST_TMPDIR/finish")" "job|ok|0|REF-1"
}

@test "schedule run gives the start hook the status running and the finish hook failed on a failure" {
  # Given
  add_job job --at 07:00 --on-start "printf '%s' \"\$KINGS_JOB_STATUS\" > '$BATS_TEST_TMPDIR/start'" \
    --on-finish "printf '%s|%s' \"\$KINGS_JOB_STATUS\" \"\$KINGS_JOB_EXIT\" > '$BATS_TEST_TMPDIR/finish'" --script "exit 4"
  # When
  run -1 kings schedule run job
  # Then
  assert_equal "$(cat "$BATS_TEST_TMPDIR/start")" "running"
  assert_equal "$(cat "$BATS_TEST_TMPDIR/finish")" "failed|4"
}

@test "schedule run with a failing hook logs it and still succeeds" {
  # Given
  add_job job --at 07:00 --on-start "echo boom >&2; exit 1" --script "true"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_file_contains "$(today_log)" "schedule job: hook failed: echo boom >&2; exit 1"
}

@test "schedule run --scheduled shows the last line of --notify as a banner" {
  # Given
  add_job job --at 07:00 --notify "printf 'first\nall done\n'" --script "true"
  # When
  run kings schedule run job --scheduled
  # Then
  assert_success
  fake_assert_called osascript "- job all done"
}

@test "schedule run --notify without output, or by hand, shows no banner" {
  # Given
  add_job quiet --at 07:00 --notify "true" --script "true"
  add_job loud --at 07:00 --notify "echo hi" --script "true"
  # When
  run kings schedule run quiet --scheduled
  run kings schedule run loud
  # Then
  fake_assert_not_called osascript
}

@test "schedule run --scheduled with a failing job does not run --notify" {
  # Given
  add_job job --at 07:00 --no-retry --notify "echo should-not-show" --script "exit 1"
  # When
  run -1 kings schedule run job --scheduled
  # Then
  run fake_calls osascript
  refute_output --partial "should-not-show"
}

# --- run: triggered while running ------------------------------------------------------------------------

@test "schedule run goes again once when a trigger came while it was running" {
  # Given a job whose first run leaves the marker a trigger would
  add_job job --at 07:00 --script "n=\$(cat '$BATS_TEST_TMPDIR/n' 2>/dev/null || echo 0); echo \$((n+1)) > '$BATS_TEST_TMPDIR/n'; [ \"\$n\" = 0 ] && touch '$SCHEDULE_DIR/job.again'; exit 0"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_output --partial "'job' was triggered while running; running it again"
  assert_equal "$(cat "$BATS_TEST_TMPDIR/n")" "2"
  assert_file_not_exists "$SCHEDULE_DIR/job.again"
  assert_dir_not_exists "$SCHEDULE_DIR/job.lock"
}

@test "schedule run --scheduled goes again as a scheduled run" {
  # Given
  add_job job --at 07:00 --notify "echo done" --script "n=\$(cat '$BATS_TEST_TMPDIR/n' 2>/dev/null || echo 0); echo \$((n+1)) > '$BATS_TEST_TMPDIR/n'; [ \"\$n\" = 0 ] && touch '$SCHEDULE_DIR/job.again'; exit 0"
  # When
  run kings schedule run job --scheduled
  # Then
  assert_success
  assert_equal "$(cat "$BATS_TEST_TMPDIR/n")" "2"
  run fake_calls osascript
  assert_equal "${#lines[@]}" 2
}

# --- run: --ai -------------------------------------------------------------------------------------------

@test "schedule run --ai calls claude with the prompt and model, auto-update off" {
  # Given
  install_claude_stub
  add_job digest --at 15:00 --ai "do the digest"
  # When
  run kings schedule run digest
  # Then
  assert_success
  assert_equal "$(cat "$BATS_TEST_TMPDIR/claude-calls")" "args=-p do the digest --model sonnet autoupdate=1 ceiling=0 token="
}

@test "schedule run --ai passes permission mode and extra args, split into words" {
  # Given
  fake_returns claude --stdout "claude output"
  add_job digest --at 15:00 --ai "go" --model opus --permission-mode plan --claude-args "--allowedTools Bash --verbose"
  # When
  run kings schedule run digest
  # Then
  assert_success
  fake_assert_called claude "-p go --model opus --permission-mode plan --allowedTools Bash --verbose"
  assert_file_contains "$(latest_log digest)" "claude output"
}

@test "schedule run --ai reads a prompt starting with @ from that file on every run" {
  # Given
  fake_install claude
  printf 'first version\n' > "$BATS_TEST_TMPDIR/prompt.md"
  add_job digest --at 15:00 --ai "@$BATS_TEST_TMPDIR/prompt.md"
  # When
  run kings schedule run digest
  printf 'second version\n' > "$BATS_TEST_TMPDIR/prompt.md"
  run kings schedule run digest
  # Then
  run fake_calls claude
  assert_line --index 0 "-p first version --model sonnet"
  assert_line --index 1 "-p second version --model sonnet"
}

@test "schedule run --ai with a prompt file that is missing fails without calling claude" {
  # Given
  fake_install claude
  add_job digest --at 15:00 --ai "@$BATS_TEST_TMPDIR/missing.md"
  # When
  run -1 kings schedule run digest
  # Then
  assert_equal "$(last_value digest STATUS)" "failed"
  fake_assert_not_called claude
}

@test "schedule run --ai retries an expired login once with the stored token, never printing it" {
  # Given a claude that fails to authenticate without the token, and a token in the keychain
  install_claude_stub needs-token
  fake_returns security --stdout "s3cr3t-token" --exit 0
  add_job digest --at 15:00 --ai "go"
  # When
  run kings schedule run digest
  # Then
  assert_success
  run cat "$BATS_TEST_TMPDIR/claude-calls"
  assert_line --index 0 --partial "token="
  refute_line --index 0 --partial "s3cr3t"
  assert_line --index 1 --partial "token=s3cr3t-token"
  assert_file_contains "$(latest_log digest)" "Login expired; retrying with CLAUDE_CODE_OAUTH_TOKEN"
  # the token never reaches the log
  run grep -c "s3cr3t" "$(latest_log digest)"
  assert_output "0"
}

@test "schedule run --ai with an expired login and no token fails after one call" {
  # Given
  install_claude_stub needs-token
  add_job digest --at 15:00 --ai "go"
  # When
  run -1 kings schedule run digest
  # Then
  run wc -l < "$BATS_TEST_TMPDIR/claude-calls"
  assert_output --partial "1"
  assert_equal "$(last_value digest STATUS)" "failed"
}

@test "schedule run --ai failing for another reason is not retried with the token" {
  # Given
  fake_returns claude --stdout "network down" --exit 1
  fake_returns security --stdout "tok" --exit 0
  add_job digest --at 15:00 --ai "go"
  # When
  run -1 kings schedule run digest
  # Then
  run fake_calls claude
  assert_equal "${#lines[@]}" 1
}

# --- run: usage limit ------------------------------------------------------------------------------------

@test "schedule run --ai ending on a limit with a time of day pauses, schedules the resume agent and does not retry" {
  require_bsd_date
  # Given
  fake_returns claude --stdout "You've hit your 5-hour limit · resets 3:50pm (America/Sao_Paulo)" --exit 1
  add_job digest --at 15:00 --on-start "echo REF-9" --on-finish "printf '%s|%s' \"\$KINGS_JOB_STATUS\" \"\$KINGS_JOB_RESUME_AT\" > '$BATS_TEST_TMPDIR/finish'" \
    --ai "go"
  # When
  run kings schedule run digest --scheduled
  # Then
  assert_success
  assert_output --regexp "paused on the usage limit; resumes at [0-9]{2}:[0-9]{2}"
  run fake_calls claude
  assert_equal "${#lines[@]}" 1
  assert_equal "$(last_value digest STATUS)" "paused"
  run sed -n 's/^REF=//p' "$SCHEDULE_DIR/digest.paused"
  assert_output "REF-9"
  run sed -n 's/^RESUME_AT=//p' "$SCHEDULE_DIR/digest.paused"
  assert_output --regexp '^[0-9]{2}:[0-9]{2}$'
  assert_file_contains "$(plist_of digest.resume)" "<key>Label</key><string>com.kings.schedule.digest.resume</string>"
  assert_file_contains "$(plist_of digest.resume)" "<string>resume</string>"
  assert_file_contains "$BATS_TEST_TMPDIR/finish" "^paused|[0-9][0-9]:[0-9][0-9]$"
  fake_assert_called osascript "- Kings schedule digest paused (usage limit). Resumes at $(sed -n 's/^RESUME_AT=//p' "$SCHEDULE_DIR/digest.paused")"
}

@test "schedule run --ai ending on a weekly limit pauses with no resume agent" {
  # Given a limit that names a date, not a time of day
  fake_returns claude --stdout "You've hit your weekly limit · resets Dec 3, 9am" --exit 1
  add_job digest --at 15:00 --ai "go"
  # When
  run kings schedule run digest
  # Then
  assert_success
  assert_output --partial "resume it with 'kings schedule resume digest'"
  assert_equal "$(last_value digest STATUS)" "paused"
  run sed -n 's/^RESUME_AT=//p' "$SCHEDULE_DIR/digest.paused"
  assert_output ""
  assert_file_not_exists "$(plist_of digest.resume)"
  fake_assert_called osascript "- Kings schedule digest paused (usage limit). kings schedule resume digest"
}

@test "schedule run of a paused job drops a trigger that came meanwhile" {
  # Given
  fake_returns claude --stdout "You've hit your weekly limit · resets Dec 3, 9am" --exit 1
  add_job digest --at 15:00 --ai "go"
  touch "$SCHEDULE_DIR/digest.again"
  # When
  run kings schedule run digest
  # Then
  assert_success
  assert_file_not_exists "$SCHEDULE_DIR/digest.again"
  run fake_calls claude
  assert_equal "${#lines[@]}" 1
}

@test "schedule run --ai that succeeded with the limit line in its log is ok, not paused" {
  # Given
  fake_returns claude --stdout "You've hit your 5-hour limit · resets 3:50pm"
  add_job digest --at 15:00 --ai "go"
  # When
  run kings schedule run digest
  # Then
  assert_success
  assert_equal "$(last_value digest STATUS)" "ok"
  assert_file_not_exists "$SCHEDULE_DIR/digest.paused"
}

@test "schedule run of a --script job with the limit line in its log is a failure, not a pause" {
  # Given
  add_job job --at 07:00 --script "echo \"You've hit your 5-hour limit · resets 3:50pm\"; exit 1"
  # When
  run -1 kings schedule run job
  # Then
  assert_equal "$(last_value job STATUS)" "failed"
  assert_file_not_exists "$SCHEDULE_DIR/job.paused"
}

@test "schedule run --scheduled of a --script job with the limit line in its log fails without a retry" {
  # Given
  add_job job --at 07:00 --script "printf x >> '$BATS_TEST_TMPDIR/count'; echo \"You've hit your 5-hour limit · resets 3:50pm\"; exit 1"
  # When
  run -1 kings schedule run job --scheduled
  # Then
  assert_equal "$(cat "$BATS_TEST_TMPDIR/count")" "x"
}

@test "schedule run --ai stops a run that hangs after printing the limit line, and pauses it" {
  # Given a claude that prints the limit line and then waits forever
  rm -f "$FAKE_BIN/claude"
  printf '#!/bin/bash\necho "You'"'"'ve hit your weekly limit · resets Dec 3, 9am"\nexec sleep 60\n' > "$FAKE_BIN/claude"
  chmod +x "$FAKE_BIN/claude"
  add_job digest --at 15:00 --ai "go" --timeout 50
  # When
  run kings schedule run digest
  # Then
  assert_success
  assert_equal "$(last_value digest STATUS)" "paused"
  # stopped by the watcher long before the claude's 60 s or the 50 s timeout
  [ "$(last_value digest SECONDS)" -lt 20 ]
}

@test "schedule run resumed ai job tells claude it continues a run and keeps the paused ref" {
  # Given a paused run waiting to resume
  fake_install claude
  add_job digest --at 15:00 --on-start "printf 'start:%s:%s' \"\$KINGS_JOB_STATUS\" \"\$KINGS_JOB_REF\" > '$BATS_TEST_TMPDIR/start'" --ai "the prompt"
  printf 'REF=REF-9\nAT=x\nRESUME_AT=\n' > "$SCHEDULE_DIR/digest.paused"
  touch "$SCHEDULE_DIR/digest.resume"
  # When
  run kings schedule run digest
  # Then
  assert_success
  run fake_calls claude
  assert_output --partial "KINGS_RESUME=1: this run resumes a run of this job that stopped midway"
  assert_output --partial "the prompt --model sonnet"
  assert_equal "$(cat "$BATS_TEST_TMPDIR/start")" "start:resuming:REF-9"
  assert_file_not_exists "$SCHEDULE_DIR/digest.paused"
  assert_file_not_exists "$SCHEDULE_DIR/digest.resume"
}

@test "schedule run resumed script job gets KINGS_RESUME=1, and the start hook's answer replaces the ref" {
  # Given
  add_job job --at 07:00 --on-start "echo REF-NEW" --script "printf '%s|%s' \"\$KINGS_RESUME\" \"\$KINGS_JOB_REF\" > '$BATS_TEST_TMPDIR/body'"
  printf 'REF=REF-OLD\nRESUME_AT=\n' > "$SCHEDULE_DIR/job.paused"
  touch "$SCHEDULE_DIR/job.resume"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_equal "$(cat "$BATS_TEST_TMPDIR/body")" "1|REF-NEW"
}

@test "schedule run of a paused job without the resume marker is a new run that drops the pause" {
  # Given
  add_job job --at 07:00 --script "printf '%s' \"\$KINGS_RESUME\" > '$BATS_TEST_TMPDIR/body'"
  printf 'REF=REF-OLD\nRESUME_AT=\n' > "$SCHEDULE_DIR/job.paused"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_equal "$(cat "$BATS_TEST_TMPDIR/body")" "0"
  assert_file_not_exists "$SCHEDULE_DIR/job.paused"
}

@test "schedule run removes the resume agent the paused run left" {
  # Given
  add_job job --at 07:00 --script "true"
  mkdir -p "$AGENTS_DIR"
  touch "$(plist_of job.resume)"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_file_not_exists "$(plist_of job.resume)"
}

# --- trigger and resume ----------------------------------------------------------------------------------

@test "schedule trigger on a disabled job warns and starts nothing" {
  # Given
  add_job job --on-demand --script "touch '$BATS_TEST_TMPDIR/ran'"
  kings schedule disable job > /dev/null 2>&1
  # When
  run kings schedule trigger job
  # Then
  assert_success
  assert_output --partial "'job' is disabled; not started"
  assert_file_not_exists "$SCHEDULE_DIR/job.last"
}

@test "schedule trigger on a running job leaves a marker for one more run" {
  # Given
  add_job job --on-demand --script "true"
  hold_lock job
  # When
  run kings schedule trigger job
  # Then
  assert_success
  assert_output --partial "'job' is running; it runs again when this run ends"
  assert_file_exists "$SCHEDULE_DIR/job.again"
  assert_file_not_exists "$SCHEDULE_DIR/job.last"
}

@test "schedule trigger under NO_LOAD starts a detached scheduled run" {
  # Given
  add_job job --on-demand --notify "echo banner" --script "touch '$BATS_TEST_TMPDIR/ran'"
  # When
  run kings schedule trigger job
  # Then
  assert_success
  assert_output --partial "Started 'job' (see 'kings schedule logs job')"
  wait_for_run job
  assert_file_exists "$BATS_TEST_TMPDIR/ran"
  fake_assert_called osascript "- job banner"
}

@test "schedule trigger through launchd kickstarts the loaded agent" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --on-demand --script "true"
  : > "$FAKE_LOG/launchctl.calls"
  # When
  run kings schedule trigger job
  # Then
  assert_success
  assert_output --partial "Started 'job'"
  fake_assert_called launchctl "print gui/$(id -u)/com.kings.schedule.job"
  fake_assert_called launchctl "kickstart gui/$(id -u)/com.kings.schedule.job"
}

@test "schedule trigger of an agent launchd does not know exits 1" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --on-demand --script "true"
  fake_returns launchctl --exit 1
  # When
  run -1 kings schedule trigger job
  # Then
  assert_output --partial "'job' is not loaded in launchd"
  run fake_calls launchctl
  refute_output --partial "kickstart"
}

@test "schedule trigger whose kickstart fails exits 1 without saying it started" {
  # Given an agent that is loaded but cannot be kicked
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --on-demand --script "true"
  rm -f "$FAKE_BIN/launchctl"
  printf '#!/bin/bash\n[ "$1" = kickstart ] && exit 1\nexit 0\n' > "$FAKE_BIN/launchctl"
  chmod +x "$FAKE_BIN/launchctl"
  # When
  run -1 kings schedule trigger job
  # Then
  refute_output --partial "Started"
}

@test "schedule resume without a paused run warns, drops its resume agent and starts nothing" {
  # Given
  add_job job --at 07:00 --script "touch '$BATS_TEST_TMPDIR/ran'"
  mkdir -p "$AGENTS_DIR"
  touch "$(plist_of job.resume)"
  # When
  run kings schedule resume job
  # Then
  assert_success
  assert_output --partial "'job' has no paused run to resume"
  assert_file_not_exists "$(plist_of job.resume)"
  assert_file_not_exists "$BATS_TEST_TMPDIR/ran"
}

@test "schedule resume while the job is running exits 1" {
  # Given
  add_job job --at 07:00 --script "true"
  printf 'REF=r\nRESUME_AT=\n' > "$SCHEDULE_DIR/job.paused"
  hold_lock job
  # When
  run -1 kings schedule resume job
  # Then
  assert_output --partial "'job' is running; resume it after this run ends"
  assert_file_not_exists "$SCHEDULE_DIR/job.resume"
}

@test "schedule resume under NO_LOAD starts a run that continues the paused one" {
  # Given
  add_job job --at 07:00 --script "printf '%s|%s' \"\$KINGS_RESUME\" \"\$KINGS_JOB_REF\" > '$BATS_TEST_TMPDIR/body'"
  printf 'REF=REF-7\nRESUME_AT=\n' > "$SCHEDULE_DIR/job.paused"
  # When
  run kings schedule resume job
  # Then
  assert_success
  assert_output --partial "Started 'job'"
  wait_for_run job
  assert_equal "$(cat "$BATS_TEST_TMPDIR/body")" "1|REF-7"
  assert_file_not_exists "$SCHEDULE_DIR/job.paused"
}

@test "schedule resume through launchd leaves the marker and kickstarts the agent" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --at 07:00 --script "true"
  printf 'REF=r\nRESUME_AT=\n' > "$SCHEDULE_DIR/job.paused"
  # When
  run kings schedule resume job
  # Then
  assert_success
  assert_file_exists "$SCHEDULE_DIR/job.resume"
  fake_assert_called launchctl "kickstart gui/$(id -u)/com.kings.schedule.job"
}

# --- logs ------------------------------------------------------------------------------------------------

@test "schedule logs of a job that never ran warns" {
  # Given
  add_job job --at 07:00 --script "true"
  # When
  run kings schedule logs job
  # Then
  assert_success
  assert_output --partial "'job' has not run yet"
}

@test "schedule logs prints the newest run log under its path" {
  # Given two runs
  add_job job --at 07:00 --script "true"
  mkdir -p "$SCHEDULE_DIR/logs/job"
  printf 'old run\n' > "$SCHEDULE_DIR/logs/job/run-1.log"
  printf 'new run\n' > "$SCHEDULE_DIR/logs/job/run-2.log"
  touch -t 202001010000 "$SCHEDULE_DIR/logs/job/run-1.log"
  # When
  run kings schedule logs job
  # Then
  assert_success
  assert_line --index 0 "# $SCHEDULE_DIR/logs/job/run-2.log"
  assert_line --index 1 "new run"
  refute_output --partial "old run"
}

@test "schedule logs --list prints the paths, newest first, and nothing for a job without runs" {
  # Given
  add_job job --at 07:00 --script "true"
  add_job idle --at 07:00 --script "true"
  mkdir -p "$SCHEDULE_DIR/logs/job"
  touch "$SCHEDULE_DIR/logs/job/run-1.log" "$SCHEDULE_DIR/logs/job/run-2.log"
  touch -t 202001010000 "$SCHEDULE_DIR/logs/job/run-1.log"
  # When
  run kings schedule logs job --list
  # Then
  assert_success
  assert_line --index 0 "$SCHEDULE_DIR/logs/job/run-2.log"
  assert_line --index 1 "$SCHEDULE_DIR/logs/job/run-1.log"
  # When
  run kings schedule logs idle --list
  # Then
  assert_success
  assert_output ""
}

# --- check -----------------------------------------------------------------------------------------------

@test "schedule check under NO_LOAD exits 1: the agent is not loaded" {
  # Given
  add_job job --at 07:00 --script "true"
  # When
  run -1 kings schedule check job
  # Then
  assert_output --partial "'job' is not loaded in launchd (disabled, or testing mode)"
}

@test "schedule check while the job is running exits 1" {
  # Given
  add_job job --at 07:00 --script "true"
  hold_lock job
  # When
  run -1 kings schedule check job
  # Then
  assert_output --partial "'job' is running; check it after this run ends"
  fake_assert_not_called launchctl
}

@test "schedule check of an agent launchd does not know exits 1 without kickstarting" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --at 07:00 --script "true"
  fake_returns launchctl --exit 1
  # When
  run -1 kings schedule check job
  # Then
  assert_output --partial "'job' is not loaded in launchd"
  run fake_calls launchctl
  refute_output --partial "kickstart"
}

@test "schedule check that exits 0 under launchd proves the access and leaves the marker" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --at 07:00 --script "true"
  fake_install sleep
  fake_returns launchctl --stdout "	last exit code = 0"
  # When
  run kings schedule check job
  # Then
  assert_success
  assert_output --partial "'job' ran under launchd"
  assert_file_exists "$SCHEDULE_DIR/.launchd-access-ok"
  fake_assert_called launchctl "kickstart gui/$(id -u)/com.kings.schedule.job"
}

@test "schedule check blocked by macOS exits 1 and removes the marker" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --at 07:00 --script "true"
  fake_install sleep
  touch "$SCHEDULE_DIR/.launchd-access-ok"
  fake_returns launchctl --stdout "	last exit code = 126"
  # When
  run -1 kings schedule check job
  # Then
  assert_output --partial "macOS blocked launchd from running the scripts"
  assert_file_not_exists "$SCHEDULE_DIR/.launchd-access-ok"
}

@test "schedule check that exits with another code exits 1 and names it" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --at 07:00 --script "true"
  fake_install sleep
  fake_returns launchctl --stdout "	last exit code = 2"
  # When
  run -1 kings schedule check job
  # Then
  assert_output --partial "'job' started under launchd but exited with 2"
  assert_file_not_exists "$SCHEDULE_DIR/.launchd-access-ok"
}

@test "schedule check of a job still running after the wait says so and succeeds" {
  # Given an agent that never reports an exit code
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --at 07:00 --script "true"
  fake_install sleep
  fake_returns launchctl --stdout "	state = running"
  # When
  run kings schedule check job
  # Then
  assert_success
  assert_output --partial "'job' started under launchd and is still running"
  run fake_calls sleep
  assert_equal "${#lines[@]}" 20
}

# --- enable, disable, remove -----------------------------------------------------------------------------

@test "schedule enable turns the job on, rewrites its agent and loads it" {
  # Given a disabled job whose agent file is gone
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --at 07:00 --script "true"
  kings schedule disable job > /dev/null 2>&1
  rm "$(plist_of job)"
  : > "$FAKE_LOG/launchctl.calls"
  # When
  run kings schedule enable job
  # Then
  assert_success
  assert_output --partial "Enabled 'job'"
  assert_equal "$(job_value job JOB_ENABLED)" "1"
  assert_file_exists "$(plist_of job)"
  fake_assert_called launchctl "bootstrap gui/$(id -u) $(plist_of job)"
}

@test "schedule enable of a managed job warns that the source decides" {
  # Given
  add_job job --at 07:00 --script "true"
  make_managed job
  # When
  run kings schedule enable job
  # Then
  assert_success
  assert_output --partial "'job' is managed by the source: change it there, or the next sync undoes this"
}

@test "schedule disable turns the job off and unloads its agent, keeping the files" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --at 07:00 --script "true"
  : > "$FAKE_LOG/launchctl.calls"
  # When
  run kings schedule disable job
  # Then
  assert_success
  assert_output --partial "Disabled 'job' (kings schedule enable job turns it back on)"
  assert_equal "$(job_value job JOB_ENABLED)" "0"
  assert_file_exists "$(plist_of job)"
  run fake_calls launchctl
  assert_output "bootout gui/$(id -u)/com.kings.schedule.job"
}

@test "schedule disable while the job is running exits 1 and changes nothing" {
  # Given
  add_job job --at 07:00 --script "true"
  hold_lock job
  # When
  run -1 kings schedule disable job
  # Then
  assert_output --partial "'job' is running; disable it after this run ends"
  assert_equal "$(job_value job JOB_ENABLED)" "1"
}

@test "schedule disable of a managed job warns that the source decides" {
  # Given
  add_job job --at 07:00 --script "true"
  make_managed job
  # When
  run kings schedule disable job
  # Then
  assert_success
  assert_output --partial "'job' is managed by the source"
}

@test "schedule remove deletes the job, its agents, records and logs, and only that job" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  add_job job --at 07:00 --script "true"
  add_job other --at 07:00 --script "true"
  kings schedule run job > /dev/null 2>&1
  touch "$SCHEDULE_DIR/job.again" "$SCHEDULE_DIR/job.paused" "$SCHEDULE_DIR/job.resume" "$(plist_of job.resume)"
  : > "$FAKE_LOG/launchctl.calls"
  # When
  run kings schedule remove job
  # Then
  assert_success
  assert_output --partial "Removed 'job'"
  local suffix
  for suffix in env last again paused resume; do assert_file_not_exists "$SCHEDULE_DIR/job.$suffix"; done
  assert_file_not_exists "$(plist_of job)"
  assert_file_not_exists "$(plist_of job.resume)"
  assert_dir_not_exists "$SCHEDULE_DIR/logs/job"
  assert_file_exists "$SCHEDULE_DIR/other.env"
  assert_file_exists "$(plist_of other)"
  fake_assert_called launchctl "bootout gui/$(id -u)/com.kings.schedule.job"
  fake_assert_called launchctl "bootout gui/$(id -u)/com.kings.schedule.job.resume"
}

@test "schedule remove while the job is running exits 1 and keeps everything" {
  # Given
  add_job job --at 07:00 --script "true"
  hold_lock job
  # When
  run -1 kings schedule remove job
  # Then
  assert_output --partial "'job' is running; remove it after this run ends"
  assert_file_exists "$SCHEDULE_DIR/job.env"
  assert_file_exists "$(plist_of job)"
}

# --- sync ------------------------------------------------------------------------------------------------

@test "schedule sync without KINGS_SCHEDULE_SOURCE exits 1" {
  # Given no source
  # When
  run -1 kings schedule sync
  # Then
  assert_output --partial "No KINGS_SCHEDULE_SOURCE in config.env"
}

@test "schedule sync with an unreachable source warns, exits 0 and keeps the local jobs" {
  # Given
  make_source
  add_job job --at 07:00 --script "true"
  make_managed job
  export SRC_EXIT=1
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_output --partial "Couldn't read the jobs from the source; the local jobs stay as they are"
  assert_file_exists "$SCHEDULE_DIR/job.env"
}

@test "schedule sync adds the source's jobs as managed, with an agent, and is then in sync" {
  # Given
  make_source
  src_job backup
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_line "add backup"
  assert_output --partial "1 change(s) applied"
  assert_equal "$(job_value backup JOB_MANAGED)" "1"
  assert_equal "$(job_value backup JOB_COMMAND)" "echo backup"
  assert_equal "$(job_value backup JOB_PATH)" "$PATH"
  assert_file_contains "$(plist_of backup)" "<key>Hour</key><integer>7</integer>"
  # When synced again
  run kings schedule sync
  # Then
  assert_success
  assert_output --partial "In sync: nothing to change"
}

@test "schedule sync --dry-run prints the changes and applies none" {
  # Given
  make_source
  src_job backup
  # When
  run kings schedule sync --dry-run
  # Then
  assert_success
  assert_line "add backup"
  assert_output --partial "1 change(s); nothing applied (--dry-run)"
  assert_file_not_exists "$SCHEDULE_DIR/backup.env"
  assert_file_not_exists "$(plist_of backup)"
}

@test "schedule sync updates a managed job whose settings changed and keeps its PATH" {
  # Given a managed job added under its own PATH
  make_source
  PATH="$BATS_TEST_TMPDIR/own:$PATH" add_job backup --at 07:00 --script "echo old"
  make_managed backup
  src_job backup "JOB_COMMAND='echo new'"
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_line "update backup"
  assert_equal "$(job_value backup JOB_COMMAND)" "echo new"
  assert_equal "$(job_value backup JOB_MANAGED)" "1"
  [[ "$(job_value backup JOB_PATH)" == "$BATS_TEST_TMPDIR/own:"* ]]
}

@test "schedule sync sees the same job in another spelling of its times as in sync" {
  # Given a job added with its times in the other order
  make_source
  add_job backup --at "14:00,07:00" --days "fri,mon" --script "echo backup"
  make_managed backup
  src_job backup "JOB_TIME='07:00,14:00'" JOB_DAYS=mon,fri
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_output --partial "In sync: nothing to change"
}

@test "schedule sync adopts an identical job added by hand without rewriting its agent" {
  # Given
  make_source
  add_job backup --at 07:00 --script "echo backup"
  rm "$(plist_of backup)"
  src_job backup
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_line "adopt backup"
  assert_equal "$(job_value backup JOB_MANAGED)" "1"
  assert_file_not_exists "$(plist_of backup)"
}

@test "schedule sync removes a managed job the source no longer has and keeps hand-made ones" {
  # Given
  make_source
  add_job gone --at 07:00 --script "true"
  make_managed gone
  add_job mine --at 07:00 --script "true"
  src_job kept
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_line "remove gone"
  assert_file_not_exists "$SCHEDULE_DIR/gone.env"
  assert_file_not_exists "$(plist_of gone)"
  assert_file_exists "$SCHEDULE_DIR/mine.env"
}

@test "schedule sync with an empty answer removes nothing while managed jobs exist" {
  # Given
  make_source
  add_job job --at 07:00 --script "true"
  make_managed job
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_output --partial "The source returned no jobs; nothing removed"
  assert_file_exists "$SCHEDULE_DIR/job.env"
}

@test "schedule sync with an empty answer and no managed jobs has nothing to change" {
  # Given
  make_source
  add_job mine --at 07:00 --script "true"
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_output --partial "In sync: nothing to change"
  assert_file_exists "$SCHEDULE_DIR/mine.env"
}

@test "schedule sync skips a job with an invalid name, time or day, and one whose workdir is missing" {
  # Given
  make_source
  src_job Bad_Name
  src_job badtime JOB_TIME=99:99
  src_job badday JOB_DAYS=funday
  src_job nodir "JOB_WORKDIR=$BATS_TEST_TMPDIR/missing"
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_output --partial "Skipped 'Bad_Name': invalid job name"
  assert_output --partial "Skipped 'badtime': invalid time or days"
  assert_output --partial "Skipped 'badday': invalid time or days"
  assert_output --partial "Skipped 'nodir': workdir does not exist ($BATS_TEST_TMPDIR/missing)"
  assert_dir_not_exists "$SCHEDULE_DIR"
}

@test "schedule sync leaves a running job for the next sync" {
  # Given
  make_source
  add_job backup --at 07:00 --script "echo old"
  make_managed backup
  hold_lock backup
  src_job backup "JOB_COMMAND='echo new'"
  # When
  run kings schedule sync
  # Then
  assert_success
  assert_output --partial "'backup' is running; left for the next sync"
  assert_equal "$(job_value backup JOB_COMMAND)" "echo old"
}

@test "schedule sync loads the agent of an enabled job and unloads a disabled one" {
  # Given
  unset KINGS_SCHEDULE_NO_LOAD
  make_source
  src_job on
  src_job off JOB_ENABLED=0
  # When
  run kings schedule sync
  # Then
  assert_success
  fake_assert_called launchctl "bootstrap gui/$(id -u) $(plist_of on)"
  run fake_calls launchctl
  refute_output --partial "bootstrap gui/$(id -u) $(plist_of off)"
  assert_output --partial "bootout gui/$(id -u)/com.kings.schedule.off"
  assert_equal "$(job_value off JOB_ENABLED)" "0"
}

# --- export ----------------------------------------------------------------------------------------------

@test "schedule export without jobs prints nothing" {
  # Given no job
  # When
  run kings schedule export
  # Then
  assert_success
  assert_output ""
}

@test "schedule export prints one add line per job with every option it has" {
  # Given
  add_job daily --at 07:00 --days mon,fri --script "echo hi" --timeout 30 --notify "echo n" --on-start "echo s" --on-finish "echo f" --no-retry
  add_job poll --every 10 --ai "do it" --model opus --permission-mode plan --claude-args "--verbose"
  add_job chain --on-demand --script "true"
  # When
  run kings schedule export
  # Then
  assert_success
  assert_line --regexp "^kings schedule add daily --at 07:00 --days mon\\\\?,fri --script echo\\\\ hi --workdir .* --timeout 30 --notify echo\\\\ n --on-start echo\\\\ s --on-finish echo\\\\ f --no-retry --replace$"
  assert_line --regexp "^kings schedule add poll --every 10 --ai do\\\\ it --model opus --permission-mode plan --claude-args --verbose --workdir .* --timeout 3600 --replace$"
  assert_line --regexp "^kings schedule add chain --on-demand --script true --workdir .* --timeout 0 --replace$"
}

@test "schedule export adds a disable line for a disabled job" {
  # Given
  add_job job --at 07:00 --script "true"
  kings schedule disable job > /dev/null 2>&1
  # When
  run kings schedule export
  # Then
  assert_success
  assert_line "kings schedule disable job"
}

@test "schedule export replays into the same jobs" {
  # Given jobs with awkward text
  add_job a --at "07:00,14:00" --days weekdays --script "echo \"it's \$HOME\"; printf '%s' 'a b'" --notify "echo 'n o'" --no-retry
  add_job b --every 5 --ai "multi word prompt" --claude-args "--allowedTools Bash"
  kings schedule disable b > /dev/null 2>&1
  local exported line
  exported="$(kings schedule export)"
  kings schedule remove a > /dev/null 2>&1
  kings schedule remove b > /dev/null 2>&1
  # When the exported lines are run
  while IFS= read -r line; do eval "$line" > /dev/null 2>&1; done <<< "$exported"
  # Then
  assert_equal "$(kings schedule export)" "$exported"
}
