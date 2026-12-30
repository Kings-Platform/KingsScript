#!/bin/bash
# Shared by every .bats file: a throwaway HOME, KINGS_HOME and ZDOTDIR per test, an empty fake
# bin folder first on PATH, the bats libraries and a `kings` that runs this checkout's main.sh.
# A file with its own setup calls common_setup first.

bats_require_minimum_version 1.5.0
bats_load_library bats-support
bats_load_library bats-assert
bats_load_library bats-file

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_ROOT="$(cd "$TESTS_DIR/.." && pwd)"
SCRIPTS_DIR="$REPO_ROOT/Scripts"
export TESTS_DIR REPO_ROOT SCRIPTS_DIR

. "$TESTS_DIR/helpers/fakes.bash"

common_setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export KINGS_HOME="$HOME/.kingsScripts"
  export ZDOTDIR="$HOME"
  export FAKE_LOG="$BATS_TEST_TMPDIR/fake-log"
  export FAKE_BIN="$BATS_TEST_TMPDIR/fake-bin"
  export PATH="$FAKE_BIN:$PATH"
  unset KINGS_CMD
  mkdir -p "$HOME" "$FAKE_BIN"
}

# Clean fakes for the next test, whatever this one left behind.
common_teardown() {
  rm -rf "$FAKE_LOG" "$FAKE_BIN"
}

setup() {
  common_setup
}

teardown() {
  common_teardown
}

kings() {
  "$SCRIPTS_DIR/main.sh" "$@"
}

# Today's log file, where print_* and log write.
today_log() {
  printf '%s/logs/%s.log' "$KINGS_HOME" "$(date +%Y-%m-%d)"
}

# path_without <tool>: sets PATH to the fake bin plus /usr/bin and /bin with <tool> left out, for a
# test of the "tool is missing" path (CI runners ship tools like gh and ffmpeg in /usr/bin, so the
# real PATH can't be trusted to lack them). -fn and no failure: /bin and /usr/bin overlap, and some
# entries are dangling or directory links.
path_without() {
  local bin="$BATS_TEST_TMPDIR/path-without-$1" dir tool
  mkdir -p "$bin"
  for dir in /usr/bin /bin; do
    for tool in "$dir"/*; do
      [ "${tool##*/}" = "$1" ] || ln -sfn "$tool" "$bin/${tool##*/}" 2> /dev/null || true
    done
  done
  PATH="$FAKE_BIN:$bin"
}
