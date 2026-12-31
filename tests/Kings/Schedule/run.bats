# Scripts/Kings/Schedule/schedule.sh: run of --script jobs: retries, timeout, locks, hooks, notify, rerun marker, source.

load ../../helpers/common
load helpers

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

@test "schedule run doesn't go again when the job caught up with the trigger" {
  # Given a job that is triggered while running and looks at its input after that
  add_job job --at 07:00 --script "echo x >> '$BATS_TEST_TMPDIR/n'; touch '$SCHEDULE_DIR/job.again'; '$SCRIPTS_DIR/main.sh' schedule caught-up job"
  # When
  run kings schedule run job
  # Then
  assert_success
  assert_equal "$(wc -l < "$BATS_TEST_TMPDIR/n" | tr -d ' ')" "1"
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
