# Scripts/AI/Session/ai-resume.sh: `kings ai-resume [--restart] [name...] | --forget <name>`.
#
# The script finds ai-session.sh next to itself, so the suite copies ai-resume.sh and registry.sh
# into a temp folder and puts the generic fake under the name ai-session.sh beside them: the calls
# to ai-session are recorded instead of starting anything (ai-session has its own suite).
# tmux, pgrep and sleep are the stubs of helpers.bash; Claude's <pid>.json files live under
# CLAUDE_CONFIG_DIR/sessions.
#
# Scenario map:
#   usage        unknown flag, --forget without a name
#   requirements no tmux
#   registry     empty: warns, exit 0
#   not running  ai-session with --dir and --resume id; empty id: without --resume;
#                result resumed on success, failed on failure
#   running      no --restart: "already running", not killed, result running;
#                newer live sessionId (pane pid or a pgrep child): registry updated;
#                same id: record untouched
#   --restart    idle: killed and resumed; busy, or no session file: left running, not killed
#   names        match the tmux name or the title; the others are skipped
#   --forget     by tmux name or title: line removed; unknown: exit 1; source failure: exit 1

load ../../helpers/common
load helpers

setup() {
  session_setup
  export RESUME_DIR="$BATS_TEST_TMPDIR/scripts"
  mkdir -p "$RESUME_DIR"
  cp "$SCRIPTS_DIR/AI/Session/ai-resume.sh" "$SCRIPTS_DIR/AI/Session/registry.sh" "$RESUME_DIR/"
  ln -sf "$FAKES_DIR/fake" "$RESUME_DIR/ai-session.sh"
  fake_install pgrep
}

ai_resume() {
  "$RESUME_DIR/ai-resume.sh" "$@"
}

@test "ai-resume with an unknown flag exits 1 with usage" {
  # Given
  # When
  run --separate-stderr ai_resume --bogus
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Usage: kings ai-resume"* ]]
  fake_assert_not_called ai-session.sh
}

@test "ai-resume --forget without a name exits 1 with usage" {
  # Given
  # When
  run --separate-stderr ai_resume --forget
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage: kings ai-resume"* ]]
}

@test "ai-resume without tmux exits 1 with the reason" {
  # Given a PATH with no tmux
  local bin
  bin="$(minimal_path)"
  # When
  run --separate-stderr env PATH="$bin" "$RESUME_DIR/ai-resume.sh"
  # Then
  assert_failure 1
  [[ "$stderr" == *"tmux not found"* ]]
}

@test "ai-resume with an empty registry warns and exits 0" {
  # Given no recorded session
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  [[ "$stderr" == *"No recorded sessions"* ]]
  fake_assert_not_called ai-session.sh
}

@test "ai-resume starts a session that is not running with its folder and id" {
  # Given one recorded session, tmux has nothing
  seed_registry "my-app\tmy app\t/work/app\tid-1"
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  fake_assert_called ai-session.sh "my app --dir /work/app --resume id-1"
  fake_assert_not_called pgrep
}

@test "ai-resume with an empty id starts a new conversation without --resume" {
  # Given a session added straight to the source, with no id
  seed_registry "my-app\tmy app\t/work/app\t"
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  fake_assert_called ai-session.sh "my app --dir /work/app"
}

@test "ai-resume resumes every recorded session" {
  # Given two sessions
  seed_registry "one\tone\t/1\ti1" "two\ttwo\t/2\ti2"
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  assert_equal "$(fake_calls ai-session.sh)" "$(printf 'one --dir /1 --resume i1\ntwo --dir /2 --resume i2')"
}

@test "ai-resume reports resumed to the source when ai-session succeeds" {
  # Given a source with one session
  use_source "$(printf 'my app\t/work/app\tid-1')"
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  fake_assert_called session-source "result my app resumed"
}

@test "ai-resume reports failed to the source when ai-session fails" {
  # Given a source with one session and an ai-session that fails
  use_source "$(printf 'my app\t/work/app\tid-1')"
  fake_returns ai-session.sh --exit 1
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  fake_assert_called session-source "result my app failed"
  ! grep -q "resumed" "$FAKE_LOG/session-source.calls"
}

@test "ai-resume leaves a running session alone and reports running" {
  # Given a running session
  use_source "$(printf 'my app\t/work/app\tid-1')"
  tmux_session "my-app"
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  [[ "$stderr" == *"my app: already running"* ]]
  fake_assert_not_called ai-session.sh
  ! grep -q '^kill-session' "$FAKE_LOG/tmux.calls"
  fake_assert_called session-source "result my app running"
}

@test "ai-resume updates the record when the live session moved to a newer id" {
  # Given a running session whose pane process reports another id
  seed_registry "my-app\tmy app\t/work/app\told-id"
  tmux_session "my-app" 7001
  claude_pid_file 7001 new-id busy
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  assert_equal "$(cat "$(registry_file)")" "$(printf 'my-app\tmy app\t/work/app\tnew-id')"
  fake_assert_not_called ai-session.sh
}

@test "ai-resume finds the live id in a child of the pane process" {
  # Given claude started by hand under a shell: the json belongs to the child pid
  seed_registry "my-app\tmy app\t/work/app\told-id"
  tmux_session "my-app" 7001
  fake_returns pgrep --stdout "7002"
  claude_pid_file 7002 child-id idle
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  fake_assert_called pgrep "-P 7001"
  grep -qF "$(printf 'my app\t/work/app\tchild-id')" "$(registry_file)"
}

@test "ai-resume with the same live id does not rewrite the record" {
  # Given the live id equals the recorded one
  use_source "$(printf 'my app\t/work/app\tid-1')"
  tmux_session "my-app" 7001
  claude_pid_file 7001 id-1 idle
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  ! grep -q '^set ' "$FAKE_LOG/session-source.calls"
}

@test "ai-resume running session with a newer id is also recorded in the source" {
  # Given a source and a live id that differs
  use_source "$(printf 'my app\t/work/app\told-id')"
  tmux_session "my-app" 7001
  claude_pid_file 7001 new-id idle
  # When
  run --separate-stderr ai_resume
  # Then
  assert_success
  fake_assert_called session-source "set my app /work/app new-id"
}

@test "ai-resume --restart kills an idle session and resumes it with the live id" {
  # Given a running, idle session on a newer id
  seed_registry "my-app\tmy app\t/work/app\told-id"
  tmux_session "my-app" 7001
  claude_pid_file 7001 new-id idle
  # When
  run --separate-stderr ai_resume --restart
  # Then
  assert_success
  fake_assert_called tmux "kill-session -t =my-app"
  fake_assert_called ai-session.sh "my app --dir /work/app --resume new-id"
}

@test "ai-resume --restart leaves a busy session running" {
  # Given a running session in the middle of a turn
  use_source "$(printf 'my app\t/work/app\tid-1')"
  tmux_session "my-app" 7001
  claude_pid_file 7001 id-1 busy
  # When
  run --separate-stderr ai_resume --restart
  # Then
  assert_success
  [[ "$stderr" == *"left running"* ]]
  ! grep -q '^kill-session' "$FAKE_LOG/tmux.calls"
  fake_assert_not_called ai-session.sh
  fake_assert_called session-source "result my app busy"
}

@test "ai-resume --restart leaves a session without a Claude file running" {
  # Given a running tmux session that holds no Claude process file
  seed_registry "my-app\tmy app\t/work/app\tid-1"
  tmux_session "my-app" 7001
  # When
  run --separate-stderr ai_resume --restart
  # Then
  assert_success
  [[ "$stderr" == *"busy or not a Claude session"* ]]
  ! grep -q '^kill-session' "$FAKE_LOG/tmux.calls"
  fake_assert_not_called ai-session.sh
}

@test "ai-resume --restart still starts a session that is not running" {
  # Given a recorded session that is down
  seed_registry "my-app\tmy app\t/work/app\tid-1"
  # When
  run --separate-stderr ai_resume --restart
  # Then
  assert_success
  fake_assert_called ai-session.sh "my app --dir /work/app --resume id-1"
}

@test "ai-resume with names resumes only the ones matching tmux name or title" {
  # Given three sessions
  seed_registry "my-app\tmy app\t/1\ti1" "two\tTwo Title\t/2\ti2" "three\tthree\t/3\ti3"
  # When one is named by tmux name and another by title
  run --separate-stderr ai_resume my-app "Two Title"
  # Then
  assert_success
  assert_equal "$(fake_calls ai-session.sh)" "$(printf 'my app --dir /1 --resume i1\nTwo Title --dir /2 --resume i2')"
}

@test "ai-resume with a name that matches nothing starts nothing" {
  # Given a session
  seed_registry "one\tone\t/1\ti1"
  # When
  run --separate-stderr ai_resume other
  # Then
  assert_success
  fake_assert_not_called ai-session.sh
}

@test "ai-resume --forget by tmux name removes the line" {
  # Given two sessions
  seed_registry "my-app\tmy app\t/1\ti1" "two\ttwo\t/2\ti2"
  # When
  run --separate-stderr ai_resume --forget my-app
  # Then
  assert_success
  [[ "$stderr" == *"Forgot 'my app'"* ]]
  assert_equal "$(cat "$(registry_file)")" "$(printf 'two\ttwo\t/2\ti2')"
}

@test "ai-resume --forget by title removes the line and tells the source" {
  # Given a source with the session
  use_source "$(printf 'my app\t/1\ti1')"
  # When
  run --separate-stderr ai_resume --forget "my app"
  # Then
  assert_success
  fake_assert_called session-source "forget my app"
  [ ! -s "$(registry_file)" ]
}

@test "ai-resume --forget of an unknown name exits 1" {
  # Given a session with another name
  seed_registry "one\tone\t/1\ti1"
  # When
  run --separate-stderr ai_resume --forget nope
  # Then
  assert_failure 1
  [[ "$stderr" == *"No recorded session named 'nope'"* ]]
  assert_equal "$(cat "$(registry_file)")" "$(printf 'one\tone\t/1\ti1')"
}

@test "ai-resume --forget when the source fails exits 1" {
  # Given a source that is down; the local copy still lists the session
  seed_registry "one\tone\t/1\ti1"
  use_source
  fake_returns session-source --exit 1
  # When
  run --separate-stderr ai_resume --forget one
  # Then
  assert_failure 1
  [[ "$stderr" == *"source couldn't forget 'one'"* ]]
}
