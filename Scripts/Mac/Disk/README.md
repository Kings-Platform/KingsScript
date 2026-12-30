# kings disk

Finds what fills a Mac's disk. Read-only: it never deletes, moves or changes a file and never uses `sudo`.

| Command | What it does |
|---|---|
| `kings disk access` | Says whether Full Disk Access is on (`FULL_DISK_ACCESS yes\|no`) and which app macOS grants it to (`APP`). Raises no pop-up |
| `kings disk scan [--min-mb N] [--skip PATH]...` | Measures everything from `--min-mb` (200) up, largest first. `--skip` leaves a folder out. Takes one to five minutes |
| `kings disk check PATH...` | Last look at each path before deleting it: size, owner, programs using it, changes made today, uncommitted or unpushed work |

## Full Disk Access

Without it macOS asks folder by folder, and "wants to access data from other apps" comes back even after
**Allow**. `scan` then leaves those places out and lists them under `NOT MEASURED`. To measure everything:
System Settings → Privacy & Security → Full Disk Access → turn on the terminal or editor that runs
`kings`, then quit and reopen it.

## Output of `scan`

Tab-separated lines under these sections: `DISK`, `AREAS` (folder totals, which overlap the rest), `KNOWN`,
`SIMULATORS`, `OLD VS CODE EXTENSIONS`, `PROJECTS`, `BIG FILES`, `NOT MEASURED`.

`KNOWN` comes from [`places.tsv`](places.tsv), one place per row: group, path and a note on what it is and
how it comes back. Found a new one? Add a row; the first row that matches a path wins.

| Group | Meaning |
|---|---|
| `safe` | Rebuilt or downloaded again by itself |
| `ask` | The user decides |
| `never` | Measured only: deleting it loses data or breaks something |

The [`disk-cleanup`](https://github.com/Kings-Platform/KingsAI/tree/main/plugins/kings-general/skills/disk-cleanup)
skill of KingsAI turns this into a report and deletes only what the user picks.
