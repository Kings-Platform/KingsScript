# kings open-design

Drives a local OpenDesign checkout: `KINGS_OD_DIR` in `config.env`.

| Command | What it does |
|---|---|
| `start [--web]` | Starts the daemon, or the web UI |
| `stop` | Stops it |
| `status` | Its state, and how far the repo is behind origin |
| `update` | Pulls, installs, rebuilds the daemon and restarts it |
| `projects` | Lists the projects |
| `run --project <name\|id> --prompt <file>` | Sends the prompt, waits for the agent and prints its reply and the files it wrote |

`run` also takes `--conversation ID`, `--new-conversation TITLE` and `--timeout SECONDS`.
