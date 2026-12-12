# Scripts/Kings/Help/help.sh: `kings help`, the core command list followed by each layer's own.
#
# Scenario map:
#   entry        `kings` with no command, `help`, `-h` and `--help` all print the help, exit 0
#   core         usage line and the section titles; a row is "  command" padded to 34 + description;
#                every command routed by main.sh is listed (repo-checks.sh also guards this)
#   no layers    nothing after the core part
#   layer        "<name> (<path>)" header, then the output of the layer's `main.sh help`
#   layer name   LAYER_NAME from layer.env; the folder name when layer.env has none
#   layer broken folder gone -> "(missing)"; folder without an executable main.sh -> "(no commands)"
#   order        layers in registry order, after the core part
#   stdin        a layer's help can't consume stdin (it gets /dev/null)

load ../helpers/common

# add_layer <dir name> [main.sh body]: registered; with a body the layer has an executable main.sh.
add_layer() {
  local dir="$BATS_TEST_TMPDIR/layers/$1"
  mkdir -p "$dir" "$KINGS_HOME"
  [ -n "$LAYER_NAME_FOR_TEST" ] && printf 'LAYER_NAME="%s"\n' "$LAYER_NAME_FOR_TEST" > "$dir/layer.env"
  if [ -n "$2" ]; then
    printf '#!/bin/bash\n%s\n' "$2" > "$dir/main.sh"
    chmod +x "$dir/main.sh"
  fi
  printf '%s\n' "$dir" >> "$KINGS_HOME/layers"
}

@test "kings without a command prints the help" {
  # Given
  # When
  run kings
  # Then
  assert_success
  assert_line --index 0 "Usage: kings <command> [args...]"
}

@test "kings help, -h and --help print the same help" {
  # Given
  help="$(kings help)"
  # When
  run kings -h
  # Then
  assert_success
  assert_output "$help"
  run kings --help
  assert_output "$help"
}

@test "help lists the sections of the core commands" {
  # Given
  # When
  run kings help
  # Then
  assert_success
  for section in "Kings:" "Git:" "Xcode:" "Slack:" "Installers (no admin rights needed):" "AI:" "Design:" "Chrome:" "Mail:" "Media:"; do
    assert_line "$section"
  done
}

@test "help pads a command to 34 characters before its description" {
  # Given
  # When
  run kings help
  # Then
  assert_success
  assert_line "  help                               Show this help"
}

@test "help lists every command main.sh routes" {
  # Given
  commands="$(sed -n '/^run_core_command()/,/^}/p' "$SCRIPTS_DIR/main.sh" | sed -nE 's/^    ([a-z][a-z0-9-]*).*\) exec .*/\1/p')"
  # When
  run kings help
  # Then
  assert_success
  for command in $commands; do
    [ "$command" = "help" ] && continue
    printf '%s\n' "$output" | grep -qE "^  $command( |$)" || { echo "missing: $command" >&2; return 1; }
  done
}

@test "help without layers ends with the core part" {
  # Given
  # When
  run kings help
  # Then
  assert_success
  # bash 3.2 (macOS) has no negative array indexes.
  [[ "${lines[${#lines[@]}-1]}" == "  video-edit "* ]] || false
}

@test "help shows each layer under its name and path with its own list" {
  # Given
  LAYER_NAME_FOR_TEST=acme add_layer acme-dir 'echo "  acme-cmd   Does acme things"'
  # When
  run kings help
  # Then
  assert_success
  assert_line "acme ($BATS_TEST_TMPDIR/layers/acme-dir):"
  assert_line "  acme-cmd   Does acme things"
}

@test "help names a layer without LAYER_NAME after its folder" {
  # Given
  LAYER_NAME_FOR_TEST="" add_layer plain-dir 'echo "  plain-cmd   x"'
  # When
  run kings help
  # Then
  assert_success
  assert_line "plain-dir ($BATS_TEST_TMPDIR/layers/plain-dir):"
}

@test "help runs the layer's main.sh with the argument help" {
  # Given
  LAYER_NAME_FOR_TEST=acme add_layer acme-dir 'echo "args=$*"'
  # When
  run kings help
  # Then
  assert_success
  assert_line "args=help"
}

@test "help marks a registered layer whose folder is gone as missing" {
  # Given
  mkdir -p "$KINGS_HOME"
  printf '%s\n' "$BATS_TEST_TMPDIR/layers/gone" > "$KINGS_HOME/layers"
  # When
  run kings help
  # Then
  assert_success
  assert_line "gone ($BATS_TEST_TMPDIR/layers/gone):"
  assert_line --partial "(missing)"
  assert_line --partial "kings layer remove"
}

@test "help marks a layer without an executable main.sh as having no commands" {
  # Given
  LAYER_NAME_FOR_TEST=quiet add_layer quiet-dir
  # When
  run kings help
  # Then
  assert_success
  assert_line "quiet ($BATS_TEST_TMPDIR/layers/quiet-dir):"
  assert_line --partial "(no commands)"
}

@test "help lists layers in registry order after the core part" {
  # Given
  LAYER_NAME_FOR_TEST=first add_layer d1 'echo "  first-cmd"'
  LAYER_NAME_FOR_TEST=second add_layer d2 'echo "  second-cmd"'
  # When
  run kings help
  # Then
  assert_success
  text="$output"
  [[ "${text%%first (*}" == *"video-edit"* ]] || false
  [[ "${text%%second (*}" == *"first-cmd"* ]] || false
}

@test "help gives a layer's help /dev/null as stdin" {
  # Given a layer help that would wait for input and the next layer after it
  LAYER_NAME_FOR_TEST=reader add_layer d1 'cat > /dev/null; echo "  read-ok"'
  LAYER_NAME_FOR_TEST=after add_layer d2 'echo "  after-cmd"'
  # When
  run kings help < <(printf 'swallowed\n')
  # Then
  assert_success
  assert_line "  read-ok"
  assert_line "  after-cmd"
}
