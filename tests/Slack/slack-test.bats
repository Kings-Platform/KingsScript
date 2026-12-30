# Scripts/Slack/Test/slack-test.sh: `kings slack-test [channel_id]`, reads the last message of a channel
# and posts a reply. curl is a stub that answers from files (the real network is never reached) and
# the Keychain is the `security` fake. Skipped when jq is missing, since the script needs it.
#
# Scenario map:
#   usage      no channel (argument or KINGS_SLACK_CHANNEL) -> exit 1, usage, curl not called
#   token      neither env var nor Keychain -> exit 1; env var wins and the Keychain is not asked;
#              Keychain used when the env var is empty
#   happy      reads the channel with the token, posts a JSON body quoting the last message,
#              nothing about the token on stdout
#   no message empty channel -> quotes "(no messages)"
#   channel    the argument wins over KINGS_SLACK_CHANNEL; the variable is used without argument
#   failures   Slack answers ok=false on read or post -> exit 1 with Slack's error; no post after a failed read

load ../helpers/common

setup() {
  common_setup
  command -v jq > /dev/null || skip "jq is not installed"
  export SLACK_DIR="$BATS_TEST_TMPDIR/slack"
  mkdir -p "$SLACK_DIR" "$FAKE_LOG"
  unset KINGS_SLACK_CHANNEL
  export SLACK_BOT_TOKEN="xoxb-fake-token"
  fake_returns security --exit 44
  slack_answer history '{"ok":true,"messages":[{"text":"hello team"}]}'
  slack_answer post '{"ok":true}'
  install_curl_stub
}

# slack_answer <history|post> <body>: what the curl stub answers for that endpoint.
slack_answer() {
  printf '%s' "$2" > "$SLACK_DIR/$1.json"
}

# curl: records every call (curl.calls) and the -d body (curl.body), answers from $SLACK_DIR.
install_curl_stub() {
  cat > "$FAKE_BIN/curl" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/curl.calls"
while [ \$# -gt 0 ]; do
  case "\$1" in
    -d) printf '%s\n' "\$2" >> "$FAKE_LOG/curl.body" ;;
    */conversations.history*) cat "$SLACK_DIR/history.json" ;;
    */chat.postMessage) cat "$SLACK_DIR/post.json" ;;
  esac
  shift
done
STUB
  chmod +x "$FAKE_BIN/curl"
}

@test "slack-test without a channel exits 1 with usage" {
  # Given no argument and no KINGS_SLACK_CHANNEL
  # When
  run -1 --separate-stderr kings slack-test
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings slack-test <channel_id>"* ]] || false
  [ ! -f "$FAKE_LOG/curl.calls" ]
}

@test "slack-test without a token exits 1 and posts nothing" {
  # Given no env var and nothing in the Keychain
  unset SLACK_BOT_TOKEN
  # When
  run -1 --separate-stderr kings slack-test C123
  # Then
  [[ "$stderr" == *"SLACK_BOT_TOKEN not set"* ]] || false
  fake_assert_called security "find-generic-password -s kings -a SLACK_BOT_TOKEN -w"
  [ ! -f "$FAKE_LOG/curl.calls" ]
}

@test "slack-test reads the last message and posts a reply quoting it" {
  # Given the stubbed channel with one message
  # When
  run --separate-stderr kings slack-test C123
  # Then
  assert_success
  assert_output ""
  [[ "$stderr" == *"Last message: hello team"* ]] || false
  [[ "$stderr" == *"Message posted"* ]] || false
  [[ "$stderr" != *"xoxb-fake-token"* ]] || false
  [ "$(sed -n 1p "$FAKE_LOG/curl.calls")" = "-s https://slack.com/api/conversations.history?channel=C123&limit=1 -H Authorization: Bearer xoxb-fake-token" ]
  run jq -r '.channel + "|" + .text' "$FAKE_LOG/curl.body"
  assert_output "C123|Test OK — last message read: hello team"
}

@test "slack-test with an empty channel quotes (no messages)" {
  # Given
  slack_answer history '{"ok":true,"messages":[]}'
  # When
  run --separate-stderr kings slack-test C123
  # Then
  assert_success
  run jq -r '.text' "$FAKE_LOG/curl.body"
  assert_output "Test OK — last message read: (no messages)"
}

@test "slack-test takes the token from the Keychain when the env var is empty" {
  # Given
  export SLACK_BOT_TOKEN=""
  fake_returns security --stdout "xoxb-from-keychain" --exit 0
  # When
  run --separate-stderr kings slack-test C123
  # Then
  assert_success
  grep -q "Bearer xoxb-from-keychain" "$FAKE_LOG/curl.calls"
}

@test "slack-test with the env var does not ask the Keychain" {
  # Given SLACK_BOT_TOKEN set
  # When
  run --separate-stderr kings slack-test C123
  # Then
  assert_success
  fake_assert_not_called security
}

@test "slack-test uses KINGS_SLACK_CHANNEL when no argument is given" {
  # Given
  export KINGS_SLACK_CHANNEL="CFROMENV"
  # When
  run --separate-stderr kings slack-test
  # Then
  assert_success
  grep -q "channel=CFROMENV&limit=1" "$FAKE_LOG/curl.calls"
}

@test "slack-test argument wins over KINGS_SLACK_CHANNEL" {
  # Given
  export KINGS_SLACK_CHANNEL="CFROMENV"
  # When
  run --separate-stderr kings slack-test CARG
  # Then
  assert_success
  grep -q "channel=CARG&limit=1" "$FAKE_LOG/curl.calls"
}

@test "slack-test fails with Slack's error when the channel can't be read" {
  # Given
  slack_answer history '{"ok":false,"error":"channel_not_found"}'
  # When
  run -1 --separate-stderr kings slack-test C123
  # Then
  [[ "$stderr" == *"Couldn't read the channel: channel_not_found"* ]] || false
  [ "$(wc -l < "$FAKE_LOG/curl.calls" | tr -d ' ')" = "1" ]
}

@test "slack-test fails with Slack's error when the post is rejected" {
  # Given
  slack_answer post '{"ok":false,"error":"not_in_channel"}'
  # When
  run -1 --separate-stderr kings slack-test C123
  # Then
  [[ "$stderr" == *"Couldn't post the message: not_in_channel"* ]] || false
  [[ "$stderr" != *"Message posted"* ]] || false
}
