# Scripts/Kings/SigningKey/signing-key.sh backup: the private key on the clipboard, then cleared.
#
# Scenario map:
#   terminal   without one -> exit 1 and the clipboard is never touched
#   happy      on a terminal the key is copied, Enter is awaited, the clipboard ends empty
#   changed    the clipboard no longer holds the key at the end -> it is left alone
#   errors     unknown name, no pbcopy
#   leaks      the key is not in the output

load ../../helpers/common
load helpers

KEY="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="

setup() {
  common_setup
  export KEYCHAIN="$BATS_TEST_TMPDIR/keychain"
  export CLIPBOARD="$BATS_TEST_TMPDIR/clipboard"
  mkdir -p "$KEYCHAIN" "$FAKE_LOG"
  install_keychain
  install_clipboard
  printf '%s' "$KEY" > "$KEYCHAIN/SIGNING_KEY_MY_APP"
}

@test "backup without a terminal exits 1 and never touches the clipboard" {
  # Given no terminal (bats)
  # When
  run --separate-stderr kings signing-key backup my-app < /dev/null
  # Then
  assert_failure 1
  [[ "$stderr" == *"needs a terminal"* ]]
  fake_assert_not_called pbcopy
}

@test "backup copies the key, waits for Enter and clears the clipboard" {
  # Given
  # When
  run_in_pty "" "$SCRIPTS_DIR/main.sh" signing-key backup my-app
  # Then
  assert_success
  [[ "$output" == *"Paste it in your password manager"* ]]
  [[ "$output" != *"$KEY"* ]]
  [ "$(grep -c pbcopy "$FAKE_LOG/pbcopy.calls")" -eq 2 ]
  [ ! -s "$CLIPBOARD" ]
}

@test "backup leaves the clipboard alone when it no longer holds the key" {
  # Given the user copied something else meanwhile
  : > "$FAKE_LOG/clip.changed"
  # When
  run_in_pty "" "$SCRIPTS_DIR/main.sh" signing-key backup my-app
  # Then
  assert_success
  [ "$(grep -c pbcopy "$FAKE_LOG/pbcopy.calls")" -eq 1 ]
}

@test "backup of an unknown name exits 1 before copying anything" {
  # Given
  # When
  run_in_pty "" "$SCRIPTS_DIR/main.sh" signing-key backup other
  # Then
  assert_failure 1
  [[ "$output" == *"No key named 'other'"* ]]
  fake_assert_not_called pbcopy
}

@test "backup without pbcopy exits 1" {
  # Given
  rm "$FAKE_BIN/pbcopy" "$FAKE_BIN/pbpaste"
  path_without pbcopy
  # When
  run_in_pty "" "$SCRIPTS_DIR/main.sh" signing-key backup my-app
  # Then
  assert_failure 1
  [[ "$output" == *"pbcopy/pbpaste not found"* ]]
}
