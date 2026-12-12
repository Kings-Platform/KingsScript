# Scripts/Git/SwiftFormatStaged/swiftformat-staged.sh: `kings git-swiftformatstaged`.
# git is real, on a throwaway repository; swiftformat is a stub that records its arguments and
# rewrites the file (appends a marker) when $SWIFTFORMAT_CHANGES is 1, printing the line the real
# tool prints ("1/1 files formatted." or "0/1 files formatted.").
#
# Scenario map:
#   repo         not inside a git repository -> exit 1, swiftformat not called
#   swiftformat  not installed -> exit 1 with the install hint (after the repo check)
#   nothing      no staged files, or only non-swift ones -> info message, swiftformat not called
#   happy        staged .swift file is formatted with --swiftversion 5.9 and staged again
#   version      KINGS_SWIFT_VERSION overrides the version
#   unchanged    swiftformat changes nothing -> counted as 0 formatted, still success
#   failure      swiftformat fails on a file -> counted as 0 formatted, the run goes on
#   partial      a file with unstaged edits too is skipped with a warning, its edits stay unstaged
#   mix          several files: counts "n/total formatted, k skipped"
#   subfolder    run from a subfolder: files are found from the repo root
#   filters      deleted staged files are not formatted; a renamed one is
#   names        file names with spaces and with non-ASCII characters work

load ../helpers/common
load helpers

install_swiftformat_stub() {
  cat > "$FAKE_BIN/swiftformat" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/swiftformat.calls"
[ -f "\$1" ] || { echo "no such file: \$1" >&2; exit 70; }
[ "\${SWIFTFORMAT_FAILS:-0}" = 1 ] && { echo "error: parse failure" >&2; exit 70; }
echo "Running SwiftFormat..."
if [ "\${SWIFTFORMAT_CHANGES:-1}" = 1 ]; then
  echo "// formatted" >> "\$1"
  echo "1/1 files formatted."
else
  echo "0/1 files formatted."
fi
STUB
  chmod +x "$FAKE_BIN/swiftformat"
  mkdir -p "$FAKE_LOG"
}

# stage_swift <file> [content]: writes and stages a new swift file.
stage_swift() {
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "${2:-let a = 1}" > "$1"
  git add "$1"
}

staged_content() {
  git show ":$1"
}

@test "git-swiftformatstaged outside a repository exits 1" {
  # Given
  install_swiftformat_stub
  mkdir -p "$BATS_TEST_TMPDIR/empty"
  cd "$BATS_TEST_TMPDIR/empty"
  # When
  run kings git-swiftformatstaged
  # Then
  assert_failure 1
  assert_output --partial "Not a git repository:"
  fake_assert_not_called swiftformat
}

@test "git-swiftformatstaged without swiftformat exits 1 with the install hint" {
  # Given
  make_repo
  PATH="$FAKE_BIN:/usr/bin:/bin"
  # When
  run kings git-swiftformatstaged
  # Then
  assert_failure 1
  assert_output --partial "SwiftFormat not found. Install it with: brew install swiftformat"
}

@test "git-swiftformatstaged without staged swift files says so and formats nothing" {
  # Given a staged file that is not swift
  make_repo
  install_swiftformat_stub
  printf 'x\n' > notes.md
  git add notes.md
  # When
  run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "No staged .swift files in"
  fake_assert_not_called swiftformat
}

@test "git-swiftformatstaged formats a staged file and stages the result" {
  # Given
  make_repo
  install_swiftformat_stub
  stage_swift A.swift
  # When
  run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "1/1 file(s) formatted, 0 skipped as partially staged"
  fake_assert_called swiftformat "A.swift --swiftversion 5.9"
  [ "$(staged_content A.swift | tail -1)" = "// formatted" ]
  [ -z "$(git status --porcelain --untracked-files=no | grep '^.M')" ]
}

@test "git-swiftformatstaged uses KINGS_SWIFT_VERSION when set" {
  # Given
  make_repo
  install_swiftformat_stub
  stage_swift A.swift
  # When
  KINGS_SWIFT_VERSION=6.0 run kings git-swiftformatstaged
  # Then
  assert_success
  fake_assert_called swiftformat "A.swift --swiftversion 6.0"
}

@test "git-swiftformatstaged counts a file swiftformat left unchanged as not formatted" {
  # Given
  make_repo
  install_swiftformat_stub
  stage_swift A.swift
  # When
  SWIFTFORMAT_CHANGES=0 run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "0/1 file(s) formatted, 0 skipped"
  [ "$(staged_content A.swift)" = "let a = 1" ]
}

@test "git-swiftformatstaged goes on when swiftformat fails on a file" {
  # Given
  make_repo
  install_swiftformat_stub
  stage_swift A.swift
  stage_swift B.swift
  # When
  SWIFTFORMAT_FAILS=1 run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "0/2 file(s) formatted, 0 skipped"
  [ "$(fake_calls swiftformat | wc -l | tr -d ' ')" = "2" ]
}

@test "git-swiftformatstaged skips a partially staged file and keeps its unstaged edits" {
  # Given staged content plus a later, unstaged edit
  make_repo
  install_swiftformat_stub
  stage_swift A.swift "let a = 1"
  printf 'let a = 2\n' > A.swift
  # When
  run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "Skipped (partially staged): A.swift"
  assert_output --partial "0/1 file(s) formatted, 1 skipped as partially staged"
  fake_assert_not_called swiftformat
  [ "$(staged_content A.swift)" = "let a = 1" ]
  [ "$(cat A.swift)" = "let a = 2" ]
}

@test "git-swiftformatstaged counts formatted and skipped files together" {
  # Given one clean and one partially staged file
  make_repo
  install_swiftformat_stub
  stage_swift Clean.swift
  stage_swift Partial.swift
  printf 'let b = 2\n' >> Partial.swift
  # When
  run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "1/2 file(s) formatted, 1 skipped as partially staged"
  fake_assert_called swiftformat "Clean.swift --swiftversion 5.9"
}

@test "git-swiftformatstaged from a subfolder finds the files from the repo root" {
  # Given
  make_repo
  install_swiftformat_stub
  stage_swift Sources/App/View.swift
  cd Sources/App
  # When
  run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "1/1 file(s) formatted"
  fake_assert_called swiftformat "Sources/App/View.swift --swiftversion 5.9"
}

@test "git-swiftformatstaged ignores deleted files and formats renamed ones" {
  # Given a committed swift file renamed, and another one deleted, both staged
  make_repo
  install_swiftformat_stub
  stage_swift Old.swift
  stage_swift Gone.swift "let g = 1"
  git commit -q -m "add swift files"
  git mv Old.swift New.swift
  git rm -q Gone.swift
  # When
  run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "1/1 file(s) formatted"
  fake_assert_called swiftformat "New.swift --swiftversion 5.9"
}

@test "git-swiftformatstaged handles file names with spaces" {
  # Given
  make_repo
  install_swiftformat_stub
  stage_swift "My View.swift"
  # When
  run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "1/1 file(s) formatted"
  [ "$(staged_content "My View.swift" | tail -1)" = "// formatted" ]
}

@test "git-swiftformatstaged handles file names with non-ASCII characters" {
  # Given
  make_repo
  install_swiftformat_stub
  stage_swift "Café.swift"
  # When
  run kings git-swiftformatstaged
  # Then
  assert_success
  assert_output --partial "1/1 file(s) formatted"
  [ "$(staged_content "Café.swift" | tail -1)" = "// formatted" ]
}
