# Scripts/Kings/Layer/layer.sh `remove`: see usage.bats for the scenario map.

load ../../helpers/common
load helpers

setup() {
  common_setup
  make_layer "$BATS_TEST_TMPDIR/one" alpha
  make_layer "$BATS_TEST_TMPDIR/two" beta
  make_layer "$BATS_TEST_TMPDIR/three" gamma
  register "$BATS_TEST_TMPDIR/one" "$BATS_TEST_TMPDIR/two" "$BATS_TEST_TMPDIR/three"
}

@test "layer remove with no match exits 1 and keeps the registry" {
  # Given the three layers
  local before
  before="$(registry)"
  # When
  run -1 kings layer remove delta
  # Then
  assert_output --partial "No layer matches: delta"
  [ "$(registry)" = "$before" ]
}

@test "layer remove by name drops that layer and keeps the others in order" {
  # Given the three layers
  # When
  run kings layer remove beta
  # Then
  assert_success
  assert_output --partial "Layer removed: $BATS_TEST_TMPDIR/two"
  [ "$(registry)" = "$(printf '%s\n%s' "$BATS_TEST_TMPDIR/one" "$BATS_TEST_TMPDIR/three")" ]
}

@test "layer remove by path drops that layer" {
  # Given the three layers
  # When
  run kings layer remove "$BATS_TEST_TMPDIR/one"
  # Then
  assert_success
  [ "$(registry)" = "$(printf '%s\n%s' "$BATS_TEST_TMPDIR/two" "$BATS_TEST_TMPDIR/three")" ]
}

@test "layer remove of the last layer leaves an empty registry that lists the hint" {
  # Given one layer only
  printf '%s\n' "$BATS_TEST_TMPDIR/one" > "$KINGS_HOME/layers"
  # When
  run kings layer remove alpha
  # Then
  assert_success
  [ ! -s "$KINGS_HOME/layers" ]
  run --separate-stderr kings layer list
  [[ "$stderr" == *"No layers registered"* ]]
}

@test "layer remove still works when the layer's folder is gone" {
  # Given a registered folder that was deleted
  rm -rf "$BATS_TEST_TMPDIR/two"
  # When by path
  run kings layer remove "$BATS_TEST_TMPDIR/two"
  # Then
  assert_success
  [ "$(registry | wc -l | tr -d ' ')" -eq 2 ]
}

@test "layer remove by folder name works when the folder is gone" {
  # Given a registered folder that was deleted: its name falls back to the folder's name
  rm -rf "$BATS_TEST_TMPDIR/two"
  # When
  run kings layer remove two
  # Then
  assert_success
  refute_output --partial "No layer matches"
}

@test "layer remove by a name shared by two layers removes both" {
  # Given two registered folders with the same LAYER_NAME
  make_layer "$BATS_TEST_TMPDIR/four" beta
  register "$BATS_TEST_TMPDIR/four"
  # When
  run kings layer remove beta
  # Then
  assert_success
  [ "$(registry)" = "$(printf '%s\n%s' "$BATS_TEST_TMPDIR/one" "$BATS_TEST_TMPDIR/three")" ]
}

@test "layer remove drops blank lines from the registry" {
  # Given a registry with a blank line
  printf '\n' >> "$KINGS_HOME/layers"
  # When
  run kings layer remove alpha
  # Then
  assert_success
  [ "$(registry)" = "$(printf '%s\n%s' "$BATS_TEST_TMPDIR/two" "$BATS_TEST_TMPDIR/three")" ]
}
