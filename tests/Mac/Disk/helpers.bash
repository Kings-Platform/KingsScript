#!/bin/bash
# Shared by the `kings disk` tests: a fake disk under KINGS_DISK_ROOT and the throwaway HOME, files with
# real sizes, throwaway repositories, and stubs of the macOS tools (the suite also runs on Linux).

setup() {
  common_setup
  export KINGS_DISK_ROOT="$BATS_TEST_TMPDIR/root"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  mkdir -p "$KINGS_DISK_ROOT/System/Volumes/Data" "$HOME/Library"
  fake_returns sysctl --stdout "total = 2048.00M  used = 1024.00M"
  fake_returns tmutil --stdout "com.apple.TimeMachine.2026-01-01-000000.local"
  fake_returns xcrun --exit 1
  fake_returns stat --stdout "someone"
  fake_install lsof
  # Any call that could change the disk is recorded, so a test can assert there was none.
  fake_install sudo
}

# The folder only an app with Full Disk Access can list.
grant_full_disk_access() {
  mkdir -p "$HOME/Library/Application Support/com.apple.TCC"
}

# file_of <MB> <path>: a file of that size, last changed long ago.
file_of() {
  mkdir -p "$(dirname "$2")"
  head -c "$(($1 * 1048576))" /dev/zero > "$2"
  touch -t 202001010000 "$2"
}

# repo_at <path>: a repository with one commit, pushed nowhere.
repo_at() {
  git init -q "$1"
  git -C "$1" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m first
}

# section <title>: that section of $output, without its title.
section() {
  printf '%s\n' "${output:-}" | awk -v t="## $1" 'index($0, "## ") == 1 { on = index($0, t) == 1; next } on'
}
