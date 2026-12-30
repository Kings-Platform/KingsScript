# Scripts/Design/OpenDesign/open-design.sh: `kings open-design projects`.
# Scenario map: see usage.bats. Covered here: daemon down, the list as id<TAB>name, an empty list,
# and the API failing after the daemon answered health.

load ../../helpers/common
load helpers

@test "projects with the daemon down exits 1 pointing at start" {
  # Given
  # When
  run --separate-stderr kings open-design projects
  # Then
  assert_failure 1
  assert_equal "$output" ""
  [[ "$stderr" == *"OpenDesign is not running (kings open-design start)"* ]]
  assert_equal "$(request_count 'GET /api/projects')" "0"
}

@test "projects prints one id and name per line, tab separated" {
  # Given
  daemon_up
  route GET /api/projects '{"projects":[{"id":"p1","name":"demo"},{"id":"p2","name":"site with spaces"}]}'
  # When
  run --separate-stderr kings open-design projects
  # Then
  assert_success
  assert_line --index 0 "$(printf 'p1\tdemo')"
  assert_line --index 1 "$(printf 'p2\tsite with spaces')"
  assert_equal "${#lines[@]}" "2"
}

@test "projects with no projects prints nothing" {
  # Given
  daemon_up
  route GET /api/projects '{"projects":[]}'
  # When
  run kings open-design projects
  # Then
  assert_success
  assert_equal "$output" ""
}

@test "projects exits 1 with a message when the daemon fails the request" {
  # Given a daemon that answers health but errors on the list
  daemon_up
  # When
  run --separate-stderr kings open-design projects
  # Then
  assert_failure 1
  assert_equal "$output" ""
  [[ "$stderr" == *"Could not list the projects"* ]]
}
