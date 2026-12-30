#!/bin/bash
# Shared by the AI session suites (registry, ai-session, ai-resume): the stubs of tmux, claude,
# uuidgen, sleep and pgrep, and the helpers that set the world they see.
# Load after helpers/common: `load ../../helpers/common` then `load helpers`.
#
#   tmux       stateful: one file per live session under $TMUX_STATE, so has-session answers what
#              new-session and kill-session did. Every call is logged to $FAKE_LOG/tmux.calls.
#   sleep      never waits; the polling loops of the scripts run at full speed.
#   claude     present on PATH only (the script never runs it; tmux would).

session_setup() {
  common_setup
  export KINGS_CORE="$SCRIPTS_DIR/Core"
  export TMUX_STATE="$BATS_TEST_TMPDIR/tmux-state"
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/claude"
  unset KINGS_AI_SESSION_SOURCE
  mkdir -p "$TMUX_STATE" "$FAKE_LOG" "$CLAUDE_CONFIG_DIR/sessions"
  install_tmux_stub
  fake_install claude
  fake_install sleep
  fake_returns uuidgen --stdout "ABCDEF12-3456-7890-ABCD-EF1234567890"
}

install_tmux_stub() {
  cat > "$FAKE_BIN/tmux" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/tmux.calls"
cmd="\$1"; shift
target="" name="" shell_cmd=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    -t) target="\${2#=}"; target="\${target%:}"; shift 2 ;;
    -s) name="\$2"; shift 2 ;;
    -c | -F) shift 2 ;;
    -*) shift ;;
    *) shell_cmd="\$1"; shift ;;
  esac
done
case "\$cmd" in
  new-session)
    [ -f "$TMUX_STATE/die-on-new" ] && exit 0
    : > "$TMUX_STATE/session.\$name"
    printf '%s\n' "\$shell_cmd" > "$TMUX_STATE/command.\$name"
    ;;
  has-session) [ -f "$TMUX_STATE/session.\$target" ] ;;
  kill-session) rm -f "$TMUX_STATE/session.\$target" ;;
  list-panes)
    [ -f "$TMUX_STATE/session.\$target" ] || exit 1
    cat "$TMUX_STATE/pid.\$target" 2> /dev/null || printf '4242\n'
    ;;
  capture-pane) cat "$TMUX_STATE/screen.\$target" 2> /dev/null; true ;;
  send-keys) ;;
esac
STUB
  chmod +x "$FAKE_BIN/tmux"
}

# tmux_session <name> [pane pid]: a tmux session that is already running.
tmux_session() {
  : > "$TMUX_STATE/session.$1"
  [ -z "$2" ] || printf '%s\n' "$2" > "$TMUX_STATE/pid.$1"
}

# tmux_screen <name> <text>: what capture-pane shows for that session.
tmux_screen() {
  printf '%s\n' "$2" > "$TMUX_STATE/screen.$1"
}

# claude_pid_file <pid> <sessionId> <status>: the <pid>.json Claude keeps for a running process.
claude_pid_file() {
  printf '{"pid":%s,"sessionId":"%s","status":"%s","cwd":"/x"}\n' "$1" "$2" "$3" \
    > "$CLAUDE_CONFIG_DIR/sessions/$1.json"
}

# seed_registry <line>...: tab-separated lines as the local file holds them.
seed_registry() {
  mkdir -p "$KINGS_HOME"
  local line
  for line in "$@"; do
    printf '%b\n' "$line" >> "$KINGS_HOME/ai-sessions.tsv"
  done
}

registry_file() {
  printf '%s/ai-sessions.tsv' "$KINGS_HOME"
}

# use_source [list output]: a session source that records each call (calls under its name)
# and answers the given text to every call, `list` included.
use_source() {
  export KINGS_AI_SESSION_SOURCE="session-source"
  fake_returns session-source --stdout "${1:-}"
}

# A PATH with the basics the scripts use and neither tmux nor claude, from the real binaries.
minimal_path() {
  local bin="$BATS_TEST_TMPDIR/min-bin" t
  mkdir -p "$bin"
  for t in bash dirname date mkdir cat tr awk sed head mv rm env basename uname; do
    ln -sf "$(command -v "$t")" "$bin/$t"
  done
  printf '%s' "$bin"
}
