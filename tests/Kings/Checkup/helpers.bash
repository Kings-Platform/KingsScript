#!/bin/bash
# Shared by the checkup tests (Scripts/Kings/Checkup/): the Scripts tree is copied into the test's
# temp folder so the two core tasks can be replaced by stubs, and checkup.sh runs from that copy.
# Each stub records "<id>|<KINGS_CMD>|<args>|<stdin>" into $CK_LOG/<id> and exits with the code in
# $CK_LOG/<id>.exit (0 when absent). $CK_LOG/_order lists the ids in the order they ran.
# Layers are real folders with a checkup.sh that registers tasks, registered in $KINGS_HOME/layers.
# Each .bats loads ../../helpers/common first, then this file.

setup() {
  common_setup
  export CK_LOG="$BATS_TEST_TMPDIR/ck-log"
  export CK_SCRIPTS="$BATS_TEST_TMPDIR/ks/Scripts"
  mkdir -p "$CK_LOG" "$BATS_TEST_TMPDIR/ks"
  cp -R "$SCRIPTS_DIR" "$CK_SCRIPTS"
  make_task_stub "$CK_SCRIPTS/Kings/Checkup/Tasks/log-archive.sh" log-archive
  make_task_stub "$CK_SCRIPTS/AI/Update/ai-update.sh" ai-update
}

checkup() {
  "$CK_SCRIPTS/Kings/Checkup/checkup.sh" "$@"
}

# make_task_stub <path> <id>: executable that records its call and exits with $CK_LOG/<id>.exit.
make_task_stub() {
  mkdir -p "$(dirname "$1")"
  cat > "$1" <<STUB
#!/bin/bash
echo $2 >> "$CK_LOG/_order"
printf '%s|%s|%s|%s\n' "$2" "\$KINGS_CMD" "\$*" "\$(cat)" >> "$CK_LOG/$2"
exit "\$(cat "$CK_LOG/$2.exit" 2> /dev/null || echo 0)"
STUB
  chmod +x "$1"
}

# task_fails <id> [code]: the stub with that id exits non-zero from now on.
task_fails() {
  printf '%s\n' "${2:-1}" > "$CK_LOG/$1.exit"
}

# task_log <id>: what that stub recorded, one line per call.
task_log() {
  [ -f "$CK_LOG/$1" ] && cat "$CK_LOG/$1"
  return 0
}

# ran_order: the ids in the order they ran, space separated.
ran_order() {
  [ -f "$CK_LOG/_order" ] && tr '\n' ' ' < "$CK_LOG/_order" | sed 's/ $//'
  return 0
}

# make_layer <name> [checkup.sh body]: a registered layer; the body registers its tasks.
make_layer() {
  local dir="$BATS_TEST_TMPDIR/layers/$1"
  mkdir -p "$dir" "$KINGS_HOME"
  printf 'LAYER_NAME="%s"\n' "$1" > "$dir/layer.env"
  [ -n "$2" ] && printf '%s\n' "$2" > "$dir/checkup.sh"
  printf '%s\n' "$dir" >> "$KINGS_HOME/layers"
}

# layer_task <layer> <task> <period>: a stub script inside the layer, registered by its checkup.sh.
layer_task() {
  make_task_stub "$BATS_TEST_TMPDIR/layers/$1/$2.sh" "$1:$2"
  # shellcheck disable=SC2016 # $LAYER_DIR is expanded later, by checkup.sh
  printf 'checkup_task %s %s "$LAYER_DIR/%s.sh"\n' "$2" "$3" "$2" >> "$BATS_TEST_TMPDIR/layers/$1/checkup.sh"
}

# cache_value <key>: the value in the cache file, empty when missing.
cache_value() {
  grep "^$1=" "$KINGS_HOME/cache.txt" 2> /dev/null | cut -d= -f2-
  return 0
}

mark_done() {
  mkdir -p "$KINGS_HOME"
  printf '%s=%s\n' "$1" "$2" >> "$KINGS_HOME/cache.txt"
}
