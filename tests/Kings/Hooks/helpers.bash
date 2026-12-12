#!/bin/bash
# Shared by the hooks tests (Scripts/Kings/Hooks/hooks.sh): `git` is the only fake (it answers
# `config --global core.hooksPath` and `rev-parse --git-common-dir`), so the real git config and
# repositories are never touched. Hook scripts are real executables that record what they got into
# $HOOK_LOG/<tag>: "KINGS_CMD|args|stdin"; $HOOK_LOG/_order lists the tags in the order they ran.
# Each .bats loads ../../helpers/common first, then this file.

setup() {
  common_setup
  export HOOK_LOG="$BATS_TEST_TMPDIR/hook-log"
  mkdir -p "$HOOK_LOG"
}

# make_layer <dir> <LAYER_NAME>: registered, in registry order.
make_layer() {
  mkdir -p "$1/hooks"
  printf 'LAYER_NAME="%s"\n' "$2" > "$1/layer.env"
  mkdir -p "$KINGS_HOME"
  printf '%s\n' "$1" >> "$KINGS_HOME/layers"
}

# make_hook <script path> <tag> [exit code]: an executable that records its call and exits.
make_hook() {
  mkdir -p "$(dirname "$1")"
  cat > "$1" <<STUB
#!/bin/bash
echo $2 >> "$HOOK_LOG/_order"
printf '%s|%s|%s\n' "\$KINGS_CMD" "\$*" "\$(cat)" >> "$HOOK_LOG/$2"
exit ${3:-0}
STUB
  chmod +x "$1"
}

# hook_log <tag>: what that hook recorded, one line per call (multi-line stdin shows as one line).
hook_log() {
  [ -f "$HOOK_LOG/$1" ] && tr '\n' '~' < "$HOOK_LOG/$1" | sed 's/~$//' | tr '~' '\n'
  return 0
}

# A repository whose git dir the fake git reports; the repo's own hook goes in $GIT_DIR/hooks.
make_git_dir() {
  GIT_DIR_FAKE="$BATS_TEST_TMPDIR/repo/.git"
  mkdir -p "$GIT_DIR_FAKE/hooks"
  fake_returns git --stdout "$GIT_DIR_FAKE"
}
