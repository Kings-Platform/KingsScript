# Tests

One standard for the three languages (Bash with bats, Python with unittest, Node with node:test).
It follows the owner's unit-test conventions (KingsStyleGuide, Swift `UnitTests`), translated to
scripts: test the **rule**, not the coverage; map the scenarios before writing; every dependency is
a fake that records what it received.

## Layout

The tree mirrors `Scripts/`:

- A small script: one file, `tests/<Area>/<script>.bats`.
- A script with subcommands or more than ~20 tests: a folder named after the script
  (`tests/<Area>/<Script>/`), one file per subcommand or area, and a `helpers.bash` in that folder
  for what only that script's tests share (its fakes, fixtures and `setup`). Each file loads
  `../../helpers/common` and then `helpers`.


```
tests/
  README.md
  helpers/
    common.bash          # setup/teardown shared by every .bats: temp KINGS_HOME, fakes on PATH
    fakes.bash           # fake_* helpers: install a fake, read what it received, set what it returns
    fixtures.py          # factories for Python test data
  fakes/fake             # one generic fake, installed per test under each tool's name (security, osascript, ...)
  fixtures/              # static inputs: JSON responses, sample files, a tiny .fig
  main.bats              # Scripts/main.sh
  Core/print.bats        # Scripts/Core/print.sh
  Kings/Schedule/        # Scripts/Kings/Schedule/schedule.sh
    helpers.bash         # setup, fakes and fixtures only the schedule tests share
    usage.bats  add.bats  list.bats  run.bats  run-ai.bats  usage-limit.bats
    trigger-resume.bats  logs-check.bats  enable-disable-remove.bats  sync.bats  export.bats
  Kings/secret.bats      # Scripts/Kings/Secret/secret.sh
  Kings/help.bats        # Scripts/Kings/Help/help.sh
  Kings/Checkup/         # Scripts/Kings/Checkup/ (checkup.sh, tasks.sh, Tasks/*.sh)
    helpers.bash         # a copy of Scripts/ with the core tasks stubbed, layers with a checkup.sh
    checkup.bats  tasks.bats  log-archive.bats  ai-update.bats
  Git/                   # Scripts/Git/: one .bats per script
    helpers.bash         # throwaway repositories (clone of a bare origin), commit and branch helpers
    delete-branch.bats  pr-review.bats  swiftformat-staged.bats
  Kings/Layer/           # Scripts/Kings/Layer/layer.sh
    helpers.bash         # make_layer, register and registry: folders and the registry file, no fakes
    usage.bats  list.bats  add.bats  remove.bats  create.bats
  Kings/Hooks/           # Scripts/Kings/Hooks/hooks.sh
    helpers.bash         # git fake, layers and hook scripts that record what they received
    status.bats  run.bats
  Design/OpenDesign/     # Scripts/Design/OpenDesign/open-design.sh
    helpers.bash         # curl/git/pnpm/node/lsof/pgrep stubs, a fake daemon API and real idle processes
    usage.bats  requirements.bats  start.bats  stop.bats  status.bats  update.bats
    projects.bats  run-args.bats  run.bats
  AI/Session/            # Scripts/AI/Session/: one .bats per script, shared stubs in helpers.bash
  AI/ai-update.bats      # Scripts/AI/Update/ai-update.sh (claude stub, real throwaway git clones)
  AI/Graph/test_graph.py # Scripts/AI/Graph/graph.py (a package: each folder with Python tests has an __init__.py)
  Chrome/                # Scripts/Chrome/: chrome.bats (dispatch), test_history_clean.py (SQLite fixtures)
  Xcode/                 # Scripts/Xcode/: deeplink.bats, simulator.bats (xcrun and open are fakes)
  Mac/Disk/              # Scripts/Mac/Disk/disk.sh
    helpers.bash         # a fake disk (KINGS_DISK_ROOT), files with real sizes, repositories, macOS tools stubbed
    access.bats  scan.bats  check.bats
  Slack/slack-test.bats  # Scripts/Slack/Test/slack-test.sh (curl stub answering from files)
  Installers/            # Scripts/Installers/: install-gem.bats (gem stub), install-tabby.bats (curl and unzip stubs)
  Mail/                  # Scripts/Mail/Gmail/: mail.bats (venv entry), test_gmail.py (Google libraries mocked)
  Media/                 # Scripts/Media/Video/: video-edit.bats (venv entry), test_video_edit.py (Pillow mocked)
  Design/SiteIcon/       # Scripts/Design/SiteIcon/: site-icon.bats, with find-icons.py running for real
  Design/UserFlow/       # Scripts/Design/UserFlow/user_flow.py (Design/ and this folder each have an __init__.py)
    helpers.py           # the engine loaded from its path, flow data builders, PNG and XML helpers
    test_check.py  test_paths.py  test_elements.py  test_draw.py  test_routing.py  test_groups.py
    test_commands.py     # version, wrong usage, draw/paths, draw.io lookup, screens, PNG export
  AI/DocsCheck/test_docs_check.py    # Scripts/AI/DocsCheck/docs-check.py
  Design/Figma/parse-fig.test.js     # Scripts/Design/Figma/parse-fig.js
```

| Language | Runner | File name | Test name |
|---|---|---|---|
| Bash | bats | `<script>.bats` | `@test "<command> <scenario>"`, e.g. `"run without --prompt exits 1 with usage"` |
| Python | unittest | `test_<module>.py`, one `TestCase` per function or flow | `test_<flow>_<scenario>` |
| Node | node:test | `<module>.test.js`, one `describe` per function or flow | `it("<flow> <scenario>")` |

## Writing a test

1. **Map first.** Before any test, list the scenarios of the script: every branch (`if`, `case`,
   early `exit`), every dependency that can fail, the timeout. One line each. That list is what
   gets reviewed, not the code.
2. **Given / When / Then**, as comments, in every test:

   ```bash
   @test "run without --prompt exits 1 with usage" {
     # Given
     fake_install curl
     # When
     run kings open-design run --project demo
     # Then
     assert_failure 1
     assert_output --partial "Usage:"
     fake_assert_not_called curl
   }
   ```

3. **Every path of a rule**, not only the happy one. A function with no decision (it only passes
   values on) needs at most one test.
4. **Nothing to test?** Keep the file with a comment saying why (`# No test: only exports constants
   from config.env.`), so the next reader knows it was evaluated, not forgotten.

## The standard scenarios of a command

| Scenario | Checks |
|---|---|
| Wrong usage (no args, unknown flag) | Exit 1, usage on stderr, nothing on stdout, no fake called |
| Happy path | Exact calls to the fakes (arguments, order when it matters), stdout result |
| A dependency fails | Exit 1 with the message, no half-written state in `$KINGS_HOME` |
| Timeout (`--timeout`) | Exit 124 |
| Secrets | Read through the `security` fake; the value never appears on stdout or in the log |
| State | Written only under `$KINGS_HOME`; the repo is clean after the run |

## Fakes (the mocks of a script)

A fake is the generic `tests/fakes/fake`, linked under a tool's name into a per-test folder that
`helpers/common.bash` puts first on `PATH`. Only the tools a test installs (`fake_install`,
`fake_returns`, `fake_install_at` for a fixed path like a venv's `bin/pip`) are faked; everything
else (git, awk, sed) stays real. Same three parts as a mock:

| Part | What it is | Helper |
|---|---|---|
| Called | Each call appends its arguments to `$FAKE_LOG/<tool>` | `fake_assert_called curl`, `fake_assert_not_called curl` |
| Received | The recorded arguments and stdin | `fake_calls curl` (one line per call), `fake_stdin curl 1` (after `fake_reads_stdin curl`) |
| To return | Output and exit code the test sets before running | `fake_returns curl --stdout fixtures/runs.json --exit 0` |

Every test starts with clean fakes (`$FAKE_LOG` is per test and teardown deletes it), the same
role as `cleanAll()`. Stdin is recorded only after `fake_reads_stdin`: an inherited stdin may never
close, so a fake that always read it could hang the run.
In Python and Node the same idea uses `unittest.mock` / `node:test` mocks: patch at the boundary
(subprocess, network, filesystem root), assert what it received, set what it returns.

## Shared state and parallel runs

Each test gets its own `KINGS_HOME`, `HOME` and `FAKE_LOG` under `BATS_TEST_TMPDIR`, so tests can run
in parallel. A test that needs something global (launchd, the real keychain) is not a unit test: it
stays out of this tree.

## Running

Each `.bats` starts with `load helpers/common` (`load ../helpers/common` one level down, `load ../../helpers/common` in a script's folder), which
loads `bats-support`, `bats-assert` and `bats-file` through `bats_load_library`, so `BATS_LIB_PATH`
must point to them. To get the same versions as CI (KingsActions `bats-run`):

```bash
mkdir -p /tmp/bats && cd /tmp/bats
git clone -q --depth 1 --branch v1.14.0 https://github.com/bats-core/bats-core.git
git clone -q --depth 1 --branch v0.3.0 https://github.com/bats-core/bats-support.git
git clone -q --depth 1 --branch v2.2.4 https://github.com/bats-core/bats-assert.git
git clone -q --depth 1 --branch v0.4.0 https://github.com/bats-core/bats-file.git
export BATS_LIB_PATH=/tmp/bats PATH="/tmp/bats/bats-core/bin:$PATH"
```

```bash
bats -r tests                                   # Bash
python3 -m unittest discover -s tests -p 'test_*.py'   # Python (a folder needs an __init__.py to be found)
node --test tests                               # Node
```

CI runs the three on Linux and on macOS (bash 3.2) through KingsActions `scripts-pipeline`.
