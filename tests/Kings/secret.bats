# Scripts/Kings/Secret/secret.sh: `kings secret set|delete|status <NAME>` over the Keychain.
#
# Scenario map:
#   usage    no args, action without a name, invalid names (digit first, dash, space, dot, empty),
#            unknown action with a valid name   -> exit 1, usage on stderr, stdout empty, security never called
#   set      stores with the exact `security add-generic-password -U -s kings -a NAME -w` call and says so;
#            `security` failing -> non-zero exit and no success message
#   delete   removed -> success; not in the Keychain -> warning, exit 0; exact `security delete-generic-password` call
#   status   env var wins and the Keychain is not asked; Keychain -> "keychain"; neither -> "not set";
#            an empty env var counts as unset; exact `security find-generic-password` call
#   secrets  the value never reaches stdout, stderr or the log (status with env and with Keychain)
#
# Only the fake `security` is touched: the real Keychain is never read or written. Values are fake.

load ../helpers/common

SECRET_VALUE="fake-secret-value-123"

@test "secret without args exits 1 with usage" {
  # Given
  fake_install security
  # When
  run -1 --separate-stderr kings secret
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings secret set|delete|status <NAME>"* ]]
  fake_assert_not_called security
}

@test "secret action without a name exits 1 with usage" {
  # Given
  fake_install security
  local action
  for action in set delete status; do
    # When
    run -1 --separate-stderr kings secret "$action"
    # Then
    assert_output ""
    [[ "$stderr" == *"Usage: kings secret"* ]]
  done
  fake_assert_not_called security
}

@test "secret with an invalid name exits 1 for every action" {
  # Given
  fake_install security
  local action name
  for action in set delete status; do
    for name in 1ABC A-B "A B" A.B 'A$B' ""; do
      # When
      run -1 --separate-stderr kings secret "$action" "$name"
      # Then
      assert_output ""
      [[ "$stderr" == *"Usage: kings secret"* ]]
    done
  done
  fake_assert_not_called security
}

@test "secret unknown action with a valid name exits 1 with usage" {
  # Given
  fake_install security
  # When
  run -1 --separate-stderr kings secret frobnicate KS_TEST_SECRET
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings secret"* ]]
  fake_assert_not_called security
}

@test "secret accepts names with letters, digits and underscores" {
  # Given
  fake_install security
  # When
  run kings secret set _lower_Case_9
  # Then
  assert_success
  fake_assert_called security "add-generic-password -U -s kings -a _lower_Case_9 -w"
}

@test "secret set stores in the Keychain with the exact call" {
  # Given
  fake_install security
  # When
  run kings secret set KS_TEST_SECRET
  # Then
  assert_success
  assert_output --partial "KS_TEST_SECRET stored in the Keychain"
  fake_assert_called security "add-generic-password -U -s kings -a KS_TEST_SECRET -w"
  [ "$(fake_calls security | wc -l | tr -d ' ')" -eq 1 ]
}

@test "secret set fails when security fails and does not claim success" {
  # Given
  fake_returns security --exit 36
  # When
  run kings secret set KS_TEST_SECRET
  # Then
  assert_failure 36
  refute_output --partial "stored in the Keychain"
}

@test "secret delete removes from the Keychain with the exact call" {
  # Given
  fake_install security
  # When
  run kings secret delete KS_TEST_SECRET
  # Then
  assert_success
  assert_output --partial "KS_TEST_SECRET removed from the Keychain"
  fake_assert_called security "delete-generic-password -s kings -a KS_TEST_SECRET"
}

@test "secret delete of a missing secret warns and exits 0" {
  # Given
  fake_returns security --exit 44
  # When
  run kings secret delete KS_TEST_SECRET
  # Then
  assert_success
  assert_output --partial "WARN: KS_TEST_SECRET was not in the Keychain"
  refute_output --partial "removed"
}

@test "secret status from an environment variable says env and skips the Keychain" {
  # Given
  fake_install security
  export KS_TEST_SECRET="$SECRET_VALUE"
  # When
  run kings secret status KS_TEST_SECRET
  # Then
  assert_success
  assert_output "KS_TEST_SECRET: env"
  fake_assert_not_called security
}

@test "secret status from the Keychain says keychain with the exact lookup" {
  # Given
  fake_returns security --stdout "$SECRET_VALUE"
  unset KS_TEST_SECRET
  # When
  run kings secret status KS_TEST_SECRET
  # Then
  assert_success
  assert_output "KS_TEST_SECRET: keychain"
  fake_assert_called security "find-generic-password -s kings -a KS_TEST_SECRET -w"
}

@test "secret status with no source says not set" {
  # Given
  fake_returns security --exit 44
  unset KS_TEST_SECRET
  # When
  run kings secret status KS_TEST_SECRET
  # Then
  assert_success
  assert_output "KS_TEST_SECRET: not set"
}

@test "secret status treats an empty environment variable as unset" {
  # Given
  fake_returns security --stdout "$SECRET_VALUE"
  export KS_TEST_SECRET=""
  # When
  run kings secret status KS_TEST_SECRET
  # Then
  assert_output "KS_TEST_SECRET: keychain"
  fake_assert_called security "find-generic-password -s kings -a KS_TEST_SECRET -w"
}

@test "secret status never prints the value, from env or from the Keychain" {
  # Given
  fake_returns security --stdout "$SECRET_VALUE"
  # When the value comes from the environment
  KS_TEST_SECRET="$SECRET_VALUE" run --separate-stderr kings secret status KS_TEST_SECRET
  # Then
  refute_output --partial "$SECRET_VALUE"
  [[ "$stderr" != *"$SECRET_VALUE"* ]]
  # When the value comes from the Keychain
  unset KS_TEST_SECRET
  run --separate-stderr kings secret status KS_TEST_SECRET
  # Then
  refute_output --partial "$SECRET_VALUE"
  [[ "$stderr" != *"$SECRET_VALUE"* ]]
  if [ -f "$(today_log)" ]; then
    run grep -c "$SECRET_VALUE" "$(today_log)"
    assert_output "0"
  fi
}
