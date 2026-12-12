#!/bin/bash
# `kings ai-session <name> [--dir DIR] [--resume SESSION_ID]`: starts a Claude Code session in a
# detached tmux session with Remote Control on, so it can be driven from claude.ai or the phone.
# The tmux session and the Remote Control title share the name. --resume reopens an existing
# conversation instead of starting a new one. Every session is recorded for `kings ai-resume`.

. "$KINGS_CORE/print.sh"
. "$(dirname "${BASH_SOURCE[0]}")/registry.sh"

NAME=""
DIR="$PWD"
RESUME=""
SESSION_ID=""

usage() {
  print_error "Usage: kings ai-session <name> [--dir DIR] [--resume SESSION_ID]"
  exit 1
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --dir) [ $# -ge 2 ] || usage; DIR="$2"; shift 2 ;;
      --resume) [ $# -ge 2 ] || usage; RESUME="$2"; shift 2 ;;
      -*) usage ;;
      *) [ -z "$NAME" ] && NAME="$1" || usage; shift ;;
    esac
  done
  [ -n "$NAME" ] || usage
}

require_tools() {
  command -v tmux > /dev/null || { print_error "tmux not found"; exit 1; }
  command -v claude > /dev/null || { print_error "Claude Code not found (the claude command)"; exit 1; }
  [ -d "$DIR" ] || { print_error "Folder not found: $DIR"; exit 1; }
}

session_id() {
  tmux_name_of "$NAME"
}

# A second session with the same name would hide the first one behind `tmux attach`.
refuse_existing() {
  tmux has-session -t "=$(session_id)" 2> /dev/null || return 0
  print_error "A tmux session named '$(session_id)' already exists — attach with: tmux attach -t $(session_id)"
  exit 1
}

start_session() {
  # Long-lived sessions never update themselves: a running session that sees a newer version reinstalls the
  # binary in place on every check, which breaks scheduled jobs running at that moment. Update claude once a day
  # instead, never from inside a long-lived session.
  # A new session gets its id up front, so it can be recorded without digging through Claude's files.
  local cmd
  if [ -n "$RESUME" ]; then
    SESSION_ID="$RESUME"
    printf -v cmd 'env DISABLE_AUTOUPDATER=1 claude --resume %q --remote-control %q' "$RESUME" "$NAME"
  else
    SESSION_ID="$(uuidgen | tr 'A-Z' 'a-z')"
    printf -v cmd 'env DISABLE_AUTOUPDATER=1 claude --session-id %q --remote-control %q' "$SESSION_ID" "$NAME"
  fi
  # The command changes directory itself: a long-running tmux server has been seen to ignore -c, leaving the
  # pane in a directory Claude refuses to start from.
  printf -v cmd 'cd %q && %s' "$DIR" "$cmd"
  tmux new-session -d -s "$(session_id)" -c "$DIR" "$cmd"
}

# Claude exits right away on a bad flag or session id; the tmux session dies with it.
confirm_running() {
  sleep 2
  tmux has-session -t "=$(session_id)" 2> /dev/null && return
  print_error "The session stopped right after starting — run the command by hand in $DIR to see why"
  exit 1
}

# Resuming a large conversation stops on a "Resume / Start a new conversation" menu, with Resume
# selected; nobody is attached to answer it. The Remote Control link means no menu came up.
accept_resume_menu() {
  [ -n "$RESUME" ] || return 0
  local screen _
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    screen="$(tmux capture-pane -p -t "=$(session_id):" 2> /dev/null)"
    case "$screen" in
      *"Start a new conversation"*) tmux send-keys -t "=$(session_id):" Enter; return ;;
      *"claude.ai/code/session_"*) return ;;
    esac
    sleep 1
  done
}

record_session() {
  registry_set "$NAME" "$(cd "$DIR" && pwd)" "$SESSION_ID"
}

parse_args "$@"
require_tools
refuse_existing
start_session
confirm_running
accept_resume_menu
record_session
print_success "Session '$NAME' running in $DIR"
printf 'tmux attach -t %s\n' "$(session_id)"
