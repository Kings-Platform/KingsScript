# Scripts/Mac/Disk/disk.sh: usage and `kings disk access`.
#
# Scenario map:
#   usage    no subcommand, unknown subcommand -> exit 1, usage on stderr, nothing on stdout
#   access   protected folder listable -> yes; not listable -> no
#            an .app above the process -> its path, the outermost one; none -> unknown
#            never touches a folder that raises a pop-up

load ../../helpers/common
load helpers

# ps_tree <line>...: a ps that answers each ancestor's command in turn, then process 1.
ps_tree() {
  printf '%s\n' "$@" > "$BATS_TEST_TMPDIR/tree"
  cat > "$FAKE_BIN/ps" <<STUB
#!/bin/bash
tree="$BATS_TEST_TMPDIR/tree"
case "\$*" in
  *comm=*) head -1 "\$tree" ;;
  *ppid=*)
    sed 1d "\$tree" > "\$tree.next" && mv "\$tree.next" "\$tree"
    if [ -s "\$tree" ]; then echo 99; else echo 1; fi
    ;;
esac
STUB
  chmod +x "$FAKE_BIN/ps"
}

@test "disk without a subcommand exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings disk
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings disk access"* ]] || false
}

@test "disk with an unknown subcommand exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings disk clean
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings disk access"* ]] || false
}

@test "disk access says yes when the protected folder can be listed" {
  # Given
  grant_full_disk_access
  # When
  run kings disk access
  # Then
  assert_success
  assert_line "FULL_DISK_ACCESS yes"
}

@test "disk access says no when the protected folder can't be listed" {
  # Given
  # When
  run kings disk access
  # Then
  assert_success
  assert_line "FULL_DISK_ACCESS no"
}

@test "disk access names the outermost app above the process" {
  # Given
  ps_tree "/bin/bash" "/Applications/Editor.app/Contents/Helper.app/Contents/MacOS/Helper" \
    "/Applications/Editor.app/Contents/MacOS/Editor"
  # When
  run kings disk access
  # Then
  assert_success
  assert_line "APP /Applications/Editor.app"
}

@test "disk access without an app above the process says it is unknown" {
  # Given
  ps_tree "/bin/bash" "tmux"
  # When
  run kings disk access
  # Then
  assert_success
  assert_line --partial "APP unknown"
}
