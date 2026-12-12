# Scripts/Design/OpenDesign/open-design.sh: `kings open-design update`.
# Scenario map: see usage.bats. Covered here: the order of the steps (fetch, pull --ff-only, install,
# daemon build), the version line, the restart only when the daemon was running, and every step
# failing. The daemon's processes are real idle sleeps, so "stopped" means gone.

load ../../helpers/common
load helpers

# git pull brings a new version in package.json, as a real pull would.
pull_brings_version() {
  hook_on git.pull "printf '{\"version\":\"$1\"}\n' > '$KINGS_OD_DIR/package.json'"
}

@test "update with the daemon not running runs fetch, pull, install and build in order and prints the versions" {
  # Given
  pull_brings_version 1.1.0
  # When
  run kings open-design update
  # Then
  assert_success
  assert_output --partial "Updated: v1.0.0 -> v1.1.0"
  assert_equal "$(fake_calls git)" "fetch --quiet origin
pull --ff-only"
  assert_equal "$(fake_calls pnpm)" "install --frozen-lockfile
--filter @open-design/daemon build"
  assert_equal "$(head -1 "$FAKE_LOG/git.pwd")" "$(cd "$KINGS_OD_DIR" && pwd)"
  fake_assert_not_called node
  assert_file_contains "$(today_log)" '$ pnpm install --frozen-lockfile'
}

@test "update with the daemon running stops it, updates and starts it again" {
  # Given a daemon that answers again once node starts
  daemon_up
  old_pid="$LISTENER_PID"
  pull_brings_version 1.1.0
  touch "$OD_STATE/health.when-started"
  # When
  run kings open-design update
  # Then
  assert_success
  assert_output --partial "OpenDesign stopped"
  assert_output --partial "Updated: v1.0.0 -> v1.1.0"
  assert_output --partial "OpenDesign started (v1.2.3)"
  run ! pid_alive "$old_pid"
  fake_assert_called node "apps/daemon/bin/od.mjs --no-open"
  fake_assert_called git "pull --ff-only"
}

@test "update exits 1 and builds nothing when git fetch fails" {
  # Given
  fail_on git fetch
  # When
  run --separate-stderr kings open-design update
  # Then
  assert_failure 1
  [[ "$stderr" == *"git fetch failed"* ]]
  fake_assert_not_called pnpm
}

@test "update exits 1 and builds nothing when the pull is not a fast-forward" {
  # Given
  fail_on git pull
  # When
  run --separate-stderr kings open-design update
  # Then
  assert_failure 1
  [[ "$stderr" == *"git pull --ff-only failed"* ]]
  fake_assert_not_called pnpm
}

@test "update exits 1 and skips the build when pnpm install fails" {
  # Given
  fail_on pnpm install
  # When
  run --separate-stderr kings open-design update
  # Then
  assert_failure 1
  [[ "$stderr" == *"pnpm install failed; see the log"* ]]
  assert_equal "$(fake_calls pnpm)" "install --frozen-lockfile"
}

@test "update exits 1 without the version line when the daemon build fails" {
  # Given
  fail_on pnpm build
  # When
  run --separate-stderr kings open-design update
  # Then
  assert_failure 1
  [[ "$stderr" == *"Daemon build failed; see the log"* ]]
  [[ "$stderr" != *"Updated:"* ]]
  fake_assert_not_called node
}

@test "update exits 1 before pulling when the running daemon cannot be stopped" {
  # Given a daemon that ignores SIGTERM
  daemon_up 1.2.3 ignore-term
  # When
  run --separate-stderr kings open-design update
  # Then
  assert_failure 1
  [[ "$stderr" == *"Port 7456 is still in use"* ]]
  fake_assert_not_called git
  fake_assert_not_called pnpm
}
