#!/bin/bash
# Repo-specific CI checks: install in a throwaway home, command lists in sync, routes that resolve,
# no fixed machine paths, and no file written inside the repo. Run from anywhere; exits 1 on any error.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MAIN="Scripts/main.sh"
HELP="Scripts/Kings/Help/help.sh"
README="README.md"
FAILED=0
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cd "$ROOT" || exit 1

# GitHub annotation when running in Actions, plain line otherwise.
fail() {
  local file="$1" message="$2"
  FAILED=1
  if [ -n "$GITHUB_ACTIONS" ]; then
    printf '::error file=%s::%s\n' "$file" "$message"
  else
    printf 'ERROR %s: %s\n' "$file" "$message" >&2
  fi
}

section() {
  printf '\n== %s\n' "$1"
}

# Lines of the core `case` in main.sh: `    name | alias) exec ...`.
core_routes() {
  sed -n '/^run_core_command()/,/^}/p' "$MAIN" | grep -E '^    [a-z][a-z0-9-]*( \|[^)]*)?\) exec '
}

# The first name of each route (aliases like -h are not separate commands).
main_commands() {
  core_routes | sed -E 's/^    ([a-z0-9-]+).*/\1/' | sort -u
}

# First word of each `row "..."` in the core part of help.sh.
help_commands() {
  sed -n '/^print_core_commands()/,/^}/p' "$HELP" \
    | sed -n -E 's/^  row "([a-z0-9-]+).*/\1/p' | sort -u
}

# First code span of each row in the two command tables, without a leading `kings `.
readme_commands() {
  awk '
    /^\| Command \| What it does \|/ || /^\| Area \| Command \| What it does \|/ { inside = 1; next }
    inside && !/^\|/ { inside = 0 }
    inside && /^\|---/ { next }
    inside { print }
  ' "$README" | sed -n -E 's/^[^`]*`(kings )?([a-z0-9-]+).*/\2/p' | sort -u
}

# Names routed in main.sh (list $1) but missing from list $2, as errors on file $3.
report_missing() {
  local name
  for name in $(comm -23 "$1" "$2"); do
    fail "$3" "'$name' is routed in $MAIN but missing here"
  done
}

check_install() {
  section "Install in a throwaway home"
  local home kings
  home="$(mktemp -d)"
  kings="$home/.kingsScripts/bin/kings"
  if ! HOME="$home" KINGS_HOME="" /bin/bash install/install.sh > "$WORK/install.log" 2>&1; then
    cat "$WORK/install.log"
    fail "install/install.sh" "install failed"
    rm -rf "$home"
    return
  fi
  if ! HOME="$home" KINGS_HOME="" "$kings" help > /dev/null 2> "$WORK/help.log"; then
    cat "$WORK/help.log"
    fail "$HELP" "'kings help' failed after install"
  fi
  # Unknown command: 127, the documented "command not found" of the dispatcher.
  HOME="$home" KINGS_HOME="" "$kings" ci-no-such-command > /dev/null 2>&1
  [ $? -eq 127 ] || fail "$MAIN" "an unknown command must exit 127"
  if ! HOME="$home" KINGS_HOME="" /bin/bash install/uninstall.sh > "$WORK/uninstall.log" 2>&1; then
    cat "$WORK/uninstall.log"
    fail "install/uninstall.sh" "uninstall failed"
  fi
  [ -e "$kings" ] && fail "install/uninstall.sh" "uninstall left bin/kings behind"
  rm -rf "$home"
}

check_command_sync() {
  section "Command lists in sync"
  main_commands > "$WORK/main"
  help_commands > "$WORK/help"
  readme_commands > "$WORK/readme"
  report_missing "$WORK/main" "$WORK/help" "$HELP"
  report_missing "$WORK/main" "$WORK/readme" "$README"
  local name
  for name in $(comm -13 "$WORK/main" "$WORK/help"); do
    fail "$HELP" "'$name' is listed but not routed in $MAIN"
  done
  for name in $(comm -13 "$WORK/main" "$WORK/readme"); do
    fail "$README" "'$name' is listed but not routed in $MAIN"
  done
  printf '%s commands routed\n' "$(wc -l < "$WORK/main" | tr -d ' ')"
}

check_routes() {
  section "Routes resolve"
  local line target
  while IFS= read -r line; do
    target="$(printf '%s\n' "$line" | sed -n -E 's/.*"\$SCRIPTS_DIR\/([^"]+)".*/\1/p')"
    if [ -z "$target" ]; then
      fail "$MAIN" "route without a \$SCRIPTS_DIR target: $line"
    elif [ ! -f "Scripts/$target" ]; then
      fail "$MAIN" "route to a missing file: Scripts/$target"
    # Scripts run straight by exec must be executable; python3/node ones are passed as arguments.
    elif printf '%s\n' "$line" | grep -q 'exec "\$SCRIPTS_DIR' && [ ! -x "Scripts/$target" ]; then
      fail "Scripts/$target" "routed by exec but not executable"
    fi
  done < <(core_routes)
}

# Comments, docs, `${VAR:-default}` config fallbacks and `case` patterns that detect a path are allowed.
check_fixed_paths() {
  section "No fixed machine paths"
  git grep -nE '/Users/|/opt/homebrew|\$HOME/Documents' -- Scripts install \
    ':!install/config.example.env' ':!*.md' ':!**/node_modules/**' > "$WORK/paths"
  local file line text
  while IFS=: read -r file line text; do
    case "$text" in
      *'${KINGS_'*':-'*) continue ;;
      *'/Users/*/'*')'*) continue ;;
    esac
    printf '%s\n' "$text" | grep -qE '^[[:space:]]*(#|//|\*)' && continue
    fail "$file" "fixed machine path at line $line: $(printf '%s' "$text" | sed -E 's/^[[:space:]]+//')"
  done < "$WORK/paths"
}

check_state() {
  section "Nothing written inside the repo"
  git status --porcelain > "$WORK/status-after"
  if ! cmp -s "$WORK/status-before" "$WORK/status-after"; then
    diff "$WORK/status-before" "$WORK/status-after"
    fail "." "the checks changed files inside the repo"
  fi
  # A CI checkout starts clean, so anything left there was written by a command.
  if [ -n "$CI" ] && [ -s "$WORK/status-after" ]; then
    cat "$WORK/status-after"
    fail "." "git status is not clean"
  fi
}

git status --porcelain > "$WORK/status-before"
check_install
check_command_sync
check_routes
check_fixed_paths
check_state

if [ "$FAILED" -ne 0 ]; then
  printf '\nRepo checks failed\n' >&2
  exit 1
fi
printf '\nRepo checks passed\n'
