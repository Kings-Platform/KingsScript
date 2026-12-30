#!/bin/bash
# `kings git-deletebranch [branch]`: deletes a local branch (the current one by default),
# switching to the default branch first when needed. The remote branch is left alone.

. "$KINGS_CORE/print.sh"
. "$KINGS_CORE/git.sh"

BRANCH="${1:-$(git branch --show-current 2> /dev/null)}"

validate_input() {
  [ -n "$BRANCH" ] && return
  print_error "Usage: kings git-deletebranch [branch] (inside a git repo, not in detached HEAD)"
  exit 1
}

# The default branch is never deleted, whichever branch is checked out.
protect_default() {
  DEFAULT_BRANCH="$(default_branch)"
  [ "$DEFAULT_BRANCH" != "$BRANCH" ] && return
  print_error "$BRANCH is the default branch; not deleting it"
  exit 1
}

# Can't delete the branch it's on.
leave_branch() {
  [ "$(git branch --show-current)" = "$BRANCH" ] || return 0
  log_run git switch "$DEFAULT_BRANCH" || { print_error "Couldn't switch to $DEFAULT_BRANCH"; exit 1; }
  print_info "Switched to $DEFAULT_BRANCH"
}

# -D because squash-merged branches never look merged to git.
delete_branch() {
  log_run git branch -D "$BRANCH" || { print_error "Couldn't delete $BRANCH"; exit 1; }
  log_run git fetch --prune
  print_success "Deleted $BRANCH"
}

validate_input
protect_default
leave_branch
delete_branch
