# Scripts/Kings/Schedule/schedule.sh: a run that stays open after writing its report.

load ../../helpers/common
load helpers

# A claude that writes the run's report (unless told "no-report") and then never ends by itself.
hanging_claude() {
  rm -f "$FAKE_BIN/claude"
  {
    printf '#!/bin/bash\n'
    [ "$1" = no-report ] || printf 'mkdir -p "$KINGS_HOME/reports"; echo "{}" > "$KINGS_HOME/reports/$KINGS_JOB_REF.json"\n'
    printf 'exec sleep 60\n'
  } > "$FAKE_BIN/claude"
  chmod +x "$FAKE_BIN/claude"
}

@test "schedule run --ai stops a run that stays open after its report, as ok, and runs the finish hook" {
  # Given
  export KINGS_SCHEDULE_REPORT_GRACE=1
  hanging_claude
  add_job digest --at 15:00 --on-start "echo REF-9" --on-finish "printf '%s' \"\$KINGS_JOB_STATUS\" > '$BATS_TEST_TMPDIR/finish'" \
    --ai "go" --timeout 50
  # When
  run kings schedule run digest
  # Then
  assert_success
  assert_equal "$(last_value digest STATUS)" "ok"
  assert_equal "$(cat "$BATS_TEST_TMPDIR/finish")" "ok"
  assert_file_contains "$(latest_log digest)" "the report was written but something still ran"
  [ "$(last_value digest SECONDS)" -lt 20 ]
}

@test "schedule run --ai with no report still ends on the timeout" {
  # Given
  export KINGS_SCHEDULE_REPORT_GRACE=0
  hanging_claude no-report
  add_job digest --at 15:00 --on-start "echo REF-9" --ai "go" --timeout 4
  # When
  run -124 kings schedule run digest
  # Then
  assert_equal "$(last_value digest STATUS)" "failed"
}

@test "schedule run --ai ignores a report from before the run" {
  # Given a resumed run's page that already has the report of its first part
  export KINGS_SCHEDULE_REPORT_GRACE=0
  mkdir -p "$KINGS_HOME/reports"
  echo "{}" > "$KINGS_HOME/reports/REF-9.json"
  touch -t 202601010000 "$KINGS_HOME/reports/REF-9.json"
  hanging_claude no-report
  add_job digest --at 15:00 --on-start "echo REF-9" --ai "go" --timeout 4
  # When
  run -124 kings schedule run digest
  # Then
  assert_equal "$(last_value digest STATUS)" "failed"
}
