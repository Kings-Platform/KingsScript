# Scripts/Mac/Disk/disk.sh: `kings disk scan`, on a fake disk with real files.
#
# Scenario map:
#   options       unknown flag, --min-mb without a number, --skip without a path -> exit 1 with usage
#   sizes         largest first; under --min-mb is left out
#   known         group and note from places.tsv, ~ and system rows; the first matching row wins;
#                 changed today -> noted, except in the "never" group; a link is ignored
#   permission    no Full Disk Access -> protected folders not measured, and listed as such;
#                 with it -> measured; personal databases never measured
#   --skip        left out of every section, and listed
#   simulators    no xcrun -> "no simulators"; with it -> runtimes and devices
#   extensions    only the .obsolete ones still on disk
#   projects      node_modules and repositories, with the git state; outside a repository -> said so
#   big files     over 1 GB, with the date of the last change
#   read-only     the disk is the same after the scan; sudo never called

load ../../helpers/common
load helpers

@test "disk scan with an unknown option exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings disk scan --delete
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings disk access"* ]] || false
}

@test "disk scan --min-mb without a number exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings disk scan --min-mb big
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings disk access"* ]] || false
}

@test "disk scan --skip without a path exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings disk scan --skip
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings disk access"* ]] || false
}

@test "disk scan lists the known places largest first, above the minimum" {
  # Given
  file_of 3 "$HOME/.npm/_cacache/a"
  file_of 5 "$HOME/.cache/tool/a"
  file_of 1 "$HOME/.npm/_npx/a"
  # When
  run kings disk scan --min-mb 2
  # Then
  assert_success
  run cut -f1,3 <(section KNOWN)
  assert_output "safe	$HOME/.cache/tool
safe	$HOME/.npm/_cacache"
}

@test "disk scan measures the system places under the disk root" {
  # Given
  file_of 2 "$KINGS_DISK_ROOT/Applications/Big.app/a"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  [[ "$(section KNOWN)" == "ask	2 MB	$KINGS_DISK_ROOT/Applications/Big.app	"* ]] || false
}

@test "disk scan uses the specific row, not the wildcard below it" {
  # Given huggingface has its own row above ~/.cache/*
  file_of 2 "$HOME/.cache/huggingface/a"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  run section KNOWN
  assert_output --partial "ask	2 MB	$HOME/.cache/huggingface	Local AI models"
  refute_output --partial "safe"
}

@test "disk scan notes what changed today" {
  # Given
  file_of 2 "$HOME/.cache/old/a"
  file_of 2 "$HOME/.cache/new/a"
  touch "$HOME/.cache/new/a"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  run section KNOWN
  assert_line --partial "$HOME/.cache/new	CHANGED TODAY."
  refute_line --partial "$HOME/.cache/old	CHANGED TODAY."
}

@test "disk scan doesn't follow a link in a known place" {
  # Given
  file_of 2 "$BATS_TEST_TMPDIR/elsewhere/a"
  mkdir -p "$HOME/.cache"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$HOME/.cache/link"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  refute_output --partial "$HOME/.cache/link"
}

@test "disk scan without Full Disk Access leaves the protected folders out and says so" {
  # Given
  file_of 2 "$HOME/Library/Containers/com.example.app/a"
  file_of 2 "$HOME/Pictures/a"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  assert_line "no Full Disk Access: $HOME/Library/Containers"
  refute_output --partial "MB	$HOME/Library/Containers"
  refute_output --partial "MB	$HOME/Pictures"
}

@test "disk scan with Full Disk Access measures the protected folders" {
  # Given
  grant_full_disk_access
  file_of 2 "$HOME/Library/Containers/com.example.app/a"
  file_of 2 "$HOME/.Trash/a"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  refute_output --partial "no Full Disk Access"
  run section KNOWN
  assert_output --partial "$HOME/Library/Containers/com.example.app"
  assert_output --partial "$HOME/.Trash"
}

@test "disk scan never measures the personal databases" {
  # Given
  file_of 2 "$HOME/Library/Application Support/AddressBook/a"
  file_of 2 "$HOME/.ssh/a"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  refute_output --partial "MB	$HOME/Library/Application Support"
  refute_output --partial "MB	$HOME/.ssh"
  assert_line "left out on purpose: $HOME/.ssh"
}

@test "disk scan --skip leaves the folder out of every section" {
  # Given
  file_of 2 "$HOME/private/node_modules/a"
  # When
  run kings disk scan --min-mb 1 --skip "$HOME/private/"
  # Then
  assert_success
  refute_output --partial "MB	$HOME/private"
  assert_line "left out on purpose: $HOME/private"
}

@test "disk scan without Xcode says there are no simulators" {
  # Given
  # When
  run kings disk scan
  # Then
  assert_success
  assert_line "no simulators"
}

@test "disk scan lists the simulator runtimes and devices" {
  # Given
  fake_returns xcrun --stdout "iOS 1.0 (1A1) - ABC" --exit 0
  # When
  run kings disk scan
  # Then
  assert_success
  fake_assert_called xcrun "simctl runtime list -v"
  fake_assert_called xcrun "simctl list devices"
  run section SIMULATORS
  assert_line "iOS 1.0 (1A1) - ABC"
}

@test "disk scan lists only the obsolete extensions still on disk" {
  # Given
  file_of 2 "$HOME/.vscode/extensions/acme.old-1.0/a"
  file_of 2 "$HOME/.vscode/extensions/acme.new-2.0/a"
  printf '{"acme.old-1.0":true,"acme.gone-0.1":true}' > "$HOME/.vscode/extensions/.obsolete"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  run section "OLD VS CODE EXTENSIONS"
  assert_output "2 MB	$HOME/.vscode/extensions/acme.old-1.0"
}

@test "disk scan reports the git state of a project" {
  # Given
  repo_at "$HOME/code/app"
  file_of 2 "$HOME/code/app/node_modules/a"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  run section PROJECTS
  assert_line --partial "$HOME/code/app/node_modules	"
  assert_line --partial "code/app: 1 uncommitted, 1 unpushed, 0 stashed, 1 worktrees"
}

@test "disk scan says when a rebuildable folder is in no repository" {
  # Given
  file_of 2 "$HOME/code/loose/.venv/a"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  run section PROJECTS
  assert_output "2 MB	$HOME/code/loose/.venv	not a repository"
}

@test "disk scan lists the files over 1 GB with their date" {
  # Given a sparse file, so the test writes nothing
  mkdir -p "$HOME/videos"
  dd if=/dev/zero of="$HOME/videos/big.mov" bs=1 count=0 seek=1200000000 2> /dev/null
  fake_returns stat --stdout "2020-01-01"
  # When
  run kings disk scan
  # Then
  assert_success
  run section "BIG FILES"
  assert_output --regexp "^[0-9.]+ [MG]B	2020-01-01	$HOME/videos/big.mov$"
}

@test "disk scan changes nothing on the disk" {
  # Given
  grant_full_disk_access
  file_of 2 "$HOME/.cache/tool/a"
  file_of 2 "$KINGS_DISK_ROOT/Applications/Big.app/a"
  local before
  before="$(find "$HOME" "$KINGS_DISK_ROOT" -path "$KINGS_HOME" -prune -o -print | sort)"
  # When
  run kings disk scan --min-mb 1
  # Then
  assert_success
  assert_equal "$(find "$HOME" "$KINGS_DISK_ROOT" -path "$KINGS_HOME" -prune -o -print | sort)" "$before"
  fake_assert_not_called sudo
}
