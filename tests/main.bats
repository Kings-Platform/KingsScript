# Scripts/main.sh: core dispatch, layer lookup (127 = "not mine") and the unknown command.

load helpers/common

# make_layer <dir> <LAYER_NAME> <main.sh body>: a registered layer whose main.sh runs the body.
make_layer() {
  mkdir -p "$1"
  printf 'LAYER_NAME="%s"\n' "$2" > "$1/layer.env"
  printf '#!/bin/bash\n%s\n' "$3" > "$1/main.sh"
  chmod +x "$1/main.sh"
  mkdir -p "$KINGS_HOME"
  printf '%s\n' "$1" >> "$KINGS_HOME/layers"
}

@test "main without arguments shows the help" {
  # Given no command
  # When
  run kings
  # Then
  assert_success
  assert_output --partial "Usage: kings <command> [args...]"
}

@test "main core command gets its arguments and returns its exit code" {
  # Given a Keychain that fails to store
  fake_returns security --exit 5
  # When
  run kings secret set KS_TEST_SECRET
  # Then
  assert_failure 5
  fake_assert_called security "add-generic-password -U -s kings -a KS_TEST_SECRET -w"
}

@test "main unknown command without layers exits 127 with the error on stderr" {
  # Given no layer registered
  # When
  run -127 --separate-stderr kings nope
  # Then
  assert_output ""
  assert_equal "$stderr" "ERROR: Unknown command: nope (see 'kings help')"
}

@test "main layer command gets the command, its arguments and KINGS_CMD" {
  # Given
  make_layer "$BATS_TEST_TMPDIR/la" alpha 'printf "args=%s\n" "$*"; printf "cmd=%s\n" "$KINGS_CMD"'
  # When
  run kings deploy x y
  # Then
  assert_success
  assert_line "args=deploy x y"
  assert_line "cmd=alpha:deploy"
}

@test "main layer that exits 127 passes the command to the next one" {
  # Given
  make_layer "$BATS_TEST_TMPDIR/la" alpha 'exit 127'
  make_layer "$BATS_TEST_TMPDIR/lb" beta 'printf "beta\n"; exit 4'
  # When
  run kings deploy
  # Then
  assert_failure 4
  assert_output "beta"
}

@test "main layer that fails with another code stops the search" {
  # Given
  make_layer "$BATS_TEST_TMPDIR/la" alpha 'exit 3'
  make_layer "$BATS_TEST_TMPDIR/lb" beta "touch '$BATS_TEST_TMPDIR/beta-ran'"
  # When
  run kings deploy
  # Then
  assert_failure 3
  assert_file_not_exists "$BATS_TEST_TMPDIR/beta-ran"
}

@test "main layer without an executable main.sh is skipped" {
  # Given
  make_layer "$BATS_TEST_TMPDIR/la" alpha 'printf "alpha\n"'
  chmod -x "$BATS_TEST_TMPDIR/la/main.sh"
  make_layer "$BATS_TEST_TMPDIR/lb" beta 'printf "beta\n"'
  # When
  run kings deploy
  # Then
  assert_success
  assert_output "beta"
}

@test "main layer command reading stdin does not consume the layer list" {
  # Given a first layer that reads all of stdin and passes
  make_layer "$BATS_TEST_TMPDIR/la" alpha "cat > '$BATS_TEST_TMPDIR/alpha-stdin'; exit 127"
  make_layer "$BATS_TEST_TMPDIR/lb" beta 'printf "beta\n"'
  # When
  run kings deploy <<< "input"
  # Then
  assert_success
  assert_output "beta"
  assert_file_contains "$BATS_TEST_TMPDIR/alpha-stdin" "^input$"
}

@test "main core command runs with KINGS_CMD set to the command" {
  # Given a core command that logs (usage error)
  # When
  run kings secret bogus
  # Then
  assert_failure 1
  assert_file_contains "$(today_log)" "\[secret #[0-9]*\] ERROR: Usage"
}
