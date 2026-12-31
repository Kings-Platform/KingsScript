# Contributing

How scripts are written in KingsScript — core and layers follow the same rules.

#### Index

- [Structure](#structure)
- [Adding a command](#adding-a-command)
- [Script structure](#script-structure)
- [Rules](#rules)
- [Testing](#testing)
- [Git](#git)

## Structure

| Folder | What it is |
|---|---|
| [`Scripts/main.sh`](Scripts/main.sh) | Dispatcher — core commands first, then each layer |
| [`Scripts/Core/`](Scripts/Core/) | Shared library: print, logs, secrets, cache |
| [`Scripts/Kings/`](Scripts/Kings/) | Commands that manage `kings` itself |
| `Scripts/<Area>/<Subject>/` | Every other command, one folder per subject — with a `README.md` when it needs one |
| [`install/`](install/) | Install and uninstall |
| [`templates/layer/`](templates/layer/) | Starting point for a new layer |

What a layer is and its contract: [Layers](Scripts/Kings/Layer/README.md).

## Adding a command

1. Create the script in a folder per subject: `Scripts/<Area>/<Subject>/<name>.sh`
   (e.g. `Scripts/Design/Figma/`, `Scripts/Installers/Tabby/`)
2. Make it executable: `chmod +x`
3. Add one line to the `case` in `main.sh` — the core's, or the layer's
4. Add its line to `help` — `Kings/Help/help.sh` in the core, the `help)` branch in a layer
5. Add its row to the commands table in the `README.md` — the core's, or the layer's. A few words only:
   options and details go in a `README.md` in the script's folder
6. When it needs a tool, add it to the table in [`install/README.md`](install/README.md#tools-some-commands-need)

Command names follow `<area>-<action>`: `git-prreview`, `fig-parse`, `xcode-simulator`.

## Script structure

Every step is a function with an action name and a one-line comment. The end of the file calls
them in order, so it reads as a script of what happens:

```bash
#!/bin/bash
# `kings xcode-simulator [device]`: opens the Simulator, booting the device if needed.

. "$KINGS_CORE/print.sh"

DEVICE="${1:-iPhone 17}"

# Boots the device unless it's already running.
boot_device() {
  xcrun simctl boot "$DEVICE" 2> /dev/null
  print_info "Device: $DEVICE"
}

open_simulator() {
  open -a Simulator
}

boot_device
open_simulator
print_success "Simulator ready"
```

A script with subcommands ends in a `case` that calls one function per subcommand
(see [`Scripts/Kings/Secret/secret.sh`](Scripts/Kings/Secret/secret.sh)).

## Rules

| Topic | Rule |
|---|---|
| Shell | `#!/bin/bash`, compatible with **bash 3.2** — no `declare -A`, `mapfile`, `${var,,}`, `local -n` |
| Comments | One line above what isn't obvious — the why, not the what. No long docstrings |
| Input | Arguments only, never prompts — a command that must prompt says so in its `help` line |
| Output | Result on stdout with `printf`; messages through `print_*` (stderr and log) |
| Exit codes | `0` success, `1` failure, `124` timeout (as `kings schedule` reports a run that hit `--timeout`) — `127` is reserved for "not mine" in a layer's `main.sh` |
| Printing | `printf`, not `echo -e` |
| Secrets | `secret_get <NAME>` — never in a file, never printed |
| State | Only in `$KINGS_HOME` (`cache_*` or files there), never inside the repo |
| Paths | No fixed machine paths — use `config.env` with a sensible default |
| Language | Code, comments and docs in English |
| Content | Nothing that names a company, client or person — that belongs in a private layer |

## Testing

Always against a throwaway home, so the real `~/.zshrc`, `~/.gitconfig` and `~/.kingsScripts`
stay untouched:

```bash
# Throwaway home for this terminal only
export HOME="$(mktemp -d)"
unset KINGS_HOME

# Install there and use the command it wrote
/bin/bash install/install.sh
~/.kingsScripts/bin/kings help

# Syntax check with the shell the hooks use
for f in $(find Scripts install templates -name '*.sh' -not -path '*/node_modules/*'); do /bin/bash -n "$f"; done
```

### CI

A PR to `main` runs **one** workflow, [`pr`](.github/workflows/pr.yml), through the shared
`scripts-pipeline` of KingsActions. A new check is a step or a job of it, never another workflow:

| Job | What it runs |
|---|---|
| Verify | PR title, shell lint, text guard, repo checks and the workflow audit. Every step runs, so one run lists every problem |
| Tests (Ubuntu and macOS) | bats, Python and Node, only after Verify passes |
| Result | Green only when Verify and Tests are. It is the only required check |
| Self-update | After a green Result, merges a PR opened and committed only by the Kings Agent that touches nothing but `.github/` and asks for no release. Any other PR is left alone |
| actions-flow-diff | Draws the workflows the PR changes in a comment. Not in Result: a failed drawing never holds a merge |

[`title-recheck`](.github/workflows/title-recheck.yml) runs only when a PR title is edited, and re-runs the
pipeline only if the title went from invalid to valid or the other way. After a merge,
[`release`](.github/workflows/release.yml) runs the same pipeline first, so a failing check never tags.

When GitHub has no free macOS machine, a job ends without starting.
[`runner-retry`](.github/workflows/runner-retry.yml) then re-runs it, up to 3 times, 10 minutes apart. A check
that really failed is never repeated, nor is a run from a fork.

| Check | What it does |
|---|---|
| Shell lint | `bash -n` (plus the macOS `/bin/bash` 3.2), shellcheck at `warning`, the `#!/bin/bash` shebang, no bash 4 syntax, no `echo -e`, no conflict markers |
| PR title | A release type: `[MINOR] Title` |
| Text guard | No private name in tracked files |
| Workflow audit | zizmor over `.github/` |
| Python | Every `.py` compiles |
| Node | `node --check` on `Scripts/Design/Figma` |
| bats | Tests in `tests/` (skipped while there are none) |
| [Repo checks](tests/ci/repo-checks.sh) | Install, `kings help` and uninstall in a throwaway home; every command in `main.sh`, `help.sh` and the README table; every route points to a file that exists (executable when run directly); an unknown command exits `127`; no fixed machine paths; nothing written inside the repo |

Run the repo checks locally with `/bin/bash tests/ci/repo-checks.sh`.

### Unit tests

Per-script tests live in `tests/`, one file per script mirroring `Scripts/`, written as
[`tests/README.md`](tests/README.md) describes (scenario map first, Given/When/Then, fakes). Every
test gets its own throwaway `HOME`, so running them never touches the real one. Locally, with
bats and its libraries installed as that README shows:

```bash
bats -r tests                 # the whole suite
bats tests/Core/cache.bats    # one file
```

## Git

- **Trunk-based**: short branch from `main` (`feature/...`, `fix/...`), merged through a PR
- Commit messages short and direct, in English — a description only when needed, as bullets
