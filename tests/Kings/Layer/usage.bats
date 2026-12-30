# Scripts/Kings/Layer/layer.sh: the dispatcher (`kings layer <subcommand>`).
#
# Scenario map of the whole command (the other files in this folder cover each subcommand):
#
#   dispatcher   unknown subcommand -> exit 1, usage on stderr, nothing on stdout        (usage.bats)
#                no subcommand      -> same as `list`
#   list         empty / missing / blank-only registry -> hint; layers with their names; name from
#                LAYER_NAME or the folder; a registered folder that is gone -> "(missing)"    (list.bats)
#   add          no path; folder not found; no layer.env; relative path stored absolute;
#                same folder twice -> warning, exit 0; same name in another folder -> exit 1;
#                same name as a folder that is gone is allowed; registry folder created      (add.bats)
#   remove       no argument; no match -> exit 1; by name; by path; the others keep their order;
#                last one removed leaves an empty registry; folder gone still removable;
#                two layers with the name -> both removed; blank lines dropped               (remove.bats)
#   create       no path; template copied; default / custom name; existing empty folder ok;
#                non-empty folder or a file -> exit 1, nothing written; nested path; result is a
#                valid layer; not registered; a name that would run code when layer.env is
#                sourced -> exit 1                                                          (create.bats)

load ../../helpers/common
load helpers

@test "layer unknown subcommand exits 1 with usage on stderr" {
  # Given
  # When
  run -1 --separate-stderr kings layer frobnicate
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings layer list | add <path> | remove <name|path> | create <path> [name]"* ]]
}

@test "layer without a subcommand lists the layers" {
  # Given one registered layer
  make_layer "$BATS_TEST_TMPDIR/alpha" alpha
  register "$BATS_TEST_TMPDIR/alpha"
  # When
  run kings layer
  # Then
  assert_success
  assert_output --partial "alpha"
  assert_output --partial "$BATS_TEST_TMPDIR/alpha"
}

@test "layer add, remove and create without an argument exit 1 with usage" {
  # Given
  local sub
  for sub in add remove create; do
    # When
    run -1 --separate-stderr kings layer "$sub"
    # Then
    assert_output ""
    [[ "$stderr" == *"Usage: kings layer list | add"* ]]
  done
  [ ! -e "$KINGS_HOME/layers" ]
}
