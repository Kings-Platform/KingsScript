# Scripts/Kings/SigningKey/signing-key.sh publish: the private key to a GitHub Actions secret.
#
# Scenario map:
#   happy     the key goes to `gh secret set` on stdin only, default name RELEASE_SIGNING_KEY or --secret
#   confirm   secret absent -> no question; present -> refused without --yes when there is no terminal;
#             --yes replaces; on a terminal y replaces and anything else does not
#   errors    unknown key name, gh missing, `gh secret list` failing (nothing is set), `gh secret set` failing
#   leaks     the key is not in any argument, output or log

load ../../helpers/common
load helpers

KEY="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="

setup() {
  common_setup
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  export KEYCHAIN="$BATS_TEST_TMPDIR/keychain"
  mkdir -p "$TMPDIR" "$KEYCHAIN" "$FAKE_LOG"
  export KINGS_SIGNING_OPENSSL_FALLBACKS=""
  install_keychain
  install_gh
  printf '%s' "$KEY" > "$KEYCHAIN/SIGNING_KEY_MY_APP"
}

set_calls() {
  grep -c ' set ' "$FAKE_LOG/gh.calls"
}

@test "publish sends the key on stdin to the default secret, never as an argument" {
  # Given the secret is not in the repository yet
  # When
  run --separate-stderr kings signing-key publish my-app --repo Acme/my-app
  # Then
  assert_success
  fake_assert_called gh "secret set RELEASE_SIGNING_KEY --repo Acme/my-app"
  assert_equal "$(cat "$FAKE_LOG/gh.stdin.1")" "$KEY"
  ! grep -qF -- "$KEY" "$FAKE_LOG/gh.calls"
  assert_no_key "$KEY"
}

@test "publish --secret names the secret" {
  # Given
  # When
  run kings signing-key publish my-app --repo Acme/my-app --secret RESERVE_KEY
  # Then
  assert_success
  fake_assert_called gh "secret set RESERVE_KEY --repo Acme/my-app"
}

@test "publish of an existing secret without --yes and without a terminal refuses" {
  # Given
  printf 'RELEASE_SIGNING_KEY\n' > "$FAKE_LOG/gh.secrets"
  # When
  run --separate-stderr kings signing-key publish my-app --repo Acme/my-app
  # Then
  assert_failure 1
  [[ "$stderr" == *"already exists in Acme/my-app"* ]]
  [ "$(set_calls)" -eq 0 ]
}

@test "publish --yes replaces an existing secret" {
  # Given
  printf 'RELEASE_SIGNING_KEY\n' > "$FAKE_LOG/gh.secrets"
  # When
  run kings signing-key publish my-app --repo Acme/my-app --yes
  # Then
  assert_success
  assert_equal "$(cat "$FAKE_LOG/gh.stdin.1")" "$KEY"
}

@test "publish ignores another secret with a similar name" {
  # Given only a different secret exists
  printf 'RELEASE_SIGNING_KEY_OLD\nOTHER\n' > "$FAKE_LOG/gh.secrets"
  # When
  run kings signing-key publish my-app --repo Acme/my-app
  # Then
  assert_success
  [ "$(set_calls)" -eq 1 ]
}

@test "publish on a terminal replaces an existing secret after y" {
  # Given
  printf 'RELEASE_SIGNING_KEY\n' > "$FAKE_LOG/gh.secrets"
  # When
  run_in_pty y "$SCRIPTS_DIR/main.sh" signing-key publish my-app --repo Acme/my-app
  # Then
  assert_success
  [[ "$output" == *"Replace? [y/N]"* ]]
  [ "$(set_calls)" -eq 1 ]
}

@test "publish on a terminal does not replace after any other answer" {
  # Given
  printf 'RELEASE_SIGNING_KEY\n' > "$FAKE_LOG/gh.secrets"
  # When
  run_in_pty n "$SCRIPTS_DIR/main.sh" signing-key publish my-app --repo Acme/my-app
  # Then
  assert_failure 1
  [[ "$output" == *"Not replaced"* ]]
  [ "$(set_calls)" -eq 0 ]
}

@test "publish of an unknown name exits 1 without calling gh" {
  # Given
  # When
  run --separate-stderr kings signing-key publish other --repo Acme/my-app
  # Then
  assert_failure 1
  [[ "$stderr" == *"No key named 'other'"* ]]
  fake_assert_not_called gh
}

@test "publish without gh fails with the install hint" {
  # Given
  rm "$FAKE_BIN/gh"
  path_without gh
  # When
  run --separate-stderr kings signing-key publish my-app --repo Acme/my-app
  # Then
  assert_failure 1
  [[ "$stderr" == *"brew install gh"* ]]
}

@test "publish sets nothing when gh secret list fails" {
  # Given
  : > "$FAKE_LOG/gh.list.fail"
  # When
  run --separate-stderr kings signing-key publish my-app --repo Acme/my-app
  # Then
  assert_failure 1
  [[ "$stderr" == *"Couldn't list the secrets of Acme/my-app"* ]]
  [ "$(set_calls)" -eq 0 ]
}

@test "publish reports a failing gh secret set without the key" {
  # Given
  : > "$FAKE_LOG/gh.set.fail"
  # When
  run --separate-stderr kings signing-key publish my-app --repo Acme/my-app
  # Then
  assert_failure 1
  [[ "$stderr" == *"gh could not set RELEASE_SIGNING_KEY"* ]]
  assert_no_key "$KEY"
}
