# Scripts/Installers/Gem/install-gem.sh: `kings install-gem <gem> [version]`. `gem` is a stub that keeps
# the installed gems in a file and fails the installs a test asks for; osascript is a fake.
#
# Scenario map:
#   usage        no gem -> exit 1, usage, gem not called
#   installed    already installed (any version, or the requested one) -> info, exit 0, no install
#   happy        installs with --user-install (and -v when given), reports success, banner
#   pinned       a gem with pinned dependencies installs them first, at their versions; one already
#                installed is skipped; a gem without any installs nothing extra
#   suggestion   a failure suggesting "gem install X -v N" installs that, then retries the gem
#   no help      a failure without a suggestion -> exit 1 with the log path, failure banner
#   attempts     suggestions that never fix the install stop after 5 rounds -> exit 1

load ../helpers/common

setup() {
  common_setup
  export GEMS_DIR="$BATS_TEST_TMPDIR/gems"
  mkdir -p "$GEMS_DIR" "$FAKE_LOG"
  : > "$GEMS_DIR/installed"
  fake_install osascript
  install_gem_stub
}

# gem: `list -i ^NAME$ [-v V]` answers from $GEMS_DIR/installed ("name version" lines); `install NAME
# [-v V]` fails with the text of $GEMS_DIR/fail.NAME when that file exists, unless $GEMS_DIR/needs.NAME
# ("dep version") says the failure ends once that dependency is installed; otherwise records the gem.
install_gem_stub() {
  cat > "$FAKE_BIN/gem" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/gem.calls"
cmd="\$1"; shift
name=""; version=""
case "\$cmd" in
  list) name="\${2#^}"; name="\${name%\\\$}"; [ "\$3" = "-v" ] && version="\$4" ;;
  install) name="\$1"; [ "\$2" = "-v" ] && version="\$3" ;;
esac
case "\$cmd" in
  list)
    if [ -n "\$version" ]; then grep -qx "\$name \$version" "$GEMS_DIR/installed"; else grep -q "^\$name " "$GEMS_DIR/installed"; fi ;;
  install)
    if [ -f "$GEMS_DIR/fail.\$name" ] && ! { [ -f "$GEMS_DIR/needs.\$name" ] && grep -qx "\$(cat "$GEMS_DIR/needs.\$name")" "$GEMS_DIR/installed"; }; then
      cat "$GEMS_DIR/fail.\$name"; exit 1
    fi
    printf '%s %s\n' "\$name" "\${version:-latest}" >> "$GEMS_DIR/installed" ;;
esac
STUB
  chmod +x "$FAKE_BIN/gem"
}

@test "install-gem without a gem exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings install-gem
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings install-gem <gem> [version]"* ]] || false
  fake_assert_not_called gem
}

@test "install-gem skips a gem that is already installed" {
  # Given
  echo "rake latest" > "$GEMS_DIR/installed"
  # When
  run --separate-stderr kings install-gem rake
  # Then
  assert_success
  [[ "$stderr" == *"rake already installed"* ]] || false
  run ! grep -q "^install" "$FAKE_LOG/gem.calls"
}

@test "install-gem installs a missing gem for the user and reports it" {
  # Given
  # When
  run --separate-stderr kings install-gem rake
  # Then
  assert_success
  [[ "$stderr" == *"rake installed in 00:00:0"* ]] || false
  fake_assert_called gem "install rake --user-install"
  fake_assert_called osascript "- kings install-gem rake installed"
}

@test "install-gem passes the requested version" {
  # Given another version of the gem is installed
  echo "rake 1.0" > "$GEMS_DIR/installed"
  # When
  run --separate-stderr kings install-gem rake 2.0
  # Then
  assert_success
  fake_assert_called gem "install rake -v 2.0 --user-install"
}

@test "install-gem installs the pinned dependencies of a gem first" {
  # Given the cocoapods pin (concurrent-ruby 1.3.4)
  # When
  run --separate-stderr kings install-gem cocoapods
  # Then
  assert_success
  run grep "^install" "$FAKE_LOG/gem.calls"
  assert_line --index 0 "install concurrent-ruby -v 1.3.4 --user-install"
  assert_line --index 1 "install cocoapods --user-install"
}

@test "install-gem skips a pinned dependency that is already installed" {
  # Given
  echo "concurrent-ruby 1.3.4" > "$GEMS_DIR/installed"
  # When
  run --separate-stderr kings install-gem cocoapods
  # Then
  assert_success
  run ! grep -q "^install concurrent-ruby" "$FAKE_LOG/gem.calls"
  fake_assert_called gem "install cocoapods --user-install"
}

@test "install-gem installs the dependency a failure suggests and retries" {
  # Given the first attempt fails suggesting an older dependency, and works once it is installed
  echo "ERROR: Try: gem install nokogiri -v 1.2.3" > "$GEMS_DIR/fail.rake"
  echo "nokogiri 1.2.3" > "$GEMS_DIR/needs.rake"
  # When
  run --separate-stderr kings install-gem rake
  # Then
  assert_success
  run grep "^install" "$FAKE_LOG/gem.calls"
  assert_line --index 0 "install rake --user-install"
  assert_line --index 1 "install nokogiri -v 1.2.3 --user-install"
  assert_line --index 2 "install rake --user-install"
}

@test "install-gem without a suggestion exits 1 with the log path" {
  # Given
  echo "ERROR: something else broke" > "$GEMS_DIR/fail.rake"
  # When
  run --separate-stderr kings install-gem rake
  # Then
  assert_failure 1
  [[ "$stderr" == *"Couldn't install rake"* ]] || false
  [[ "$stderr" == *"$(today_log)"* ]] || false
  [ "$(grep -c "^install rake" "$FAKE_LOG/gem.calls")" = "1" ]
  fake_assert_called osascript "- kings install-gem rake failed"
}

@test "install-gem gives up after 5 rounds of suggestions" {
  # Given every failure suggests another install
  echo "Try: gem install nokogiri -v 1.2.3" > "$GEMS_DIR/fail.rake"
  # When
  run --separate-stderr kings install-gem rake
  # Then
  assert_failure 1
  [ "$(grep -c "^install rake" "$FAKE_LOG/gem.calls")" = "5" ]
  [ "$(grep -c "^install nokogiri -v 1.2.3" "$FAKE_LOG/gem.calls")" = "5" ]
}
