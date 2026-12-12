# Scripts/Kings/Layer/layer.sh `add`: see usage.bats for the scenario map.

load ../../helpers/common
load helpers

@test "layer add of a folder that does not exist exits 1" {
  # Given
  # When
  run -1 kings layer add "$BATS_TEST_TMPDIR/nope"
  # Then
  assert_output --partial "Folder not found: $BATS_TEST_TMPDIR/nope"
  [ -z "$(registry)" ]
}

@test "layer add of a folder without layer.env exits 1" {
  # Given
  mkdir -p "$BATS_TEST_TMPDIR/plain"
  # When
  run -1 kings layer add "$BATS_TEST_TMPDIR/plain"
  # Then
  assert_output --partial "Not a layer (no layer.env)"
  [ -z "$(registry)" ]
}

@test "layer add registers the absolute path and creates KINGS_HOME" {
  # Given a layer and no KINGS_HOME yet
  make_layer "$BATS_TEST_TMPDIR/alpha" alpha
  [ ! -d "$KINGS_HOME" ]
  # When
  run kings layer add "$BATS_TEST_TMPDIR/alpha"
  # Then
  assert_success
  assert_output --partial "Layer added: alpha ($BATS_TEST_TMPDIR/alpha)"
  [ "$(registry)" = "$BATS_TEST_TMPDIR/alpha" ]
}

@test "layer add turns a relative path into an absolute one" {
  # Given
  make_layer "$BATS_TEST_TMPDIR/rel/alpha" alpha
  cd "$BATS_TEST_TMPDIR/rel"
  # When
  run kings layer add alpha
  # Then
  assert_success
  [ "$(registry)" = "$(cd "$BATS_TEST_TMPDIR/rel/alpha" && pwd)" ]
}

@test "layer add appends after the layers already registered" {
  # Given
  make_layer "$BATS_TEST_TMPDIR/alpha" alpha
  make_layer "$BATS_TEST_TMPDIR/beta" beta
  # When
  kings layer add "$BATS_TEST_TMPDIR/alpha" 2> /dev/null
  run kings layer add "$BATS_TEST_TMPDIR/beta"
  # Then
  assert_success
  [ "$(registry)" = "$(printf '%s\n%s' "$BATS_TEST_TMPDIR/alpha" "$BATS_TEST_TMPDIR/beta")" ]
}

@test "layer add of the same folder twice warns, exits 0 and keeps one entry" {
  # Given
  make_layer "$BATS_TEST_TMPDIR/alpha" alpha
  kings layer add "$BATS_TEST_TMPDIR/alpha" 2> /dev/null
  # When the second time has a trailing slash
  run kings layer add "$BATS_TEST_TMPDIR/alpha/"
  # Then
  assert_success
  assert_output --partial "WARN: Already registered: alpha"
  [ "$(registry | wc -l | tr -d ' ')" -eq 1 ]
}

@test "layer add of another folder with the same name exits 1 and keeps the registry" {
  # Given
  make_layer "$BATS_TEST_TMPDIR/one" same
  make_layer "$BATS_TEST_TMPDIR/two" same
  register "$BATS_TEST_TMPDIR/one"
  # When
  run -1 kings layer add "$BATS_TEST_TMPDIR/two"
  # Then
  assert_output --partial "A layer named 'same' is already registered: $BATS_TEST_TMPDIR/one"
  [ "$(registry)" = "$BATS_TEST_TMPDIR/one" ]
}

@test "layer add ignores the name of a registered folder that is gone" {
  # Given a registered layer whose folder was deleted
  register "$BATS_TEST_TMPDIR/same"
  make_layer "$BATS_TEST_TMPDIR/new" same
  # When
  run kings layer add "$BATS_TEST_TMPDIR/new"
  # Then
  assert_success
  [ "$(registry | wc -l | tr -d ' ')" -eq 2 ]
}
