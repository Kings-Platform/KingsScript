# Scripts/Mac/Disk/disk.sh: `kings disk check PATH...`, the last look before a deletion.
#
# Scenario map:
#   usage       no path -> exit 1 with usage
#   path        missing -> MISSING, and the next path still runs; a link -> its target; a parent that
#               is a link -> the real path
#   details     size, owner; changed today -> said, otherwise not
#   in use      an open file inside, by command; a neighbor with the same prefix doesn't count;
#               a running command started from the folder; the check's own command line doesn't count
#   git         its own state; clones inside it, only the ones with unsaved work

load ../../helpers/common
load helpers


@test "disk check without a path exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings disk check
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings disk access"* ]] || false
}

@test "disk check says a path is missing and goes on" {
  # Given
  file_of 2 "$HOME/there/a"
  # When
  run kings disk check "$HOME/nope" "$HOME/there"
  # Then
  assert_success
  assert_line --index 0 "== $HOME/nope"
  assert_line --index 1 "MISSING"
  assert_line --index 2 "== $HOME/there"
  assert_line "size: 2 MB"
  assert_line "owner: someone"
  refute_line "CHANGED TODAY"
}

@test "disk check says when something changed today" {
  # Given
  file_of 1 "$HOME/folder/a"
  touch "$HOME/folder/a"
  # When
  run kings disk check "$HOME/folder"
  # Then
  assert_success
  assert_line "CHANGED TODAY"
}

@test "disk check shows where a link points" {
  # Given
  file_of 1 "$HOME/real/a"
  ln -s "$HOME/real" "$HOME/link"
  # When
  run kings disk check "$HOME/link"
  # Then
  assert_success
  assert_line "SYMLINK to $HOME/real"
}

@test "disk check shows the real path behind a linked parent" {
  # Given
  file_of 1 "$HOME/real/sub/a"
  ln -s "$HOME/real" "$HOME/link"
  # When
  run kings disk check "$HOME/link/sub"
  # Then
  assert_success
  assert_line --partial "real path: "
  assert_line --partial "/real/sub"
}

@test "disk check names the programs with a file open inside" {
  # Given
  file_of 1 "$HOME/folder/a"
  local real
  real="$(cd "$HOME/folder" && pwd -P)"
  fake_returns lsof --stdout "$(printf 'p1\ncEditor\nn%s/a\np2\ncOther\nn%s-two/a' "$real" "$real")"
  # When
  run kings disk check "$HOME/folder"
  # Then
  assert_success
  assert_line "IN USE by Editor"
  refute_line "IN USE by Other"
}

@test "disk check counts the commands running from the folder, not itself" {
  # Given
  file_of 1 "$HOME/folder/a"
  local real
  real="$(cd "$HOME/folder" && pwd -P)"
  fake_returns ps --stdout "$(printf 'node %s/bin/server\nbash -c kings disk check %s/ \nnode %s-two/x' "$real" "$real" "$real")"
  # When
  run kings disk check "$HOME/folder"
  # Then
  assert_success
  assert_line "IN USE by 1 running command(s) started from it"
}

@test "disk check shows the clones inside with unsaved work" {
  # Given one clone with a commit pushed nowhere, and an empty one
  repo_at "$HOME/folder/unsaved"
  git init -q "$HOME/folder/clean"
  # When
  run kings disk check "$HOME/folder"
  # Then
  assert_success
  assert_line --partial "folder/unsaved: 0 uncommitted, 1 unpushed, 0 stashed"
  refute_output --partial "folder/clean"
}

@test "disk check shows the state of the repository itself" {
  # Given
  repo_at "$HOME/app"
  file_of 1 "$HOME/app/new"
  # When
  run kings disk check "$HOME/app"
  # Then
  assert_success
  assert_line --partial "app: 1 uncommitted, 1 unpushed, 0 stashed, 1 worktrees"
}
