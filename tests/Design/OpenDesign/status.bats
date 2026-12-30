# Scripts/Design/OpenDesign/open-design.sh: `kings open-design status`.
# Scenario map: see usage.bats. Covered here: the Daemon line (running / web UI / not running) and
# the Origin line (up to date / behind / could not compare), plus the Repo line.

load ../../helpers/common
load helpers

setup_git_answers() {
  tool_prints git --short "abc1234"
  tool_prints git --abbrev-ref "main"
  tool_prints git rev-list "0"
}

@test "status with the daemon running shows version, pid and url, the repo and an up to date origin" {
  # Given
  daemon_up 1.2.3
  setup_git_answers
  # When
  run --separate-stderr kings open-design status
  # Then
  assert_success
  assert_line --index 0 "Daemon:  running (v1.2.3, pid $LISTENER_PID, http://127.0.0.1:7456)"
  assert_line --index 1 "Repo:    $KINGS_OD_DIR @ abc1234 (main)"
  assert_line --index 2 "Origin:  up to date"
  fake_assert_called git "-C $KINGS_OD_DIR fetch --quiet origin"
  fake_assert_called git "-C $KINGS_OD_DIR rev-list --count HEAD..@{upstream}"
}

@test "status with nothing running says the daemon is not running" {
  # Given
  setup_git_answers
  # When
  run kings open-design status
  # Then
  assert_success
  assert_line --index 0 "Daemon:  not running"
}

@test "status with only the web launcher alive says the daemon is on a free port" {
  # Given
  launcher_up
  setup_git_answers
  # When
  run kings open-design status
  # Then
  assert_success
  assert_line --index 0 "Daemon:  web UI running (pid $LAUNCHER_PID), daemon on a free port, not 7456"
}

@test "status ignores a pid file whose process is gone" {
  # Given
  mkdir -p "$KINGS_HOME"
  dead_pid > "$OD_PID_FILE"
  setup_git_answers
  # When
  run kings open-design status
  # Then
  assert_success
  assert_line --index 0 "Daemon:  not running"
}

@test "status counts the commits the checkout is behind" {
  # Given
  setup_git_answers
  tool_prints git rev-list "3"
  # When
  run kings open-design status
  # Then
  assert_success
  assert_line --index 2 "Origin:  3 commit(s) behind"
}

@test "status says it could not compare when the fetch fails" {
  # Given
  setup_git_answers
  fail_on git fetch
  # When
  run kings open-design status
  # Then
  assert_success
  assert_line --index 2 "Origin:  could not compare (fetch failed or no upstream)"
  fake_assert_not_called pnpm
}

@test "status says it could not compare when the branch has no upstream" {
  # Given rev-list fails and prints nothing
  setup_git_answers
  rm "$OD_STATE/out/git.rev-list"
  fail_on git rev-list
  # When
  run kings open-design status
  # Then
  assert_success
  assert_line --index 2 "Origin:  could not compare (fetch failed or no upstream)"
}

@test "status on a custom port shows that port" {
  # Given
  export KINGS_OD_PORT=9123
  daemon_up
  setup_git_answers
  # When
  run kings open-design status
  # Then
  assert_success
  assert_line --index 0 "Daemon:  running (v1.2.3, pid $LISTENER_PID, http://127.0.0.1:9123)"
}

@test "status treats a health answer without a version as not running" {
  # Given an answer that is not the daemon's
  route GET /api/health '{"ok":true}'
  setup_git_answers
  # When
  run kings open-design status
  # Then
  assert_success
  assert_line --index 0 "Daemon:  not running"
}
