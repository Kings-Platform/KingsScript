# Scripts/Kings/Schedule/schedule.sh: enable, disable and remove.

load ../../helpers/common
load helpers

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
