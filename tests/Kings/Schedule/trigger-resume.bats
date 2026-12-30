# Scripts/Kings/Schedule/schedule.sh: trigger and resume.

load ../../helpers/common
load helpers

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

@test "schedule caught-up drops the trigger left while the job runs, and a later one counts again" {
  # Given
  add_job job --on-demand --script "true"
  hold_lock job
  kings schedule trigger job > /dev/null 2>&1
  # When
  run kings schedule caught-up job
  # Then
  assert_success
  assert_output --partial "no longer runs again"
  assert_file_not_exists "$SCHEDULE_DIR/job.again"
  # When something triggers it after that
  kings schedule trigger job > /dev/null 2>&1
  # Then
  assert_file_exists "$SCHEDULE_DIR/job.again"
}

@test "schedule caught-up keeps a paused run and says when no trigger waits" {
  # Given
  add_job job --on-demand --script "true"
  touch "$SCHEDULE_DIR/job.paused" "$SCHEDULE_DIR/job.resume"
  # When
  run kings schedule caught-up job
  # Then
  assert_success
  assert_output --partial "'job' has no trigger waiting"
  assert_file_exists "$SCHEDULE_DIR/job.paused"
  assert_file_exists "$SCHEDULE_DIR/job.resume"
}

@test "schedule caught-up of an unknown job exits 1" {
  run -1 kings schedule caught-up nothing
  assert_output --partial "No job named 'nothing'"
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
