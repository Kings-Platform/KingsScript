# Scripts/Core/layers.sh: the registered layers file and each layer's name.

load ../helpers/common

setup() {
  common_setup
  . "$SCRIPTS_DIR/Core/layers.sh"
  LAYER="$BATS_TEST_TMPDIR/my-layer"
  mkdir -p "$LAYER"
}

@test "layers_list without a layers file prints nothing" {
  # Given no file / When
  run layers_list
  # Then
  assert_success
  assert_output ""
}

@test "layers_list skips blank lines and keeps the order" {
  # Given
  mkdir -p "$KINGS_HOME"
  printf '/b\n\n   \n/a\n' > "$KINGS_HOME/layers"
  # When
  run layers_list
  # Then
  assert_success
  assert_output "$(printf '/b\n/a')"
}

@test "layer_is_valid succeeds with a layer.env" {
  # Given
  touch "$LAYER/layer.env"
  # When / Then
  run layer_is_valid "$LAYER"
  assert_success
}

@test "layer_is_valid fails without a layer.env" {
  # Given an empty folder / When / Then
  run layer_is_valid "$LAYER"
  assert_failure
}

@test "layer_name reads LAYER_NAME" {
  # Given
  printf 'LAYER_NAME="alpha"\n' > "$LAYER/layer.env"
  # When
  run layer_name "$LAYER"
  # Then
  assert_output "alpha"
}

@test "layer_name without LAYER_NAME falls back to the folder name" {
  # Given
  touch "$LAYER/layer.env"
  # When
  run layer_name "$LAYER"
  # Then
  assert_output "my-layer"
}

@test "layer_name leaves the caller's variables intact" {
  # Given a layer.env that changes variables
  printf 'LAYER_NAME="alpha"\nFOO=changed\n' > "$LAYER/layer.env"
  FOO=original
  LAYER_NAME=caller
  # When, outside a command substitution so a leak would show
  layer_name "$LAYER" > "$BATS_TEST_TMPDIR/out"
  # Then
  assert_equal "$FOO" "original"
  assert_equal "$LAYER_NAME" "caller"
  assert_file_contains "$BATS_TEST_TMPDIR/out" "^alpha$"
}
