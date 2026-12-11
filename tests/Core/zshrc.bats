# Scripts/Core/zshrc.sh: named blocks in $ZDOTDIR/.zshrc.

load ../helpers/common

setup() {
  common_setup
  . "$SCRIPTS_DIR/Core/zshrc.sh"
}

# assert_zshrc <printf format>: the whole file equals the text.
assert_zshrc() {
  # shellcheck disable=SC2059
  printf "$1" > "$BATS_TEST_TMPDIR/expected"
  run diff "$BATS_TEST_TMPDIR/expected" "$ZDOTDIR/.zshrc"
  assert_success
}

@test "zshrc_set_block without a .zshrc creates it with the block" {
  # Given no file / When
  zshrc_set_block foo "line1"
  # Then
  assert_zshrc '\n# >>> foo >>>\nline1\n# <<< foo <<<\n'
}

@test "zshrc_set_block appends after the existing content" {
  # Given
  printf 'a\nb\n' > "$ZDOTDIR/.zshrc"
  # When
  zshrc_set_block foo "x"
  # Then
  assert_zshrc 'a\nb\n\n# >>> foo >>>\nx\n# <<< foo <<<\n'
}

@test "zshrc_set_block of an existing block swaps only its content in place" {
  # Given
  printf 'before\n\n# >>> foo >>>\nold\nold2\n# <<< foo <<<\nafter\n' > "$ZDOTDIR/.zshrc"
  # When
  zshrc_set_block foo "new"
  # Then
  assert_zshrc 'before\n\n# >>> foo >>>\nnew\n# <<< foo <<<\nafter\n'
}

@test "zshrc_remove_block removes the block and the blank line before it" {
  # Given
  printf 'a\nb\n' > "$ZDOTDIR/.zshrc"
  zshrc_set_block foo "x"
  printf 'c\n' >> "$ZDOTDIR/.zshrc"
  # When
  zshrc_remove_block foo
  # Then
  assert_zshrc 'a\nb\nc\n'
}

@test "zshrc_remove_block without a .zshrc succeeds and creates nothing" {
  # Given no file / When
  run zshrc_remove_block foo
  # Then
  assert_success
  assert_file_not_exists "$ZDOTDIR/.zshrc"
}

@test "zshrc_remove_block without the block leaves the file as it was" {
  # Given
  printf 'a\n\nb\n' > "$ZDOTDIR/.zshrc"
  # When
  run zshrc_remove_block foo
  # Then
  assert_success
  assert_zshrc 'a\n\nb\n'
}

@test "zshrc_has_block succeeds with the block" {
  # Given
  zshrc_set_block foo "x"
  # When / Then
  run zshrc_has_block foo
  assert_success
}

@test "zshrc_has_block fails without the block" {
  # Given
  printf 'a\n' > "$ZDOTDIR/.zshrc"
  # When / Then
  run zshrc_has_block foo
  assert_failure
}

@test "zshrc_set_block keeps a symlinked .zshrc a symlink" {
  # Given
  mkdir -p "$HOME/dotfiles"
  printf 'a\n' > "$HOME/dotfiles/zshrc"
  ln -s "$HOME/dotfiles/zshrc" "$ZDOTDIR/.zshrc"
  # When
  zshrc_set_block foo "x"
  # Then
  assert_link_exists "$ZDOTDIR/.zshrc"
  assert_file_contains "$HOME/dotfiles/zshrc" "^# >>> foo >>>$"
}
