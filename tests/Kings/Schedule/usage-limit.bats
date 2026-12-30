# Scripts/Kings/Schedule/schedule.sh: pause and resume around the usage limit.

load ../../helpers/common
load helpers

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
