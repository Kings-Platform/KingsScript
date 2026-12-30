# Scripts/Installers/Tabby/install-tabby.sh: `kings install-tabby`. curl and unzip are stubs (nothing is
# downloaded, no real archive exists); the app folder and ~/.zshrc live under the test's own HOME.
#
# Scenario map:
#   already installed  no download; the .zshrc block is still written
#   happy              looks the release up, downloads the zip for this architecture, unzips into
#                      KINGS_APPS_DIR, writes the .zshrc block pointing at the app
#   no asset           no zip for this architecture in the release -> exit 1, nothing downloaded
#   download fails     curl fails -> exit 1, nothing unzipped, no .zshrc block
#   bad archive        unzip leaves no Tabby.app -> exit 1, no .zshrc block
#   zshrc              the block is replaced (never duplicated) on a rerun; the rest of the file stays

load ../helpers/common

setup() {
  common_setup
  export KINGS_APPS_DIR="$BATS_TEST_TMPDIR/apps"
  export RELEASE_FILE="$BATS_TEST_TMPDIR/release.json"
  export APP="$KINGS_APPS_DIR/Tabby.app"
  mkdir -p "$FAKE_LOG"
  # One asset per line, as the GitHub API pretty-prints them.
  printf '  "browser_download_url": "https://example.test/tabby-1.0-macos-%s.zip"\n  "browser_download_url": "https://example.test/tabby-1.0-linux.zip"\n' \
    "$(uname -m)" > "$RELEASE_FILE"
  install_stubs
  fake_install osascript
}

# curl: the releases API answers $RELEASE_FILE; any other URL is a download (-o file), failing when
# $BATS_TEST_TMPDIR/download-fails exists. unzip: creates Tabby.app in its -d folder unless
# $BATS_TEST_TMPDIR/bad-archive exists.
install_stubs() {
  cat > "$FAKE_BIN/curl" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/curl.calls"
case "\$*" in
  *api.github.com*) cat "$RELEASE_FILE"; exit 0 ;;
esac
[ -f "$BATS_TEST_TMPDIR/download-fails" ] && exit 22
while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && : > "\$2"; shift; done
STUB
  cat > "$FAKE_BIN/unzip" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/unzip.calls"
[ -f "$BATS_TEST_TMPDIR/bad-archive" ] && exit 0
while [ \$# -gt 0 ]; do [ "\$1" = "-d" ] && mkdir -p "\$2/Tabby.app/Contents/MacOS"; shift; done
STUB
  chmod +x "$FAKE_BIN/curl" "$FAKE_BIN/unzip"
}

@test "install-tabby with the app present downloads nothing and writes the shell block" {
  # Given
  mkdir -p "$APP"
  # When
  run --separate-stderr kings install-tabby
  # Then
  assert_success
  [[ "$stderr" == *"Tabby already installed: $APP"* ]] || false
  [ ! -f "$FAKE_LOG/curl.calls" ]
  grep -qxF "# >>> kings:tabby >>>" "$HOME/.zshrc"
  grep -qF "export TABBY_HOME=\"$APP/Contents/MacOS/Tabby\"" "$HOME/.zshrc"
}

@test "install-tabby downloads the zip for this architecture and unzips it into the apps folder" {
  # Given
  # When
  run --separate-stderr kings install-tabby
  # Then
  assert_success
  [[ "$stderr" == *"Tabby installed in $KINGS_APPS_DIR"* ]] || false
  assert_dir_exists "$APP"
  fake_assert_called curl "-s https://api.github.com/repos/Eugeny/tabby/releases/latest"
  grep -q "^-fL https://example.test/tabby-1.0-macos-$(uname -m).zip -o .*/tabby.zip$" "$FAKE_LOG/curl.calls"
  grep -q "^-q -o .*/tabby.zip -d $KINGS_APPS_DIR$" "$FAKE_LOG/unzip.calls"
  grep -qF "export TABBY_HOME=\"$APP/Contents/MacOS/Tabby\"" "$HOME/.zshrc"
}

@test "install-tabby without a zip for this architecture exits 1 and downloads nothing" {
  # Given a release that only has a Linux build
  printf '  "browser_download_url": "https://example.test/tabby-1.0-linux.zip"\n' > "$RELEASE_FILE"
  # When
  run -1 --separate-stderr kings install-tabby
  # Then
  [[ "$stderr" == *"No *macos-$(uname -m).zip in the latest release"* ]] || false
  [ "$(wc -l < "$FAKE_LOG/curl.calls" | tr -d ' ')" = "1" ]
  [ ! -f "$HOME/.zshrc" ]
}

@test "install-tabby exits 1 when the download fails" {
  # Given
  touch "$BATS_TEST_TMPDIR/download-fails"
  # When
  run -1 --separate-stderr kings install-tabby
  # Then
  [[ "$stderr" == *"Download failed"* ]] || false
  [ ! -f "$FAKE_LOG/unzip.calls" ]
  [ ! -f "$HOME/.zshrc" ]
}

@test "install-tabby exits 1 when the archive holds no Tabby.app" {
  # Given
  touch "$BATS_TEST_TMPDIR/bad-archive"
  # When
  run -1 --separate-stderr kings install-tabby
  # Then
  [[ "$stderr" == *"Tabby.app not found in $KINGS_APPS_DIR after unzipping"* ]] || false
  [ ! -f "$HOME/.zshrc" ]
}

@test "install-tabby on a rerun keeps one shell block and the rest of the .zshrc" {
  # Given a .zshrc with the user's own line, and Tabby already installed
  printf 'export MINE=1\n' > "$HOME/.zshrc"
  mkdir -p "$APP"
  kings install-tabby 2> /dev/null
  # When
  run --separate-stderr kings install-tabby
  # Then
  assert_success
  [ "$(grep -cxF "# >>> kings:tabby >>>" "$HOME/.zshrc")" = "1" ]
  grep -qxF "export MINE=1" "$HOME/.zshrc"
}
