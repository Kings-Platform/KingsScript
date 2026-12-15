# Scripts/Git/CiSecret/ci-secret.sh: usage and settings.
#
# Scenario map:
#   usage     no subcommand or an unknown one -> exit 1 with usage, nothing called
#   settings  every subcommand names the config.env variables it lacks, before touching anything
#   unsafe    a Keychain service, an organization or a webhook URL with characters that could break a command is refused

load ../../helpers/common
load helpers

@test "ci-secret without a subcommand exits 1 with usage" {
  # Given
  # When
  run --separate-stderr kings ci-secret
  # Then
  assert_failure 1
  assert_equal "$output" ""
  [[ "$stderr" == *"Usage: kings ci-secret"* ]]
}

@test "ci-secret with an unknown subcommand exits 1 with usage" {
  # Given
  # When
  run --separate-stderr kings ci-secret nope
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage:"* ]]
}

@test "anthropic-key without settings names the missing variables and calls nothing" {
  # Given
  rm "$KINGS_HOME/config.env"
  clipboard "$ANTHROPIC_KEY"
  # When
  run --separate-stderr kings ci-secret anthropic-key
  # Then
  assert_failure 1
  [[ "$stderr" == *"KINGS_CI_ORGS KINGS_CI_ANTHROPIC_SERVICE"* ]]
  fake_assert_not_called pbpaste
  fake_assert_not_called gh
}

@test "github-webhook without settings names the missing variables" {
  # Given
  rm "$KINGS_HOME/config.env"
  # When
  run --separate-stderr kings ci-secret github-webhook
  # Then
  assert_failure 1
  [[ "$stderr" == *"KINGS_CI_WORKER_DIR KINGS_CI_WEBHOOK_URL"* ]]
}

@test "a Keychain service with a quote is refused" {
  # Given
  printf 'KINGS_CI_ORGS="org-one"\nKINGS_CI_CLAUDE_TOKEN_SERVICE='"'"'bad"name'"'"'\n' > "$KINGS_HOME/config.env"
  clipboard "$OAUTH_TOKEN"
  # When
  run --separate-stderr kings ci-secret claude-token
  # Then
  assert_failure 1
  fake_assert_not_called pbpaste
}

@test "an organization name with a space-free bad character is refused" {
  # Given
  printf 'KINGS_CI_ORGS="org-one org/two"\nKINGS_CI_CLAUDE_TOKEN_SERVICE=svc\n' > "$KINGS_HOME/config.env"
  clipboard "$OAUTH_TOKEN"
  # When
  run --separate-stderr kings ci-secret claude-token
  # Then
  assert_failure 1
  fake_assert_not_called gh
}

@test "github-webhook refuses a URL that is not https" {
  # Given
  sed -i.bak 's#https://#http://#' "$KINGS_HOME/config.env"
  # When
  run --separate-stderr kings ci-secret github-webhook
  # Then
  assert_failure 1
  [[ "$stderr" == *"https://"* ]]
  fake_assert_not_called openssl
}
