# Scripts/AI/Session/ai-session.sh: `kings ai-session <name> [--dir DIR] [--resume ID]`.
# Runs through `kings` with tmux, uuidgen and sleep faked (helpers.bash); claude only has to exist.
#
# Scenario map:
#   usage         no name, two names, unknown flag, --dir or --resume without a value: exit 1
#                 with usage, nothing called
#   requirements  tmux missing, claude missing, --dir folder missing: exit 1 with the reason
#   name taken    a tmux session with the same sanitized name: refused, new-session not called
#   new session   lowercase uuid, `cd <dir> &&`, DISABLE_AUTOUPDATER, --session-id/--remote-control,
#                 recorded with the absolute dir, attach hint printed
#   --resume      `--resume ID` command, recorded with that id; resume menu gets Enter; the
#                 Remote Control link on screen means no key is sent
#   dies at start the tmux session is gone after the wait: error, nothing recorded

load ../../helpers/common
load helpers

setup() {
  session_setup
  export WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK/app"
  cd "$WORK"
}

@test "ai-session without a name exits 1 with usage and calls nothing" {
  # Given no arguments
  # When
  run --separate-stderr kings ai-session
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Usage: kings ai-session"* ]]
  fake_assert_not_called tmux
}

@test "ai-session with two names exits 1 with usage" {
  # Given two names
  # When
  run --separate-stderr kings ai-session one two
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage: kings ai-session"* ]]
  fake_assert_not_called tmux
}

@test "ai-session with an unknown flag exits 1 with usage" {
  # Given
  # When
  run --separate-stderr kings ai-session one --bogus
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage: kings ai-session"* ]]
  fake_assert_not_called tmux
}

# A flag missing its value used to loop forever (shift 2 fails with one argument left).
@test "ai-session --dir and --resume without a value exit 1 with usage instead of hanging" {
  # Given each flag as the last argument
  local flag out="$BATS_TEST_TMPDIR/out" pid i status
  for flag in --dir --resume; do
    # When, with a watchdog for the hang
    "$SCRIPTS_DIR/main.sh" ai-session one "$flag" > /dev/null 2> "$out" &
    pid=$!
    for i in $(seq 1 50); do
      kill -0 "$pid" 2> /dev/null || break
      /bin/sleep 0.1
    done
    if kill -0 "$pid" 2> /dev/null; then
      kill "$pid"
      fail "ai-session one $flag never ended"
    fi
    # Then
    wait "$pid" && status=0 || status=$?
    assert_equal "$status" 1
    grep -q "Usage: kings ai-session" "$out"
  done
  fake_assert_not_called tmux
}

@test "ai-session without tmux exits 1 with the reason" {
  # Given a PATH with claude but no tmux
  local bin
  bin="$(minimal_path)"
  ln -sf "$FAKES_DIR/fake" "$bin/claude"
  # When
  run --separate-stderr env PATH="$bin" "$SCRIPTS_DIR/main.sh" ai-session one
  # Then
  assert_failure 1
  [[ "$stderr" == *"tmux not found"* ]]
}

@test "ai-session without claude exits 1 with the reason and starts nothing" {
  # Given a PATH with tmux but no claude
  local bin
  bin="$(minimal_path)"
  ln -sf "$FAKE_BIN/tmux" "$bin/tmux"
  # When
  run --separate-stderr env PATH="$bin" "$SCRIPTS_DIR/main.sh" ai-session one
  # Then
  assert_failure 1
  [[ "$stderr" == *"Claude Code not found"* ]]
  fake_assert_not_called tmux
}

@test "ai-session with a --dir that is not a folder exits 1" {
  # Given
  # When
  run --separate-stderr kings ai-session one --dir "$WORK/missing"
  # Then
  assert_failure 1
  [[ "$stderr" == *"Folder not found: $WORK/missing"* ]]
  fake_assert_not_called tmux
}

@test "ai-session refuses a name whose tmux session already exists" {
  # Given a running session under the sanitized name
  tmux_session "my-app"
  # When the same name comes with a space
  run --separate-stderr kings ai-session "my app" --dir "$WORK/app"
  # Then
  assert_failure 1
  [[ "$stderr" == *"already exists"* ]]
  [[ "$stderr" == *"tmux attach -t my-app"* ]]
  ! grep -q '^new-session' "$FAKE_LOG/tmux.calls"
  assert_file_not_exists "$(registry_file)"
}

@test "ai-session new session starts claude with a lowercase id and Remote Control" {
  # Given the defaults of setup
  # When
  run --separate-stderr kings ai-session "my app" --dir "$WORK/app"
  # Then the tmux session is created detached, in the dir, with the full command
  assert_success
  local call
  call="$(grep '^new-session' "$FAKE_LOG/tmux.calls")"
  [[ "$call" == "new-session -d -s my-app -c $WORK/app "* ]]
  local cmd
  cmd="$(cat "$TMUX_STATE/command.my-app")"
  [[ "$cmd" == "cd $WORK/app && env DISABLE_AUTOUPDATER=1 claude --session-id abcdef12-3456-7890-abcd-ef1234567890 --remote-control my\\ app" ]]
}

@test "ai-session records the session with the absolute dir and prints the attach hint" {
  # Given a relative --dir
  # When
  run --separate-stderr kings ai-session "my app" --dir app
  # Then
  assert_success
  assert_output "tmux attach -t my-app"
  [[ "$stderr" == *"Session 'my app' running in app"* ]]
  assert_equal "$(cat "$(registry_file)")" "$(printf 'my-app\tmy app\t%s\tabcdef12-3456-7890-abcd-ef1234567890' "$(cd "$WORK/app" && pwd)")"
}

@test "ai-session without --dir uses the current folder" {
  # Given
  # When
  run --separate-stderr kings ai-session one
  # Then
  assert_success
  local dir
  dir="$(cd "$WORK" && pwd)"
  grep -qF "$(printf 'one\tone\t%s\t' "$dir")" "$(registry_file)"
  [[ "$(cat "$TMUX_STATE/command.one")" == "cd $dir && "* ]]
}

@test "ai-session --resume reopens that id and records it" {
  # Given a screen with the Remote Control link, so no menu
  tmux_screen one "https://claude.ai/code/session_abc"
  # When
  run --separate-stderr kings ai-session one --dir "$WORK/app" --resume "old-id-9"
  # Then
  assert_success
  [[ "$(cat "$TMUX_STATE/command.one")" == *"claude --resume old-id-9 --remote-control one" ]]
  fake_assert_not_called uuidgen
  grep -qF "$(printf 'one\tone\t%s\told-id-9' "$(cd "$WORK/app" && pwd)")" "$(registry_file)"
}

@test "ai-session --resume on the resume menu presses Enter" {
  # Given the menu that waits for an answer
  tmux_screen one "Resume session
> Start a new conversation"
  # When
  run --separate-stderr kings ai-session one --dir "$WORK/app" --resume "old-id-9"
  # Then
  assert_success
  fake_assert_called tmux "send-keys -t =one: Enter"
}

@test "ai-session --resume with the Remote Control link on screen sends no keys" {
  # Given the session came up straight
  tmux_screen one "Remote Control active: https://claude.ai/code/session_xyz"
  # When
  run --separate-stderr kings ai-session one --dir "$WORK/app" --resume "old-id-9"
  # Then
  assert_success
  ! grep -q '^send-keys' "$FAKE_LOG/tmux.calls"
}

@test "ai-session --resume with a silent screen gives up after 15 polls and still records" {
  # Given a screen that never shows either text
  # When
  run --separate-stderr kings ai-session one --dir "$WORK/app" --resume "old-id-9"
  # Then
  assert_success
  [ "$(grep -c '^capture-pane' "$FAKE_LOG/tmux.calls")" = "15" ]
  ! grep -q '^send-keys' "$FAKE_LOG/tmux.calls"
  assert_file_exists "$(registry_file)"
}

@test "ai-session a new session never reads the screen" {
  # Given
  # When
  run --separate-stderr kings ai-session one --dir "$WORK/app"
  # Then
  assert_success
  ! grep -q '^capture-pane' "$FAKE_LOG/tmux.calls"
}

@test "ai-session that dies right after starting exits 1 and records nothing" {
  # Given claude exits at once, taking the tmux session with it
  : > "$TMUX_STATE/die-on-new"
  # When
  run --separate-stderr kings ai-session one --dir "$WORK/app"
  # Then
  assert_failure 1
  [[ "$stderr" == *"stopped right after starting"* ]]
  assert_file_not_exists "$(registry_file)"
  fake_assert_called sleep "2"
}
