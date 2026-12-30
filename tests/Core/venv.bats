# Scripts/Core/venv.sh: ensure_venv, with python3 and the venv's pip faked.

load ../helpers/common

setup() {
  common_setup
  . "$SCRIPTS_DIR/Core/venv.sh"
  VENV="$KINGS_HOME/venvs/demo"
  REQ="$BATS_TEST_TMPDIR/requirements.txt"
  printf 'requests==2.0\n' > "$REQ"
  fake_install python3
  fake_install_at "$VENV/bin/pip"
}

@test "ensure_venv with the same requirements calls nothing" {
  # Given
  cp "$REQ" "$VENV/.requirements"
  # When
  run ensure_venv "$VENV" "$REQ" demo
  # Then
  assert_success
  fake_assert_not_called python3
  fake_assert_not_called pip
}

@test "ensure_venv without a venv creates it, installs and stamps it" {
  # Given no stamp / When
  run ensure_venv "$VENV" "$REQ" demo
  # Then
  assert_success
  fake_assert_called python3 "-m venv $VENV"
  fake_assert_called pip "install --quiet --upgrade -r $REQ"
  run cmp "$REQ" "$VENV/.requirements"
  assert_success
}

@test "ensure_venv with changed requirements rebuilds it" {
  # Given
  printf 'old\n' > "$VENV/.requirements"
  # When
  run ensure_venv "$VENV" "$REQ" demo
  # Then
  assert_success
  fake_assert_called pip "install --quiet --upgrade -r $REQ"
  run cmp "$REQ" "$VENV/.requirements"
  assert_success
}

@test "ensure_venv install failure exits 1 and leaves no stamp" {
  # Given
  fake_returns pip --exit 1
  fake_install_at "$VENV/bin/pip"
  # When
  run --separate-stderr ensure_venv "$VENV" "$REQ" demo
  # Then
  assert_failure 1
  assert_equal "$(printf '%s\n' "$stderr" | tail -n 1)" "ERROR: Could not install the demo dependencies (see today's log)"
  assert_file_not_exists "$VENV/.requirements"
}
