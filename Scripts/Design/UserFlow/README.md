# KingsScript — User flow

`kings user-flow` draws a user flow from one JSON file: the whole flow as a draw.io diagram with a
PNG, and one diagram per test scenario showing only its path. It also checks the file (broken
links, scenarios that don't follow the arrows, coverage) before drawing anything.

#### Index

- [Requirements](#requirements)
- [Commands](#commands)
- [Example](#example)
- [Paths](#paths)

## Requirements

| Tool | Install |
|---|---|
| Python 3.10+ | System one — standard library only |
| draw.io desktop app | `brew install --cask drawio`; only the PNG export needs it, and the command fails with a message when it's missing (the `.drawio` file is still written) |

## Commands

| Command | Does |
|---|---|
| `kings user-flow check <flow.json>` | Lists errors (exit 1) and the scenario coverage |
| `kings user-flow screens <flow.json>` | Markdown table of every screen and dialog |
| `kings user-flow draw <flow.json> --out DIR [--no-screens]` | Writes `flow.drawio` and `flow.png` |
| `kings user-flow paths <flow.json> --out DIR [--only ID,...] [--no-screens]` | Writes one `<ID>.drawio` and `<ID>.png` per scenario |
| `kings user-flow version` | Prints the flow format version this engine reads (an integer); callers check the minimum they need |

`draw` and `paths` refuse a flow that has errors. `--no-screens` leaves the screen images out.

Spacing is decided row by row: two neighbouring cards on a row stay `gap_x` apart (the flow's own
setting, `col_gaps` per gap), so an arrow between them keeps that reference length. It grows only
for an arrow label or code tag, or when a wider card on the same row would otherwise overlap;
what sits in the same column on another row doesn't push the columns apart.

## Example

[`examples/sign-in/flow.json`](examples/sign-in/flow.json) is a complete flow: nodes, edges, groups
and scenarios. The format is described in
[flow-format.md](https://github.com/Kings-Platform/KingsAI/blob/main/plugins/kings-workspace/skills/user-flow/references/flow-format.md).

```bash
# Validate, then draw the flow and each scenario into a folder
kings user-flow check Scripts/Design/UserFlow/examples/sign-in/flow.json
kings user-flow draw Scripts/Design/UserFlow/examples/sign-in/flow.json --out ~/flows/sign-in
kings user-flow paths Scripts/Design/UserFlow/examples/sign-in/flow.json --out ~/flows/sign-in
```

## Paths

| Setting (`config.env`) | Default |
|---|---|
| `KINGS_DRAWIO` | `/Applications/draw.io.app/Contents/MacOS/draw.io`, then `drawio` on the `PATH` |
