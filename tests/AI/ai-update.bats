# Scripts/AI/Update/ai-update.sh: `kings ai-update [--auto]`, updates the Claude Code plugins. `claude` is a
# stub that answers from files and records its calls (no plugin is touched); the marketplace clones are
# real throwaway git repositories under the test's temp folder; osascript is a fake.
#
# Scenario map:
#   usage         unknown argument -> exit 1, usage, claude not called
#   no claude     manual run -> exit 1; --auto -> exit 0 with nothing done
#   plugins       every installed plugin is updated with its scope (user when the list has none);
#                 "updated from" in the answer -> reported, otherwise "already up to date"
#   banner        --auto notifies about an update, a manual run does not
#   marketplaces  the remote ones are refreshed; a failure only warns and the plugins still update
#   local clone   clean on its default branch -> pulled; folder without .git -> ignored
#   clone state   on another branch or dirty: --auto skips the clone, its plugins are not updated and
#                 the skip is reported; a manual run does not pull but installs what is checked out

load ../helpers/common
load ../Git/helpers

setup() {
  common_setup
  export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
  export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
  export GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR"
  export GIT_CONFIG_NOSYSTEM=1
  REPO="$BATS_TEST_TMPDIR/work/repo"
  ORIGIN="$BATS_TEST_TMPDIR/work/origin.git"
  export CLAUDE_DIR="$BATS_TEST_TMPDIR/claude"
  mkdir -p "$CLAUDE_DIR" "$FAKE_LOG"
  echo '[]' > "$CLAUDE_DIR/marketplaces.json"
  echo '[]' > "$CLAUDE_DIR/plugins.json"
  fake_install osascript
  install_claude_stub
}

# claude: records its arguments (claude.calls) and answers `plugin marketplace list --json` and
# `plugin list --json` from files; `plugin update <id>` prints update.<id> ("already at latest" when
# there is none); `plugin marketplace update` fails when marketplace-update-fails exists.
install_claude_stub() {
  cat > "$FAKE_BIN/claude" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/claude.calls"
case "\$*" in
  "plugin marketplace list --json") cat "$CLAUDE_DIR/marketplaces.json" ;;
  "plugin list --json") cat "$CLAUDE_DIR/plugins.json" ;;
  "plugin marketplace update") [ -f "$CLAUDE_DIR/marketplace-update-fails" ] && exit 1 ;;
  "plugin update "*)
    if [ -f "$CLAUDE_DIR/update.\$3" ]; then cat "$CLAUDE_DIR/update.\$3"; else echo "already at latest"; fi ;;
esac
STUB
  chmod +x "$FAKE_BIN/claude"
}

# plugins <json>: the installed plugins, as `claude plugin list --json` prints them.
plugins() {
  printf '%s\n' "$1" > "$CLAUDE_DIR/plugins.json"
}

# local_marketplace <name>: registers REPO as a marketplace that is a local folder.
local_marketplace() {
  printf '[{"name":"%s","source":"directory","path":"%s"},{"name":"remote","source":"github"}]\n' \
    "$1" "$REPO" > "$CLAUDE_DIR/marketplaces.json"
}

# origin_moves_ahead: a new commit on origin's default branch, which the clone doesn't have yet.
origin_moves_ahead() {
  git clone -q "$ORIGIN" "$BATS_TEST_TMPDIR/other" 2> /dev/null
  (cd "$BATS_TEST_TMPDIR/other" && printf 'two\n' > new.txt && git add new.txt && git commit -q -m "second" && git push -q origin HEAD 2> /dev/null)
}

clone_has_new_commit() {
  [ -f "$REPO/new.txt" ]
}

@test "ai-update with an unknown argument exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings ai-update --now
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings ai-update [--auto]"* ]] || false
  fake_assert_not_called claude
}

@test "ai-update without claude exits 1" {
  # Given
  rm "$FAKE_BIN/claude"
  path_without claude
  # When
  run -1 --separate-stderr kings ai-update
  # Then
  [[ "$stderr" == *"Claude Code not found"* ]] || false
}

@test "ai-update --auto without claude exits 0 and says nothing" {
  # Given
  rm "$FAKE_BIN/claude"
  path_without claude
  # When
  run --separate-stderr kings ai-update --auto
  # Then
  assert_success
  assert_output ""
  assert_equal "$stderr" ""
}

@test "ai-update updates each plugin with its scope and reports when there is nothing new" {
  # Given one plugin with a scope and one without
  plugins '[{"id":"kings-core@kings","scope":"project"},{"id":"other@kings"}]'
  # When
  run --separate-stderr kings ai-update
  # Then
  assert_success
  [[ "$stderr" == *"Plugins already up to date"* ]] || false
  fake_assert_called claude "plugin marketplace update"
  fake_assert_called claude "plugin update kings-core@kings --scope project"
  fake_assert_called claude "plugin update other@kings --scope user"
}

@test "ai-update reports the plugins that got a new version" {
  # Given
  plugins '[{"id":"kings-core@kings"},{"id":"other@kings"}]'
  echo "Plugin updated from 1.0.0 to 1.1.0" > "$CLAUDE_DIR/update.kings-core@kings"
  # When
  run --separate-stderr kings ai-update
  # Then
  assert_success
  [[ "$stderr" == *"Updated: kings-core — restart running Claude sessions to apply"* ]] || false
  [[ "$stderr" != *"other"* ]] || false
  fake_assert_not_called osascript
}

@test "ai-update --auto notifies about an update" {
  # Given
  plugins '[{"id":"kings-core@kings"}]'
  echo "Plugin updated from 1.0.0 to 1.1.0" > "$CLAUDE_DIR/update.kings-core@kings"
  # When
  run --separate-stderr kings ai-update --auto
  # Then
  assert_success
  fake_assert_called osascript "- Claude plugins updated kings-core — restart Claude sessions to apply"
}

@test "ai-update only warns when the marketplaces can't be refreshed" {
  # Given
  touch "$CLAUDE_DIR/marketplace-update-fails"
  plugins '[{"id":"kings-core@kings"}]'
  # When
  run --separate-stderr kings ai-update
  # Then
  assert_success
  [[ "$stderr" == *"WARN: Couldn't update the marketplaces"* ]] || false
  fake_assert_called claude "plugin update kings-core@kings --scope user"
}

@test "ai-update pulls a clean clone on its default branch before updating" {
  # Given
  make_repo
  origin_moves_ahead
  local_marketplace kings
  plugins '[{"id":"kings-core@kings"}]'
  # When
  run --separate-stderr kings ai-update --auto
  # Then
  assert_success
  clone_has_new_commit
  fake_assert_called claude "plugin update kings-core@kings --scope user"
}

@test "ai-update --auto skips a clone on another branch and its plugins" {
  # Given
  make_repo
  origin_moves_ahead
  git switch -q -c wip
  local_marketplace kings
  plugins '[{"id":"kings-core@kings"},{"id":"other@elsewhere"}]'
  # When
  run --separate-stderr kings ai-update --auto
  # Then
  assert_success
  [[ "$stderr" == *"Skipped (clone not clean or not on its default branch): kings"* ]] || false
  assert_not_exist "$REPO/new.txt"
  run ! grep -q "plugin update kings-core@kings" "$FAKE_LOG/claude.calls"
  fake_assert_called claude "plugin update other@elsewhere --scope user"
}

@test "ai-update --auto skips a clone with local changes" {
  # Given
  make_repo
  printf 'edited\n' > tracked.txt
  local_marketplace kings
  plugins '[{"id":"kings-core@kings"}]'
  # When
  run --separate-stderr kings ai-update --auto
  # Then
  assert_success
  [[ "$stderr" == *"Skipped"* ]] || false
  fake_assert_not_called osascript
  run ! grep -q "plugin update kings-core@kings" "$FAKE_LOG/claude.calls"
}

@test "ai-update by hand installs the checked out branch without pulling" {
  # Given
  make_repo
  origin_moves_ahead
  git switch -q -c wip
  local_marketplace kings
  plugins '[{"id":"kings-core@kings"}]'
  # When
  run --separate-stderr kings ai-update
  # Then
  assert_success
  [[ "$stderr" == *"WARN: kings: installing the commit checked out on 'wip' (not pulled)"* ]] || false
  assert_not_exist "$REPO/new.txt"
  fake_assert_called claude "plugin update kings-core@kings --scope user"
}

@test "ai-update ignores a local marketplace folder that is not a git clone" {
  # Given
  mkdir -p "$REPO"
  local_marketplace kings
  plugins '[{"id":"kings-core@kings"}]'
  # When
  run --separate-stderr kings ai-update --auto
  # Then
  assert_success
  fake_assert_called claude "plugin update kings-core@kings --scope user"
}
