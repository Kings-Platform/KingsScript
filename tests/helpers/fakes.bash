#!/bin/bash
# Fakes, the mocks of a script: tests/fakes/fake installed under a tool's name, first on PATH.
# Only the tools a test installs are faked; everything else (git, awk, sed) stays real.
#
#   fake_install <tool>                     the fake answers nothing and exits 0
#   fake_install_at <path>                  the same, at a fixed path (a venv's bin/pip)
#   fake_returns <tool> [--stdout file|text] [--stderr file|text] [--exit N]
#   fake_reads_stdin <tool>                 record what each call gets on stdin (fake_stdin)
#   fake_calls <tool>                       one line per call, the arguments
#   fake_stdin <tool> <n>                   what call n received on stdin
#   fake_assert_called <tool> [args]        called at least once (with exactly these args, if given)
#   fake_assert_not_called <tool>

FAKES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../fakes" && pwd)"

fake_install() {
  mkdir -p "$FAKE_BIN"
  ln -sf "$FAKES_DIR/fake" "$FAKE_BIN/$1"
}

fake_install_at() {
  mkdir -p "$(dirname "$1")"
  ln -sf "$FAKES_DIR/fake" "$1"
}

# A value that names an existing file is copied; anything else is the text itself.
_fake_answer() {
  if [ -f "$2" ]; then
    cp "$2" "$1"
  else
    printf '%s\n' "$2" > "$1"
  fi
}

fake_returns() {
  local tool="$1"
  shift
  fake_install "$tool"
  mkdir -p "$FAKE_LOG"
  while [ $# -gt 0 ]; do
    case "$1" in
      --stdout) _fake_answer "$FAKE_LOG/$tool.stdout" "$2" ;;
      --stderr) _fake_answer "$FAKE_LOG/$tool.stderr" "$2" ;;
      --exit) printf '%s\n' "$2" > "$FAKE_LOG/$tool.exit" ;;
      *)
        printf 'fake_returns: unknown option %s\n' "$1" >&2
        return 1
        ;;
    esac
    shift 2
  done
}

fake_calls() {
  [ -f "$FAKE_LOG/$1.calls" ] && cat "$FAKE_LOG/$1.calls"
  return 0
}

fake_reads_stdin() {
  fake_install "$1"
  mkdir -p "$FAKE_LOG"
  touch "$FAKE_LOG/$1.reads-stdin"
}

fake_stdin() {
  cat "$FAKE_LOG/$1.stdin.$2"
}

fake_assert_called() {
  if [ ! -s "$FAKE_LOG/$1.calls" ]; then
    printf '%s was not called\n' "$1" >&2
    return 1
  fi
  [ $# -lt 2 ] && return 0
  if ! grep -qxF -- "$2" "$FAKE_LOG/$1.calls"; then
    printf '%s was not called with: %s\ncalls:\n%s\n' "$1" "$2" "$(cat "$FAKE_LOG/$1.calls")" >&2
    return 1
  fi
}

fake_assert_not_called() {
  if [ -s "$FAKE_LOG/$1.calls" ]; then
    printf '%s was called:\n%s\n' "$1" "$(cat "$FAKE_LOG/$1.calls")" >&2
    return 1
  fi
}
