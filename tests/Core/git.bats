# Scripts/Core/git.sh: default_branch, on real git repos in a temp folder.

load ../helpers/common

setup() {
  common_setup
  . "$SCRIPTS_DIR/Core/git.sh"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
}

# A clone of a repo whose HEAD is develop, so origin/HEAD points to develop.
make_clone() {
  git -c init.defaultBranch=develop init -q "$BATS_TEST_TMPDIR/origin"
  git -C "$BATS_TEST_TMPDIR/origin" commit -q --allow-empty -m init
  git clone -q "$BATS_TEST_TMPDIR/origin" "$BATS_TEST_TMPDIR/clone"
}

@test "default_branch with origin/HEAD on develop prints develop" {
  # Given
  make_clone
  cd "$BATS_TEST_TMPDIR/clone"
  # When
  run default_branch
  # Then
  assert_output "develop"
}

@test "default_branch without origin/HEAD prints main" {
  # Given a repo with no remote
  git -c init.defaultBranch=trunk init -q "$BATS_TEST_TMPDIR/solo"
  cd "$BATS_TEST_TMPDIR/solo"
  # When
  run default_branch
  # Then
  assert_output "main"
}

@test "default_branch with a repo path reads that repo" {
  # Given
  make_clone
  cd "$BATS_TEST_TMPDIR"
  # When
  run default_branch "$BATS_TEST_TMPDIR/clone"
  # Then
  assert_output "develop"
}
