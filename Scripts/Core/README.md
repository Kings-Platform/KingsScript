# Core library

Loaded with `. "$KINGS_CORE/<module>.sh"`.

| Module | Functions |
|---|---|
| `print.sh` | `print_info`, `print_title`, `print_success`, `print_warn`, `print_error` — stderr and log |
| `log.sh` | `log <message>`, `log_run <cmd>` (output to the log only), `log_file` |
| `secrets.sh` | `secret_get <NAME>` — env var first, then Keychain; `secret_set`, `secret_delete`, `secret_source` |
| `cache.sh` | `cache_get`, `cache_set`, `cache_unset` |
| `notify.sh` | `notify_banner`, `notify_alert`, `notify_dialog` |
| `zshrc.sh` | `zshrc_set_block <name> <content>`, `zshrc_remove_block`, `zshrc_has_block` — named blocks in `~/.zshrc` |
| `timer.sh` | `timer_elapsed` — `HH:MM:SS` since the script started |
| `layers.sh` | `layers_list`, `layer_name`, `layer_is_valid` |
| `venv.sh` | `ensure_venv <dir> <requirements.txt> <what>` — a Python virtualenv, rebuilt when the requirements change |
| `git.sh` | `default_branch [repo]` — the branch `origin/HEAD` points to, `main` when unknown |

Layer scripts also get `KINGS_CORE`, `KINGS_ROOT`, `KINGS_HOME`, `KINGS_CMD` and everything in
`config.env`. Log lines look like:

```
[2026-09-29 14:03:12] [acme:deploy #48213] Deploying to staging
```
