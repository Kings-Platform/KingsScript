# Scripts/Kings/Schedule/schedule.sh: logs and check.

load ../../helpers/common
load helpers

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
