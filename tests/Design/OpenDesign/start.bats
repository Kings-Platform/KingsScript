# Scripts/Design/OpenDesign/open-design.sh: `kings open-design start [--web]`.
# Scenario map: see usage.bats. Covered here: already running (daemon / web launcher), a fresh
# start (command, cwd, pid file, log, health polling), the daemon never answering, --web, the
# URL never appearing, the log folder on a fresh install.

load ../../helpers/common
load helpers

@test "start with the daemon already answering reports version and pid and starts nothing" {
  # Given
  daemon_up 4.5.6
  # When
  run kings open-design start
  # Then
  assert_success
  assert_output --partial "OpenDesign is already running (v4.5.6, pid $LISTENER_PID)"
  fake_assert_not_called node
  fake_assert_not_called pnpm
  assert_file_not_exists "$OD_PID_FILE"
}

@test "start with a live web launcher in the pid file starts nothing" {
  # Given the daemon is not on the port but the launcher is alive
  launcher_up
  # When
  run kings open-design start --web
  # Then
  assert_success
  assert_output --partial "OpenDesign web UI is already running (pid $LAUNCHER_PID)"
  fake_assert_not_called node
  fake_assert_not_called pnpm
}

@test "start launches od.mjs --no-open from the checkout, records the pid and waits for health" {
  # Given a daemon that answers only after it was launched
  daemon_starts_later
  # When
  run kings open-design start
  # Then
  assert_success
  assert_output --partial "OpenDesign started (v1.2.3) at http://127.0.0.1:7456, logs in $OD_LOG"
  fake_assert_called node "apps/daemon/bin/od.mjs --no-open"
  assert_equal "$(head -1 "$FAKE_LOG/node.pwd")" "$(cd "$KINGS_OD_DIR" && pwd)"
  fake_assert_not_called pnpm
  [[ "$(cat "$OD_PID_FILE")" =~ ^[0-9]+$ ]]
  assert_file_exists "$OD_LOG"
}

@test "start gives up with exit 1 when the daemon never answers within 60 polls" {
  # Given a daemon that never comes up
  : > "$OD_STATE/health.when-started"
  # When
  run --separate-stderr kings open-design start
  # Then
  assert_failure 1
  [[ "$stderr" == *"Daemon did not answer within 60s; see $OD_LOG"* ]]
  assert_equal "$(wc -l < "$FAKE_LOG/sleep.calls" | tr -d ' ')" "60"
}

@test "start --web launches pnpm tools-dev run web and prints the URL from the log" {
  # Given the launcher announced its URL in the log
  mkdir -p "$(dirname "$OD_LOG")"
  printf 'booting\nWeb:  http://127.0.0.1:5199\n' > "$OD_LOG"
  # When
  run kings open-design start --web
  # Then
  assert_success
  assert_output --partial "OpenDesign web UI started at http://127.0.0.1:5199, logs in $OD_LOG"
  wait_for_call pnpm
  fake_assert_called pnpm "tools-dev run web"
  fake_assert_not_called node
  assert_equal "$(head -1 "$FAKE_LOG/pnpm.pwd")" "$(cd "$KINGS_OD_DIR" && pwd)"
  [[ "$(cat "$OD_PID_FILE")" =~ ^[0-9]+$ ]]
}

@test "start --web uses the last URL when the launcher was restarted" {
  # Given two announcements in the log
  mkdir -p "$(dirname "$OD_LOG")"
  printf 'Web: http://127.0.0.1:5001\nWeb: http://127.0.0.1:5002\n' > "$OD_LOG"
  # When
  run kings open-design start --web
  # Then
  assert_success
  assert_output --partial "started at http://127.0.0.1:5002"
}

@test "start --web without a URL in the log exits 1 after 60 polls" {
  # Given a launcher that never prints its URL
  # When
  run --separate-stderr kings open-design start --web
  # Then
  assert_failure 1
  [[ "$stderr" == *"Web UI did not come up within 60s; see $OD_LOG"* ]]
  assert_equal "$(wc -l < "$FAKE_LOG/sleep.calls" | tr -d ' ')" "60"
}

@test "start with an unknown flag starts the plain daemon" {
  # Given
  daemon_starts_later
  # When
  run kings open-design start --nope
  # Then
  assert_success
  fake_assert_called node "apps/daemon/bin/od.mjs --no-open"
  fake_assert_not_called pnpm
}

@test "start creates the log folder on a fresh install" {
  # Given no logs folder yet
  daemon_starts_later
  rm -rf "$KINGS_HOME/logs"
  # When
  run kings open-design start
  # Then
  assert_success
  assert_dir_exists "$KINGS_HOME/logs"
}
