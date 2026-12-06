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
CLEANING_SETTINGS = ("suction", "water", "y-mop")
SETTINGS = (*CLEANING_SETTINGS, "dnd", "resume-after-charge", "volume")


def fail(message):
    print(f"ERROR: {message}", file=sys.stderr)
    sys.exit(1)


def normalize(name):
    """Case, accents and spaces don't matter: "Hall de Cima" is "hall-de-cima"."""
    plain = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode()
    return "-".join(plain.lower().split())


def load_config():
    try:
        with open(CONFIG) as file:
            return json.load(file)
    except FileNotFoundError:
        fail(f"{CONFIG} not found (see the README of this command)")
    except ValueError as error:
        fail(f"{CONFIG} is not valid JSON: {error}")


def expand_groups(config, names):
    """A group name stands for its list of rooms."""
    groups = {normalize(name): rooms for name, rooms in config.get("groups", {}).items()}
    return [room for name in names for room in groups.get(normalize(name), [name])]


def load_robots(config):
    """Robots keyed by device id; names are only aliases and can change at will."""
    robots = config.get("robots", {})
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


def wait_for(device, condition, seconds=30, stage="after the command was sent"):
    deadline = time.time() + seconds
    while time.time() < deadline:
        time.sleep(3)
        if condition(read_status(device, stage)):
            return True
    return False


def requested_settings(args):
    """The settings given on the command line, as {name: typed value}."""
    given = {name: getattr(args, name.replace("-", "_"), None) for name in SETTINGS}
    return {name: value for name, value in given.items() if value is not None}


def setting_arguments(settings):
    return [part for name, value in settings.items() for part in (f"--{name}", value)]


def cleaning_settings(robot, args):
    """The robot's configured defaults, overridden by what was typed."""
    return {**robot.get("defaults", {}), **requested_settings(args)}


def check_settings(device_id, robot, settings):
    for name, value in settings.items():
        accepted = MODELS[robot["model"]].settings.get(name)
        if not accepted or value not in accepted[1]:
            fail(f"{label(device_id, robot)} doesn't take --{name} {value}")


def apply_settings(device, model, settings):
    """Writes each setting and reads it back: the robot can ignore a value without saying so."""
    for name, value in settings.items():
        dp, values = model.settings[name]
        device.set_value(dp, values[value])
        if not wait_for(device, lambda dps: dps.get(dp) == values[value], 12, "after changing a setting"):
            fail(f"The robot did not take --{name} {value}; nothing else was sent")


def run_on_network(device_id, robot, arguments):
    """Runs this command again through `kings wifi run` when the robot names its network."""
    if not robot.get("network") or os.environ.get(ON_NETWORK):
        return None
    command = ["/bin/bash", WIFI, "run", robot["network"], "--host", robot["ip"], "--",
               sys.executable, os.path.abspath(__file__), *arguments, "--robot", device_id]
    return subprocess.run(command, env={**os.environ, ON_NETWORK: "1"}).returncode


def start_cleaning(robots, device_id, command, expected_status, target, settings):
    robot = robots[device_id]
    model = MODELS[robot["model"]]
    device = connect(device_id, robot)
    status = read_status(device, "before sending anything")
    if status.get(model.fault_dp):
        fail(f"{label(device_id, robot)} reports fault {status[model.fault_dp]}")
    apply_settings(device, model, settings)
    send(device, command)
    started = (lambda dps: dps.get(model.status_dp) not in model.idle_statuses) if expected_status is None \
        else (lambda dps: dps.get(model.status_dp) == expected_status)
    if not wait_for(device, started):
        fail(f"Command sent, but the robot did not start cleaning {target}")
    print(f"{label(device_id, robot)}: cleaning {target}")


def clean_whole_map(robots, args):
    """Everything on the robot's current map, which is more than any room group."""
    if args.rooms or args.passes != 1:
        fail("--whole-map takes no rooms and no --passes")
    device_id = pick_robot(robots, args.robot)
    robot = robots[device_id]
    model = MODELS[robot["model"]]
    settings = cleaning_settings(robot, args)
    check_settings(device_id, robot, settings)
    if args.dry_run:
        dp, value = model.whole_map_command()
        print(f"{label(device_id, robot)}\t{dp}={value}")
        return 0
    code = run_on_network(device_id, robot, ["clean", "--whole-map", *setting_arguments(settings)])
    if code is None:
        start_cleaning(robots, device_id, model.whole_map_command(), model.whole_map_status, "the whole map", settings)
        code = 0
    return code


def clean_quadrant(robots, args):
    """One quarter of a room: the rectangle saved for it in the config, repeated once per pass."""
    if len(args.rooms) != 1 or args.quadrant not in (1, 2, 3, 4):
        fail("--quadrant takes exactly one room and a number from 1 to 4")
    only = find_robot(robots, args.robot) if args.robot else None
    (device_id, numbers), = resolve_rooms(robots, args.rooms, only).items()
    robot = robots[device_id]
    model = MODELS[robot["model"]]
    if args.passes not in model.passes:
        fail(f"{label(device_id, robot)} doesn't take {args.passes} passes")
    room = next(room for room in robot["rooms"] if room["number"] == numbers[0])
    area = room.get("quadrants", {}).get(str(args.quadrant))
    if not area:
        fail(f"No quadrant {args.quadrant} saved for {args.rooms[0]}: map the quadrants first")
    rectangles = [(area["x"][0], area["y"][0], area["x"][1], area["y"][1])] * args.passes
    settings = cleaning_settings(robot, args)
    check_settings(device_id, robot, settings)
    if args.dry_run:
        print(f"{label(device_id, robot)}\t{model.zone_frame(rectangles).hex()}")
        return 0
    code = run_on_network(device_id, robot, ["clean", args.rooms[0], "--quadrant", str(args.quadrant),
                                             "--passes", str(args.passes), *setting_arguments(settings)])
    if code is None:
        start_cleaning(robots, device_id, model.zone_command(rectangles), None,
                       f"quadrant {args.quadrant} of {args.rooms[0]}", settings)
        code = 0
    return code


def clean_rooms(robots, args):
    only = find_robot(robots, args.robot) if args.robot else None
    groups = resolve_rooms(robots, args.rooms, only)
    # Everything is checked before the first robot is told to move.
    for device_id in groups:
        check_settings(device_id, robots[device_id], cleaning_settings(robots[device_id], args))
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
        settings = cleaning_settings(robots[device_id], args)
        try:
            code = run_on_network(device_id, robots[device_id], ["clean", *names, "--passes", str(args.passes),
                                                                *setting_arguments(settings)])
            if code is None:
                model = MODELS[robots[device_id]["model"]]
                start_cleaning(robots, device_id, model.clean_command(numbers, args.passes),
                               model.room_cleaning_status, ", ".join(names), settings)
                code = 0
        except SystemExit as stop:
            # One robot failing doesn't keep the others from their rooms.
            code = stop.code
        result = result or code
    return result


def control(robots, args):
    device_id = pick_robot(robots, args.robot)
    robot = robots[device_id]
    settings = requested_settings(args)
    if args.command == "set":
        if not settings:
            fail("Nothing to set (see kings robot set --help)")
        check_settings(device_id, robot, settings)
    code = run_on_network(device_id, robot, [args.command, *setting_arguments(settings)])
    if code is not None:
        return code
    model = MODELS[robot["model"]]
    device = connect(device_id, robot)
    status = read_status(device, "before sending anything")
    if args.command == "status":
        print(f"status\t{status.get(model.status_dp)}\nbattery\t{status.get(model.battery_dp)}%\n"
              f"fault\t{status.get(model.fault_dp)}")
        for name, (dp, values) in model.settings.items():
            current = next((typed for typed, sent in values.items() if sent == status.get(dp)), status.get(dp))
            print(f"{name}\t{current}")
        return 0
    if args.command == "set":
        apply_settings(device, model, settings)
        print(f"{label(device_id, robot)}: {', '.join(f'{k}={v}' for k, v in settings.items())}")
        return 0
    send(device, getattr(model, f"{args.command}_command")())
    print(f"{label(device_id, robot)}: {args.command} sent")
    return 0


def parse_arguments():
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--robot", help="device id or alias; needed when there is more than one")
    parser = argparse.ArgumentParser(prog="kings robot")
    commands = parser.add_subparsers(dest="command", required=True)
    clean_parser = commands.add_parser("clean", parents=[common], help="clean rooms or the whole map")
    clean_parser.add_argument("rooms", nargs="*")
    clean_parser.add_argument("--whole-map", action="store_true", help="clean everything on the current map")
    clean_parser.add_argument("--quadrant", type=int, help="clean only this quarter (1 to 4) of the one room given")
    clean_parser.add_argument("--passes", type=int, default=1)
    for name in CLEANING_SETTINGS:
        clean_parser.add_argument(f"--{name}", help="changed before cleaning, and stays on the robot")
    clean_parser.add_argument("--dry-run", action="store_true", help="print the command without sending it")
    set_parser = commands.add_parser("set", parents=[common], help="change robot settings without cleaning")
    for name in SETTINGS:
        set_parser.add_argument(f"--{name}")
    for command in ("dock", "pause", "resume", "locate", "status", "rooms", "list"):
        commands.add_parser(command, parents=[common])
    return parser.parse_args()


def main():
    args = parse_arguments()
    config = load_config()
    robots = load_robots(config)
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
        for group, rooms in config.get("groups", {}).items():
            print(f"group\t{group}\t{', '.join(rooms)}")
        return 0
    if args.command == "clean":
        if args.whole_map:
            return clean_whole_map(robots, args)
        if not args.rooms:
            fail("Say which rooms, or use --whole-map")
        if args.quadrant:
            return clean_quadrant(robots, args)
        args.rooms = expand_groups(config, args.rooms)
        return clean_rooms(robots, args)
    return control(robots, args)


if __name__ == "__main__":
    sys.exit(main())
