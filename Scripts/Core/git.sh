#!/bin/bash
# Git helpers shared by the git-related commands.
#
#   default_branch [repo]   the branch origin/HEAD points to (main, develop...), falling back to main;
#                           the current repo when no path is given

default_branch() {
  local ref
  ref="$(git ${1:+-C "$1"} symbolic-ref --quiet refs/remotes/origin/HEAD 2> /dev/null)"
  printf '%s\n' "${ref#refs/remotes/origin/}" | sed 's/^$/main/'
}
