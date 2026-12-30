# Scripts/Kings/Hooks/hooks.sh: `status`, `on`, `off`, the default action and bad usage.
#
# Scenario map of the whole command (run.bats covers `hooks run`):
#
#   status       default action is status; layer hooks on (no cache entry) / off (hooks=off);
#                core.hooksPath equals $KINGS_HOME/git-hooks / differs / unset; asks git for
#                the global setting only
#   on / off     off writes hooks=off, on removes it (also when it was never off); other cache
#                entries survive both; messages
#   usage        unknown action -> exit 1, usage on stderr, nothing on stdout
#   run          see run.bats

load ../../helpers/common
load helpers

@test "hooks without an action shows the status" {
  # Given git pointing at the KingsScript hooks
  fake_returns git --stdout "$KINGS_HOME/git-hooks"
  # When
  run kings hooks
  # Then
  assert_success
  assert_output "$(printf 'Layer hooks: on\ncore.hooksPath: %s' "$KINGS_HOME/git-hooks")"
  fake_assert_called git "config --global core.hooksPath"
}

@test "hooks status shows off after hooks off" {
  # Given
  fake_returns git --stdout "$KINGS_HOME/git-hooks"
  kings hooks off 2> /dev/null
  # When
  run kings hooks status
  # Then
  assert_line --index 0 "Layer hooks: off"
}

@test "hooks status warns when core.hooksPath points elsewhere" {
  # Given
  fake_returns git --stdout "/somewhere/else"
  # When
  run kings hooks status
  # Then
  assert_success
  assert_line --index 1 "core.hooksPath: /somewhere/else (expected $KINGS_HOME/git-hooks; run install/install.sh)"
}

@test "hooks status warns when core.hooksPath is unset" {
  # Given git answers nothing
  fake_returns git --exit 1
  # When
  run kings hooks status
  # Then
  assert_success
  assert_line --index 1 "core.hooksPath: unset (expected $KINGS_HOME/git-hooks; run install/install.sh)"
}

@test "hooks off records hooks=off and keeps the other cache entries" {
  # Given
  mkdir -p "$KINGS_HOME"
  printf 'other=1\n' > "$KINGS_HOME/cache.txt"
  # When
  run kings hooks off
  # Then
  assert_success
  assert_output --partial "Layer hooks: off"
  [ "$(cat "$KINGS_HOME/cache.txt")" = "$(printf 'other=1\nhooks=off')" ]
}

@test "hooks on removes the off entry and keeps the other cache entries" {
  # Given hooks off and another entry
  mkdir -p "$KINGS_HOME"
  printf 'other=1\nhooks=off\n' > "$KINGS_HOME/cache.txt"
  # When
  run kings hooks on
  # Then
  assert_success
  assert_output --partial "Layer hooks: on"
  [ "$(cat "$KINGS_HOME/cache.txt")" = "other=1" ]
}

@test "hooks on without a prior off succeeds and creates nothing" {
  # Given no cache file
  # When
  run kings hooks on
  # Then
  assert_success
  assert_output --partial "Layer hooks: on"
  [ ! -e "$KINGS_HOME/cache.txt" ]
}

@test "hooks off twice leaves a single entry" {
  # Given
  kings hooks off 2> /dev/null
  # When
  run kings hooks off
  # Then
  assert_success
  [ "$(grep -c '^hooks=' "$KINGS_HOME/cache.txt")" -eq 1 ]
}

@test "hooks unknown action exits 1 with usage on stderr" {
  # Given
  fake_install git
  # When
  run -1 --separate-stderr kings hooks frobnicate
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings hooks on|off|status|run <hook> [args...]"* ]]
  fake_assert_not_called git
}
