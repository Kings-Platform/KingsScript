# Scripts/Git/CiSecret/ci-secret.sh anthropic-key and claude-token: clipboard to Keychain to org secrets.
#
# Scenario map:
#   happy      clipboard value validated -> Keychain (stdin of security -i) -> gh secret set per org
#              on stdin -> clipboard cleared; the value is nowhere else
#   trimmed    surrounding whitespace and a trailing newline are dropped
#   empty      empty clipboard -> the Keychain value is reused and the clipboard is not touched
#   no value   empty clipboard and empty Keychain -> exit 1, gh not called
#   invalid    something else on the clipboard -> exit 1, left on the clipboard, nothing stored
#   claude-token  any single-line token is accepted (prefix not documented); two lines are not
#   keychain   `security -i` that silently fails -> exit 1, clipboard kept, gh not called
#   gh         gh failing in an org -> exit 1 (the clipboard is already cleared: the value is in the Keychain)
#   GH_TOKEN   removed from gh's environment

load ../../helpers/common
load helpers

@test "anthropic-key stores the clipboard value and sets the secret in every org" {
  # Given
  clipboard "$ANTHROPIC_KEY"
  fake_reads_stdin gh
  # When
  run --separate-stderr kings ci-secret anthropic-key
  # Then
  assert_success
  assert_equal "$(cat "$KEYCHAIN/svc-anthropic")" "$ANTHROPIC_KEY"
  fake_assert_called gh "secret set ANTHROPIC_API_KEY --org org-one --visibility all"
  fake_assert_called gh "secret set ANTHROPIC_API_KEY --org org-two --visibility all"
  assert_equal "$(cat "$FAKE_LOG/gh.stdin.1")" "$ANTHROPIC_KEY"
  fake_assert_called pbcopy
  assert_not_leaked "$ANTHROPIC_KEY"
  [[ "$stderr" != *"$ANTHROPIC_KEY"* ]]
}

@test "claude-token sets CLAUDE_CODE_OAUTH_TOKEN and trims the clipboard" {
  # Given
  clipboard "  $OAUTH_TOKEN  "
  # When
  run kings ci-secret claude-token
  # Then
  assert_success
  assert_equal "$(cat "$KEYCHAIN/svc-token")" "$OAUTH_TOKEN"
  fake_assert_called gh "secret set CLAUDE_CODE_OAUTH_TOKEN --org org-one --visibility all"
  assert_not_leaked "$OAUTH_TOKEN"
}

@test "an empty clipboard reuses the Keychain value and keeps the clipboard" {
  # Given
  printf '%s' "$OAUTH_TOKEN" > "$KEYCHAIN/svc-token"
  clipboard ""
  # When
  run kings ci-secret claude-token
  # Then
  assert_success
  fake_assert_called gh "secret set CLAUDE_CODE_OAUTH_TOKEN --org org-two --visibility all"
  fake_assert_not_called pbcopy
}

@test "an empty clipboard and an empty Keychain exits 1 without calling gh" {
  # Given
  clipboard ""
  # When
  run --separate-stderr kings ci-secret anthropic-key
  # Then
  assert_failure 1
  [[ "$stderr" == *"Nothing in the clipboard or the Keychain"* ]]
  fake_assert_not_called gh
}

@test "anthropic-key refuses another clipboard content and leaves it alone" {
  # Given
  clipboard "just some text"
  # When
  run --separate-stderr kings ci-secret anthropic-key
  # Then
  assert_failure 1
  [[ "$stderr" == *"does not look like"* ]]
  fake_assert_not_called pbcopy
  fake_assert_not_called gh
  [ ! -f "$KEYCHAIN/svc-anthropic" ]
}

@test "claude-token refuses a two-line clipboard" {
  # Given
  clipboard "$(printf 'one\ntwo')"
  # When
  run kings ci-secret claude-token
  # Then
  assert_failure 1
  fake_assert_not_called gh
}

@test "claude-token accepts a token with any prefix" {
  # Given
  clipboard "some-other-prefix_123.abc"
  # When
  run kings ci-secret claude-token
  # Then
  assert_success
  assert_equal "$(cat "$KEYCHAIN/svc-token")" "some-other-prefix_123.abc"
}

@test "a Keychain write that silently fails stops before gh and keeps the clipboard" {
  # Given
  clipboard "$ANTHROPIC_KEY"
  touch "$FAKE_LOG/security.fail"
  # When
  run --separate-stderr kings ci-secret anthropic-key
  # Then
  assert_failure 1
  fake_assert_not_called pbcopy
  fake_assert_not_called gh
}

@test "the value reaches security only on stdin, never as an argument" {
  # Given
  clipboard "$ANTHROPIC_KEY"
  # When
  run kings ci-secret anthropic-key
  # Then
  assert_success
  grep -qF "$ANTHROPIC_KEY" "$FAKE_LOG/security.stdin"
  ! grep -qF "$ANTHROPIC_KEY" "$FAKE_LOG/security.calls"
}

@test "gh failing in an org exits 1" {
  # Given
  clipboard "$OAUTH_TOKEN"
  touch "$FAKE_LOG/gh.fail"
  # When
  run --separate-stderr kings ci-secret claude-token
  # Then
  assert_failure 1
  [[ "$stderr" == *"gh could not set CLAUDE_CODE_OAUTH_TOKEN in org-one"* ]]
}

@test "GH_TOKEN and GITHUB_TOKEN are not passed to gh" {
  # Given
  clipboard "$OAUTH_TOKEN"
  cat > "$FAKE_BIN/gh" <<STUB
#!/bin/bash
printf '%s|%s\n' "\${GH_TOKEN-unset}" "\${GITHUB_TOKEN-unset}" >> "$FAKE_LOG/gh.env"
cat > /dev/null
STUB
  chmod +x "$FAKE_BIN/gh"
  # When
  GH_TOKEN=a GITHUB_TOKEN=b run kings ci-secret claude-token
  # Then
  assert_success
  assert_equal "$(head -1 "$FAKE_LOG/gh.env")" "unset|unset"
}
