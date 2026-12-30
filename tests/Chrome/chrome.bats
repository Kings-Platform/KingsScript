# Scripts/Chrome/chrome.sh: `kings chrome <action>`, the dispatch to the history-clean script.
# python3 is a fake, so the real history is never read.
#
# Scenario map:
#   usage          no action, unknown action -> exit 1, usage on stderr, stdout empty, python3 not called
#   history-clean  runs history-clean.py with every argument it got, in order, and returns its exit code

load ../helpers/common

@test "chrome without an action exits 1 with usage" {
  # Given
  fake_install python3
  # When
  run -1 --separate-stderr kings chrome
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings chrome history-clean"* ]] || false
  fake_assert_not_called python3
}

@test "chrome unknown action exits 1 with usage" {
  # Given
  fake_install python3
  # When
  run -1 --separate-stderr kings chrome nope
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings chrome history-clean"* ]] || false
  fake_assert_not_called python3
}

@test "chrome history-clean passes its arguments to the python script" {
  # Given
  fake_install python3
  # When
  run kings chrome history-clean --dry-run --profile "Profile 1"
  # Then
  assert_success
  fake_assert_called python3 "$SCRIPTS_DIR/Chrome/History/history-clean.py --dry-run --profile Profile 1"
}

@test "chrome history-clean returns the exit code of the python script" {
  # Given
  fake_returns python3 --exit 3
  # When
  run kings chrome history-clean
  # Then
  assert_failure 3
}
