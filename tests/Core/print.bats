# Scripts/Core/print.sh: messages on stderr (plain off a terminal) and in the day's log.

load ../helpers/common

setup() {
  common_setup
  . "$SCRIPTS_DIR/Core/print.sh"
}

@test "print_error off a terminal prints a plain ERROR line on stderr only" {
  # Given stderr is not a terminal (run captures it)
  # When
  run --separate-stderr print_error "x"
  # Then
  assert_success
  assert_output ""
  assert_equal "$stderr" "ERROR: x"
}

@test "print_warn print_info print_success print_title use their prefix on stderr" {
  # Given / When / Then
  run --separate-stderr print_warn "w"
  assert_output ""
  assert_equal "$stderr" "WARN: w"
  run --separate-stderr print_info "i"
  assert_equal "$stderr" "i"
  run --separate-stderr print_success "s"
  assert_equal "$stderr" "s"
  run --separate-stderr print_title "t"
  assert_equal "$stderr" "t"
}

@test "print_error writes the message to the day's log" {
  # Given
  export KINGS_CMD=mycmd
  # When
  print_error "x" 2> /dev/null
  # Then
  assert_file_contains "$(today_log)" "^\[[0-9-]* [0-9:]*\] \[mycmd #[0-9]*\] ERROR: x$"
}
