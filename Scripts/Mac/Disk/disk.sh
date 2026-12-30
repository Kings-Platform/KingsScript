#!/bin/bash
# `kings disk access|scan|check`: read-only survey of what fills a Mac's disk. Never deletes, moves or
# changes a file, never uses sudo: it measures, and whoever reads the result decides.
#   access                                    is Full Disk Access on, and for which app (no pop-up)
#   scan [--min-mb N] [--skip PATH]...        measure the known places (places.tsv) and the rest
#   check PATH...                             last look at each path before it is deleted

. "$KINGS_CORE/print.sh"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Prefix of every system path, so the tests measure a fake disk.
ROOT="${KINGS_DISK_ROOT:-}"
DATA="$ROOT/System/Volumes/Data"
MIN_MB=200
JOBS=8
SKIP=()
export LC_ALL=C

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT

usage() {
  print_error "Usage: kings disk access | scan [--min-mb N] [--skip PATH]... | check PATH..."
  exit 1
}

# Personal databases that raise their own pop-up (contacts, calendars...) and are never candidates.
PERSONAL=("$HOME/Library/Application Support/AddressBook" "$HOME/Library/Calendars"
  "$HOME/Library/Reminders" "$HOME/Library/Safari" "$HOME/Library/Cookies"
  "$HOME/Library/Application Support/CallHistoryDB" "$HOME/Library/Keychains" "$HOME/.ssh" "$HOME/.gnupg")

full_disk_access() { ls "$HOME/Library/Application Support/com.apple.TCC" > /dev/null 2>&1; }

human() { awk -v k="$1" 'BEGIN { if (k >= 1048576) printf "%.1f GB", k/1048576; else printf "%.0f MB", k/1024 }'; }

# Without Full Disk Access each of these raises a pop-up, and "data from other apps" raises it again
# and again even after "Allow": they are left out instead.
PROTECTED=("$HOME/.Trash" "$HOME/Movies" "$HOME/Music" "$HOME/Pictures" "$HOME/Library/Containers"
  "$HOME/Library/Group Containers" "$HOME/Library/Daemon Containers" "$HOME/Library/Mobile Documents"
  "$HOME/Library/CloudStorage" "$HOME/Library/Messages" "$HOME/Library/Mail")
BLOCKED=()

skipped() {
  local s
  for s in "${PERSONAL[@]}" ${BLOCKED[@]+"${BLOCKED[@]}"} ${SKIP[@]+"${SKIP[@]}"}; do
    [[ "$1" == "$s" || "$1" == "$s"/* ]] && return 0
  done
  return 1
}

# NUL-separated paths in, "<KB><tab><path>" out, largest first, only what reaches the minimum.
measure() {
  local p
  while IFS= read -r -d '' p; do
    skipped "$p" || printf '%s\0' "$p"
  done | xargs -0 -n 1 -P "$JOBS" du -xsk 2>> "$WORK/unseen" |
    awk -F '\t' -v min="$((MIN_MB * 1024))" '$1 >= min' | sort -rn
}

# Direct children, hidden ones included.
children() { find "$1" -mindepth 1 -maxdepth 1 ! -type l -print0 2>> "$WORK/unseen"; }

changed_today() { [ -n "$(find "$1" -xdev -type f -mtime -1 -print -quit 2> /dev/null)" ]; }

git_state() {
  local root dirty unpushed stash trees
  root="$(git -C "$1" rev-parse --show-toplevel 2> /dev/null)" || return 1
  dirty="$(git -C "$root" status --porcelain 2> /dev/null | wc -l | tr -d ' ')"
  unpushed="$(git -C "$root" log --branches --not --remotes --oneline 2> /dev/null | wc -l | tr -d ' ')"
  stash="$(git -C "$root" stash list 2> /dev/null | wc -l | tr -d ' ')"
  trees="$(git -C "$root" worktree list 2> /dev/null | wc -l | tr -d ' ')"
  printf 'repo %s: %s uncommitted, %s unpushed, %s stashed, %s worktrees' \
    "$root" "$dirty" "$unpushed" "$stash" "$trees"
}

access() {
  if full_disk_access; then echo "FULL_DISK_ACCESS yes"; else echo "FULL_DISK_ACCESS no"; fi
  # The app macOS asks about: the outermost .app above this process.
  local pid=$$ app="" line
  while [ "${pid:-0}" -gt 1 ]; do
    line="$(ps -o comm= -p "$pid")"
    [[ "$line" == *.app/* ]] && app="${line%%.app/*}.app"
    pid="$(ps -o ppid= -p "$pid" | tr -d ' ')"
  done
  echo "APP ${app:-unknown (a background session: the app that started it)}"
}

scan_disk() {
  echo "## DISK"
  df -k "$DATA" | awk 'NR == 2 { printf "total %.1f GB\tfree %.1f GB\tused %s\n", $2/1048576, $4/1048576, $5 }'
  sysctl -n vm.swapusage 2> /dev/null | sed 's/^/swap: /'
  uptime | sed 's/^ */uptime: /'
  echo "local snapshots: $(tmutil listlocalsnapshots / 2> /dev/null | grep -c com.apple)"
}

scan_areas() {
  local p kb
  echo "## AREAS (folder totals, they overlap the known places)"
  {
    children "$HOME"
    children "$HOME/Library"
    for p in /Applications /Library /opt /usr/local /private/var /private/tmp \
      /System/Volumes/Data/System/Library/AssetsV2; do printf '%s\0' "$ROOT$p"; done
    full_disk_access && printf '%s\0' "$HOME/.Trash"
  } | {
    # ~/Library comes through its children, so its personal databases stay out of the walk; Application
    # Support holds two of them, and scan_known measures it app by app.
    while IFS= read -r -d '' p; do
      [ ${#BLOCKED[@]} -gt 0 ] && [ "$p" = "$HOME/Library/Application Support" ] && continue
      [ "$p" = "$HOME/Library" ] || [ ! -e "$p" ] || printf '%s\0' "$p"
    done
  } | measure | while IFS=$'\t' read -r kb p; do printf '%s\t%s\n' "$(human "$kb")" "$p"; done
}

scan_known() {
  echo "## KNOWN (group, size, path, notes)"
  local group pattern note p kb
  : > "$WORK/known"
  while IFS=$'\t' read -r group pattern note; do
    [[ -z "$group" || "$group" == \#* ]] && continue
    case "$pattern" in
      "~"*) pattern="$HOME${pattern#\~}" ;;
      *) pattern="$ROOT$pattern" ;;
    esac
    skipped "$pattern" && continue
    # First match wins: a specific row above a wildcard keeps its own note.
    compgen -G "$pattern" | while IFS= read -r p; do
      [ -L "$p" ] || printf '%s\t%s\t%s\n' "$p" "$group" "$note"
    done
  done < "$HERE/places.tsv" | awk -F '\t' '!seen[$1]++' > "$WORK/known"
  cut -f1 "$WORK/known" | tr '\n' '\0' | measure > "$WORK/known.sizes"
  while IFS=$'\t' read -r kb p; do
    group="$(P="$p" awk -F '\t' '$1 == ENVIRON["P"] { print $2 "\t" $3; exit }' "$WORK/known")"
    note="${group#*$'\t'}"
    group="${group%%$'\t'*}"
    [ "$group" != never ] && changed_today "$p" && note="CHANGED TODAY. $note"
    printf '%s\t%s\t%s\t%s\n' "$group" "$(human "$kb")" "$p" "$note"
  done < "$WORK/known.sizes"
}

scan_simulators() {
  echo "## SIMULATORS (delete with: xcrun simctl runtime delete <id>)"
  if ! xcrun simctl help > /dev/null 2>&1; then echo "no simulators"; return; fi
  xcrun simctl runtime list -v 2> /dev/null
  echo "-- devices per runtime"
  xcrun simctl list devices 2> /dev/null | grep -v '^$' | cut -c1-110
}

scan_extensions() {
  echo "## OLD VS CODE EXTENSIONS (listed in .obsolete; size, path)"
  local dir="$HOME/.vscode/extensions" name kb p
  [ -f "$dir/.obsolete" ] || return
  grep -oE '"[^"]+":true' "$dir/.obsolete" | sed 's/^"//; s/":true$//' | while IFS= read -r name; do
    [ -d "$dir/${name:?}" ] && du -xsk "$dir/$name"
  done | sort -rn | while IFS=$'\t' read -r kb p; do printf '%s\t%s\n' "$(human "$kb")" "$p"; done
}

scan_projects() {
  echo "## PROJECTS (rebuildable folders and repositories; size, path, git state)"
  local kb p note
  {
    find "$HOME" -xdev -maxdepth 8 \( "${PRUNE[@]}" -o -path "$HOME/.*" \) -prune -o \
      -type d \( -name node_modules -o -name .venv -o -name venv -o -name Pods -o -name .build \
      -o -name DerivedData -o -name .gradle -o -name target \) -prune -print0 2>> "$WORK/unseen"
    find "$HOME" -xdev -maxdepth 6 \( "${PRUNE[@]}" -o -path "$HOME/.*" -o -name node_modules \) \
      -prune -o -name .git -print0 2>> "$WORK/unseen" |
      while IFS= read -r -d '' p; do printf '%s\0' "${p%/.git}"; done
  } | measure | while IFS=$'\t' read -r kb p; do
    note="$(git_state "$p" || echo 'not a repository')"
    changed_today "$p" && note="CHANGED TODAY. $note"
    printf '%s\t%s\t%s\n' "$(human "$kb")" "$p" "$note"
  done
}

scan_files() {
  local p kb day
  echo "## BIG FILES (1 GB or more, outside ~/Library; size, last change, path)"
  find "$HOME" -xdev \( "${PRUNE[@]}" \) -prune -o -type f -size +1048576k -print0 2>> "$WORK/unseen" |
    while IFS= read -r -d '' p; do
      skipped "$p" || printf '%s\t%s\t%s\n' "$(du -k "$p" | cut -f1)" "$(stat -f %Sm -t %Y-%m-%d "$p")" "$p"
    done | sort -rn | head -40 |
    while IFS=$'\t' read -r kb day p; do printf '%s\t%s\t%s\n' "$(human "$kb")" "$day" "$p"; done
}

scan_unseen() {
  echo "## NOT MEASURED"
  [ ${#BLOCKED[@]} -eq 0 ] || printf 'no Full Disk Access: %s\n' "${BLOCKED[@]}"
  printf 'left out on purpose: %s\n' "${PERSONAL[@]}" ${SKIP[@]+"${SKIP[@]}"}
  grep -hE 'not permitted|denied' "$WORK/unseen" 2> /dev/null |
    sed -E 's/^(du|find): //; s/: (Operation not permitted|Permission denied)$//' |
    awk -F/ '{ n = NF < 6 ? NF : 6; s = ""; for (i = 2; i <= n; i++) s = s "/" $i; if (!seen[s]++) print s }' | head -30
}

check() {
  local p real g
  [ $# -gt 0 ] || usage
  # Without lsof only the "in use" notes are lost. The command lines of this check name the paths too.
  lsof -w -u "$(id -un)" -Fcn 2> /dev/null > "$WORK/open"
  ps -axo command= | awk '!/ disk check |disk\.sh check /' > "$WORK/ps"
  for p in "$@"; do
    echo "== $p"
    if [ ! -e "$p" ]; then echo "MISSING"; continue; fi
    real="$(cd "$(dirname "$p")" && pwd -P)/$(basename "$p")"
    [ "$real" = "$p" ] || echo "real path: $real"
    [ -L "$p" ] && echo "SYMLINK to $(readlink "$p")"
    echo "size: $(human "$(du -xsk "$p" 2> /dev/null | cut -f1)")"
    echo "owner: $(stat -f %Su "$p")"
    changed_today "$p" && echo "CHANGED TODAY"
    P="$real" awk '/^c/ { c = substr($0, 2) }
      /^n/ { f = substr($0, 2); if (f == ENVIRON["P"] || index(f, ENVIRON["P"] "/") == 1) u[c] = 1 }
      END { for (c in u) print "IN USE by " c }' "$WORK/open"
    # A script that already loaded its files keeps none open: look at the command lines too.
    P="$real/" awk 'index($0, ENVIRON["P"]) { n++ } END { if (n) print "IN USE by " n " running command(s) started from it" }' "$WORK/ps"
    if [ -d "$p" ]; then
      git_state "$p" && echo
      # Clones inside the folder with work that would go with it.
      find "$p" -xdev -mindepth 2 -maxdepth 6 -name node_modules -prune -o -name .git -print0 2> /dev/null |
        while IFS= read -r -d '' g; do echo "contains $(git_state "${g%/.git}")"; done |
        grep -v ': 0 uncommitted, 0 unpushed, 0 stashed'
    fi
  done
  return 0
}

scan() {
  local p
  while [ $# -gt 0 ]; do
    case "$1" in
      --min-mb)
        case "${2:-}" in "" | *[!0-9]*) usage ;; esac
        MIN_MB="$2"
        shift 2
        ;;
      --skip)
        [ -n "${2:-}" ] || usage
        SKIP+=("${2%/}")
        shift 2
        ;;
      *) usage ;;
    esac
  done
  full_disk_access || BLOCKED=("${PROTECTED[@]}")
  PRUNE=(-path "$HOME/Library")
  for p in "${PERSONAL[@]}" ${BLOCKED[@]+"${BLOCKED[@]}"} ${SKIP[@]+"${SKIP[@]}"}; do
    PRUNE+=(-o -path "$p")
  done
  scan_disk
  scan_areas
  scan_known
  scan_simulators
  scan_extensions
  scan_projects
  scan_files
  scan_unseen
}

case "${1:-}" in
  access) access ;;
  scan)
    shift
    scan "$@"
    ;;
  check)
    shift
    check "$@"
    ;;
  *) usage ;;
esac
