# Scripts/Kings/Schedule/schedule.sh: run of --ai jobs: arguments, prompt files, auth retry.

load ../../helpers/common
load helpers

@test "schedule run --ai calls claude with the prompt and model, auto-update off" {
  # Given
  install_claude_stub
  add_job digest --at 15:00 --ai "do the digest"
  # When
  run kings schedule run digest
  # Then
  assert_success
  assert_equal "$(cat "$BATS_TEST_TMPDIR/claude-calls")" "args=-p do the digest --model sonnet autoupdate=1 ceiling=0 token="
}

@test "schedule run --ai passes permission mode and extra args, split into words" {
  # Given
  fake_returns claude --stdout "claude output"
  add_job digest --at 15:00 --ai "go" --model opus --permission-mode plan --claude-args "--allowedTools Bash --verbose"
  # When
  run kings schedule run digest
  # Then
  assert_success
  fake_assert_called claude "-p go --model opus --permission-mode plan --allowedTools Bash --verbose"
  assert_file_contains "$(latest_log digest)" "claude output"
}

@test "schedule run --ai reads a prompt starting with @ from that file on every run" {
  # Given
  fake_install claude
  printf 'first version\n' > "$BATS_TEST_TMPDIR/prompt.md"
  add_job digest --at 15:00 --ai "@$BATS_TEST_TMPDIR/prompt.md"
  # When
  run kings schedule run digest
  printf 'second version\n' > "$BATS_TEST_TMPDIR/prompt.md"
  run kings schedule run digest
  # Then
  run fake_calls claude
  assert_line --index 0 "-p first version --model sonnet"
  assert_line --index 1 "-p second version --model sonnet"
}

@test "schedule run --ai with a prompt file that is missing fails without calling claude" {
  # Given
  fake_install claude
  add_job digest --at 15:00 --ai "@$BATS_TEST_TMPDIR/missing.md"
  # When
  run -1 kings schedule run digest
  # Then
  assert_equal "$(last_value digest STATUS)" "failed"
  fake_assert_not_called claude
}

@test "schedule run --ai retries an expired login once with the stored token, never printing it" {
  # Given a claude that fails to authenticate without the token, and a token in the keychain
  install_claude_stub needs-token
  fake_returns security --stdout "s3cr3t-token" --exit 0
  add_job digest --at 15:00 --ai "go"
  # When
  run kings schedule run digest
  # Then
  assert_success
  run cat "$BATS_TEST_TMPDIR/claude-calls"
  assert_line --index 0 --partial "token="
  refute_line --index 0 --partial "s3cr3t"
  assert_line --index 1 --partial "token=s3cr3t-token"
  assert_file_contains "$(latest_log digest)" "Login expired; retrying with CLAUDE_CODE_OAUTH_TOKEN"
  # the token never reaches the log
  run grep -c "s3cr3t" "$(latest_log digest)"
  assert_output "0"
}

@test "schedule run --ai with an expired login and no token fails after one call" {
  # Given
  install_claude_stub needs-token
  add_job digest --at 15:00 --ai "go"
  # When
  run -1 kings schedule run digest
  # Then
  run wc -l < "$BATS_TEST_TMPDIR/claude-calls"
  assert_output --partial "1"
  assert_equal "$(last_value digest STATUS)" "failed"
}

@test "schedule run --ai failing for another reason is not retried with the token" {
  # Given
  fake_returns claude --stdout "network down" --exit 1
  fake_returns security --stdout "tok" --exit 0
  add_job digest --at 15:00 --ai "go"
  # When
  run -1 kings schedule run digest
  # Then
  run fake_calls claude
  assert_equal "${#lines[@]}" 1
}

UNCHECKED="Error: Auto mode could not check some actions Claude tried, so they did not run: Bash (2 calls). To run them, try again or use another permission mode. [auto_mode_unchecked]"

@test "schedule run --ai that finishes with actions auto mode couldn't check is ok, with a warning" {
  # Given
  fake_returns claude --stdout "$(printf 'the digest is done\n%s' "$UNCHECKED")" --exit 1
  add_job digest --at 15:00 --ai "go"
  # When
  run kings schedule run digest
  # Then
  assert_success
  assert_equal "$(last_value digest STATUS)" "ok"
  assert_file_contains "$(latest_log digest)" "counted as ok"
}

@test "schedule run --ai with unchecked actions and no answer fails" {
  # Given
  fake_returns claude --stdout "$UNCHECKED" --exit 1
  add_job digest --at 15:00 --ai "go"
  # When
  run -1 kings schedule run digest
  # Then
  assert_equal "$(last_value digest STATUS)" "failed"
}

@test "schedule run --ai that breaks after mentioning unchecked actions fails" {
  # Given
  fake_returns claude --stdout "$(printf 'working\n%s\nAPI Error: 500' "$UNCHECKED")" --exit 1
  add_job digest --at 15:00 --ai "go"
  # When
  run -1 kings schedule run digest
  # Then
  assert_equal "$(last_value digest STATUS)" "failed"
}
