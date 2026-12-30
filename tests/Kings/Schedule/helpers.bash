#!/bin/bash
# Shared by the schedule tests (Scripts/Kings/Schedule/schedule.sh): launchctl, plutil, osascript, claude,
# security and sleep (in `check`) are fakes; KINGS_SCHEDULE_NO_LOAD=1 is the default, so only the tests
# that prove the launchctl calls turn it off. The agents folder lives under the temp HOME.
# Each .bats loads ../../helpers/common first, then this file.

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
  for _ in $(seq 1 100); do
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

