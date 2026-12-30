# Scripts/Kings/SigningKey/signing-key.sh create: one real Ed25519 pair per name.
#
# Scenario map:
#   happy     stdout is only the 44-character public key; the Keychain gets the 44-character private
#             seed, through `security -i` (the key is never an argument); the pair really signs and verifies
#   refuse    the name already has a key (Keychain or environment) -> exit 1, nothing changed, no openssl run
#   openssl   missing, LibreSSL-like (no Ed25519) -> exit 1 naming `brew install openssl@3`, nothing stored;
#             one that prints garbage -> exit 1, nothing stored
#   keychain  the store failing -> exit 1, no public key on stdout
#   publish   --repo publishes through gh on stdin; gh missing fails before a key exists; a failing
#             publish or an existing secret without --yes keeps the key and says to run `publish`
#   leaks     the private key is not in any output, argument list, log or file; no temp file is left

load ../../helpers/common
load helpers

# verify_pair <private key base64> <public key base64>: signs with one and verifies with the other.
verify_pair() {
  local dir="$BATS_TEST_TMPDIR/verify"
  mkdir -p "$dir"
  printf '302e020100300506032b657004220420%s' "$(printf '%s' "$1" | base64 --decode | xxd -p | tr -d '\n')" | xxd -r -p > "$dir/private.der"
  printf '302a300506032b6570032100%s' "$(printf '%s' "$2" | base64 --decode | xxd -p | tr -d '\n')" | xxd -r -p > "$dir/public.der"
  printf 'release payload' > "$dir/message"
  "$REAL_OPENSSL" pkeyutl -sign -rawin -inkey "$dir/private.der" -keyform DER -in "$dir/message" -out "$dir/signature"
  "$REAL_OPENSSL" pkeyutl -verify -rawin -pubin -inkey "$dir/public.der" -keyform DER -in "$dir/message" -sigfile "$dir/signature"
}

@test "create prints only the public key, stores the private one, and the pair verifies" {
  require_ed25519
  # Given
  # When
  run --separate-stderr kings signing-key create my-app
  # Then
  assert_success
  [[ "$output" =~ ^[A-Za-z0-9+/]{43}=$ ]]
  [ "${#output}" -eq 44 ]
  key="$(stored_key SIGNING_KEY_MY_APP)"
  [[ "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]]
  [ "$(printf '%s' "$key" | base64 --decode | wc -c | tr -d ' ')" -eq 32 ]
  verify_pair "$key" "$output"
}

@test "create stores through security -i and the key never reaches an argument, output or file" {
  require_ed25519
  # Given
  # When
  run --separate-stderr kings signing-key create my-app
  # Then
  assert_success
  key="$(stored_key SIGNING_KEY_MY_APP)"
  fake_assert_called security "-i"
  ! fake_calls security | grep -q "add-generic-password"
  grep -q '^add-generic-password -s kings -a SIGNING_KEY_MY_APP -w ' "$FAKE_LOG/security.stdin"
  assert_no_key "$key"
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "create twice gives different keys per name" {
  require_ed25519
  # Given
  run kings signing-key create my-app
  first="$output"
  # When
  run kings signing-key create my-app-reserve
  # Then
  assert_success
  [ "$output" != "$first" ]
}

@test "create refuses a name that already has a key and changes nothing" {
  require_ed25519
  # Given
  run kings signing-key create my-app
  before="$(stored_key SIGNING_KEY_MY_APP)"
  : > "$FAKE_LOG/security.calls"
  # When
  run --separate-stderr kings signing-key create my-app
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"already exists"* ]]
  assert_equal "$(stored_key SIGNING_KEY_MY_APP)" "$before"
  ! grep -q '^-i$' "$FAKE_LOG/security.calls"
}

@test "create refuses when the key exists only as an environment variable" {
  # Given
  export SIGNING_KEY_MY_APP="envvalue"
  # When
  run --separate-stderr kings signing-key create my-app
  # Then
  assert_failure 1
  [[ "$stderr" == *"already exists"* ]]
  [ -z "$(ls "$KEYCHAIN")" ]
}

@test "create without any openssl fails naming brew install openssl@3 and stores nothing" {
  # Given no openssl anywhere
  path_without openssl
  export KINGS_SIGNING_OPENSSL_FALLBACKS=""
  # When
  run --separate-stderr kings signing-key create my-app
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"brew install openssl@3"* ]]
  [ -z "$(ls "$KEYCHAIN")" ]
}

@test "create with an openssl that has no Ed25519 (LibreSSL) fails the same way" {
  # Given an openssl whose genpkey fails
  path_without openssl
  fake_returns openssl --exit 1 --stderr "Unknown algorithm ed25519"
  export KINGS_SIGNING_OPENSSL_FALLBACKS=""
  # When
  run --separate-stderr kings signing-key create my-app
  # Then
  assert_failure 1
  [[ "$stderr" == *"brew install openssl@3"* ]]
  [ -z "$(ls "$KEYCHAIN")" ]
}

@test "create with an openssl that answers garbage fails and stores nothing" {
  # Given an openssl whose probe works but whose key is not 48 bytes of PKCS#8
  path_without openssl
  fake_returns openssl --stdout "not a key" --exit 0
  export KINGS_SIGNING_OPENSSL_FALLBACKS=""
  # When
  run --separate-stderr kings signing-key create my-app
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"did not return an Ed25519 key"* ]]
  [ -z "$(ls "$KEYCHAIN")" ]
}

@test "create fails without printing a public key when the Keychain refuses" {
  require_ed25519
  # Given
  : > "$FAKE_LOG/security.fail"
  # When
  run --separate-stderr kings signing-key create my-app
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Couldn't store the key in the Keychain"* ]]
}

@test "create --repo publishes the stored key on stdin to the default secret" {
  require_ed25519
  # Given
  # When
  run --separate-stderr kings signing-key create my-app --repo Acme/my-app
  # Then
  assert_success
  key="$(stored_key SIGNING_KEY_MY_APP)"
  fake_assert_called gh "secret list --repo Acme/my-app --json name --jq .[].name"
  fake_assert_called gh "secret set RELEASE_SIGNING_KEY --repo Acme/my-app"
  assert_equal "$(cat "$FAKE_LOG/gh.stdin.1")" "$key"
  ! grep -qF -- "$key" "$FAKE_LOG/gh.calls"
  [ "${#output}" -eq 44 ]
}

@test "create --repo --secret uses the given secret name" {
  require_ed25519
  # Given
  # When
  run kings signing-key create my-app-reserve --repo Acme/my-app --secret RESERVE_KEY
  # Then
  assert_success
  fake_assert_called gh "secret set RESERVE_KEY --repo Acme/my-app"
}

@test "create --repo without gh fails before any key exists" {
  require_ed25519
  # Given
  rm "$FAKE_BIN/gh"
  path_without gh
  # When
  run --separate-stderr kings signing-key create my-app --repo Acme/my-app
  # Then
  assert_failure 1
  [[ "$stderr" == *"gh not found"* ]]
  [ -z "$(ls "$KEYCHAIN")" ]
}

@test "create --repo keeps the key and says to run publish when gh fails" {
  require_ed25519
  # Given
  : > "$FAKE_LOG/gh.set.fail"
  # When
  run --separate-stderr kings signing-key create my-app --repo Acme/my-app
  # Then
  assert_failure 1
  [ -f "$KEYCHAIN/SIGNING_KEY_MY_APP" ]
  [[ "$stderr" == *"kings signing-key publish my-app --repo Acme/my-app"* ]]
  assert_no_key "$(stored_key SIGNING_KEY_MY_APP)"
}

@test "create --repo keeps the key when the secret exists and there is no --yes" {
  require_ed25519
  # Given the secret is already in the repository, and no terminal
  printf 'RELEASE_SIGNING_KEY\n' > "$FAKE_LOG/gh.secrets"
  # When
  run --separate-stderr kings signing-key create my-app --repo Acme/my-app
  # Then
  assert_failure 1
  [ -f "$KEYCHAIN/SIGNING_KEY_MY_APP" ]
  [[ "$stderr" == *"already exists in Acme/my-app"* ]]
  [[ "$stderr" == *"kings signing-key publish my-app"* ]]
  [ "$(grep -c ' set ' "$FAKE_LOG/gh.calls")" -eq 0 ]
}
