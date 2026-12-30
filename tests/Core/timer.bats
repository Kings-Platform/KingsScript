# Scripts/Core/timer.sh: no decision, one format check.

load ../helpers/common

@test "timer_elapsed formats seconds as HH:MM:SS" {
  # Given
  . "$SCRIPTS_DIR/Core/timer.sh"
  SECONDS=3725
  # When, in this shell: a subshell would restart nothing but keeps the test simple
  timer_elapsed > "$BATS_TEST_TMPDIR/out"
  # Then 3725 s, or 3726 when the clock ticks between the assignment and the read
  assert_file_contains "$BATS_TEST_TMPDIR/out" "^01:02:0[56]$"
}
