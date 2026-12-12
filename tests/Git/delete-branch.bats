# Scripts/Git/DeleteBranch/delete-branch.sh: `kings git-deletebranch [branch]`.
# Runs on real git against throwaway repositories under the test's temp folder (never the real
# repo): the point of the script is what git ends up doing, and a fake could not show that.
#
# Scenario map:
#   usage        no argument and detached HEAD -> exit 1, usage on stderr, nothing deleted
#                no argument outside a repository -> the same
#   current      no argument: deletes the current branch after switching to the default branch
#   default      the default branch is never deleted, named or current
#   explicit     a named branch other than the current one is deleted, no switch happens
#                the named branch is the current one -> switches first, like no argument
#   default      current branch is the default one (no argument) -> exit 1, kept
#                origin/HEAD says develop -> switches to develop; no origin -> falls back to main
#   unmerged     a branch with unmerged commits (squash-merged ones look like this) is deleted
#   remote       the remote branch stays; the fetch --prune runs after the delete
#   failures     branch does not exist -> exit 1, no fetch; switch fails (local changes would be
#                overwritten) -> exit 1, branch kept
#   output       messages on stderr, stdout empty, git's own output goes to the log only

load ../helpers/common
load helpers

@test "git-deletebranch with detached HEAD and no argument exits 1 with usage" {
  # Given
  make_repo
  git switch -q --detach
  # When
  run --separate-stderr kings git-deletebranch
  # Then
  assert_failure 1
  assert_output ""
  [[ "$stderr" == *"Usage: kings git-deletebranch [branch]"* ]] || false
  run branch_exists main
  assert_success
}

@test "git-deletebranch outside a repository with no argument exits 1 with usage" {
  # Given
  mkdir -p "$BATS_TEST_TMPDIR/empty"
  cd "$BATS_TEST_TMPDIR/empty"
  # When
  run --separate-stderr kings git-deletebranch
  # Then
  assert_failure 1
  [[ "$stderr" == *"Usage: kings git-deletebranch"* ]] || false
}

@test "git-deletebranch without argument deletes the current branch and goes to main" {
  # Given
  make_repo
  commit_on feature f.txt "x"
  # When
  run --separate-stderr kings git-deletebranch
  # Then
  assert_success
  assert_output ""
  [[ "$stderr" == *"Switched to main"* ]] || false
  [[ "$stderr" == *"Deleted feature"* ]] || false
  [ "$(current_branch)" = "main" ]
  run branch_exists feature
  assert_failure
}

@test "git-deletebranch with a named branch deletes it without switching" {
  # Given
  make_repo
  commit_on other o.txt "x"
  commit_on feature f.txt "x"
  # When
  run kings git-deletebranch other
  # Then
  assert_success
  [[ "$output" != *"Switched to"* ]] || false
  [ "$(current_branch)" = "feature" ]
  run branch_exists other
  assert_failure
  run branch_exists feature
  assert_success
}

@test "git-deletebranch with the current branch named switches first" {
  # Given
  make_repo
  commit_on feature f.txt "x"
  # When
  run kings git-deletebranch feature
  # Then
  assert_success
  [ "$(current_branch)" = "main" ]
  run branch_exists feature
  assert_failure
}

@test "git-deletebranch on the default branch exits 1 and keeps it" {
  # Given
  make_repo
  # When
  run kings git-deletebranch
  # Then
  assert_failure 1
  assert_output --partial "main is the default branch; not deleting it"
  run branch_exists main
  assert_success
}

@test "git-deletebranch naming the default branch from another branch exits 1 and keeps it" {
  # Given
  make_repo
  commit_on feature f.txt "x"
  # When
  run kings git-deletebranch main
  # Then
  assert_failure 1
  assert_output --partial "main is the default branch; not deleting it"
  run branch_exists main
  assert_success
  [ "$(current_branch)" = "feature" ]
}

@test "git-deletebranch switches to the branch origin/HEAD points to" {
  # Given a repository whose default branch is develop
  make_repo develop
  commit_on feature f.txt "x"
  # When
  run kings git-deletebranch
  # Then
  assert_success
  [ "$(current_branch)" = "develop" ]
  run branch_exists feature
  assert_failure
}

@test "git-deletebranch without an origin falls back to main and still deletes" {
  # Given
  make_local_repo
  commit_on feature f.txt "x"
  # When
  run kings git-deletebranch
  # Then
  assert_success
  [ "$(current_branch)" = "main" ]
  run branch_exists feature
  assert_failure
}

@test "git-deletebranch deletes a branch with commits that were never merged" {
  # Given
  make_repo
  commit_on feature f.txt "one"
  commit_on feature g.txt "two"
  # When
  run kings git-deletebranch
  # Then
  assert_success
  run branch_exists feature
  assert_failure
}

@test "git-deletebranch leaves the remote branch alone" {
  # Given a pushed branch
  make_repo
  commit_on feature f.txt "x"
  git push -q -u origin feature 2> /dev/null
  # When
  run kings git-deletebranch
  # Then
  assert_success
  run branch_exists feature
  assert_failure
  run git --git-dir="$ORIGIN" rev-parse --verify -q refs/heads/feature
  assert_success
}

@test "git-deletebranch prunes remote branches that are gone, after deleting" {
  # Given a stale remote-tracking branch of a branch removed on origin
  make_repo
  commit_on stale s.txt "x"
  git push -q origin stale 2> /dev/null
  git switch -q main
  git push -q origin --delete stale 2> /dev/null
  git update-ref refs/remotes/origin/stale "$(git rev-parse stale)"
  commit_on feature f.txt "x"
  # When
  run kings git-deletebranch
  # Then
  assert_success
  run git rev-parse --verify -q refs/remotes/origin/stale
  assert_failure
  grep -q '\$ git fetch --prune' "$(today_log)"
}

@test "git-deletebranch for a branch that does not exist exits 1 and does not fetch" {
  # Given
  make_repo
  # When
  run kings git-deletebranch ghost
  # Then
  assert_failure 1
  assert_output --partial "Couldn't delete ghost"
  run grep -q 'git fetch' "$(today_log)"
  assert_failure
  run branch_exists main
  assert_success
}

@test "git-deletebranch exits 1 and keeps the branch when the switch to main fails" {
  # Given local changes to a file that differs between feature and main
  make_repo
  commit_on feature tracked.txt "feature version"
  printf 'uncommitted\n' > tracked.txt
  # When
  run kings git-deletebranch
  # Then
  assert_failure 1
  assert_output --partial "Couldn't switch to main"
  [ "$(current_branch)" = "feature" ]
  run branch_exists feature
  assert_success
}

@test "git-deletebranch keeps git's own output out of stdout and in the log" {
  # Given
  make_repo
  commit_on feature f.txt "x"
  # When
  run --separate-stderr kings git-deletebranch
  # Then
  assert_success
  assert_output ""
  grep -q '\$ git branch -D feature' "$(today_log)"
  grep -q 'Deleted branch feature' "$(today_log)"
}
