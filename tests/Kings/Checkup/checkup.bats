# Scripts/Kings/Checkup/checkup.sh: the runner. Tasks come from tasks.sh and the layers' checkup.sh
# (tasks.bats and log-archive.bats cover the core tasks themselves).
#
# Scenario map:
#
#   usage        unknown argument -> exit 1, usage on stderr, nothing runs, no lock left
#   first run    both core tasks run, core first; cache gets each task's period stamp and
#                checkup.last; exit 0; the log says each task is done
#   done today   checkup.last is today -> exit 0 at once: no task, no lock taken
#                checkup.last is an older day -> runs again
#   --force      ignores checkup.last and the period stamps; still records them
#   periods      daily / weekly / monthly stamps: same period -> skipped, other period -> runs;
#                a task cached for one period does not stop its siblings
#   invalid      unknown period -> error, counted as a failure, the other tasks still run
#   failure      task exits non-zero -> no stamp for it, checkup.last not set, exit code is the
#                number of failures; next run retries only the failed task
#   lock         fresh lock -> exit 0, nothing runs; lock older than 10 minutes -> taken over;
#                lock released after a clean run and after a failing one
#   task call    KINGS_CMD is checkup:<id>, stdin is /dev/null, no arguments from the runner
#                (the ai-update wrapper adds --auto itself)
#   layers       tasks get "<layer>:" as id prefix, LAYER_DIR is the layer; layers without a
#                checkup.sh are skipped; registry order; no layers at all is fine

load ../../helpers/common
load helpers

@test "checkup with an unknown argument exits 1 with usage" {
  # Given
  # When
  run --separate-stderr checkup --bogus
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Usage: kings checkup [--force]"* ]] || false
  [ -z "$(ran_order)" ]
  assert_not_exist "$KINGS_HOME/checkup.lock"
}

@test "checkup first run runs both core tasks in order and records them" {
  # Given a machine that never ran a checkup
  # When
  run checkup
  # Then
  assert_success
  [ "$(ran_order)" = "log-archive ai-update" ]
  [ "$(cache_value checkup.log-archive)" = "$(date +%Y-%m)" ]
  [ "$(cache_value checkup.ai-update)" = "$(date +%Y-%m-%d)" ]
  [ "$(cache_value checkup.last)" = "$(date +%Y-%m-%d)" ]
  run grep -c "Task ai-update done" "$(today_log)"
  assert_output "1"
}

@test "checkup already done today exits 0 without taking the lock or running tasks" {
  # Given
  mark_done checkup.last "$(date +%Y-%m-%d)"
  mkdir -p "$KINGS_HOME/checkup.lock"
  # When
  run checkup
  # Then
  assert_success
  [ -z "$(ran_order)" ]
}

@test "checkup runs again when the last run was another day" {
  # Given
  mark_done checkup.last "2001-01-01"
  # When
  run checkup
  # Then
  assert_success
  [ "$(ran_order)" = "log-archive ai-update" ]
  [ "$(cache_value checkup.last)" = "$(date +%Y-%m-%d)" ]
}

@test "checkup --force ignores checkup.last and the period stamps" {
  # Given everything already done for the day and the periods
  mark_done checkup.last "$(date +%Y-%m-%d)"
  mark_done checkup.log-archive "$(date +%Y-%m)"
  mark_done checkup.ai-update "$(date +%Y-%m-%d)"
  # When
  run checkup --force
  # Then
  assert_success
  [ "$(ran_order)" = "log-archive ai-update" ]
  [ "$(cache_value checkup.last)" = "$(date +%Y-%m-%d)" ]
}

@test "checkup skips a task already done in its period and runs the others" {
  # Given the monthly task done this month, last not yet set
  mark_done checkup.log-archive "$(date +%Y-%m)"
  # When
  run checkup
  # Then
  assert_success
  [ "$(ran_order)" = "ai-update" ]
}

@test "checkup runs a task whose stamp is from a previous period" {
  # Given
  mark_done checkup.log-archive "2001-01"
  mark_done checkup.ai-update "2001-01-01"
  # When
  run checkup
  # Then
  assert_success
  [ "$(ran_order)" = "log-archive ai-update" ]
  [ "$(cache_value checkup.log-archive)" = "$(date +%Y-%m)" ]
}

@test "checkup weekly task uses the ISO week as its stamp" {
  # Given
  make_layer demo 'checkup_task wk weekly "$LAYER_DIR/wk.sh"'
  make_task_stub "$BATS_TEST_TMPDIR/layers/demo/wk.sh" demo:wk
  # When
  run checkup
  # Then
  assert_success
  [ "$(cache_value checkup.demo:wk)" = "$(date +%G-W%V)" ]
}

@test "checkup weekly task done this week is skipped, one from another week runs" {
  # Given
  make_layer demo 'checkup_task wk weekly "$LAYER_DIR/wk.sh"'
  make_task_stub "$BATS_TEST_TMPDIR/layers/demo/wk.sh" demo:wk
  mark_done checkup.demo:wk "$(date +%G-W%V)"
  # When
  run checkup
  # Then
  assert_success
  [ -z "$(task_log demo:wk)" ]
  # Given a stamp from another week and a new day
  printf '%s\n' "checkup.demo:wk=1999-W01" > "$KINGS_HOME/cache.txt"
  # When
  run checkup
  # Then
  assert_success
  [ -n "$(task_log demo:wk)" ]
}

@test "checkup with an invalid period fails that task and still runs the others" {
  # Given
  make_layer demo 'checkup_task odd yearly "$LAYER_DIR/odd.sh"'
  make_task_stub "$BATS_TEST_TMPDIR/layers/demo/odd.sh" demo:odd
  # When
  run --separate-stderr checkup
  # Then
  assert_failure 1
  [[ "$stderr" == *"Checkup task demo:odd: invalid period 'yearly'"* ]] || false
  [ -z "$(task_log demo:odd)" ]
  [ "$(ran_order)" = "log-archive ai-update" ]
  [ -z "$(cache_value checkup.last)" ]
}

@test "checkup with a failing task exits with the failure count and records nothing for it" {
  # Given
  task_fails ai-update 7
  # When
  run --separate-stderr checkup
  # Then
  assert_failure 1
  [[ "$stderr" == *"Checkup task ai-update failed"* ]] || false
  [ -z "$(cache_value checkup.ai-update)" ]
  [ -n "$(cache_value checkup.log-archive)" ]
  [ -z "$(cache_value checkup.last)" ]
}

@test "checkup with two failing tasks exits 2" {
  # Given
  task_fails log-archive
  task_fails ai-update
  # When
  run checkup
  # Then
  assert_failure 2
  [ -z "$(cache_value checkup.last)" ]
}

@test "checkup after a failure retries only the failed task and then closes the day" {
  # Given a first run where ai-update failed
  task_fails ai-update
  checkup 2> /dev/null || true
  rm "$CK_LOG/_order"
  rm "$CK_LOG/ai-update.exit"
  # When
  run checkup
  # Then
  assert_success
  [ "$(ran_order)" = "ai-update" ]
  [ "$(cache_value checkup.last)" = "$(date +%Y-%m-%d)" ]
}

@test "checkup with a fresh lock exits 0 and runs nothing" {
  # Given another checkup running
  mkdir -p "$KINGS_HOME/checkup.lock"
  # When
  run checkup
  # Then
  assert_success
  [ -z "$(ran_order)" ]
  assert_exist "$KINGS_HOME/checkup.lock"
  [ -z "$(cache_value checkup.last)" ]
}

@test "checkup takes over a lock older than 10 minutes" {
  # Given a lock left by a crashed run
  mkdir -p "$KINGS_HOME/checkup.lock"
  touch -t 200101010000 "$KINGS_HOME/checkup.lock"
  # When
  run checkup
  # Then
  assert_success
  [ "$(ran_order)" = "log-archive ai-update" ]
}

@test "checkup releases the lock after a clean run and after a failing one" {
  # Given / When
  run checkup
  # Then
  assert_success
  assert_not_exist "$KINGS_HOME/checkup.lock"
  # Given
  rm "$KINGS_HOME/cache.txt"
  task_fails ai-update
  # When
  run checkup
  # Then
  assert_failure 1
  assert_not_exist "$KINGS_HOME/checkup.lock"
}

@test "checkup runs each task with its KINGS_CMD and stdin from /dev/null" {
  # Given
  # When
  run checkup
  # Then
  assert_success
  [ "$(task_log ai-update)" = "ai-update|checkup:ai-update|--auto|" ]
  [ "$(task_log log-archive)" = "log-archive|checkup:log-archive||" ]
}

@test "checkup runs layer tasks after the core ones with a layer prefix and LAYER_DIR" {
  # Given
  make_layer alpha 'echo "$LAYER_DIR" > "$CK_LOG/alpha-dir"'
  layer_task alpha sync daily
  # When
  run checkup
  # Then
  assert_success
  [ "$(ran_order)" = "log-archive ai-update alpha:sync" ]
  [ "$(task_log alpha:sync)" = "alpha:sync|checkup:alpha:sync||" ]
  [ "$(cat "$CK_LOG/alpha-dir")" = "$BATS_TEST_TMPDIR/layers/alpha" ]
  [ "$(cache_value checkup.alpha:sync)" = "$(date +%Y-%m-%d)" ]
}

@test "checkup layer tasks run in registry order and a layer without checkup.sh is skipped" {
  # Given
  make_layer alpha
  make_layer beta
  layer_task beta one daily
  make_layer gamma
  layer_task gamma two daily
  # When
  run checkup
  # Then
  assert_success
  [ "$(ran_order)" = "log-archive ai-update beta:one gamma:two" ]
}

@test "checkup layer task failing keeps the day open" {
  # Given
  make_layer alpha
  layer_task alpha sync daily
  task_fails alpha:sync
  # When
  run checkup
  # Then
  assert_failure 1
  [ -z "$(cache_value checkup.last)" ]
  [ -z "$(cache_value checkup.alpha:sync)" ]
}
