#!/bin/bash
# `kings video-edit <files|folders|links>... --name NAME [options]`: joins the clips in recording
# order, speeds them up and burns captions. Every option: README.md next to this script.

. "$KINGS_CORE/print.sh"
. "$KINGS_CORE/venv.sh"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV="$KINGS_HOME/venvs/video"

check_tools() {
  command -v ffmpeg > /dev/null && return
  print_error "ffmpeg is required: brew install ffmpeg"
  exit 1
}

check_tools
ensure_venv "$VENV" "$HERE/requirements.txt" video
exec "$VENV/bin/python" "$HERE/video_edit.py" "$@"
