# Scripts/AI/Session/registry.sh: the record of the sessions `kings ai-session` started.
#
# Scenario map:
#   tmux_name_of     spaces, dots and colons become dashes
#   registry_set     appends a line; same title replaces it (no duplicate); creates KINGS_HOME;
#                    with a source: calls `set`; source failure warns and keeps the local line
#   registry_forget  removes only that line; calls the source
#   registry_result  no-op without a source; calls the source; a failing source never fails
#   registry_list    no file: empty; source answers: local file rewritten from it (name derived,
#                    empty id kept, empty title skipped); source fails: warns, prints local copy

load ../../helpers/common
load helpers

setup() {
  session_setup
  . "$SCRIPTS_DIR/Core/print.sh"
  . "$SCRIPTS_DIR/AI/Session/registry.sh"
}

@test "tmux_name_of turns spaces, dots and colons into dashes" {
  # Given a title with all three
  # When
  run tmux_name_of "My app: v1.2 beta"
  # Then
  assert_success
  assert_output "My-app--v1-2-beta"
}

@test "registry_set appends a tab-separated line and creates KINGS_HOME" {
  # Given no KINGS_HOME yet
  rm -rf "$KINGS_HOME"
  # When
  run registry_set "My app" "/work/app" "id-1"
  # Then
  assert_success
  assert_equal "$(cat "$(registry_file)")" "$(printf 'My-app\tMy app\t/work/app\tid-1')"
}

@test "registry_set with the same title replaces the old line without duplicating" {
  # Given a recorded session and another one
  seed_registry "My-app\tMy app\t/old\told-id" "other\tother\t/o\toid"
  # When the same title is set again (spelled the same, so the same tmux name)
  run registry_set "My app" "/new" "new-id"
  # Then
  assert_success
  [ "$(grep -c '^My-app' "$(registry_file)")" = "1" ]
  grep -qF "$(printf 'My-app\tMy app\t/new\tnew-id')" "$(registry_file)"
  grep -q '^other' "$(registry_file)"
  run grep -c "old-id" "$(registry_file)"
  assert_output "0"
}

@test "registry_set with a source calls it with set title folder id" {
  # Given a source that works
  use_source
  # When
  run registry_set "My app" "/work/app" "id-1"
  # Then
  assert_success
  fake_assert_called session-source "set My app /work/app id-1"
}

@test "registry_set when the source fails warns and still writes the local line" {
  # Given a source that fails
  use_source
  fake_returns session-source --exit 1
  # When
  run --separate-stderr registry_set "My app" "/work/app" "id-1"
  # Then
  assert_success
  [[ "$stderr" == *"recorded locally only"* ]]
  grep -qF "$(printf 'My-app\tMy app\t/work/app\tid-1')" "$(registry_file)"
}

@test "registry_set without a source calls nothing" {
  # Given no source
  # When
  run registry_set "a" "/d" "i"
  # Then
  assert_success
  fake_assert_not_called session-source
}

@test "registry_forget removes only the line of that title" {
  # Given two sessions
  seed_registry "one\tone\t/1\ti1" "two\ttwo\t/2\ti2"
  # When
  run registry_forget "one"
  # Then
  assert_success
  assert_equal "$(cat "$(registry_file)")" "$(printf 'two\ttwo\t/2\ti2')"
}

@test "registry_forget calls the source with forget title" {
  # Given a source and a recorded session
  use_source
  seed_registry "My-app\tMy app\t/1\ti1"
  # When
  run registry_forget "My app"
  # Then
  assert_success
  fake_assert_called session-source "forget My app"
  [ ! -s "$(registry_file)" ]
}

@test "registry_forget without a file succeeds" {
  # Given no local file
  # When
  run registry_forget "x"
  # Then
  assert_success
  assert_file_not_exists "$(registry_file)"
}

@test "registry_result without a source is a silent no-op" {
  # Given no source
  # When
  run --separate-stderr registry_result "My app" resumed
  # Then
  assert_success
  assert_output ""
  assert_equal "$stderr" ""
  fake_assert_not_called session-source
}

@test "registry_result calls the source with result title status" {
  # Given a source
  use_source
  # When
  run registry_result "My app" resumed
  # Then
  assert_success
  fake_assert_called session-source "result My app resumed"
}

@test "registry_result with a failing source still succeeds and prints nothing" {
  # Given a source that fails
  use_source "some output"
  fake_returns session-source --stdout "some output" --stderr "boom" --exit 1
  # When
  run --separate-stderr registry_result "My app" failed
  # Then
  assert_success
  assert_output ""
  assert_equal "$stderr" ""
}

@test "registry_list without a file prints nothing and succeeds" {
  # Given no local file and no source
  # When
  run registry_list
  # Then
  assert_success
  assert_output ""
}

@test "registry_list without a source prints the local file" {
  # Given a local file
  seed_registry "one\tone\t/1\ti1"
  # When
  run registry_list
  # Then
  assert_success
  assert_output "$(printf 'one\tone\t/1\ti1')"
}

@test "registry_list from the source rewrites the local file with derived names" {
  # Given a source that answers three sessions: a spaced title, an empty id, an empty title,
  # and the local copy holds a stale one
  seed_registry "stale\tstale\t/s\tsid"
  use_source "$(printf 'My app\t/work/app\tid-1\nNew one\t/work/new\t\n\t/nowhere\tid-3')"
  # When
  run registry_list
  # Then the output and the local file are the source's list, in the local format
  assert_success
  local expected
  expected="$(printf 'My-app\tMy app\t/work/app\tid-1\nNew-one\tNew one\t/work/new\t')"
  assert_output "$expected"
  assert_equal "$(cat "$(registry_file)")" "$expected"
  fake_assert_called session-source "list"
}

@test "registry_list creates KINGS_HOME when the source answers first" {
  # Given a fresh install
  rm -rf "$KINGS_HOME"
  use_source "$(printf 'a\t/a\t1')"
  # When
  run registry_list
  # Then
  assert_success
  assert_output "$(printf 'a\ta\t/a\t1')"
}

@test "registry_list when the source fails warns and prints the local copy" {
  # Given a source that fails and a local copy
  seed_registry "one\tone\t/1\ti1"
  use_source
  fake_returns session-source --exit 1
  # When
  run --separate-stderr registry_list
  # Then
  assert_success
  assert_output "$(printf 'one\tone\t/1\ti1')"
  [[ "$stderr" == *"Session source unreachable"* ]]
  assert_equal "$(cat "$(registry_file)")" "$(printf 'one\tone\t/1\ti1')"
}
