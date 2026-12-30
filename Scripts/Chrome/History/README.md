# chrome history-clean

`kings chrome history-clean` removes the entries about chosen sites and subjects from Chrome's
history on this Mac: visits, pages, typed searches, downloads, address-bar shortcuts, top sites,
favicons and the omnibox predictor. macOS only.

#### Index

- [Patterns](#patterns)
- [Usage](#usage)
- [What it doesn't touch](#what-it-doesnt-touch)

## Patterns

The patterns are yours and stay on your machine: the command ships with none. They are read from
`$KINGS_HISTORY_PATTERNS`, by default `$KINGS_HOME/history-clean.txt` — one per line, `#` starts a
comment:

```text
# every URL on a domain and its subdomains
host:example.com
# a case-insensitive substring of a URL, a page title or a search term
holiday plans
```

A bare word also matches inside other sites' pages, so a common word belongs under `host:`
when you mean the site. `--add TERM...` appends patterns to the file.

## Usage

| Flag | Effect |
|---|---|
| `--dry-run` | Counts what would go, on a copy; changes nothing, Chrome can stay open |
| `--quit` | Closes Chrome first (it keeps its history locked while running) and reopens it after |
| `--no-reopen` | With `--quit`, leaves Chrome closed |
| `--profile P` | Folder, display name or e-mail of the profile (default `Default`) |
| `--add TERM...` | Appends patterns to the file and exits |

## What it doesn't touch

Cookies, saved logins, the open tabs' session file, and everything synced to the Google account
(My Activity): other devices keep showing an item until it is deleted there too.
