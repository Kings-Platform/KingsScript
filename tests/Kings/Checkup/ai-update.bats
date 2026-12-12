# Scripts/Kings/Checkup/Tasks/ai-update.sh: the checkup task that hands over to `ai-update --auto`.
# The real ai-update.sh is replaced by a stub in a copy of the tree (helpers.bash).
#
# Scenario map:
#   hands over   runs AI/Update/ai-update.sh with exactly --auto
#   exit code    the result of ai-update is the task's result (0 and non-zero)

load ../../helpers/common
load helpers

@test "ai-update task runs ai-update with --auto only" {
  # Given
  # When
  run "$CK_SCRIPTS/Kings/Checkup/Tasks/ai-update.sh" < /dev/null
  # Then
  assert_success
  [ "$(task_log ai-update)" = "ai-update||--auto|" ]
}

@test "ai-update task fails with the exit code of ai-update" {
  # Given
  task_fails ai-update 3
  # When
  run "$CK_SCRIPTS/Kings/Checkup/Tasks/ai-update.sh" < /dev/null
  # Then
  assert_failure 3
}
