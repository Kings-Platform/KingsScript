# Scripts/Kings/AgentToken/agent-token.sh: GitHub App token from the Keychain key, cached per owner.
#
# Scenario map:
#   usage          unknown flag, two owners, no owner and no remote, owner with odd characters
#   owner          https, scp-like ssh and ssh:// remotes; explicit owner wins
#   installation   organization, user fallback, not installed, lookup failure
#   token          happy path (stdout is only the token), JWT claims and signature, API failure
#   secrets        PEM, hex-encoded PEM, missing, invalid key
#   cache          reused, near expiry refreshed, --fresh, one entry per owner (case-insensitive)
#   leaks          key and token never in the log, no temp file left behind

load ../helpers/common

TOKEN="ghs_TESTTOKEN"

# Seconds from now as an ISO 8601 UTC time, with BSD or GNU date.
iso_in() {
  local epoch=$(($(date +%s) + $1))
  date -u -r "$epoch" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null || date -u -d "@$epoch" +%Y-%m-%dT%H:%M:%SZ
}

# api_answer <orgs|users|token> <status> [body]: what the curl stub answers for that endpoint.
api_answer() {
  printf '%s' "$2" > "$API_DIR/$1.status"
  printf '%s' "$3" > "$API_DIR/$1.body"
}

# The Keychain: `security find-generic-password ... -a NAME -w` prints $SECRETS_DIR/NAME or fails.
install_security_stub() {
  cat > "$FAKE_BIN/security" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/security.calls"
name=""
while [ \$# -gt 0 ]; do [ "\$1" = "-a" ] && name="\$2"; shift; done
[ -f "$SECRETS_DIR/\$name" ] || exit 44
cat "$SECRETS_DIR/\$name"
STUB
  chmod +x "$FAKE_BIN/security"
}

# curl: records the raw arguments (curl.argv) and, with "-H @file" headers expanded, the call
# (curl.calls); writes the body to -o and prints the status for -w.
install_curl_stub() {
  cat > "$FAKE_BIN/curl" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/curl.argv"
line=""
for a in "\$@"; do
  case "\$a" in
    @*) line="\$line \$(cat "\${a#@}")" ;;
    *) line="\$line \$a" ;;
  esac
done
printf '%s\n' "\${line# }" >> "$FAKE_LOG/curl.calls"
out=""; url=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    -o) out="\$2"; shift ;;
    https://*) url="\$1" ;;
  esac
  shift
done
case "\$url" in
  */orgs/*) key=orgs ;;
  */users/*) key=users ;;
  */access_tokens) key=token ;;
esac
cat "$API_DIR/\$key.body" > "\$out"
cat "$API_DIR/\$key.status"
STUB
  chmod +x "$FAKE_BIN/curl"
}

setup() {
  common_setup
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  export SECRETS_DIR="$BATS_TEST_TMPDIR/secrets"
  export API_DIR="$BATS_TEST_TMPDIR/api"
  mkdir -p "$TMPDIR" "$SECRETS_DIR" "$API_DIR" "$FAKE_LOG"
  unset KINGS_AGENT_APP_ID KINGS_AGENT_PRIVATE_KEY

  # A throwaway RSA key and the app id, as the Keychain holds them.
  openssl genrsa -out "$BATS_TEST_TMPDIR/key.pem" 2048 2> /dev/null
  openssl rsa -in "$BATS_TEST_TMPDIR/key.pem" -pubout -out "$BATS_TEST_TMPDIR/pub.pem" 2> /dev/null
  cp "$BATS_TEST_TMPDIR/key.pem" "$SECRETS_DIR/KINGS_AGENT_PRIVATE_KEY"
  printf '12345\n' > "$SECRETS_DIR/KINGS_AGENT_APP_ID"
  install_security_stub

  # GitHub: the organization has the app installed (id 42) and a token comes back.
  install_curl_stub
  api_answer orgs 200 '{"id":42}'
  api_answer users 404 '{"message":"Not Found"}'
  api_answer token 201 "{\"token\":\"$TOKEN\",\"expires_at\":\"$(iso_in 3600)\"}"

  # A repository whose origin names the owner.
  mkdir -p "$BATS_TEST_TMPDIR/repo"
  cd "$BATS_TEST_TMPDIR/repo"
  git init -q
  git remote add origin "https://github.com/Kings-Platform/KingsScript.git"
}

# seed_cache <owner> <token> <expires epoch>: a cache entry as the command writes it.
seed_cache() {
  mkdir -p "$KINGS_HOME"
  printf 'agent_token.%s=%s %s\n' "$1" "$2" "$3" >> "$KINGS_HOME/cache.txt"
}

@test "agent-token unknown flag exits 1 with usage and calls nothing" {
  # Given an unknown flag
  # When
  run --separate-stderr kings agent-token --bogus
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Usage: kings agent-token"* ]]
  fake_assert_not_called curl
  fake_assert_not_called security
}

@test "agent-token two owners exits 1 with usage" {
  # Given two owners
  # When
  run --separate-stderr kings agent-token one two
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage:"* ]]
  fake_assert_not_called curl
}

@test "agent-token without owner and without a remote exits 1 with usage" {
  # Given a repository with no origin
  git remote remove origin
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Usage:"* ]]
  fake_assert_not_called curl
}

@test "agent-token owner with characters outside an account name exits 1" {
  # Given an owner that would change the URL
  # When
  run --separate-stderr kings agent-token 'a/b?x'
  # Then
  assert_failure 1
  fake_assert_not_called curl
}

@test "agent-token owner from an https remote" {
  # Given an https origin with credentials
  git remote set-url origin "https://user@github.com/Acme-Org/repo.git"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_success
  grep -q "https://api.github.com/orgs/Acme-Org/installation" "$FAKE_LOG/curl.calls"
}

@test "agent-token owner from a scp-like ssh remote" {
  # Given
  git remote set-url origin "git@github.com:Acme-Org/repo.git"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_success
  grep -q "https://api.github.com/orgs/Acme-Org/installation" "$FAKE_LOG/curl.calls"
}

@test "agent-token owner from an ssh:// remote" {
  # Given
  git remote set-url origin "ssh://git@github.com/Acme-Org/repo.git"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_success
  grep -q "https://api.github.com/orgs/Acme-Org/installation" "$FAKE_LOG/curl.calls"
}

@test "agent-token explicit owner wins over the remote" {
  # Given an origin of another owner
  # When
  run --separate-stderr kings agent-token Other-Owner
  # Then
  assert_success
  grep -q "/orgs/Other-Owner/installation" "$FAKE_LOG/curl.calls"
  run grep -q "Kings-Platform" "$FAKE_LOG/curl.calls"
  assert_failure 1
}

@test "agent-token user account falls back from the organization lookup" {
  # Given the owner is not an organization
  api_answer orgs 404 '{"message":"Not Found"}'
  api_answer users 200 '{"id":77}'
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_success
  assert_output "$TOKEN"
  grep -q "/users/Kings-Platform/installation" "$FAKE_LOG/curl.calls"
  grep -q "/app/installations/77/access_tokens" "$FAKE_LOG/curl.calls"
}

@test "agent-token app not installed exits 1 without requesting a token" {
  # Given neither an organization nor a user installation
  api_answer orgs 404 '{"message":"Not Found"}'
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"not installed for 'Kings-Platform'"* ]]
  run grep -q "access_tokens" "$FAKE_LOG/curl.calls"
  assert_failure 1
}

@test "agent-token installation lookup failure exits 1 with the status" {
  # Given GitHub answers 500 with a body
  api_answer orgs 500 'INTERNAL-BODY'
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"HTTP 500"* ]]
  [[ "$stderr" != *"INTERNAL-BODY"* ]]
}

@test "agent-token happy path prints only the token on stdout" {
  # Given the defaults of setup
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_success
  assert_output "$TOKEN"
  fake_assert_called security "find-generic-password -s kings -a KINGS_AGENT_APP_ID -w"
  fake_assert_called security "find-generic-password -s kings -a KINGS_AGENT_PRIVATE_KEY -w"
  [ "$(wc -l < "$FAKE_LOG/curl.calls" | tr -d ' ')" = "2" ]
  grep -q "^-sS -X GET .*orgs/Kings-Platform/installation" "$FAKE_LOG/curl.calls"
  grep -q "^-sS -X POST .*app/installations/42/access_tokens" "$FAKE_LOG/curl.calls"
}

@test "agent-token sends a JWT signed with the app key and the right claims" {
  # Given
  # When
  run --separate-stderr kings agent-token
  # Then the JWT in the first call verifies against the public key
  assert_success
  local jwt header payload sig
  jwt="$(head -1 "$FAKE_LOG/curl.calls" | grep -o 'Bearer [^ ]*' | cut -d' ' -f2)"
  header="${jwt%%.*}"
  payload="$(printf '%s' "$jwt" | cut -d. -f2)"
  sig="${jwt##*.}"
  b64d() { local s; s="$(printf '%s' "$1" | tr '_-' '/+')"; while [ $((${#s} % 4)) -ne 0 ]; do s="$s="; done; printf '%s' "$s" | openssl base64 -d -A; }
  b64d "$sig" > "$BATS_TEST_TMPDIR/sig.bin"
  printf '%s.%s' "$header" "$payload" \
    | openssl dgst -sha256 -verify "$BATS_TEST_TMPDIR/pub.pem" -signature "$BATS_TEST_TMPDIR/sig.bin"
  [ "$(b64d "$header")" = '{"alg":"RS256","typ":"JWT"}' ]
  local claims now
  claims="$(b64d "$payload")"
  now="$(date +%s)"
  [ "$(printf '%s' "$claims" | jq -r '.iss')" = "12345" ]
  [ $((now - $(printf '%s' "$claims" | jq -r '.iat'))) -ge 59 ]
  [ $(($(printf '%s' "$claims" | jq -r '.exp') - now)) -le 540 ]
  [ $(($(printf '%s' "$claims" | jq -r '.exp') - now)) -gt 500 ]
}

@test "agent-token keeps the JWT out of curl's command line" {
  # Given
  # When
  run --separate-stderr kings agent-token
  # Then the arguments any process could read with ps carry no JWT
  assert_success
  ! grep -q "Bearer" "$FAKE_LOG/curl.argv"
  grep -q "Bearer" "$FAKE_LOG/curl.calls"
}

@test "agent-token token request failure exits 1 with the status and never the body" {
  # Given GitHub refuses the token and echoes something in the body
  api_answer token 401 'BODY-WITH-DETAILS'
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"HTTP 401"* ]]
  [[ "$stderr" != *"BODY-WITH-DETAILS"* ]]
  run grep -q "agent_token" "$KINGS_HOME/cache.txt"
  assert_failure
}

@test "agent-token curl that cannot reach GitHub exits 1 with status 000" {
  # Given curl itself fails
  printf '#!/bin/bash\nexit 6\n' > "$FAKE_BIN/curl"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_failure 1
  [[ "$stderr" == *"HTTP 000"* ]]
}

@test "agent-token decodes a hex-encoded key from the Keychain" {
  # Given the Keychain returns the PEM as hex, as it does for multi-line values
  xxd -p "$BATS_TEST_TMPDIR/key.pem" | tr -d '\n' > "$SECRETS_DIR/KINGS_AGENT_PRIVATE_KEY"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_success
  assert_output "$TOKEN"
}

@test "agent-token missing secret exits 1 without calling GitHub" {
  # Given no private key in the Keychain
  rm "$SECRETS_DIR/KINGS_AGENT_PRIVATE_KEY"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"KINGS_AGENT_PRIVATE_KEY"* ]]
  fake_assert_not_called curl
}

@test "agent-token invalid key exits 1 without calling GitHub" {
  # Given a value that is not an RSA key
  printf 'not a key' > "$SECRETS_DIR/KINGS_AGENT_PRIVATE_KEY"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Couldn't sign the JWT"* ]]
  fake_assert_not_called curl
}

@test "agent-token reuses a cached token without calling GitHub" {
  # Given a token valid for another hour
  seed_cache kings-platform ghs_CACHED "$(($(date +%s) + 3600))"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_success
  assert_output "ghs_CACHED"
  fake_assert_not_called curl
  fake_assert_not_called security
}

@test "agent-token cache is shared between owner spellings" {
  # Given a cached token for the lowercase owner
  seed_cache kings-platform ghs_CACHED "$(($(date +%s) + 3600))"
  # When asked for the same owner in another case
  run --separate-stderr kings agent-token KINGS-PLATFORM
  # Then
  assert_output "ghs_CACHED"
  fake_assert_not_called curl
}

@test "agent-token cache of another owner is not reused" {
  # Given a token cached for someone else
  seed_cache other-owner ghs_OTHER "$(($(date +%s) + 3600))"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_output "$TOKEN"
  fake_assert_called curl
}

@test "agent-token cached token near expiry is replaced and cached again" {
  # Given a token with 2 minutes left
  seed_cache kings-platform ghs_OLD "$(($(date +%s) + 120))"
  # When
  run --separate-stderr kings agent-token
  # Then
  assert_success
  assert_output "$TOKEN"
  fake_assert_called curl
  run grep -c '^agent_token.kings-platform=' "$KINGS_HOME/cache.txt"
  assert_output "1"
  grep -q "^agent_token.kings-platform=$TOKEN " "$KINGS_HOME/cache.txt"
}

@test "agent-token a fresh token is cached for the next call" {
  # Given an empty cache
  # When called twice
  run --separate-stderr kings agent-token
  assert_output "$TOKEN"
  run --separate-stderr kings agent-token
  # Then GitHub was only asked once
  assert_output "$TOKEN"
  [ "$(wc -l < "$FAKE_LOG/curl.calls" | tr -d ' ')" = "2" ]
  # GNU stat first: on Linux `stat -f` reports the filesystem, not the file mode
  [ "$(stat -c %a "$KINGS_HOME/cache.txt" 2> /dev/null || stat -f %Lp "$KINGS_HOME/cache.txt")" = "600" ]
}

@test "agent-token --fresh ignores a valid cache" {
  # Given a token valid for another hour
  seed_cache kings-platform ghs_CACHED "$(($(date +%s) + 3600))"
  # When
  run --separate-stderr kings agent-token --fresh
  # Then
  assert_success
  assert_output "$TOKEN"
  fake_assert_called curl
}

@test "agent-token leaves no key or token in the log and no temp file behind" {
  # Given a run that succeeds and one that fails
  run --separate-stderr kings agent-token
  api_answer token 500 "$TOKEN"
  run --separate-stderr kings agent-token --fresh
  # Then the log has neither, and the private temp folder is gone
  assert_file_exists "$(today_log)"
  run grep -r --exclude=cache.txt -e "$TOKEN" -e "BEGIN" -e "PRIVATE KEY" "$KINGS_HOME"
  assert_failure 1
  [ -z "$(ls -A "$TMPDIR")" ]
}
