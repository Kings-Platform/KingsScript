# Calendar (Google)

`kings calendar` lists, creates and deletes Google Calendar events from the terminal, a script or a scheduled
job. It signs in as a **service account**, not as you: its key never expires and needs no browser, so a job that
runs at 3 a.m. on a Sunday keeps working, and it reaches **only the calendars you shared with it**.

#### Index

- [Commands](#commands)
- [Setup](#setup)
- [How it works](#how-it-works)
- [Security](#security)

## Commands

| Command | What it does |
|---|---|
| `kings calendar list <calendar> --from <day> --to <day> [--title <t>] [--json]` | Events touching `[from, to)`, one per line: `id`, start, end, title (tab-separated) |
| `kings calendar create <calendar> --title <t> --date <day> [options]` | An all-day event; prints `created <id>` |
| `kings calendar create <calendar> --title <t> --start <iso> --end <iso> [options]` | A timed event |
| `kings calendar delete <calendar> <event id> [--title <t>]` | Deletes one event; with `--title`, only if it still has that title |
| `kings calendar status [<calendar>...]` | The service account's e-mail, and whether it reaches each calendar |

`<calendar>` is the calendar id: the account's e-mail for a main calendar, or the
`…@group.calendar.google.com` id of a secondary one (Calendar settings → the calendar → "Integrate calendar").

`create` options:

| Option | Meaning |
|---|---|
| `--end-date <day>` | Last day of an all-day event that spans several days |
| `--timezone <IANA>` | Time zone of `--start`/`--end` when they carry no offset |
| `--location`, `--description` | Text fields of the event |
| `--free` | Shows as free; the default is busy |
| `--if-missing` | Prints `exists <id>` instead of creating when an event with this title already starts then |

Guests are never invited nor notified: the command has no attendee option, and deletes go with no update e-mail.

```bash
kings calendar create team@group.calendar.google.com --title "Office" --date 2027-01-04 --if-missing
kings calendar list team@group.calendar.google.com --from 2027-01-04 --to 2027-01-09 --title "Office"
kings calendar delete team@group.calendar.google.com 3k9a… --title "Office"
```

## Setup

Once per machine, about 10 minutes. A Google Cloud project that already holds the `kings mail` OAuth client
works; any other project does too.

1. **Calendar API.** At [console.cloud.google.com](https://console.cloud.google.com), in the project: APIs &
   Services → Library → **Google Calendar API** → Enable.
2. **Service account.** IAM & Admin → Service accounts → Create, any name. No role is needed.
3. **Key.** In the account: Keys → Add key → Create new key → JSON. The file downloads.
   Blocked by "service account key creation is disabled"? Organizations created since 2024 enforce
   `iam.disableServiceAccountKeyCreation`. Give yourself *Organization Policy Administrator* on the organization,
   then in the project: Organization policies → that constraint → Override parent's policy → a rule with
   enforcement **off**. The change can take a few minutes to apply.
4. **Keychain.** Store the key base64-encoded (one line keeps it intact) and delete the file:

   ```bash
   base64 < key.json | tr -d '\n' | pbcopy && kings secret set KINGS_CALENDAR_SA   # paste at the prompt
   rm key.json
   ```

5. **Share each calendar** with the account's e-mail (`kings calendar status` prints it): Calendar settings → the
   calendar → Share with specific people → **Make changes to events**.
6. Check: `kings calendar status <calendar id>` prints `ok` for each one.

## How it works

- Python with `google-api-python-client`, in its own virtualenv at `$KINGS_HOME/venvs/calendar`, created on first
  use from `requirements.txt`.
- The key is read from the environment variable `KINGS_CALENDAR_SA` first, then the Keychain (service `kings`),
  raw JSON or base64.
- Scope: `calendar.events` — events only, never the calendars' settings or sharing.

## Security

- The key doesn't expire. Anyone holding it can edit the calendars shared with the account, and nothing else.
- Never in a file or a repository. Google disables keys it finds in public repositories.
- **Revoke:** delete the key in the service account's Keys tab, or remove the account from a calendar's sharing.
