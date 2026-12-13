# Scripts/Core/secrets.sh: env var first, then the Keychain (faked `security`).

load ../helpers/common

setup() {
  common_setup
  unset KS_TOKEN
  fake_install security
  . "$SCRIPTS_DIR/Core/secrets.sh"
}

# assert_rejects_invalid_names <function>: every invalid name fails without touching the Keychain.
assert_rejects_invalid_names() {
  local name
  for name in '' 1ABC A-B; do
    run "$1" "$name"
    assert_failure 1
  done
  fake_assert_not_called security
}

@test "secret_get invalid name fails without calling security" {
  assert_rejects_invalid_names secret_get
}

@test "secret_source invalid name fails without calling security" {
  assert_rejects_invalid_names secret_source
}

@test "secret_set invalid name fails without calling security" {
  assert_rejects_invalid_names secret_set
}

@test "secret_delete invalid name fails without calling security" {
  assert_rejects_invalid_names secret_delete
}

@test "secret_get with the env var prints it without calling security" {
  # Given
  export KS_TOKEN=envvalue
  # When
  run secret_get KS_TOKEN
  # Then
  assert_success
  assert_output "envvalue"
  fake_assert_not_called security
}

@test "secret_get only in the Keychain reads it from security" {
  # Given
  fake_returns security --stdout kcvalue
  # When
  run secret_get KS_TOKEN
  # Then
  assert_success
  assert_output "kcvalue"
  fake_assert_called security "find-generic-password -s kings -a KS_TOKEN -w"
}

@test "secret_get set nowhere fails with nothing on stdout" {
  # Given
  fake_returns security --stderr "not found" --exit 44
  # When
  run --separate-stderr secret_get KS_TOKEN
  # Then
  assert_failure
  assert_output ""
}

@test "secret_source with the env var prints env" {
  # Given
  export KS_TOKEN=envvalue
  # When
  run secret_source KS_TOKEN
  # Then
  assert_output "env"
}

@test "secret_source only in the Keychain prints keychain, never the value" {
  # Given
  fake_returns security --stdout kcvalue
  # When
  run secret_source KS_TOKEN
  # Then
  assert_output "keychain"
  refute_output --partial "kcvalue"
}

@test "secret_source set nowhere prints nothing" {
  # Given
  fake_returns security --exit 44
  # When
  run secret_source KS_TOKEN
  # Then
  assert_output ""
}

@test "secret_set stores in the Keychain with update and prompt" {
  # Given / When
  run secret_set KS_TOKEN
  # Then
  assert_success
  fake_assert_called security "add-generic-password -U -s kings -a KS_TOKEN -w"
}

@test "secret_delete removes from the Keychain" {
  # Given / When
  run secret_delete KS_TOKEN
  # Then
  assert_success
  fake_assert_called security "delete-generic-password -s kings -a KS_TOKEN"
}

@test "secret value never reaches stdout or the day's log" {
  # Given a value in the Keychain and another in the env
  fake_returns security --stdout kc-s3cr3t
  # When
  run kings secret status KS_TOKEN
  assert_output "KS_TOKEN: keychain"
  run kings secret set KS_TOKEN
  run kings secret delete KS_TOKEN
  KS_TOKEN=env-s3cr3t run kings secret status KS_TOKEN
  assert_output "KS_TOKEN: env"
  # Then
  assert_file_exists "$(today_log)"
  run grep -r -e kc-s3cr3t -e env-s3cr3t "$KINGS_HOME"
  assert_failure 1
}

@test "secret_add_stdin invalid name fails without calling security" {
  # Given / When
  run secret_add_stdin 1ABC <<< "abc"
  # Then
  assert_failure 1
  fake_assert_not_called security
}

@test "secret_add_stdin rejects an empty or unsafe value without calling security" {
  local value
  for value in "" "a b" 'a"b' "a'b" 'a\b' 'a;b'; do
    # Given / When
    run secret_add_stdin KS_TOKEN <<< "$value"
    # Then
    assert_failure 1
  done
  fake_assert_not_called security
}

@test "secret_add_stdin hands the value to security -i on stdin, never as an argument, without -U" {
  # Given the Keychain answering the read-back with the stored value
  fake_reads_stdin security
  fake_returns security --stdout "abc+/=123"
  # When
  run secret_add_stdin KS_TOKEN <<< "abc+/=123"
  # Then
  assert_success
  assert_equal "$(fake_calls security | head -1)" "-i"
  fake_assert_called security "find-generic-password -s kings -a KS_TOKEN -w"
  assert_equal "$(fake_stdin security 1)" 'add-generic-password -s kings -a KS_TOKEN -w "abc+/=123"'
  run grep -r "abc+/=123" "$FAKE_LOG/security.calls"
  assert_failure 1
}

@test "secret_add_stdin fails when security fails" {
  # Given
  fake_returns security --exit 1
  # When
  run secret_add_stdin KS_TOKEN <<< "abc123"
  # Then
  assert_failure 1
}

@test "secret_add_stdin fails when the Keychain doesn't hold the value afterwards" {
  # Given security -i exits 0 but the entry holds another value (it already existed)
  fake_reads_stdin security
  fake_returns security --stdout "old-value"
  # When
  run secret_add_stdin KS_TOKEN <<< "abc123"
  # Then
  assert_failure 1
}
