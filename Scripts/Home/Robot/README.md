# `kings robot`

Controls Tuya-based robot vacuums over the local network: no cloud, no app.

| Model in the config | Robot | Passes |
|---|---|---|
| `smart700` | KaBuM! Smart 700 (Tuya product `pu5cpxucdrdrr21a`, protocol 3.3) | 1, 2 |

Another model uses other data points: it gets its own rules in [`models.py`](models.py), after its commands were
seen working. An unknown model is refused before anything is sent.

```bash
kings robot clean office                 # the room says which robot
kings robot clean office living-room     # rooms of two robots: one command to each
kings robot clean office --passes 2
kings robot clean --whole-map            # everything on the current map, one pass
kings robot clean office --quadrant 3    # one quarter of a room (1 top-left, 2 top-right, 3 bottom-left, 4 bottom-right)
kings robot clean office --dry-run       # print the commands, send nothing
kings robot pause | resume | dock        # --robot needed with more than one robot
kings robot status | rooms | list        # status includes the current settings
kings robot clean office --suction normal --water low --y-mop off
kings robot set --volume 3 --dnd off     # settings without cleaning
kings robot locate                       # unconfirmed, see below
```

| Setting | Values |
|---|---|
| `--suction` | `quiet`, `normal`, `strong` |
| `--water` (mopping) | `off`, `low`, `medium`, `high` |
| `--y-mop` | `on`, `off` |
| `--dnd`, `--resume-after-charge` (`set` only) | `on`, `off` |
| `--volume` (`set` only) | `0`–`100` |

A setting stays on the robot after the cleaning. Each one is read back: if the robot didn't take it, the
command fails before it moves. Water values written without a mop attached were ignored in tests;
writing them with a mop was not tried.

> [!NOTE]
> `locate` sends the same data point as the vendor app, but the robot answered it with an error over the local
> network and no sound was confirmed.

`--robot` takes a device id or an alias. A room name found twice is refused, never guessed.

## Setup

`~/.kingsScripts/robot.json`, keyed by device id. Names are aliases: rename them at will.

```json
{
  "robots": {
    "<tuya device id>": {
      "model": "smart700",
      "aliases": ["white"],
      "ip": "<local ip — reserve it on the router>",
      "network": "<Wi-Fi name, optional>",
      "rooms": [
        { "number": 2, "aliases": ["office"],
          "quadrants": { "1": { "x": [-120, 265], "y": [-45, 370] } } },
        { "number": 3, "aliases": ["bedroom", "main-bedroom"] }
      ]
    }
  }
}
```

A group, next to `robots`, names a set of rooms (of one or more robots):

```json
{ "groups": { "floor": ["office", "bedroom"] }, "robots": { } }
```

`kings robot clean floor` cleans them all.

A robot can keep `defaults`, applied before every cleaning unless the command says otherwise:

```json
{ "defaults": { "suction": "strong" } }
```

With `network`, commands that talk to the robot go through [`kings wifi run`](../../Network/Wifi/README.md).
Case, accents and spaces don't matter in aliases.

The local key goes to the Keychain as `ROBOT_<DEVICE ID IN CAPITALS>_KEY`:

```bash
kings secret set ROBOT_<ID>_KEY
```

| Changed in the vendor app | Effect |
|---|---|
| Robot or room renamed | None |
| Robot paired again | New key, maybe new id: commands fail until configured again |
| Map rebuilt, switched or split | Room numbers may point elsewhere, **with no error**: check them |

## Room command

Data point `105`, a raw type: the bytes below are what `--dry-run` prints in hex and what goes on the
wire in base64. Sending the hex text itself hangs the robot's local service for minutes.

| Bytes | Meaning |
|---|---|
| `aa` | Header |
| `04` | Payload length |
| `37` | Clean rooms |
| `01` | Passes |
| `01` | Number of rooms |
| `02` | Room numbers, one byte each |
| `3b` | Sum of the payload, low byte |

> [!NOTE]
> One and two rooms with one pass match what the vendor app builds (two rooms: `aa05370102030542`).
> Two passes were run for real: the robot covers the room, then again across the first path.
> Three passes were not tried.

`--quadrant` cleans a rectangle instead of a room: data point `105`, command `10`, the number of areas and, per area, four corners (x, y as 16-bit two's complement, in the order the app sends). `--passes 2` sends the same rectangle twice. The rectangles live in the room's `quadrants` in the config, in the map's own units; they belong to one map, so they are measured again whenever the map is rebuilt. The frame matches the one the app builds; the status a zone cleaning reports was not recorded, so the command waits for any status that isn't charging, and the repeated rectangle was not run on the robot.

`--whole-map` sends data point `3` = `smart`, as the app's "Plan cleaning" does.

## Schedule

```bash
kings schedule add vacuum-office --at 14:00 --days weekdays --script "kings robot clean office" --no-retry
```

The machine must be awake and reach the robot's network. A robot that doesn't answer or doesn't
start fails the run, which shows a notification.
