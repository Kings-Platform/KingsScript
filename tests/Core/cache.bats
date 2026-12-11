# Scripts/Core/cache.sh: key=value lines in $KINGS_HOME/cache.txt.

load ../helpers/common

setup() {
  common_setup
  . "$SCRIPTS_DIR/Core/cache.sh"
}

@test "cache_get without a cache file prints nothing" {
  # Given no cache file / When
  run cache_get a
  # Then
  assert_success
  assert_output ""
}

@test "cache_set then cache_get reads the value" {
  # Given
  cache_set color blue
  # When
  run cache_get color
  # Then
  assert_output "blue"
}

@test "cache_set of an existing key replaces it" {
  # Given
  cache_set color blue
  # When
  cache_set color red
  # Then
  run cache_get color
  assert_output "red"
  run grep -c '^color=' "$KINGS_HOME/cache.txt"
  assert_output "1"
}

@test "cache_unset removes only that key" {
  # Given
  cache_set a 1
  cache_set b 2
  # When
  cache_unset a
  # Then
  run cat "$KINGS_HOME/cache.txt"
  assert_output "b=2"
}

@test "cache_get key with a dot matches literally" {
  # Given
  cache_set aXb wrong
  # When
  run cache_get a.b
  # Then
  assert_output ""
}

@test "cache_get key that prefixes another does not read the other" {
  # Given
  cache_set ab long
  # When
  run cache_get a
  # Then
  assert_output ""
}

@test "cache_get value with = is read whole" {
  # Given
  cache_set url "a=b=c"
  # When
  run cache_get url
  # Then
  assert_output "a=b=c"
}
