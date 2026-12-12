# Scripts/Kings/Schedule/schedule.sh: validation and output of add.

load ../../helpers/common
load helpers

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
