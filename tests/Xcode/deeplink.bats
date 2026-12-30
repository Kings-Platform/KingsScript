# Scripts/Xcode/Deeplink/deeplink.sh: `kings xcode-deeplink <url>`, opens a URL in the booted simulator.
# xcrun is a fake: no simulator is touched.
#
# Scenario map:
#   usage    no URL -> exit 1, usage on stderr, xcrun not called
#   happy    runs `xcrun simctl openurl booted <url>` and says it opened
#   failure  xcrun fails (no simulator booted, app missing) -> exit 1 with the hint, no success message

load ../helpers/common

@test "xcode-deeplink without a URL exits 1 with usage" {
  # Given
  fake_install xcrun
  # When
  run -1 --separate-stderr kings xcode-deeplink
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings xcode-deeplink <url>"* ]] || false
  fake_assert_not_called xcrun
}

@test "xcode-deeplink opens the URL in the booted simulator" {
  # Given
  fake_install xcrun
  # When
  run --separate-stderr kings xcode-deeplink "myapp://home?id=1"
  # Then
  assert_success
  assert_output ""
  [[ "$stderr" == *"Opened myapp://home?id=1"* ]] || false
  fake_assert_called xcrun "simctl openurl booted myapp://home?id=1"
}

@test "xcode-deeplink fails with a hint when the simulator rejects the URL" {
  # Given
  fake_returns xcrun --exit 1
  # When
  run -1 --separate-stderr kings xcode-deeplink myapp://home
  # Then
  [[ "$stderr" == *"Couldn't open myapp://home"* ]] || false
  [[ "$stderr" != *"Opened"* ]] || false
}
