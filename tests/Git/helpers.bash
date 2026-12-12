#!/bin/bash
# Shared by the Git tests (Scripts/Git/): throwaway repositories under the test's temp folder, so
# no real repo, branch or git config is ever touched. HOME is the temp home (no global config),
# the identity comes from the environment and GIT_CEILING_DIRECTORIES stops git from finding a
# repository above the temp folder. Each .bats loads ../helpers/common first, then this file.

setup() {
  common_setup
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
  export GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR"
  export GIT_CONFIG_NOSYSTEM=1
  REPO="$BATS_TEST_TMPDIR/work/repo"
  ORIGIN="$BATS_TEST_TMPDIR/work/origin.git"
}

# make_repo [default branch]: a clone of a bare origin with one commit pushed, so origin/HEAD
# points at the default branch (main unless given). Leaves the working directory in the clone.
make_repo() {
  local default="${1:-main}"
  mkdir -p "$BATS_TEST_TMPDIR/work"
  git init -q --bare -b "$default" "$ORIGIN"
  git clone -q "$ORIGIN" "$REPO" 2> /dev/null
  cd "$REPO" || return 1
  git switch -q -c "$default"
  printf 'one\n' > tracked.txt
  git add tracked.txt
  git commit -q -m "first"
  git push -q -u origin "$default" 2> /dev/null
  git remote set-head origin "$default" > /dev/null
}

# make_local_repo: a repository without any remote, on main.
make_local_repo() {
  mkdir -p "$REPO"
  cd "$REPO" || return 1
  git init -q -b main
  printf 'one\n' > tracked.txt
  git add tracked.txt
  git commit -q -m "first"
}

# commit_on <branch> <file> <content>: creates the branch from the current one when needed,
# commits the file there and stays on it.
commit_on() {
  git rev-parse --verify -q "$1" > /dev/null || git switch -q -c "$1"
  git switch -q "$1"
  printf '%s\n' "$3" > "$2"
  git add "$2"
  git commit -q -m "change $2"
}

current_branch() {
  git branch --show-current
}

branch_exists() {
  git rev-parse --verify -q "refs/heads/$1" > /dev/null
}
