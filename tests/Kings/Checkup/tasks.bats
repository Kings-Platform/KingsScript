# Scripts/Kings/Checkup/tasks.sh: the registry of the core tasks. It is sourced by checkup.sh, so
# the test sources it with a checkup_task that only records what it receives.
#
# Scenario map:
#   registers    log-archive monthly -> Tasks/log-archive.sh, ai-update daily -> Tasks/ai-update.sh,
#                in that order, and nothing else
#   scripts      each registered script exists and is executable
# (the period handling and the run itself belong to checkup.bats)

load ../../helpers/common

registered() {
  CHECKUP_DIR="$SCRIPTS_DIR/Kings/Checkup" bash -c '
    checkup_task() { printf "%s %s %s\n" "$1" "$2" "$3"; }
    . "$CHECKUP_DIR/tasks.sh"'
}

@test "tasks registers the core tasks with their period and script, in order" {
  # Given
  # When
  run registered
  # Then
  assert_success
  assert_output "$(printf 'log-archive monthly %s/Kings/Checkup/Tasks/log-archive.sh\nai-update daily %s/Kings/Checkup/Tasks/ai-update.sh' "$SCRIPTS_DIR" "$SCRIPTS_DIR")"
}

@test "tasks registers only scripts that exist and can run" {
  # Given
  # When
  run registered
  # Then
  assert_success
  while read -r _ _ script; do
    [ -x "$script" ]
  done <<< "$output"
}
