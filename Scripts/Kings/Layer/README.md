# Layers

A layer is a separate repo (or folder) with its own commands, git hooks and periodic tasks.
`kings layer create <path>` scaffolds one.

```bash
kings layer list | add <path> | remove <name|path> | create <path> [name]
```

#### Index

- [Files](#files)
- [Git hooks](#git-hooks)
- [Checkup](#checkup)

## Files

| File | Role |
|---|---|
| `layer.env` | `LAYER_NAME`, shown in `kings help` and in the logs |
| `main.sh` | The layer's commands |
| `hooks/<hook>.sh` | Git hooks (optional) |
| `checkup.sh` | Periodic tasks (optional) |
| `Scripts/` | The scripts themselves |

`main.sh` is a `case` over the command name:

```bash
case "$cmd" in
  help)   printf '  %-34s %s\n' "deploy <env>" "Deploys the app" ;;   # one line per command
  deploy) exec "$LAYER_DIR/Scripts/Deploy/deploy.sh" "$@" ;;
  *)      exit 127 ;;                                                  # not mine: next layer
esac
```

Every command:

- takes input as arguments and never prompts — if it must, its `help` line says so
- prints the result to stdout and messages through `print_*`
- exits `0` or `1` — `127` only means "not mine"

## Git hooks

Every hook of every repo goes through `kings hooks run <hook>`, which:

1. Runs the repo's own `.git/hooks/<hook>` — git skips it when `core.hooksPath` is global
2. Runs each layer's `hooks/<hook>.sh`, unless `kings hooks off`

Hooks run in all repos, so a project-specific one checks `git config --get remote.origin.url`
first and exits `0` elsewhere.

## Checkup

Each new terminal runs `kings checkup` in the background. `checkup.sh` registers the tasks:

```bash
checkup_task cleanup weekly "$LAYER_DIR/Scripts/Cleanup/cleanup.sh"   # daily | weekly | monthly
```

A task runs at most once per period, counting only successful runs. The core has two:

| Task | Period | What it does |
|---|---|---|
| `log-archive` | Monthly | Zips last month's logs |
| `ai-update` | Daily | `kings ai-update --auto` — skips a marketplace clone that isn't clean and on its default branch, and notifies when a plugin was updated |
