# Scripts/Kings/Layer/layer.sh `list`: see usage.bats for the scenario map.

load ../../helpers/common
load helpers

@test "layer list without a registry shows a hint on stderr and nothing on stdout" {
  # Given no registry file
  # When
  run --separate-stderr kings layer list
  # Then
  assert_success
  assert_output ""
  [[ "$stderr" == *"No layers registered. Add one with 'kings layer add <path>'."* ]]
}

@test "layer list with an empty or blank-only registry shows the hint" {
  # Given a registry with only blank lines
  mkdir -p "$KINGS_HOME"
  printf '\n   \n\n' > "$KINGS_HOME/layers"
  # When
  run --separate-stderr kings layer list
  # Then
  assert_success
  assert_output ""
  [[ "$stderr" == *"No layers registered"* ]]
}

@test "layer list prints each layer in registry order as name and path" {
  # Given two layers
  make_layer "$BATS_TEST_TMPDIR/one" alpha
  make_layer "$BATS_TEST_TMPDIR/two" beta
  register "$BATS_TEST_TMPDIR/two" "$BATS_TEST_TMPDIR/one"
  # When
  run kings layer list
  # Then
  assert_success
  assert_line --index 0 "$(printf '%-16s %s' beta "$BATS_TEST_TMPDIR/two")"
  assert_line --index 1 "$(printf '%-16s %s' alpha "$BATS_TEST_TMPDIR/one")"
}

@test "layer list names a layer after its folder when layer.env has no LAYER_NAME" {
  # Given
  make_layer "$BATS_TEST_TMPDIR/fallback-dir"
  register "$BATS_TEST_TMPDIR/fallback-dir"
  # When
  run kings layer list
  # Then
  assert_output "$(printf '%-16s %s' fallback-dir "$BATS_TEST_TMPDIR/fallback-dir")"
}

@test "layer list marks a registered folder that is gone as missing" {
  # Given
  register "$BATS_TEST_TMPDIR/gone"
  # When
  run kings layer list
  # Then
  assert_success
  assert_output "$(printf '%-16s %s (missing)' '?' "$BATS_TEST_TMPDIR/gone")"
}

@test "layer list does not let a layer.env change the command's variables" {
  # Given a layer.env that tries to redirect the registry
  make_layer "$BATS_TEST_TMPDIR/evil" evil
  printf 'KINGS_HOME=/nonexistent\n' >> "$BATS_TEST_TMPDIR/evil/layer.env"
  register "$BATS_TEST_TMPDIR/evil" "$BATS_TEST_TMPDIR/second"
  make_layer "$BATS_TEST_TMPDIR/second" second
  # When
  run kings layer list
  # Then the second layer, read after the first, is still listed from the same registry
  assert_success
  assert_line --index 1 "$(printf '%-16s %s' second "$BATS_TEST_TMPDIR/second")"
}
