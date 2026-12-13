# Scripts/Kings/SigningKey/signing-key.sh: arguments and the name-to-account mapping.
#
# Scenario map:
#   usage    no args, unknown action, missing name, unknown flag, flag without value
#            -> exit 1, usage on stderr, stdout empty, nothing called
#   names    only lowercase words joined by single dashes; my_app, My-App, a--b, -a, a-, spaces,
#            dots, over 48 characters are refused
#   flags    show/backup take no flags; publish needs --repo; repo must be owner/repo;
#            secret must be a valid name and not GITHUB_*
#   account  my-app -> SIGNING_KEY_MY_APP; two valid names never share an account

load ../../helpers/common
load helpers

assert_usage_failure() {
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Usage: kings signing-key"* ]]
  fake_assert_not_called security
  fake_assert_not_called gh
  [ -z "$(ls "$KEYCHAIN")" ]
}

@test "signing-key without args exits 1 with usage" {
  # Given no arguments
  # When
  run --separate-stderr kings signing-key
  # Then
  assert_usage_failure
}

@test "signing-key unknown action, missing name and unknown flag exit 1 with usage" {
  local args
  for args in "bogus my-app" "create" "show" "create my-app --bogus" "create my-app --repo" "create my-app --secret"; do
    # Given
    # When
    run --separate-stderr kings signing-key $args
    # Then
    assert_usage_failure
  done
}

@test "signing-key refuses names that don't fit the pattern" {
  local name
  for name in "" My-App my_app a--b -a a- "a b" a.b 'a$b' "$(printf 'a%.0s' $(seq 1 49))"; do
    # Given a bad name, for an action that would write, in a locale where [a-z] matches capitals
    # When
    LC_ALL=en_US.UTF-8 run --separate-stderr kings signing-key create "$name"
    # Then
    assert_usage_failure
  done
}

@test "signing-key show and backup take no flags" {
  local action
  for action in show backup; do
    # Given
    # When
    run --separate-stderr kings signing-key "$action" my-app --yes
    # Then
    assert_usage_failure
  done
}

@test "signing-key publish needs a well-formed --repo and a valid --secret" {
  local args
  for args in "my-app" "my-app --repo noslash" "my-app --repo a/b/c" "my-app --repo a/" "my-app --repo /b" "my-app --repo a/b;c" \
    "my-app --repo a/b --secret 1X" "my-app --repo a/b --secret A-B" "my-app --repo a/b --secret GITHUB_TOKEN"; do
    # Given
    # When
    run --separate-stderr kings signing-key publish $args
    # Then
    assert_usage_failure
  done
}

@test "signing-key maps a name to SIGNING_KEY_<NAME> and my-app never collides with another valid name" {
  require_ed25519
  # Given
  # When
  run kings signing-key create my-app
  assert_success
  run kings signing-key create my-app2
  assert_success
  # Then
  [ -f "$KEYCHAIN/SIGNING_KEY_MY_APP" ]
  [ -f "$KEYCHAIN/SIGNING_KEY_MY_APP2" ]
  [ "$(ls "$KEYCHAIN" | wc -l | tr -d ' ')" = 2 ]
}
