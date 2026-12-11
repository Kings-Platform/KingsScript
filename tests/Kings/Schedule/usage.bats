# Scripts/Kings/Schedule/schedule.sh: usage and name errors of every subcommand.

load ../../helpers/common
load helpers

@test "schedule without a subcommand exits 1 with usage on stderr" {
  # Given no subcommand
  # When
  run -1 --separate-stderr kings schedule
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings schedule add"* ]]
  fake_assert_not_called launchctl
}

@test "schedule unknown subcommand exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings schedule frobnicate
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings schedule add"* ]]
}

@test "schedule subcommands that take a job name exit 1 with usage when it is missing" {
  # Given
  local sub
  for sub in run trigger resume logs check enable disable remove; do
    # When
    run -1 --separate-stderr kings schedule "$sub"
    # Then
    assert_output ""
    [[ "$stderr" == *"Usage: kings schedule add"* ]]
  done
  fake_assert_not_called launchctl
}

@test "schedule subcommands on an invalid job name exit 1 and name the rule" {
  # Given
  local name
  for name in Upper under_score -dash; do
    # When
    run -1 kings schedule run "$name"
    # Then
    assert_output --partial "Invalid job name '$name'"
  done
}

@test "schedule subcommands on an unknown job exit 1" {
  # Given no job
  local sub
  for sub in run trigger resume logs check enable disable remove; do
    # When
    run -1 kings schedule "$sub" ghost
    # Then
    assert_output --partial "No job named 'ghost'"
  done
  fake_assert_not_called launchctl
}
