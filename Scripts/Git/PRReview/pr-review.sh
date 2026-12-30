#!/bin/bash
# `kings git-prreview <PR>`: the PR's review comments as a markdown table, ready to paste into
# review notes. "GitHub ID" is the comment's real id, needed to reply to it (in_reply_to);
# Difficulty is left blank to be filled in while going through the review.

. "$KINGS_CORE/print.sh"

PR="$1"

validate_input() {
  [ -n "$PR" ] && return
  print_error "Usage: kings git-prreview <PR number>"
  exit 1
}

require_gh() {
  command -v gh > /dev/null && return
  print_error "GitHub CLI not found. Install it with: brew install gh"
  exit 1
}

# Repo of the current folder, as owner/name.
current_repo() {
  gh repo view --json nameWithOwner --jq .nameWithOwner
}

# One row per comment: sequence, id, first 80 characters of the body (single line) and reviewer.
# The comments are read before anything is printed, so a failed request (unknown PR, no access)
# is an error and not an empty table. --paginate: the API returns 30 comments per page.
print_table() {
  local repo comments
  repo="$(current_repo)" || exit 1
  comments="$(gh api "repos/$repo/pulls/$PR/comments" --paginate \
    --jq '.[] | [(.id | tostring), (.body | gsub("\r?\n"; " ") | .[0:80]), .user.login] | @tsv')" || {
    print_error "Couldn't read the comments of PR $PR"
    exit 1
  }

  printf '| ID | GitHub ID | Comment | Reviewer | Difficulty | Status |\n|---|---|---|---|---|---|\n'
  [ -n "$comments" ] && awk -F'\t' '{ print "| " NR " | " $1 " | " $2 " | " $3 " | | pending |" }' <<< "$comments"
  return 0
}

validate_input
require_gh
print_table
