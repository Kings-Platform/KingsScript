#!/bin/bash
# `kings calendar list|create|delete|status`: Google Calendar events through a service account, for scripts and
# scheduled jobs that must run unattended. Setup and every option: README.md next to this script.

. "$KINGS_CORE/print.sh"
. "$KINGS_CORE/venv.sh"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV="$KINGS_HOME/venvs/calendar"

usage() {
  print_error "Usage: kings calendar list|create|delete|status [options] (kings calendar <subcommand> --help)"
  exit 1
}

case "$1" in
  list | create | delete | status) ;;
  *) usage ;;
esac
ensure_venv "$VENV" "$HERE/requirements.txt" calendar
exec "$VENV/bin/python" "$HERE/gcalendar.py" "$@"
