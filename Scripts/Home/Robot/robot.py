"""`kings robot`: sends commands to Tuya robot vacuums on the local network."""

import argparse
import json
import os
import subprocess
import sys
import time
import unicodedata

from models import MODELS

HERE = os.path.dirname(os.path.abspath(__file__))
KINGS_HOME = os.environ.get("KINGS_HOME") or os.path.expanduser("~/.kingsScripts")
CONFIG = os.path.join(KINGS_HOME, "robot.json")
WIFI = os.path.join(HERE, "..", "..", "Network", "Wifi", "wifi.sh")
# Set on the copy of this command that `kings wifi run` starts, so it doesn't wrap itself again.
ON_NETWORK = "KINGS_ROBOT_ON_NETWORK"


def fail(message):
    print(f"ERROR: {message}", file=sys.stderr)
    sys.exit(1)


def normalize(name):
    """Case, accents and spaces don't matter: "Hall de Cima" is "hall-de-cima"."""
    plain = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode()
    return "-".join(plain.lower().split())


def load_robots():
    """Robots keyed by device id; names are only aliases and can change at will."""
    try:
        with open(CONFIG) as file:
            robots = json.load(file).get("robots", {})
    except FileNotFoundError:
        fail(f"{CONFIG} not found (see the README of this command)")
    except ValueError as error:
        fail(f"{CONFIG} is not valid JSON: {error}")
    for device_id, robot in robots.items():
        if robot.get("model") not in MODELS:
            fail(f"{label(device_id, robot)}: unsupported model {robot.get('model')} (known: {', '.join(MODELS)})")
    if not robots:
        fail(f"No robot in {CONFIG}")
    return robots


def label(device_id, robot):
    return (robot.get("aliases") or [device_id])[0]


def find_robot(robots, name):
    matches = [
        device_id for device_id, robot in robots.items()
        if name == device_id or normalize(name) in map(normalize, robot.get("aliases", []))
    ]
    if len(matches) != 1:
        known = ", ".join(label(device_id, robot) for device_id, robot in robots.items())
        fail(f"{'Ambiguous' if matches else 'Unknown'} robot: {name} (configured: {known})")
    return matches[0]


def pick_robot(robots, name):
    if name:
        return find_robot(robots, name)
    if len(robots) > 1:
        fail("More than one robot: say which with --robot")
    return next(iter(robots))


def resolve_rooms(robots, names, only=None):
    """Room numbers grouped by robot. A name found twice is refused, never guessed."""
    groups = {}
    for name in names:
        matches = [
            (device_id, room["number"])
            for device_id, robot in robots.items() if only in (None, device_id)
            for room in robot.get("rooms", [])
            if normalize(name) in map(normalize, room.get("aliases", []))
        ]
        if not matches:
            fail(f"Unknown room: {name} (see kings robot rooms)")
        if len(matches) > 1:
            owners = ", ".join(label(device_id, robots[device_id]) for device_id, _ in matches)
            fail(f"Room {name} exists more than once ({owners}): say which with --robot or use another alias")
        device_id, number = matches[0]
        numbers = groups.setdefault(device_id, [])
        if number not in numbers:
            numbers.append(number)
    return groups


def local_key(device_id):
    secret = "ROBOT_" + "".join(c if c.isalnum() else "_" for c in device_id).upper() + "_KEY"
    script = '. "$KINGS_CORE/secrets.sh" && secret_get "$1"'
    result = subprocess.run(["/bin/bash", "-c", script, "bash", secret], capture_output=True, text=True)
    if result.returncode != 0:
        fail(f"Secret {secret} not set (kings secret set {secret})")
    return result.stdout.strip()


def connect(device_id, robot):
    import tinytuya

    version = float(robot.get("version", MODELS[robot["model"]].version))
    device = tinytuya.Device(device_id, robot["ip"], local_key(device_id), version=version)
    device.set_socketTimeout(8)
    return device


def read_status(device, stage):
    answer = device.status() or {}
    if "dps" not in answer:
        # A refused key usually means the robot was paired again.
        fail(f"Robot did not answer {stage}: {answer.get('Error', 'no data')} — check the network, the IP and the key")
    return answer["dps"]


def send(device, command):
    answer = device.set_value(*command) or {}
    if "Error" in answer:
        fail(f"Command sent and refused: {answer['Error']}")


def wait_for(device, condition, seconds=30):
    deadline = time.time() + seconds
    while time.time() < deadline:
        time.sleep(3)
        if condition(read_status(device, "after the command was sent")):
            return True
    return False


def run_on_network(device_id, robot, arguments):
    """Runs this command again through `kings wifi run` when the robot names its network."""
    if not robot.get("network") or os.environ.get(ON_NETWORK):
        return None
    command = ["/bin/bash", WIFI, "run", robot["network"], "--host", robot["ip"], "--",
               sys.executable, os.path.abspath(__file__), *arguments, "--robot", device_id]
    return subprocess.run(command, env={**os.environ, ON_NETWORK: "1"}).returncode


def clean(robots, device_id, numbers, names, passes):
    robot = robots[device_id]
    model = MODELS[robot["model"]]
    device = connect(device_id, robot)
    status = read_status(device, "before sending anything")
    if status.get(model.fault_dp):
        fail(f"{label(device_id, robot)} reports fault {status[model.fault_dp]}")
    send(device, model.clean_command(numbers, passes))
    if not wait_for(device, lambda dps: dps.get(model.status_dp) == model.room_cleaning_status):
        fail("Command sent, but the robot did not start the room cleaning")
    print(f"{label(device_id, robot)}: cleaning {', '.join(names)}")


def clean_rooms(robots, args):
    only = find_robot(robots, args.robot) if args.robot else None
    groups = resolve_rooms(robots, args.rooms, only)
    # Everything is checked before the first robot is told to move.
    for device_id in groups:
        robot = robots[device_id]
        if args.passes not in MODELS[robot["model"]].passes:
            fail(f"{label(device_id, robot)} doesn't take {args.passes} passes")
    if args.dry_run:
        for device_id, numbers in groups.items():
            model = MODELS[robots[device_id]["model"]]
            print(f"{label(device_id, robots[device_id])}\t{model.frame(numbers, args.passes).hex()}")
        return 0

    result = 0
    for device_id, numbers in groups.items():
        names = [name for name in args.rooms if device_id in resolve_rooms(robots, [name], only)]
        try:
            code = run_on_network(device_id, robots[device_id], ["clean", *names, "--passes", str(args.passes)])
            if code is None:
                clean(robots, device_id, numbers, names, args.passes)
                code = 0
        except SystemExit as stop:
            # One robot failing doesn't keep the others from their rooms.
            code = stop.code
        result = result or code
    return result


def control(robots, args):
    device_id = pick_robot(robots, args.robot)
    robot = robots[device_id]
    code = run_on_network(device_id, robot, [args.command])
    if code is not None:
        return code
    model = MODELS[robot["model"]]
    device = connect(device_id, robot)
    status = read_status(device, "before sending anything")
    if args.command == "status":
        print(f"status\t{status.get(model.status_dp)}\nbattery\t{status.get(model.battery_dp)}%\n"
              f"fault\t{status.get(model.fault_dp)}")
        return 0
    send(device, getattr(model, f"{args.command}_command")())
    print(f"{label(device_id, robot)}: {args.command} sent")
    return 0


def parse_arguments():
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--robot", help="device id or alias; needed when there is more than one")
    parser = argparse.ArgumentParser(prog="kings robot")
    commands = parser.add_subparsers(dest="command", required=True)
    clean_parser = commands.add_parser("clean", parents=[common], help="clean rooms, of one or more robots")
    clean_parser.add_argument("rooms", nargs="+")
    clean_parser.add_argument("--passes", type=int, default=1)
    clean_parser.add_argument("--dry-run", action="store_true", help="print the command without sending it")
    for command in ("dock", "pause", "resume", "status", "rooms", "list"):
        commands.add_parser(command, parents=[common])
    return parser.parse_args()


def main():
    args = parse_arguments()
    robots = load_robots()
    if args.command == "list":
        for device_id, robot in robots.items():
            print(f"{device_id}\t{robot['model']}\t{', '.join(robot.get('aliases', []))}")
        return 0
    if args.command == "rooms":
        only = find_robot(robots, args.robot) if args.robot else None
        for device_id, robot in robots.items():
            if only in (None, device_id):
                for room in robot.get("rooms", []):
                    print(f"{label(device_id, robot)}\t{room['number']}\t{', '.join(room.get('aliases', []))}")
        return 0
    if args.command == "clean":
        return clean_rooms(robots, args)
    return control(robots, args)


if __name__ == "__main__":
    sys.exit(main())
