# Scripts/Core/notify.sh: only passes title and message to osascript; one test per function.

load ../helpers/common

setup() {
  common_setup
  fake_reads_stdin osascript
  . "$SCRIPTS_DIR/Core/notify.sh"
}

@test "notify_banner passes title and message to a notification script" {
  # Given / When
  notify_banner "T 'q'" "M"
  # Then
  fake_assert_called osascript "- T 'q' M"
  run fake_stdin osascript 1
  assert_output --partial "display notification"
}

@test "notify_alert passes title and message to an alert script" {
  # Given / When
  notify_alert "T" "M"
  # Then
  fake_assert_called osascript "- T M"
  run fake_stdin osascript 1
  assert_output --partial "display alert"
}

@test "notify_dialog passes title and message to a dialog script" {
  # Given / When
  notify_dialog "T" "M"
  # Then
  fake_assert_called osascript "- T M"
  run fake_stdin osascript 1
  assert_output --partial "display dialog"
}
