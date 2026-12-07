#!/bin/bash
# `kings chrome <action> [args...]`: actions on the user's Google Chrome. Today: history-clean.

CHROME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$CHROME_DIR/../Core/print.sh"

action="${1:-}"
[ $# -gt 0 ] && shift

case "$action" in
  history-clean) exec python3 "$CHROME_DIR/History/history-clean.py" "$@" ;;
  *)
    print_error "Usage: kings chrome history-clean [--dry-run] [--quit] [--profile P] [--add TERM...]"
    exit 1
    ;;
esac
