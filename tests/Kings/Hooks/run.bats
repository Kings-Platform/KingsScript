# Scripts/Kings/Hooks/hooks.sh `run <hook> [args...]`: what the global git hook stubs call.
#
# Scenario map (status, on, off and usage are in status.bats):
#
#   arguments    no hook name -> exit 1, usage on stderr
#   no hooks     no repo hook, no layers; git outside a repository -> exit 0
#   repo hook    executable one runs first with the hook's args; not executable -> skipped;
#                found through a relative git dir; failing -> its exit code, layers not run
#   layers       each executable hooks/<hook>.sh runs in registry order with the args and
#                KINGS_CMD "<layer>:hook:<hook>"; missing / not executable scripts skipped;
#                a layer without LAYER_NAME is named after its folder
#   exit code    all layers run even after a failure; the exit code is the last failure and a
#                later success does not reset it
#   off          `hooks off` silences the layers but not the repo's own hook
#   stdin        data from git is replayed to the repo hook and to every layer script;
#                multi-line data kept; no stdin -> scripts get empty stdin

load ../../helpers/common
load helpers

@test "hooks run without a hook name exits 1 with usage" {
  # Given
  fake_install git
  # When
  run -1 --separate-stderr kings hooks run
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings hooks run <hook> [args...]"* ]]
  fake_assert_not_called git
}

@test "hooks run with nothing to run exits 0" {
  # Given no repo hook and no layers
  make_git_dir
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_success
  assert_output ""
}

@test "hooks run outside a git repository still runs the layers" {
  # Given git failing to find a git dir, and one layer
  fake_returns git --exit 128
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  make_hook "$BATS_TEST_TMPDIR/la/hooks/pre-commit.sh" alpha
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_success
  fake_assert_called git "rev-parse --git-common-dir"
  [ "$(hook_log alpha)" = "alpha:hook:pre-commit||" ]
}

@test "hooks run runs the repo hook with the hook's arguments" {
  # Given
  make_git_dir
  make_hook "$GIT_DIR_FAKE/hooks/commit-msg" repo
  # When
  run kings hooks run commit-msg msgfile extra < /dev/null
  # Then
  assert_success
  [ "$(hook_log repo)" = "hooks|msgfile extra|" ]
}

@test "hooks run runs the repo hook before the layers" {
  # Given
  make_git_dir
  make_hook "$GIT_DIR_FAKE/hooks/pre-commit" repo
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  make_hook "$BATS_TEST_TMPDIR/la/hooks/pre-commit.sh" alpha
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_success
  [ "$(cat "$HOOK_LOG/_order")" = "$(printf 'repo\nalpha')" ]
}

@test "hooks run finds the repo hook through a relative git dir" {
  # Given git answering .git from the repository's root
  mkdir -p "$BATS_TEST_TMPDIR/repo/.git/hooks"
  make_hook "$BATS_TEST_TMPDIR/repo/.git/hooks/pre-commit" repo
  fake_returns git --stdout ".git"
  cd "$BATS_TEST_TMPDIR/repo"
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_success
  [ "$(hook_log repo)" = "hooks||" ]
}

@test "hooks run skips a repo hook that is not executable" {
  # Given
  make_git_dir
  make_hook "$GIT_DIR_FAKE/hooks/pre-commit" repo
  chmod -x "$GIT_DIR_FAKE/hooks/pre-commit"
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_success
  [ -z "$(hook_log repo)" ]
}

@test "hooks run stops at a failing repo hook with its exit code and skips the layers" {
  # Given
  make_git_dir
  make_hook "$GIT_DIR_FAKE/hooks/pre-commit" repo 7
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  make_hook "$BATS_TEST_TMPDIR/la/hooks/pre-commit.sh" alpha
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_failure 7
  [ -z "$(hook_log alpha)" ]
}

@test "hooks run runs each layer's script in registry order with the args and KINGS_CMD" {
  # Given two layers
  make_git_dir
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  make_layer "$BATS_TEST_TMPDIR/lb" beta
  make_hook "$BATS_TEST_TMPDIR/la/hooks/pre-push.sh" order-a
  make_hook "$BATS_TEST_TMPDIR/lb/hooks/pre-push.sh" order-b
  # When
  run kings hooks run pre-push origin url < /dev/null
  # Then
  assert_success
  [ "$(hook_log order-a)" = "alpha:hook:pre-push|origin url|" ]
  [ "$(hook_log order-b)" = "beta:hook:pre-push|origin url|" ]
  # and alpha ran before beta
  [ "$(cat "$HOOK_LOG/_order")" = "$(printf 'order-a\norder-b')" ]
}

@test "hooks run skips layers without a script or with a non-executable one" {
  # Given one layer with no script for this hook, one with a script that is not executable
  make_git_dir
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  make_hook "$BATS_TEST_TMPDIR/la/hooks/post-merge.sh" alpha
  make_layer "$BATS_TEST_TMPDIR/lb" beta
  make_hook "$BATS_TEST_TMPDIR/lb/hooks/pre-commit.sh" beta
  chmod -x "$BATS_TEST_TMPDIR/lb/hooks/pre-commit.sh"
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_success
  [ -z "$(hook_log alpha)" ]
  [ -z "$(hook_log beta)" ]
}

@test "hooks run names a layer without LAYER_NAME after its folder" {
  # Given
  make_git_dir
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  : > "$BATS_TEST_TMPDIR/la/layer.env"
  make_hook "$BATS_TEST_TMPDIR/la/hooks/pre-commit.sh" alpha
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_success
  [ "$(hook_log alpha)" = "la:hook:pre-commit||" ]
}

@test "hooks run runs every layer after a failure and exits with the last failure" {
  # Given layers exiting 3, 0 and 5, then 0
  make_git_dir
  local i=0 code
  for code in 3 0 5 0; do
    i=$((i + 1))
    make_layer "$BATS_TEST_TMPDIR/l$i" "l$i"
    make_hook "$BATS_TEST_TMPDIR/l$i/hooks/pre-commit.sh" "l$i" "$code"
  done
  # When
  run kings hooks run pre-commit < /dev/null
  # Then the last failure wins and a later success does not reset it
  assert_failure 5
  [ -n "$(hook_log l1)" ] && [ -n "$(hook_log l2)" ] && [ -n "$(hook_log l3)" ] && [ -n "$(hook_log l4)" ]
}

@test "hooks run keeps the first failure's code when only it fails" {
  # Given a failing layer followed by a passing one
  make_git_dir
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  make_hook "$BATS_TEST_TMPDIR/la/hooks/pre-commit.sh" alpha 3
  make_layer "$BATS_TEST_TMPDIR/lb" beta
  make_hook "$BATS_TEST_TMPDIR/lb/hooks/pre-commit.sh" beta 0
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_failure 3
}

@test "hooks run with hooks off skips the layers but still runs the repo hook" {
  # Given
  make_git_dir
  make_hook "$GIT_DIR_FAKE/hooks/pre-commit" repo
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  make_hook "$BATS_TEST_TMPDIR/la/hooks/pre-commit.sh" alpha
  kings hooks off 2> /dev/null
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_success
  [ -n "$(hook_log repo)" ]
  [ -z "$(hook_log alpha)" ]
}

@test "hooks run replays the data from git to the repo hook and every layer" {
  # Given a repo hook and two layers
  make_git_dir
  make_hook "$GIT_DIR_FAKE/hooks/pre-push" repo
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  make_hook "$BATS_TEST_TMPDIR/la/hooks/pre-push.sh" alpha
  make_layer "$BATS_TEST_TMPDIR/lb" beta
  make_hook "$BATS_TEST_TMPDIR/lb/hooks/pre-push.sh" beta
  # When git sends two lines
  run kings hooks run pre-push origin <<< "$(printf 'refs/heads/a sha1\nrefs/heads/b sha2')"
  # Then each one got both lines
  assert_success
  local want
  want=$(printf '%s\n%s' "|origin|refs/heads/a sha1" "refs/heads/b sha2")
  [ "$(hook_log repo)" = "hooks${want}" ]
  [ "$(hook_log alpha)" = "alpha:hook:pre-push${want}" ]
  [ "$(hook_log beta)" = "beta:hook:pre-push${want}" ]
}

@test "hooks run gives empty stdin to the scripts when git sent none" {
  # Given
  make_git_dir
  make_layer "$BATS_TEST_TMPDIR/la" alpha
  make_hook "$BATS_TEST_TMPDIR/la/hooks/pre-commit.sh" alpha
  # When
  run kings hooks run pre-commit < /dev/null
  # Then
  assert_success
  [ "$(hook_log alpha)" = "alpha:hook:pre-commit||" ]
}
