# Scripts/Kings/SigningKey/signing-key.sh show: the public key derived from the stored private one.
#
# Scenario map:
#   happy      prints exactly the public key `create` printed, and nothing else
#   no key     unknown name -> exit 1 pointing at create
#   corrupt    a stored value that isn't a 32-byte base64 seed -> exit 1, value not echoed
#   openssl    none with Ed25519 -> exit 1 naming brew install openssl@3
#   leaks      the private key is nowhere in the output, the arguments or the log

load ../../helpers/common
load helpers

@test "show prints the same public key create printed" {
  require_ed25519
  # Given
  run --separate-stderr kings signing-key create my-app
  created="$output"
  # When
  run --separate-stderr kings signing-key show my-app
  # Then
  assert_success
  assert_output "$created"
  assert_no_key "$(stored_key SIGNING_KEY_MY_APP)"
}

@test "show of an unknown name exits 1 and points at create" {
  # Given an empty Keychain
  # When
  run --separate-stderr kings signing-key show my-app
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"kings signing-key create my-app"* ]]
}

@test "show of a corrupt stored value fails without echoing it" {
  # Given
  printf 'not-a-seed' > "$KEYCHAIN/SIGNING_KEY_MY_APP"
  # When
  run --separate-stderr kings signing-key show my-app
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" != *"not-a-seed"* ]]
}

@test "show without an Ed25519 openssl fails naming brew install openssl@3" {
  # Given a valid stored key but no usable openssl
  printf 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' > "$KEYCHAIN/SIGNING_KEY_MY_APP"
  path_without openssl
  export KINGS_SIGNING_OPENSSL_FALLBACKS=""
  # When
  run --separate-stderr kings signing-key show my-app
  # Then
  assert_failure 1
  [[ "$stderr" == *"brew install openssl@3"* ]]
}
