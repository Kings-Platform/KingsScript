#!/usr/bin/env python3
"""`kings calendar list|create|delete|status`: Google Calendar events through a service account.

The account only sees the calendars shared with it ("Make changes to events"), so a script can edit those and
nothing else. Its JSON key lives in the Keychain (service "kings", name KINGS_CALENDAR_SA), raw or base64 —
the same store as `kings secret`. Setup and every option: README.md next to this script.
"""
import argparse, base64, datetime, json, os, sys

import keyring
from google.oauth2 import service_account
from googleapiclient.discovery import build
from googleapiclient.errors import HttpError

KEYCHAIN_SERVICE = "kings"
KEY_SECRET = "KINGS_CALENDAR_SA"
SCOPES = ["https://www.googleapis.com/auth/calendar.events"]


def fail(message):
    print(f"ERROR: {message}", file=sys.stderr)
    sys.exit(1)


def key_info():
    raw = os.environ.get(KEY_SECRET) or keyring.get_password(KEYCHAIN_SERVICE, KEY_SECRET)
    if not raw:
        fail(f"No service account key: store it with `kings secret set {KEY_SECRET}` (see the README)")
    raw = raw.strip()
    # The Keychain keeps one line well, so the key is usually stored base64-encoded.
    return json.loads(raw if raw.startswith("{") else base64.b64decode(raw))


def service():
    creds = service_account.Credentials.from_service_account_info(key_info(), scopes=SCOPES)
    return build("calendar", "v3", credentials=creds, cache_discovery=False)


def day(value):
    return datetime.date.fromisoformat(value)


def events(api, calendar, start, end, title=None):
    """Every event that touches [start, end), recurring ones expanded."""
    out, token = [], None
    while True:
        page = api.events().list(calendarId=calendar, timeMin=f"{start}T00:00:00Z", timeMax=f"{end}T00:00:00Z",
                                 singleEvents=True, orderBy="startTime", pageToken=token,
                                 **({"q": title} if title else {})).execute()
        out += [e for e in page.get("items", []) if not title or e.get("summary") == title]
        token = page.get("nextPageToken")
        if not token:
            return out


def when(event, edge):
    side = event.get(edge, {})
    return side.get("date") or side.get("dateTime", "")


def command_list(api, args):
    found = events(api, args.calendar, args.start, args.end, args.title)
    if args.json:
        print(json.dumps([{"id": e["id"], "title": e.get("summary", ""), "start": when(e, "start"),
                           "end": when(e, "end"), "all_day": "date" in e.get("start", {})} for e in found],
                         ensure_ascii=False))
        return
    for e in found:
        print("\t".join([e["id"], when(e, "start"), when(e, "end"), e.get("summary", "")]))


def command_create(api, args):
    if args.date:
        start = {"date": args.date}
        end = {"date": (day(args.end_date or args.date) + datetime.timedelta(days=1)).isoformat()}
        span = (args.date, end["date"])
    elif args.start and args.end:
        start, end = {"dateTime": args.start}, {"dateTime": args.end}
        if args.timezone:
            start["timeZone"] = end["timeZone"] = args.timezone
        span = (args.start[:10], (day(args.end[:10]) + datetime.timedelta(days=1)).isoformat())
    else:
        fail("create needs --date (all day) or --start and --end")
    if args.if_missing:
        same = [e for e in events(api, args.calendar, *span, args.title) if when(e, "start") == next(iter(start.values()))]
        if same:
            print(f"exists {same[0]['id']}")
            return
    body = {"summary": args.title, "start": start, "end": end,
            "transparency": "transparent" if args.free else "opaque"}
    if args.location:
        body["location"] = args.location
    if args.description:
        body["description"] = args.description
    made = api.events().insert(calendarId=args.calendar, body=body, sendUpdates="none").execute()
    print(f"created {made['id']}")


def command_delete(api, args):
    event = api.events().get(calendarId=args.calendar, eventId=args.event).execute()
    # The title guard keeps a stale id from removing an event someone else put in its place.
    if args.title and event.get("summary") != args.title:
        fail(f"event {args.event} is \"{event.get('summary', '')}\", not \"{args.title}\": not deleted")
    api.events().delete(calendarId=args.calendar, eventId=args.event, sendUpdates="none").execute()
    print(f"deleted {args.event}")


def command_status(api, args):
    print(f"account: {key_info()['client_email']}")
    for calendar in args.calendar or []:
        try:
            events(api, calendar, datetime.date.today().isoformat(),
                   (datetime.date.today() + datetime.timedelta(days=1)).isoformat())
            print(f"{calendar}: ok")
        except HttpError as error:
            print(f"{calendar}: no access ({error.status_code}) — share it with the account above")


def parser():
    root = argparse.ArgumentParser(prog="kings calendar", description=__doc__.splitlines()[0])
    sub = root.add_subparsers(dest="command", required=True)
    listing = sub.add_parser("list", help="Events of a calendar in [--from, --to)")
    listing.add_argument("calendar")
    listing.add_argument("--from", dest="start", required=True, help="YYYY-MM-DD, inclusive")
    listing.add_argument("--to", dest="end", required=True, help="YYYY-MM-DD, exclusive")
    listing.add_argument("--title", help="Only events with exactly this title")
    listing.add_argument("--json", action="store_true")
    create = sub.add_parser("create", help="One event; prints `created <id>` (or `exists <id>` with --if-missing)")
    create.add_argument("calendar")
    create.add_argument("--title", required=True)
    create.add_argument("--date", help="All-day event on this day (YYYY-MM-DD)")
    create.add_argument("--end-date", help="Last day of an all-day event that spans several days")
    create.add_argument("--start", help="Start time, ISO 8601 (with --end)")
    create.add_argument("--end", help="End time, ISO 8601")
    create.add_argument("--timezone", help="IANA time zone of --start/--end when they carry no offset")
    create.add_argument("--location")
    create.add_argument("--description")
    create.add_argument("--free", action="store_true", help="Show as free (default: busy)")
    create.add_argument("--if-missing", action="store_true", help="Skip when an event with this title starts then")
    delete = sub.add_parser("delete", help="One event by id; never notifies guests")
    delete.add_argument("calendar")
    delete.add_argument("event")
    delete.add_argument("--title", help="Delete only if the event still has this title")
    status = sub.add_parser("status", help="The account, and whether it reaches each calendar given")
    status.add_argument("calendar", nargs="*")
    return root


if __name__ == "__main__":
    args = parser().parse_args()
    try:
        {"list": command_list, "create": command_create, "delete": command_delete,
         "status": command_status}[args.command](service(), args)
    except HttpError as error:
        fail(f"Google Calendar answered {error.status_code}: {error.reason}")
