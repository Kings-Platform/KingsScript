# kings ai-session and ai-resume

Claude Code sessions that keep running in tmux, with Remote Control on.

## `ai-session <name> [--dir DIR] [--resume ID]`

Starts a Claude Code session in a detached tmux session with Remote Control on (new, or `--resume` an
existing one). It refuses a name already in use.

- **Record.** Each session is recorded for `ai-resume`: in `$KINGS_HOME/ai-sessions.tsv`, or in the
  command `KINGS_AI_SESSION_SOURCE` names in `config.env` (a layer that keeps them in a table, for
  instance), with the file as its offline copy. The contract of that command is at the top of
  [registry.sh](registry.sh)
- **Auto-update is off** in these sessions (`DISABLE_AUTOUPDATER=1`): a long-lived session reinstalls the
  binary on every check, which breaks scheduled jobs. Update once a day instead

## `ai-resume [--restart] [name...]`

Brings back the sessions `ai-session` recorded, with the same tmux name, conversation and Remote Control
title; all of them without names.

- `--restart` also restarts the idle ones still running (a session that lost its sign-in keeps running
  with Remote Control off); busy ones are left alone
- `--forget <name>` drops one from the record
- A session the source lists without an id starts as a new conversation
