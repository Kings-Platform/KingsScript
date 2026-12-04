# `kings robot`

Controls a Tuya-based robot vacuum over the local network: no cloud, no app. Tested on the
KaBuM! Smart 700 (Tuya product `pu5cpxucdrdrr21a`, protocol 3.3); other models use other data points.

```bash
kings robot clean office                 # one room
kings robot clean office bedroom         # several rooms
kings robot clean office --passes 2
kings robot clean office --dry-run       # print the command, send nothing
kings robot pause | resume | dock
kings robot status | rooms | list
```

`--robot NAME` picks a robot other than the default.

## Setup

`~/.kingsScripts/robot.json`:

```json
{
  "default": "robot",
  "robots": {
    "robot": {
      "id": "<tuya device id>",
      "ip": "<local ip — reserve it on the router>",
      "version": 3.3,
      "rooms": { "office": 2, "bedroom": 3 }
    }
  }
}
```

The local key goes to the Keychain as `ROBOT_<NAME>_KEY`:

```bash
kings secret set ROBOT_ROBOT_KEY
```

The key changes when the robot is paired again, and so can the room numbers when the map is rebuilt.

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

## Schedule

```bash
kings schedule add vacuum-office --at 14:00 --days weekdays --script "kings robot clean office"
```

The machine must be awake and reach the robot's network. A robot that doesn't answer or doesn't
start fails the run, which shows a notification.
