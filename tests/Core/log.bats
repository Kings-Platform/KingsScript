# Scripts/Core/log.sh: one log file per day, every line with the command and the PID.

load ../helpers/common

setup() {
  common_setup
  . "$SCRIPTS_DIR/Core/log.sh"
}

@test "log on a fresh install creates the folder and the day's file" {
  # Given no logs folder
  assert_dir_not_exists "$KINGS_HOME/logs"
  # When
  log "hello"
  # Then
  assert_file_exists "$(today_log)"
  assert_file_contains "$(today_log)" " hello$"
}

@test "log prefix carries KINGS_CMD and the PID" {
  # Given
  export KINGS_CMD=foo
  # When
  log "x"
  # Then
  assert_file_contains "$(today_log)" "\[foo #$$\] x$"
}

@test "log prefix falls back to kings without KINGS_CMD" {
  # Given KINGS_CMD unset
  # When
  log "x"
  # Then
  assert_file_contains "$(today_log)" "\[kings #$$\] x$"
}

@test "log_run sends the command output to the log only and returns 0" {
  # Given
  # When
  run --separate-stderr log_run printf 'a\nb\n'
  # Then
  assert_success
  assert_output ""
  assert_equal "$stderr" ""
  assert_file_contains "$(today_log)" "\] \$ printf a"
  assert_file_contains "$(today_log)" "\]   a$"
  assert_file_contains "$(today_log)" "\]   b$"
}

@test "log_run returns the command's exit code" {
  # Given / When
  run log_run sh -c 'exit 3'
  # Then
  assert_failure 3
}
