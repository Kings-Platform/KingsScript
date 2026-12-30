# Scripts/Core/env.sh: paths and the machine config.

load ../helpers/common

@test "env KINGS_HOME defaults to HOME/.kingsScripts" {
  # Given
  unset KINGS_HOME
  # When
  . "$SCRIPTS_DIR/Core/env.sh"
  # Then
  assert_equal "$KINGS_HOME" "$HOME/.kingsScripts"
  assert_equal "$KINGS_ROOT" "$REPO_ROOT"
}

@test "env KINGS_HOME already set is kept" {
  # Given
  export KINGS_HOME="$BATS_TEST_TMPDIR/custom"
  # When
  . "$SCRIPTS_DIR/Core/env.sh"
  # Then
  assert_equal "$KINGS_HOME" "$BATS_TEST_TMPDIR/custom"
}

@test "env config.env is loaded and exported to child processes" {
  # Given
  mkdir -p "$KINGS_HOME"
  printf 'KS_TEST_VAR=hello\n' > "$KINGS_HOME/config.env"
  # When
  . "$SCRIPTS_DIR/Core/env.sh"
  # Then
  run bash -c 'printf "%s" "$KS_TEST_VAR"'
  assert_output "hello"
}
