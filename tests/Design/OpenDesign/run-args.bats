# Scripts/Design/OpenDesign/open-design.sh: the argument checks of `kings open-design run`.
# Scenario map: see usage.bats. Every case ends before the daemon is touched: curl and node never run.

load ../../helpers/common
load helpers

setup_prompt() {
  PROMPT="$BATS_TEST_TMPDIR/brief.md"
  printf 'hello\n' > "$PROMPT"
}

assert_nothing_touched() {
  fake_assert_not_called curl
  fake_assert_not_called node
  fake_assert_not_called pnpm
}

@test "run without arguments exits 1 with usage" {
  # Given
  # When
  run --separate-stderr kings open-design run
  # Then
  assert_failure 1
  assert_equal "$output" ""
  [[ "$stderr" == *"kings open-design run --project <name|id> --prompt <file>"* ]]
  assert_nothing_touched
}

@test "run without --prompt exits 1 with usage" {
  # Given
  # When
  run --separate-stderr kings open-design run --project demo
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage:"* ]]
  assert_nothing_touched
}

@test "run without --project exits 1 with usage" {
  # Given
  setup_prompt
  # When
  run --separate-stderr kings open-design run --prompt "$PROMPT"
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage:"* ]]
  assert_nothing_touched
}

@test "run with an unknown option exits 1 with usage" {
  # Given
  setup_prompt
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --verbose
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage:"* ]]
  assert_nothing_touched
}

@test "run with --project as the last argument exits 1 with usage instead of looping" {
  # Given an option left without its value
  setup_prompt
  # When
  run --separate-stderr kings open-design run --prompt "$PROMPT" --project
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage:"* ]]
  assert_nothing_touched
}

@test "run with --timeout as the last argument exits 1 with usage instead of looping" {
  # Given
  setup_prompt
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --timeout
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage:"* ]]
  assert_nothing_touched
}

@test "run with --conversation as the last argument exits 1 with usage instead of looping" {
  # Given
  setup_prompt
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage:"* ]]
  assert_nothing_touched
}

@test "run with a prompt file that does not exist exits 1" {
  # Given
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$BATS_TEST_TMPDIR/missing.md"
  # Then
  assert_failure 1
  [[ "$stderr" == *"Prompt file not found: $BATS_TEST_TMPDIR/missing.md"* ]]
  assert_nothing_touched
}

@test "run with both --conversation and --new-conversation exits 1" {
  # Given
  setup_prompt
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --conversation c1 --new-conversation Title
  # Then
  assert_failure 1
  [[ "$stderr" == *"Use --conversation or --new-conversation, not both"* ]]
  assert_nothing_touched
}

@test "run with a --timeout that is not a number exits 1" {
  # Given
  setup_prompt
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --timeout 10m
  # Then
  assert_failure 1
  [[ "$stderr" == *"--timeout takes seconds"* ]]
  assert_nothing_touched
}

@test "run with an empty --timeout exits 1" {
  # Given
  setup_prompt
  # When
  run --separate-stderr kings open-design run --project demo --prompt "$PROMPT" --timeout ""
  # Then
  assert_failure 1
  [[ "$stderr" == *"--timeout takes seconds"* ]]
  assert_nothing_touched
}
