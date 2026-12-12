#!/bin/bash
# Shared by the layer tests (Scripts/Kings/Layer/layer.sh): no fakes needed, since the command only
# touches $KINGS_HOME/layers and the folders a test creates under BATS_TEST_TMPDIR.
# Each .bats loads ../../helpers/common first, then this file.

# make_layer <dir> [LAYER_NAME]: a folder with a layer.env (the name is omitted when not given).
make_layer() {
  mkdir -p "$1"
  if [ -n "$2" ]; then
    printf 'LAYER_NAME="%s"\n' "$2" > "$1/layer.env"
  else
    : > "$1/layer.env"
  fi
}

# register <dir>...: writes the paths straight into the registry, as `layer add` would.
register() {
  mkdir -p "$KINGS_HOME"
  printf '%s\n' "$@" >> "$KINGS_HOME/layers"
}

# registry: the registry file, or nothing when it does not exist.
registry() {
  [ -f "$KINGS_HOME/layers" ] && cat "$KINGS_HOME/layers"
  return 0
}
