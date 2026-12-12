#!/bin/bash
# `kings open-design <start [--web]|stop|status|update|run|projects>`: drives a local OpenDesign
# checkout. `run --project <name|id> --prompt <file> [--conversation ID|--new-conversation TITLE]
# [--timeout S]` sends a prompt to its daemon and waits for the agent, printing the reply and the files it wrote.

. "$KINGS_CORE/print.sh"

# The OpenDesign checkout has no sensible default: it lives wherever each machine cloned it.
REPO="${KINGS_OD_DIR:-}"
PORT="${KINGS_OD_PORT:-7456}"
API="http://127.0.0.1:$PORT"
PID_FILE="$KINGS_HOME/open-design.pid"
LOG_FILE="$KINGS_LOG_DIR/open-design.log"
POLL_SECONDS=5
HEALTH_WAIT=60

usage() {
  print_error "Usage: kings open-design start [--web] | stop | status | update | projects | run --project P --prompt FILE [--conversation ID | --new-conversation TITLE] [--timeout S]"
  print_error "       kings open-design run --project <name|id> --prompt <file> [--conversation ID|--new-conversation TITLE] [--timeout S]"
  exit 1
}

require_tools() {
  local tool
  for tool in curl jq node pnpm git; do
    command -v "$tool" > /dev/null || { print_error "$tool not found"; exit 1; }
  done
  if [ -z "$REPO" ]; then
    print_error "KINGS_OD_DIR is not set: add the OpenDesign checkout to \$KINGS_HOME/config.env (see install/config.example.env)"
    exit 1
  fi
  [ -f "$REPO/apps/daemon/bin/od.mjs" ] || { print_error "OpenDesign not found at $REPO (check KINGS_OD_DIR)"; exit 1; }
}

# The daemon's version when it answers /api/health, empty otherwise.
daemon_version() {
  curl -sf --max-time 3 "$API/api/health" | jq -r '.version // empty' 2> /dev/null
}

# PID listening on the daemon port; also finds a daemon started outside this command.
listener_pid() {
  lsof -ti "tcp:$PORT" -sTCP:LISTEN 2> /dev/null | head -1
}

# JSON call against the daemon: api <method> <path> [json-body]; fails on an HTTP error.
api() {
  local method="$1" path="$2" body="${3:-}"
  if [ -n "$body" ]; then
    curl -sf --max-time 60 -X "$method" -H 'Content-Type: application/json' -d "$body" "$API$path"
  else
    curl -sf --max-time 60 -X "$method" "$API$path"
  fi
}

wait_for_health() {
  local i
  for ((i = 0; i < HEALTH_WAIT; i++)); do
    [ -n "$(daemon_version)" ] && return 0
    sleep 1
  done
  print_error "Daemon did not answer within ${HEALTH_WAIT}s; see $LOG_FILE"
  exit 1
}

# True while the process recorded by a `start` (the daemon, or the web launcher) is alive.
launcher_alive() {
  [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2> /dev/null
}

# The web launcher picks free ports and announces them in its log, so the URL comes from there.
wait_for_web() {
  local i url
  for ((i = 0; i < HEALTH_WAIT; i++)); do
    url="$(tail -n 40 "$LOG_FILE" | grep -o 'Web: *http[^ ]*' | tail -1 | sed 's/Web: *//')"
    [ -n "$url" ] && { print_success "OpenDesign web UI started at $url, logs in $LOG_FILE"; return 0; }
    sleep 1
  done
  print_error "Web UI did not come up within ${HEALTH_WAIT}s; see $LOG_FILE"
  exit 1
}

# Starts the daemon alone, or the web UI (which brings its own daemon on free ports) with --web.
cmd_start() {
  local web=0
  [ "${1:-}" = "--web" ] && web=1
  local version
  version="$(daemon_version)"
  if [ -n "$version" ]; then
    print_info "OpenDesign is already running (v$version, pid $(listener_pid))"
    return 0
  fi
  if launcher_alive; then
    print_info "OpenDesign web UI is already running (pid $(cat "$PID_FILE"))"
    return 0
  fi
  require_tools
  mkdir -p "$KINGS_LOG_DIR" "$KINGS_HOME"
  cd "$REPO" || exit 1
  if [ "$web" -eq 1 ]; then
    nohup pnpm tools-dev run web >> "$LOG_FILE" 2>&1 &
  else
    nohup node apps/daemon/bin/od.mjs --no-open >> "$LOG_FILE" 2>&1 &
  fi
  printf '%s\n' "$!" > "$PID_FILE"
  disown
  if [ "$web" -eq 1 ]; then
    wait_for_web
  else
    wait_for_health
    print_success "OpenDesign started (v$(daemon_version)) at $API, logs in $LOG_FILE"
  fi
}

# Kills the process tree under a pid, children first.
kill_tree() {
  local pid="$1" child
  for child in $(pgrep -P "$pid" 2> /dev/null); do
    kill_tree "$child"
  done
  kill "$pid" 2> /dev/null
}

cmd_stop() {
  local pid i
  pid="$(listener_pid)"
  if [ -z "$pid" ] && ! launcher_alive; then
    rm -f "$PID_FILE"
    print_info "OpenDesign is not running"
    return 0
  fi
  # The launcher (pnpm in --web mode) goes first so it can't respawn the daemon.
  if [ -f "$PID_FILE" ]; then
    kill_tree "$(cat "$PID_FILE")"
    rm -f "$PID_FILE"
  fi
  [ -n "$pid" ] && kill_tree "$pid"
  for ((i = 0; i < 20; i++)); do
    [ -z "$(listener_pid)" ] && { print_success "OpenDesign stopped"; return 0; }
    sleep 0.5
  done
  print_error "Port $PORT is still in use (pid $(listener_pid))"
  exit 1
}

# Commits the checkout is behind origin, after a fetch; empty when it can't tell.
commits_behind() {
  git -C "$REPO" fetch --quiet origin 2> /dev/null || return 0
  git -C "$REPO" rev-list --count "HEAD..@{upstream}" 2> /dev/null
}

cmd_status() {
  require_tools
  local version behind
  version="$(daemon_version)"
  if [ -n "$version" ]; then
    printf 'Daemon:  running (v%s, pid %s, %s)\n' "$version" "$(listener_pid)" "$API"
  else
    if launcher_alive; then
      printf 'Daemon:  web UI running (pid %s), daemon on a free port, not %s\n' "$(cat "$PID_FILE")" "$PORT"
    else
      printf 'Daemon:  not running\n'
    fi
  fi
  behind="$(commits_behind)"
  printf 'Repo:    %s @ %s (%s)\n' "$REPO" "$(git -C "$REPO" rev-parse --short HEAD)" "$(git -C "$REPO" rev-parse --abbrev-ref HEAD)"
  if [ -z "$behind" ]; then
    printf 'Origin:  could not compare (fetch failed or no upstream)\n'
  elif [ "$behind" -eq 0 ]; then
    printf 'Origin:  up to date\n'
  else
    printf 'Origin:  %s commit(s) behind\n' "$behind"
  fi
}

# The version recorded in the checkout, which is what a restart would run.
repo_version() {
  jq -r '.version' "$REPO/package.json"
}

# The built daemon is what od.mjs loads, so a pull without a rebuild keeps running the old code.
cmd_update() {
  require_tools
  local was_running=0 old_version new_version
  old_version="$(repo_version)"
  [ -n "$(daemon_version)" ] && was_running=1
  [ "$was_running" -eq 1 ] && cmd_stop
  cd "$REPO" || exit 1
  git fetch --quiet origin || { print_error "git fetch failed"; exit 1; }
  git pull --ff-only || { print_error "git pull --ff-only failed"; exit 1; }
  log_run pnpm install --frozen-lockfile || { print_error "pnpm install failed; see the log"; exit 1; }
  log_run pnpm --filter @open-design/daemon build || { print_error "Daemon build failed; see the log"; exit 1; }
  new_version="$(repo_version)"
  print_success "Updated: v$old_version -> v$new_version"
  [ "$was_running" -eq 1 ] && cmd_start
  return 0
}

cmd_projects() {
  require_tools
  [ -n "$(daemon_version)" ] || { print_error "OpenDesign is not running (kings open-design start)"; exit 1; }
  local list
  list="$(api GET /api/projects)" || { print_error "Could not list the projects"; exit 1; }
  jq -r '.projects[] | [.id, .name] | @tsv' <<< "$list"
}

parse_run_args() {
  PROJECT="" PROMPT_FILE="" CONVERSATION="" NEW_TITLE="" TIMEOUT=900
  while [ $# -gt 0 ]; do
    # `shift 2` fails without a value and would leave the loop spinning on the same argument.
    case "$1" in --project | --prompt | --conversation | --new-conversation | --timeout) [ $# -ge 2 ] || usage ;; esac
    case "$1" in
      --project) PROJECT="${2:-}"; shift 2 ;;
      --prompt) PROMPT_FILE="${2:-}"; shift 2 ;;
      --conversation) CONVERSATION="${2:-}"; shift 2 ;;
      --new-conversation) NEW_TITLE="${2:-}"; shift 2 ;;
      --timeout) TIMEOUT="${2:-}"; shift 2 ;;
      *) usage ;;
    esac
  done
  [ -n "$PROJECT" ] && [ -n "$PROMPT_FILE" ] || usage
  [ -f "$PROMPT_FILE" ] || { print_error "Prompt file not found: $PROMPT_FILE"; exit 1; }
  [ -n "$CONVERSATION" ] && [ -n "$NEW_TITLE" ] && { print_error "Use --conversation or --new-conversation, not both"; exit 1; }
  case "$TIMEOUT" in '' | *[!0-9]*) print_error "--timeout takes seconds"; exit 1 ;; esac
}

# Project id by name or id; creates the project when the name is new.
resolve_project() {
  local list
  list="$(api GET /api/projects)" || { print_error "Could not list the projects"; exit 1; }
  PROJECT_ID="$(jq -r --arg p "$PROJECT" '[.projects[] | select(.id == $p or .name == $p)][0].id // empty' <<< "$list")"
  [ -n "$PROJECT_ID" ] && return
  PROJECT_ID="$(uuidgen | tr 'A-Z' 'a-z')"
  api POST /api/projects "$(jq -n --arg id "$PROJECT_ID" --arg name "$PROJECT" '{id: $id, name: $name, skipDiscoveryBrief: true}')" > /dev/null \
    || { print_error "Could not create project '$PROJECT'"; exit 1; }
  print_info "Created project '$PROJECT' ($PROJECT_ID)"
}

# An existing conversation, or a new one titled after the prompt file by default.
resolve_conversation() {
  [ -n "$CONVERSATION" ] && return
  local title="${NEW_TITLE:-$(basename "${PROMPT_FILE%.*}")}"
  CONVERSATION="$(api POST "/api/projects/$PROJECT_ID/conversations" "$(jq -n --arg t "$title" '{title: $t}')" | jq -r '.conversation.id // empty')"
  [ -n "$CONVERSATION" ] || { print_error "Could not create the conversation"; exit 1; }
}

post_run() {
  local body
  body="$(jq -n --rawfile prompt "$PROMPT_FILE" --arg p "$PROJECT_ID" --arg c "$CONVERSATION" \
    '{agentId: "claude", message: $prompt, currentPrompt: $prompt, projectId: $p, conversationId: $c, sessionMode: "design"}')"
  RUN_ID="$(api POST /api/runs "$body" | jq -r '.runId // empty')"
  [ -n "$RUN_ID" ] || { print_error "The daemon refused the run"; exit 1; }
}

# Polls until the run leaves queued/running; exit 124 if --timeout passes first.
wait_for_run() {
  local waited=0
  local body
  while :; do
    body="$(api GET "/api/runs/$RUN_ID")" || { print_error "Could not read run $RUN_ID"; exit 1; }
    STATUS="$(jq -r '.status // "unknown"' <<< "$body")"
    case "$STATUS" in queued | running) ;; *) return 0 ;; esac
    if [ "$waited" -ge "$TIMEOUT" ]; then
      print_error "Run $RUN_ID still $STATUS after ${TIMEOUT}s"
      exit 124
    fi
    sleep "$POLL_SECONDS"
    waited=$((waited + POLL_SECONDS))
  done
}

# The daemon may chain a follow-up run after the one posted (the plan, then the work), so the
# conversation counts as done when no assistant message is still running and none was added
# since the last poll.
wait_for_conversation() {
  local seen=-1 count running
  while :; do
    MESSAGES="$(api GET "/api/projects/$PROJECT_ID/conversations/$CONVERSATION/messages")" \
      || { print_error "Could not read the conversation"; exit 1; }
    count="$(jq '.messages | length' <<< "$MESSAGES")"
    running="$(jq '[.messages[] | select(.runStatus == "queued" or .runStatus == "running")] | length' <<< "$MESSAGES")"
    [ "$running" -eq 0 ] && [ "$count" -eq "$seen" ] && return 0
    seen="$count"
    sleep "$POLL_SECONDS"
  done
}

# The last assistant message's text; the content field is empty when the agent streamed it as text events.
final_reply() {
  jq -r '[.messages[] | select(.role == "assistant")] | last
    | if (.content // "") != "" then .content else ([.events[]? | select(.kind == "text") | .text] | join("")) end' <<< "$MESSAGES" \
    | sed -e 's/<od-done[^>]*>//g' | sed -e '/./,$!d'
}

# Files whose mtime is at or after the run start, as "name<TAB>localPath".
changed_files() {
  api GET "/api/projects/$PROJECT_ID/files" | jq -r --argjson since "$STARTED_MS" \
    '.files[] | select((.mtime | tonumber) >= $since) | [.name, .localPath] | @tsv'
}

print_result() {
  printf 'Status: %s\nProject: %s\nConversation: %s\n\nReply:\n%s\n\nFiles:\n' "$STATUS" "$PROJECT_ID" "$CONVERSATION" "$(final_reply)"
  changed_files | while IFS=$'\t' read -r name path; do
    printf '  %s  %s\n' "$name" "$path"
  done
}

cmd_run() {
  parse_run_args "$@"
  require_tools
  [ -n "$(daemon_version)" ] || cmd_start
  resolve_project
  resolve_conversation
  STARTED_MS="$(($(date +%s) * 1000))"
  post_run
  print_info "Run $RUN_ID started; polling every ${POLL_SECONDS}s"
  wait_for_run
  wait_for_conversation
  print_result
  [ "$STATUS" = "succeeded" ] || { print_error "Run ended as $STATUS"; exit 1; }
}

case "${1:-}" in
  start) shift; cmd_start "$@" ;;
  stop) cmd_stop ;;
  status) cmd_status ;;
  update) cmd_update ;;
  run) shift; cmd_run "$@" ;;
  projects) cmd_projects ;;
  *) usage ;;
esac
