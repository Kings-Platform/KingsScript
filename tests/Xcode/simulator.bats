# Scripts/Xcode/Simulator/simulator.sh: `kings xcode-simulator [device]`, boots a device and opens Simulator.
# xcrun and open are fakes: no simulator is touched.
#
# Scenario map:
#   no device       only opens Simulator; xcrun not called
#   device          boots it, then opens Simulator
#   already booted  xcrun fails with "current state: Booted" -> still opens, exit 0
#   unknown device  xcrun fails otherwise -> exit 1 with the hint, Simulator not opened
#   no Simulator    open fails -> exit 1

load ../helpers/common

@test "xcode-simulator without a device only opens Simulator" {
  # Given
  fake_install xcrun
  fake_install open
  # When
  run --separate-stderr kings xcode-simulator
  # Then
  assert_success
  [[ "$stderr" == *"Simulator open"* ]] || false
  fake_assert_not_called xcrun
  fake_assert_called open "-a Simulator"
}

@test "xcode-simulator boots the device and then opens Simulator" {
  # Given
  fake_install xcrun
  fake_install open
  # When
  run --separate-stderr kings xcode-simulator "iPhone 15"
  # Then
  assert_success
  [[ "$stderr" == *"Simulator open: iPhone 15"* ]] || false
  fake_assert_called xcrun "simctl boot iPhone 15"
  fake_assert_called open "-a Simulator"
}

@test "xcode-simulator accepts a device that is already booted" {
  # Given
  fake_returns xcrun --stderr "Unable to boot device in current state: Booted" --exit 149
  fake_install open
  # When
  run --separate-stderr kings xcode-simulator "iPhone 15"
  # Then
  assert_success
  fake_assert_called open "-a Simulator"
}

@test "xcode-simulator with an unknown device exits 1 and does not open Simulator" {
  # Given
  fake_returns xcrun --stderr "Invalid device: nope" --exit 164
  fake_install open
  # When
  run -1 --separate-stderr kings xcode-simulator nope
  # Then
  [[ "$stderr" == *"Couldn't boot 'nope'"* ]] || false
  fake_assert_not_called open
}

@test "xcode-simulator exits 1 when Simulator can't be opened" {
  # Given
  fake_returns open --exit 1
  # When
  run -1 --separate-stderr kings xcode-simulator
  # Then
  [[ "$stderr" == *"Simulator not found"* ]] || false
}
