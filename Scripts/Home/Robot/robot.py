"""`kings robot`: sends commands to a Tuya robot vacuum on the local network."""

import argparse
import base64
import json
import os
import subprocess
import sys
import time

KINGS_HOME = os.environ.get("KINGS_HOME") or os.path.expanduser("~/.kingsScripts")
CONFIG = os.path.join(KINGS_HOME, "robot.json")

# Data points of the supported model.
DP_ACTIVE, DP_MODE, DP_STATUS, DP_BATTERY, DP_FAULT, DP_COMMAND = "2", "3", "5", "6", "18", "105"
ROOM_CLEAN = 0x37


def fail(message):
    print(f"ERROR: {message}", file=sys.stderr)
    sys.exit(1)


def room_frame(room_ids, passes):
    """Header, payload length, payload and a checksum of the payload."""
    payload = bytes([ROOM_CLEAN, passes, len(room_ids), *room_ids])
    return (bytes([0xAA, len(payload)]) + payload + bytes([sum(payload) & 0xFF])).hex()


def load_config():
    try:
        with open(CONFIG) as file:
            return json.load(file)
    except FileNotFoundError:
        fail(f"{CONFIG} not found (see the README of this command)")
    except ValueError as error:
        fail(f"{CONFIG} is not valid JSON: {error}")


def pick_robot(config, name):
    robots = config.get("robots", {})
    name = name or config.get("default")
    if name not in robots:
        fail(f"Unknown robot: {name} (configured: {', '.join(robots) or 'none'})")
    return name, robots[name]


def room_ids(robot, names):
    rooms = robot.get("rooms", {})
    unknown = [name for name in names if name not in rooms]
    if unknown:
        fail(f"Unknown room: {', '.join(unknown)} (configured: {', '.join(rooms) or 'none'})")
    return [rooms[name] for name in names]


def local_key(name):
    secret = "ROBOT_" + "".join(c if c.isalnum() else "_" for c in name).upper() + "_KEY"
    script = '. "$KINGS_CORE/secrets.sh" && secret_get "$1"'
    result = subprocess.run(["/bin/bash", "-c", script, "bash", secret], capture_output=True, text=True)
    if result.returncode != 0:
        fail(f"Secret {secret} not set (kings secret set {secret})")
    return result.stdout.strip()


def connect(name, robot):
    import tinytuya

    device = tinytuya.Device(robot["id"], robot["ip"], local_key(name), version=float(robot.get("version", 3.3)))
    device.set_socketTimeout(8)
    return device


def read_status(device):
    answer = device.status() or {}
    if "dps" not in answer:
        # A refused key usually means the robot was paired again.
        fail(f"Robot did not answer: {answer.get('Error', 'no data')} — check the network, the IP and the key")
    return answer["dps"]


def send(device, dp, value):
    answer = device.set_value(dp, value) or {}
    if "Error" in answer:
        fail(f"Command refused: {answer['Error']}")


def wait_for(device, condition, seconds=30):
    deadline = time.time() + seconds
    while time.time() < deadline:
        time.sleep(3)
        if condition(read_status(device)):
            return True
    return False


def parse_arguments():
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--robot", help="robot name in robot.json (default: its 'default')")
    parser = argparse.ArgumentParser(prog="kings robot")
    commands = parser.add_subparsers(dest="command", required=True)
    clean = commands.add_parser("clean", parents=[common], help="clean one or more rooms")
    clean.add_argument("rooms", nargs="+")
    clean.add_argument("--passes", type=int, default=1, choices=(1, 2, 3))
    clean.add_argument("--dry-run", action="store_true", help="print the command without sending it")
    for command in ("dock", "pause", "resume", "status", "rooms", "list"):
        commands.add_parser(command, parents=[common])
    return parser.parse_args()


def main():
    args = parse_arguments()
    config = load_config()
    if args.command == "list":
        print("\n".join(config.get("robots", {})))
        return
    name, robot = pick_robot(config, args.robot)
    if args.command == "rooms":
        for room, number in robot.get("rooms", {}).items():
            print(f"{room}\t{number}")
        return
    if args.command == "clean":
        frame = room_frame(room_ids(robot, args.rooms), args.passes)
        if args.dry_run:
            print(frame)
            return

    device = connect(name, robot)
    status = read_status(device)

    if args.command == "status":
        print(f"status\t{status.get(DP_STATUS)}\nbattery\t{status.get(DP_BATTERY)}%\nfault\t{status.get(DP_FAULT)}")
    elif args.command == "clean":
        if status.get(DP_FAULT):
            fail(f"Robot reports fault {status[DP_FAULT]}")
        # A raw data point travels base64-encoded; hex text hangs the robot's local service.
        send(device, DP_COMMAND, base64.b64encode(bytes.fromhex(frame)).decode())
        if not wait_for(device, lambda dps: dps.get(DP_STATUS) == "selectroom"):
            fail("Command sent, but the robot did not start the room cleaning")
        print(f"{name}: cleaning {', '.join(args.rooms)}")
    elif args.command == "dock":
        send(device, DP_MODE, "chargego")
        print(f"{name}: returning to the base")
    else:
        send(device, DP_ACTIVE, args.command == "resume")
        print(f"{name}: {args.command} sent")


if __name__ == "__main__":
    main()
