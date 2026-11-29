#!/bin/bash
# `kings mail send|attachments|auth|status`: Gmail from the command line, as the account set in
# config.env (KINGS_MAIL_ACCOUNT). Setup and every option: README.md next to this script.

. "$KINGS_CORE/print.sh"
. "$KINGS_CORE/venv.sh"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV="$KINGS_HOME/venvs/mail"

usage() {
  print_error "Usage: kings mail send|attachments|auth|status [options] (kings mail <subcommand> --help)"
  exit 1
}

case "$1" in
  send | attachments | auth | status) ;;
  *) usage ;;
esac
ensure_venv "$VENV" "$HERE/requirements.txt" mail
exec "$VENV/bin/python" "$HERE/gmail.py" "$@"
