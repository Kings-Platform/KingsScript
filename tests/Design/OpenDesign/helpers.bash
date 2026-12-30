#!/bin/bash
# Shared by the open-design tests (Scripts/Design/OpenDesign/open-design.sh).
# Each .bats loads ../../helpers/common first, then this file.
#
# Fakes (all record to $FAKE_LOG/<tool>.calls, the same format as tests/fakes/fake):
#   curl     the daemon's HTTP API: answers from route files under $OD_STATE/routes (route, route_seq,
#            route_after below) and fails like `curl -f` (exit 22) for a route nobody set. Request
#            bodies are kept compact in $FAKE_LOG/curl.bodies as "METHOD /path {json}".
#   git, pnpm, node   answer by argument word: fail_on <tool> <word> makes any call containing that
#            word exit 1, tool_prints <tool> <word> <text> sets its stdout; hook_on runs a script.
#   lsof     the "listener" on the port: a real, idle process (daemon_up), so stop really kills it.
#   pgrep    children of a pid, from $OD_STATE/children.<pid> (children_of).
#   sleep    never waits: the polling loops run at full speed and the calls are counted.
#   uuidgen  fixed id.
# jq stays real: the script's JSON handling is part of what is under test.

setup() {
  ORIGINAL_PATH="$PATH"
  common_setup
  export KINGS_OD_DIR="$BATS_TEST_TMPDIR/od"
  unset KINGS_OD_PORT
  export OD_STATE="$BATS_TEST_TMPDIR/od-state"
  export OD_PID_FILE="$KINGS_HOME/open-design.pid"
  export OD_LOG="$KINGS_HOME/logs/open-design.log"
  REAL_SLEEP="$(command -v sleep)"
  export REAL_SLEEP
  mkdir -p "$OD_STATE/routes" "$OD_STATE/fail" "$OD_STATE/out" "$OD_STATE/hook" "$FAKE_LOG"
  mkdir -p "$KINGS_OD_DIR/apps/daemon/bin"
  : > "$KINGS_OD_DIR/apps/daemon/bin/od.mjs"
  printf '{"name":"open-design","version":"1.0.0"}\n' > "$KINGS_OD_DIR/package.json"
  install_curl_stub
  install_word_stub git
  install_word_stub pnpm
  install_word_stub node
  install_lsof_stub
  install_pgrep_stub
  fake_install sleep
  fake_returns uuidgen --stdout "ABCDEF12-3456-7890-ABCD-EF1234567890"
}

teardown() {
  local pid
  if [ -f "$OD_STATE/pids" ]; then
    while read -r pid; do
      kill -9 "$pid" 2> /dev/null || true
    done < "$OD_STATE/pids"
  fi
  common_teardown
}

# --- stubs -----------------------------------------------------------------------------------------------

install_curl_stub() {
  cat > "$FAKE_BIN/curl" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_LOG/curl.calls"
method=GET url="" body=""
while [ $# -gt 0 ]; do
  case "$1" in
    -X) method="$2"; shift 2 ;;
    -d) body="$2"; shift 2 ;;
    -H | --max-time) shift 2 ;;
    http*) url="$1"; shift ;;
    *) shift ;;
  esac
done
path="/${url#http://127.0.0.1:*/}"
printf '%s %s\n' "$method" "$path" >> "$FAKE_LOG/curl.requests"
[ -n "$body" ] && printf '%s %s %s\n' "$method" "$path" "$(printf '%s' "$body" | jq -c .)" >> "$FAKE_LOG/curl.bodies"
key="${method}_${path//\//_}"
dir="$OD_STATE/routes"
alive() {
  [ -n "$1" ] && kill -0 "$1" 2> /dev/null && [ "$(ps -o stat= -p "$1" 2> /dev/null | cut -c1)" != Z ]
}
# The health route follows the daemon: a live listener answers, a dead one doesn't, and a daemon
# that "starts" later answers once node was called.
if [ "$path" = /api/health ]; then
  up=0
  if [ -f "$OD_STATE/listener" ]; then
    alive "$(cat "$OD_STATE/listener")" && up=1
  fi
  if [ "$up" -eq 0 ] && [ -f "$OD_STATE/health.when-started" ] && [ -s "$FAKE_LOG/node.calls" ]; then up=1; fi
  if [ "$up" -eq 0 ] && [ ! -f "$OD_STATE/listener" ] && [ ! -f "$OD_STATE/health.when-started" ]; then up=1; fi
  [ "$up" -eq 1 ] || exit 22
fi
n=$(($(cat "$dir/$key.count" 2> /dev/null || printf 0) + 1))
printf '%s' "$n" > "$dir/$key.count"
if [ -f "$dir/$key.after" ] && [ "$n" -le "$(cat "$dir/$key.after")" ]; then exit 22; fi
if [ -f "$dir/$key.1" ]; then
  i="$n"
  while [ "$i" -gt 0 ] && [ ! -f "$dir/$key.$i" ]; do i=$((i - 1)); done
  cat "$dir/$key.$i"
  exit 0
fi
[ -f "$dir/$key" ] || exit 22
cat "$dir/$key"
STUB
  chmod +x "$FAKE_BIN/curl"
}

install_word_stub() {
  cat > "$FAKE_BIN/$1" <<'STUB'
#!/bin/bash
tool="$(basename "$0")"
printf '%s\n' "$*" >> "$FAKE_LOG/$tool.calls"
printf '%s\n' "$PWD" >> "$FAKE_LOG/$tool.pwd"
rc=0 printed=0
[ -x "$OD_STATE/hook/$tool" ] && "$OD_STATE/hook/$tool"
for word in "$@"; do
  [ -x "$OD_STATE/hook/$tool.$word" ] && "$OD_STATE/hook/$tool.$word"
  [ -f "$OD_STATE/fail/$tool.$word" ] && rc=1
  if [ "$printed" -eq 0 ] && [ -f "$OD_STATE/out/$tool.$word" ]; then
    cat "$OD_STATE/out/$tool.$word"
    printed=1
  fi
done
exit "$rc"
STUB
  chmod +x "$FAKE_BIN/$1"
}

install_lsof_stub() {
  cat > "$FAKE_BIN/lsof" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_LOG/lsof.calls"
# Gives a killed process a moment to finish dying before the next look.
"$REAL_SLEEP" 0.01
[ -f "$OD_STATE/listener" ] || exit 1
pid="$(cat "$OD_STATE/listener")"
if kill -0 "$pid" 2> /dev/null && [ "$(ps -o stat= -p "$pid" 2> /dev/null | cut -c1)" != Z ]; then
  printf '%s\n' "$pid"
else
  exit 1
fi
STUB
  chmod +x "$FAKE_BIN/lsof"
}

install_pgrep_stub() {
  cat > "$FAKE_BIN/pgrep" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_LOG/pgrep.calls"
[ -f "$OD_STATE/children.$2" ] && cat "$OD_STATE/children.$2"
exit 0
STUB
  chmod +x "$FAKE_BIN/pgrep"
}

# --- the daemon's world ----------------------------------------------------------------------------------

# route <METHOD> <path> <json>: what the daemon answers to that request.
route() {
  local key="$1_${2//\//_}"
  printf '%s\n' "$3" > "$OD_STATE/routes/$key"
}

# route_seq <METHOD> <path> <json>...: successive answers; the last one repeats.
route_seq() {
  local key="$1_${2//\//_}" i=1
  shift 2
  for body in "$@"; do
    printf '%s\n' "$body" > "$OD_STATE/routes/$key.$i"
    i=$((i + 1))
  done
}

# route_after <METHOD> <path> <n>: the first n requests fail before the route answers.
route_after() {
  printf '%s' "$3" > "$OD_STATE/routes/$1_${2//\//_}.after"
}

# request_count "<METHOD> <path>": how many times the daemon was asked.
request_count() {
  if [ -f "$FAKE_LOG/curl.requests" ]; then grep -cxF -- "$1" "$FAKE_LOG/curl.requests" || true; else printf 0; fi
}

# The body sent in the n-th request to "<METHOD> <path>" (compact JSON).
request_body() {
  grep -F -- "$1 " "$FAKE_LOG/curl.bodies" | sed -n "${2:-1}p" | cut -d' ' -f3-
}

# The launched daemon or launcher runs in the background: waits until the tool recorded its call.
wait_for_call() {
  local i
  for i in $(seq 1 100); do
    [ -s "$FAKE_LOG/$1.calls" ] && return 0
    "$REAL_SLEEP" 0.05
  done
  return 1
}

# A real, idle process, so kill really has something to kill; ignore-term survives SIGTERM.
# The pid lands in SPAWNED_PID (not stdout: a subshell would lose the variable).
spawn_process() {
  if [ "${1:-}" = ignore-term ]; then
    SPAWNED_PID="$(bash -c 'trap "" TERM; "$0" 300 > /dev/null 2>&1 3>&- & echo $!' "$REAL_SLEEP")"
  else
    SPAWNED_PID="$(bash -c '"$0" 300 > /dev/null 2>&1 3>&- & echo $!' "$REAL_SLEEP")"
  fi
  printf '%s\n' "$SPAWNED_PID" >> "$OD_STATE/pids"
}

pid_alive() {
  kill -0 "$1" 2> /dev/null && [ "$(ps -o stat= -p "$1" 2> /dev/null | cut -c1)" != Z ]
}

# A pid that no longer exists.
dead_pid() {
  bash -c 'echo $$'
}

# daemon_up [version]: a daemon listens on the port (LISTENER_PID) and answers /api/health.
daemon_up() {
  spawn_process "${2:-}"
  LISTENER_PID="$SPAWNED_PID"
  printf '%s' "$LISTENER_PID" > "$OD_STATE/listener"
  route GET /api/health "{\"version\":\"${1:-1.2.3}\"}"
}

# The daemon is down now and answers /api/health only after `node` was started.
daemon_starts_later() {
  route GET /api/health '{"version":"1.2.3"}'
  touch "$OD_STATE/health.when-started"
}

# A web launcher recorded in the pid file and alive (LAUNCHER_PID).
launcher_up() {
  spawn_process "${1:-}"
  LAUNCHER_PID="$SPAWNED_PID"
  mkdir -p "$KINGS_HOME"
  printf '%s\n' "$LAUNCHER_PID" > "$OD_PID_FILE"
}

# children_of <pid> <child>...
children_of() {
  local parent="$1"
  shift
  printf '%s\n' "$@" > "$OD_STATE/children.$parent"
}

# fail_on <tool> <word>: any call of the tool containing that argument exits 1.
fail_on() {
  : > "$OD_STATE/fail/$1.$2"
}

# tool_prints <tool> <word> <text>: stdout of a call containing that argument.
tool_prints() {
  printf '%s\n' "$3" > "$OD_STATE/out/$1.$2"
}

# hook_on <tool>[.<word>] <script-text>: runs when the tool is called (with that argument).
hook_on() {
  printf '#!/bin/bash\n%s\n' "$2" > "$OD_STATE/hook/$1"
  chmod +x "$OD_STATE/hook/$1"
}

# run_world: a project "demo" (p1) with a conversation (c1), a run (r1) that succeeds at once and
# one file written during the run.
run_world() {
  daemon_up
  route GET /api/projects '{"projects":[{"id":"p1","name":"demo"}]}'
  route POST /api/projects/p1/conversations '{"conversation":{"id":"c1"}}'
  route POST /api/runs '{"runId":"r1"}'
  route GET /api/runs/r1 '{"status":"succeeded"}'
  route GET /api/projects/p1/conversations/c1/messages \
    '{"messages":[{"role":"user","content":"hi","runStatus":"succeeded"},{"role":"assistant","content":"Done","runStatus":"succeeded"}]}'
  route GET /api/projects/p1/files \
    '{"files":[{"name":"new.html","localPath":"/work/new.html","mtime":99999999999999},{"name":"old.html","localPath":"/work/old.html","mtime":1000}]}'
  PROMPT="$BATS_TEST_TMPDIR/design-brief.md"
  printf 'Make a landing page\n' > "$PROMPT"
}

# A PATH where only the tools the script itself needs exist (not curl, jq, node, pnpm, git unless
# faked), so `command -v` can fail for a chosen tool. Prints the folder.
bare_path_without() {
  local box="$BATS_TEST_TMPDIR/toolbox" tool real
  mkdir -p "$box"
  for tool in bash cat date mkdir dirname basename awk sed grep tail head tr rm wc cut jq; do
    real="$(PATH="$ORIGINAL_PATH" command -v "$tool")" || continue
    [ "$tool" = "$1" ] || ln -sf "$real" "$box/$tool"
  done
  for tool in curl node pnpm git; do
    [ "$tool" = "$1" ] || ln -sf "$FAKE_BIN/$tool" "$box/$tool"
  done
  printf '%s' "$box"
}
