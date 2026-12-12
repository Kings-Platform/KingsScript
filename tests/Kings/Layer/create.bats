# Scripts/Kings/Layer/layer.sh `create`: see usage.bats for the scenario map.

load ../../helpers/common
load helpers

@test "layer create copies the template and names the layer after the folder" {
  # Given
  local dir="$BATS_TEST_TMPDIR/mine"
  # When
  run kings layer create "$dir"
  # Then
  assert_success
  assert_output --partial "Layer 'mine' created at $dir"
  assert_output --partial "Register it with: kings layer add $dir"
  assert_file_exists "$dir/main.sh"
  assert_file_exists "$dir/checkup.sh"
  assert_file_exists "$dir/Scripts/Hello/hello.sh"
  assert_file_exists "$dir/hooks/README.md"
  [ -x "$dir/main.sh" ]
  [ "$(cat "$dir/layer.env")" = 'LAYER_NAME="mine"' ]
}

@test "layer create uses the given name over the folder's" {
  # Given
  # When
  run kings layer create "$BATS_TEST_TMPDIR/mine" custom
  # Then
  assert_success
  assert_output --partial "Layer 'custom' created"
  [ "$(cat "$BATS_TEST_TMPDIR/mine/layer.env")" = 'LAYER_NAME="custom"' ]
}

@test "layer create accepts an existing empty folder" {
  # Given
  mkdir -p "$BATS_TEST_TMPDIR/empty"
  # When
  run kings layer create "$BATS_TEST_TMPDIR/empty"
  # Then
  assert_success
  assert_file_exists "$BATS_TEST_TMPDIR/empty/main.sh"
}

@test "layer create creates the missing parents of a nested path" {
  # Given
  # When
  run kings layer create "$BATS_TEST_TMPDIR/a/b/c"
  # Then
  assert_success
  assert_file_exists "$BATS_TEST_TMPDIR/a/b/c/layer.env"
}

@test "layer create in a non-empty folder exits 1 and writes nothing" {
  # Given
  mkdir -p "$BATS_TEST_TMPDIR/busy"
  printf 'keep\n' > "$BATS_TEST_TMPDIR/busy/file.txt"
  # When
  run -1 kings layer create "$BATS_TEST_TMPDIR/busy"
  # Then
  assert_output --partial "Folder exists and is not empty: $BATS_TEST_TMPDIR/busy"
  [ "$(ls "$BATS_TEST_TMPDIR/busy")" = "file.txt" ]
}

@test "layer create over an existing file exits 1" {
  # Given
  printf 'x\n' > "$BATS_TEST_TMPDIR/afile"
  # When
  run -1 kings layer create "$BATS_TEST_TMPDIR/afile"
  # Then
  assert_output --partial "Folder exists and is not empty"
  [ "$(cat "$BATS_TEST_TMPDIR/afile")" = "x" ]
}

@test "layer create does not register the layer" {
  # Given
  # When
  run kings layer create "$BATS_TEST_TMPDIR/mine"
  # Then
  assert_success
  [ ! -e "$KINGS_HOME/layers" ]
}

@test "layer create makes a layer that layer add accepts" {
  # Given
  kings layer create "$BATS_TEST_TMPDIR/mine" fresh 2> /dev/null
  # When
  run kings layer add "$BATS_TEST_TMPDIR/mine"
  # Then
  assert_success
  assert_output --partial "Layer added: fresh"
}

@test "layer create refuses a name that would run code when layer.env is read" {
  # Given names that close the quote, expand a variable or run a command
  local name
  for name in 'x"; touch "'"$BATS_TEST_TMPDIR"'/pwned"; "' 'x$(touch '"$BATS_TEST_TMPDIR"'/pwned)' 'x`touch '"$BATS_TEST_TMPDIR"'/pwned`' 'x$HOME' 'x\y'; do
    # When
    run -1 kings layer create "$BATS_TEST_TMPDIR/mine" "$name"
    # Then nothing was created and nothing ran
    assert_output --partial "Invalid layer name"
    [ ! -e "$BATS_TEST_TMPDIR/mine" ]
    [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
  done
}

@test "layer create refuses a folder name with a quote when no name is given" {
  # Given a folder whose name would end up in layer.env
  # When
  run -1 kings layer create "$BATS_TEST_TMPDIR"'/a"b'
  # Then
  assert_output --partial "Invalid layer name"
  [ ! -e "$BATS_TEST_TMPDIR"'/a"b' ]
}
