# Scripts/Design/OpenDesign/open-design.sh: `kings open-design stop`.
# Scenario map: see usage.bats. The processes are real (idle `sleep`s started by the helpers), so
# what is proven is that they are gone, not that a fake `kill` was called.

load ../../helpers/common
load helpers

@test "stop with nothing running says so and removes a stale pid file" {
  # Given a pid file left by a launcher that died
  mkdir -p "$KINGS_HOME"
  dead_pid > "$OD_PID_FILE"
  # When
  run kings open-design stop
  # Then
  assert_success
  assert_output --partial "OpenDesign is not running"
  assert_file_not_exists "$OD_PID_FILE"
  fake_assert_not_called pgrep
}

@test "stop kills the daemon listening on the port" {
  # Given
  daemon_up
  # When
  run kings open-design stop
  # Then
  assert_success
  assert_output --partial "OpenDesign stopped"
  run ! pid_alive "$LISTENER_PID"
  fake_assert_called lsof "-ti tcp:7456 -sTCP:LISTEN"
}

@test "stop with KINGS_OD_PORT looks at that port" {
  # Given
  export KINGS_OD_PORT=9123
  daemon_up
  # When
  run kings open-design stop
  # Then
  assert_success
  fake_assert_called lsof "-ti tcp:9123 -sTCP:LISTEN"
}

@test "stop kills the launcher tree first, then the daemon, and removes the pid file" {
  # Given a web launcher with a child, and a daemon with a child
  launcher_up
  spawn_process
  launcher_child="$SPAWNED_PID"
  children_of "$LAUNCHER_PID" "$launcher_child"
  daemon_up
  spawn_process
  daemon_child="$SPAWNED_PID"
  children_of "$LISTENER_PID" "$daemon_child"
  # When
  run kings open-design stop
  # Then
  assert_success
  assert_output --partial "OpenDesign stopped"
  for pid in "$LAUNCHER_PID" "$launcher_child" "$LISTENER_PID" "$daemon_child"; do
    run ! pid_alive "$pid"
  done
  assert_file_not_exists "$OD_PID_FILE"
  # the launcher's children were looked up before the daemon's
  [ "$(grep -nxF -- "-P $LAUNCHER_PID" "$FAKE_LOG/pgrep.calls" | head -1 | cut -d: -f1)" -lt \
    "$(grep -nxF -- "-P $LISTENER_PID" "$FAKE_LOG/pgrep.calls" | head -1 | cut -d: -f1)" ]
}

@test "stop with only a launcher alive (daemon on a free port) stops the launcher" {
  # Given
  launcher_up
  # When
  run kings open-design stop
  # Then
  assert_success
  assert_output --partial "OpenDesign stopped"
  run ! pid_alive "$LAUNCHER_PID"
  assert_file_not_exists "$OD_PID_FILE"
}

@test "stop exits 1 when the port is still busy after the polls" {
  # Given a daemon that ignores SIGTERM
  daemon_up 1.2.3 ignore-term
  # When
  run --separate-stderr kings open-design stop
  # Then
  assert_failure 1
  [[ "$stderr" == *"Port 7456 is still in use (pid $LISTENER_PID)"* ]]
  assert_equal "$(wc -l < "$FAKE_LOG/sleep.calls" | tr -d ' ')" "20"
  pid_alive "$LISTENER_PID"
}
