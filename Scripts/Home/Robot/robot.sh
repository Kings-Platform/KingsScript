#!/bin/bash
# `kings robot clean|dock|pause|resume|status|rooms|list`: a Tuya robot vacuum over the local
# network, no cloud and no app. Setup and the room command format: README.md next to this script.

. "$KINGS_CORE/print.sh"
. "$KINGS_CORE/venv.sh"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV="$KINGS_HOME/venvs/robot"

usage() {
  print_error "Usage: kings robot clean <room...>|clean --whole-map|set|dock|pause|resume|locate|status|rooms|list [--robot ID|ALIAS]"
  exit 1
}

case "$1" in
  clean | set | dock | pause | resume | locate | status | rooms | list | -h | --help) ;;
  *) usage ;;
esac
ensure_venv "$VENV" "$HERE/requirements.txt" robot
exec "$VENV/bin/python" "$HERE/robot.py" "$@"
