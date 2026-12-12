# Scripts/Design/OpenDesign/open-design.sh: the dispatcher (`kings open-design <subcommand>`).
#
# Scenario map of the whole command (the other files in this folder cover each area):
#
#   dispatcher       no subcommand / unknown subcommand                    -> usage, exit 1      (usage.bats)
#   requirements     KINGS_OD_DIR unset; each of curl, jq, node, pnpm, git missing;
#                    od.mjs missing from the checkout                      -> exit 1 + message   (requirements.bats)
#                    start with the daemon already up, and stop, skip the checks
#   start            daemon already answering /api/health                  -> info, nothing started
#                    web launcher already alive (pid file)                 -> info, nothing started
#                    fresh start: node od.mjs --no-open in the checkout, pid file, log, waits for health
#                    daemon never answers within 60 polls                  -> exit 1
#                    --web: pnpm tools-dev run web; URL read from the log; no URL in 60 polls -> exit 1
#                    log folder created on a fresh install                                      (start.bats)
#   stop             nothing listening and no launcher                     -> info, stale pid file removed
#                    daemon listening                                      -> killed, success
#                    launcher + children + daemon                          -> launcher tree first, pid file removed
#                    port still busy after 20 polls                        -> exit 1
#                    launcher alive, no listener                           -> launcher stopped    (stop.bats)
#   status           daemon running / web UI running / not running
#                    origin: up to date / N behind / fetch fails / no upstream                   (status.bats)
#   update           daemon not running: fetch, pull, install, build, version line, no restart
#                    daemon running: stop, update, start again
#                    git fetch / pull / pnpm install / daemon build each fail -> exit 1, later steps skipped
#                    port stuck during the stop                            -> exit 1, nothing pulled (update.bats)
#   projects         daemon down -> exit 1; list as id<TAB>name; empty list; the API failing -> exit 1
#                                                                                                (projects.bats)
#   run arguments    --project / --prompt missing, an option without a value, unknown option,
#                    prompt file missing, --conversation with --new-conversation, --timeout not
#                    a number, --timeout 0                                                       (run-args.bats)
#   run              daemon down -> started first; project by name / by id / created (lowercase uuid);
#                    conversation reused / created (default title from the file, --new-conversation);
#                    the daemon refusing the run, the project, the conversation;
#                    run polled queued -> running -> done; --timeout expiring -> exit 124;
#                    follow-up run chained by the daemon is waited for; a conversation that can't be
#                    read -> exit 1 (never loops); reply from content or from text events, <od-done>
#                    stripped; only files written since the start listed; failed/canceled -> exit 1
#                    but the result is still printed; custom KINGS_OD_PORT                        (run.bats)

load ../../helpers/common
load helpers

@test "open-design without a subcommand exits 1 with usage and calls nothing" {
  # Given no arguments
  # When
  run --separate-stderr kings open-design
  # Then
  assert_failure 1
  assert_equal "$output" ""
  [[ "$stderr" == *"Usage: kings open-design start [--web] | stop | status | update | projects | run"* ]]
  fake_assert_not_called curl
  fake_assert_not_called node
  fake_assert_not_called git
}

@test "open-design with an unknown subcommand exits 1 with usage and calls nothing" {
  # Given a subcommand the script doesn't have
  # When
  run --separate-stderr kings open-design restart
  # Then
  assert_failure 1
  assert_equal "$output" ""
  [[ "$stderr" == *"Usage: kings open-design"* ]]
  fake_assert_not_called curl
  fake_assert_not_called node
}
