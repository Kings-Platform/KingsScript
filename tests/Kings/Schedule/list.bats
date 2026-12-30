# Scripts/Kings/Schedule/schedule.sh: list.

load ../../helpers/common
load helpers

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
