# Scripts/Kings/Schedule/schedule.sh: export.

load ../../helpers/common
load helpers

@test "schedule export without jobs prints nothing" {
  # Given no job
  # When
  run kings schedule export
  # Then
  assert_success
  assert_output ""
}

@test "schedule export prints one add line per job with every option it has" {
  # Given
  add_job daily --at 07:00 --days mon,fri --script "echo hi" --timeout 30 --notify "echo n" --on-start "echo s" --on-finish "echo f" --no-retry
  add_job poll --every 10 --ai "do it" --model opus --permission-mode plan --claude-args "--verbose"
  add_job chain --on-demand --script "true"
  # When
  run kings schedule export
  # Then
  assert_success
  assert_line --regexp "^kings schedule add daily --at 07:00 --days mon\\\\?,fri --script echo\\\\ hi --workdir .* --timeout 30 --notify echo\\\\ n --on-start echo\\\\ s --on-finish echo\\\\ f --no-retry --replace$"
  assert_line --regexp "^kings schedule add poll --every 10 --ai do\\\\ it --model opus --permission-mode plan --claude-args --verbose --workdir .* --timeout 3600 --replace$"
  assert_line --regexp "^kings schedule add chain --on-demand --script true --workdir .* --timeout 0 --replace$"
}

@test "schedule export adds a disable line for a disabled job" {
  # Given
  add_job job --at 07:00 --script "true"
  kings schedule disable job > /dev/null 2>&1
  # When
  run kings schedule export
  # Then
  assert_success
  assert_line "kings schedule disable job"
}

@test "schedule export replays into the same jobs" {
  # Given jobs with awkward text
  add_job a --at "07:00,14:00" --days weekdays --script "echo \"it's \$HOME\"; printf '%s' 'a b'" --notify "echo 'n o'" --no-retry
  add_job b --every 5 --ai "multi word prompt" --claude-args "--allowedTools Bash"
  kings schedule disable b > /dev/null 2>&1
  local exported line
  exported="$(kings schedule export)"
  kings schedule remove a > /dev/null 2>&1
  kings schedule remove b > /dev/null 2>&1
  # When the exported lines are run
  while IFS= read -r line; do eval "$line" > /dev/null 2>&1; done <<< "$exported"
  # Then
  assert_equal "$(kings schedule export)" "$exported"
}
