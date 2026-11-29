#!/bin/bash
# Python virtualenvs for commands with Python dependencies, kept under $KINGS_HOME/venvs.
#
#   ensure_venv <venv-dir> <requirements.txt> <what>   creates the venv, rebuilt when the file changes;
#                                                      exits 1 when the install fails

. "$(dirname "${BASH_SOURCE[0]}")/print.sh"

# A copy of requirements.txt inside the venv marks the set it was built with.
ensure_venv() {
  local venv="$1" requirements="$2" what="$3" stamp="$1/.requirements"
  cmp -s "$requirements" "$stamp" && return
  print_info "Preparing the Python environment in $venv"
  python3 -m venv "$venv" &&
    log_run "$venv/bin/pip" install --quiet --upgrade -r "$requirements" &&
    cp "$requirements" "$stamp" || {
    print_error "Could not install the $what dependencies (see today's log)"
    exit 1
  }
}
