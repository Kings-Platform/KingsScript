# Scripts/Kings/Schedule/schedule.sh: sync with the source.

load ../../helpers/common
load helpers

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
