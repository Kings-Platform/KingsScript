# Scripts/Design/OpenDesign/open-design.sh: what every command checks before touching anything.
# Scenario map: see usage.bats. Covered here: KINGS_OD_DIR unset, each tool missing, od.mjs missing,
# and the commands that skip the checks (start with the daemon up, stop).
# The missing-tool tests run the script with a PATH that has only the tools the script itself needs
# (bare_path_without): `command -v` cannot be faked, so the tool has to be really absent.

load ../../helpers/common
load helpers

# run_bare <missing-tool> <args...>: the script with a PATH lacking that tool.
run_bare() {
  local missing="$1"
  shift
  KINGS_CORE="$SCRIPTS_DIR/Core" run --separate-stderr env PATH="$(bare_path_without "$missing")" \
    "$SCRIPTS_DIR/Design/OpenDesign/open-design.sh" "$@"
}

@test "status without KINGS_OD_DIR exits 1 telling where to set it" {
  # Given no checkout configured
  unset KINGS_OD_DIR
  # When
  run --separate-stderr kings open-design status
  # Then
  assert_failure 1
  [[ "$stderr" == *"KINGS_OD_DIR is not set: add the OpenDesign checkout to \$KINGS_HOME/config.env"* ]]
  fake_assert_not_called git
  fake_assert_not_called curl
}

@test "KINGS_OD_DIR set in config.env is picked up" {
  # Given the checkout configured only in the machine config
  unset KINGS_OD_DIR
  mkdir -p "$KINGS_HOME"
  printf 'KINGS_OD_DIR="%s"\n' "$BATS_TEST_TMPDIR/od" > "$KINGS_HOME/config.env"
  # When
  run kings open-design status
  # Then
  assert_success
  assert_output --partial "Repo:    $BATS_TEST_TMPDIR/od @"
}

@test "status without apps/daemon/bin/od.mjs exits 1 naming the checkout" {
  # Given a folder that is not an OpenDesign checkout
  rm "$KINGS_OD_DIR/apps/daemon/bin/od.mjs"
  # When
  run --separate-stderr kings open-design status
  # Then
  assert_failure 1
  [[ "$stderr" == *"OpenDesign not found at $KINGS_OD_DIR (check KINGS_OD_DIR)"* ]]
  fake_assert_not_called git
}

@test "status without curl exits 1 with 'curl not found'" {
  # Given
  # When
  run_bare curl status
  # Then
  assert_failure 1
  [[ "$stderr" == *"curl not found"* ]]
  fake_assert_not_called git
}

@test "status without jq exits 1 with 'jq not found'" {
  # Given
  # When
  run_bare jq status
  # Then
  assert_failure 1
  [[ "$stderr" == *"jq not found"* ]]
}

@test "status without node exits 1 with 'node not found'" {
  # Given
  # When
  run_bare node status
  # Then
  assert_failure 1
  [[ "$stderr" == *"node not found"* ]]
}

@test "status without pnpm exits 1 with 'pnpm not found'" {
  # Given
  # When
  run_bare pnpm status
  # Then
  assert_failure 1
  [[ "$stderr" == *"pnpm not found"* ]]
}

@test "status without git exits 1 with 'git not found'" {
  # Given
  # When
  run_bare git status
  # Then
  assert_failure 1
  [[ "$stderr" == *"git not found"* ]]
}

@test "projects, update and run check the requirements before calling the daemon" {
  # Given no checkout configured
  unset KINGS_OD_DIR
  printf 'x' > "$BATS_TEST_TMPDIR/p.md"
  # When / Then each command stops at the same check
  run --separate-stderr kings open-design projects
  assert_failure 1
  [[ "$stderr" == *"KINGS_OD_DIR is not set"* ]]
  run --separate-stderr kings open-design update
  assert_failure 1
  [[ "$stderr" == *"KINGS_OD_DIR is not set"* ]]
  run --separate-stderr kings open-design run --project demo --prompt "$BATS_TEST_TMPDIR/p.md"
  assert_failure 1
  [[ "$stderr" == *"KINGS_OD_DIR is not set"* ]]
  fake_assert_not_called git
  fake_assert_not_called pnpm
  assert_equal "$(request_count 'POST /api/runs')" "0"
}

@test "start with the daemon already up skips the requirements" {
  # Given a running daemon and no checkout configured
  daemon_up 1.2.3
  unset KINGS_OD_DIR
  # When
  run kings open-design start
  # Then
  assert_success
  assert_output --partial "OpenDesign is already running (v1.2.3, pid $LISTENER_PID)"
  fake_assert_not_called node
}

@test "stop skips the requirements" {
  # Given nothing running and no checkout configured
  unset KINGS_OD_DIR
  # When
  run kings open-design stop
  # Then
  assert_success
  assert_output --partial "OpenDesign is not running"
}
