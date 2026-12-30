#!/usr/bin/env python3
"""`kings chrome history-clean`: removes the entries about given sites and subjects from Chrome's history.

Patterns come from $KINGS_HISTORY_PATTERNS (default $KINGS_HOME/history-clean.txt), one per line, `#` comments:
  host:example.com   every URL on that domain and its subdomains
  anything else      case-insensitive substring of the URL, the page title or a search term
A term as a bare substring also matches inside other sites' pages, so a name that is common
(e.g. "news") belongs under `host:`.

Chrome keeps its history database locked while it runs, so a real clean needs Chrome closed:
--quit closes it gracefully first and reopens it afterwards. --dry-run only reports, working on a
copy, with Chrome open. Cleans History (visits, searches, downloads, annotations), the address-bar
shortcuts, Top Sites, favicons and the omnibox predictor. Not touched: cookies, logins, the open
tabs' session file, and anything synced to the Google account (My Activity). macOS only.
"""
import argparse, json, os, shutil, subprocess, sys, tempfile, time
import sqlite3
from collections import Counter
from urllib.parse import urlsplit

CHROME = os.path.expanduser("~/Library/Application Support/Google/Chrome")
KINGS_HOME = os.environ.get("KINGS_HOME") or os.path.expanduser("~/.kingsScripts")
PATTERNS = os.environ.get("KINGS_HISTORY_PATTERNS") or f"{KINGS_HOME}/history-clean.txt"


def load_patterns():
    subs, hosts = [], []
    if not os.path.exists(PATTERNS):
        sys.exit(f"No pattern file: {PATTERNS} (create it, or add patterns with --add)")
    for line in open(PATTERNS, encoding="utf-8"):
        line = line.split("#", 1)[0].strip().lower()
        if not line:
            continue
        (hosts if line.startswith("host:") else subs).append(line[5:] if line.startswith("host:") else line)
    return subs, hosts


def profile_dir(name):
    """Accepts a folder name ("Default", "Profile 6") or the profile's display name."""
    if not os.path.exists(f"{CHROME}/Local State"):
        sys.exit(f"Chrome data not found in {CHROME} (macOS only).")
    info = json.load(open(f"{CHROME}/Local State"))["profile"]["info_cache"]
    for folder, meta in info.items():
        if name in (folder, meta.get("name"), meta.get("user_name")):
            return folder
    sys.exit(f"Profile not found: {name}. Known: " + ", ".join(f"{f} ({m.get('name')})" for f, m in info.items()))


def matcher(subs, hosts):
    def hit(*texts, url=None):
        if url:
            host = urlsplit(url).hostname or ""
            if any(host == h or host.endswith("." + h) for h in hosts):
                return True
        blob = " ".join(t for t in texts if t).lower()
        return any(s in blob for s in subs)
    return hit


def chrome_running():
    return subprocess.run(["pgrep", "-x", "Google Chrome"], capture_output=True).returncode == 0


def quit_chrome():
    subprocess.run(["osascript", "-e", 'tell application "Google Chrome" to quit'], capture_output=True)
    for _ in range(40):
        if not chrome_running():
            return
        time.sleep(0.5)
    sys.exit("Chrome did not close; close it and run again.")


def tables(db):
    for (name,) in db.execute("select name from sqlite_master where type='table' and name not like 'sqlite_%'"):
        yield name, [r[1] for r in db.execute(f'pragma table_info("{name}")')]


def clean_history(path, hit, dry):
    db = sqlite3.connect(path)
    db.execute("pragma secure_delete=on")
    urls = {i: (u, t) for i, u, t in db.execute("select id, url, title from urls")}
    drop = {i for i, (u, t) in urls.items() if hit(u, t, url=u)}
    terms = db.execute("select url_id, term from keyword_search_terms").fetchall()
    drop |= {i for i, term in terms if hit(term)}
    hosts = Counter((urlsplit(urls[i][0]).hostname or "?") for i in drop)
    searches = sum(1 for i, term in terms if i in drop or hit(term))
    db.execute("create temp table drop_urls(id integer primary key)")
    db.executemany("insert into drop_urls values (?)", [(i,) for i in drop])
    db.execute("create temp table drop_visits as select id from visits where url in (select id from drop_urls)")
    downloads = []
    for (i, tab, ref, target) in db.execute("select id, tab_url, referrer, target_path from downloads"):
        if hit(tab, ref, target, url=tab):
            downloads.append(i)
    result = {"urls": len(drop), "visits": db.execute("select count(*) from drop_visits").fetchone()[0],
              "searches": searches, "downloads": len(downloads), "hosts": hosts.most_common(12)}
    if dry:
        return result
    for name, cols in tables(db):
        if name in ("urls", "visits", "meta") or name.startswith("temp"):
            continue
        if "url_id" in cols:
            db.execute(f'delete from "{name}" where url_id in (select id from drop_urls)')
        if "visit_id" in cols:
            db.execute(f'delete from "{name}" where visit_id in (select id from drop_visits)')
    db.execute("delete from keyword_search_terms where url_id in (select id from drop_urls)")
    for i, term in terms:
        if hit(term):
            db.execute("delete from keyword_search_terms where term = ?", (term,))
    if downloads:
        marks = ",".join("?" * len(downloads))
        db.execute(f"delete from downloads_url_chains where id in ({marks})", downloads)
        db.execute(f"delete from downloads where id in ({marks})", downloads)
    db.execute("delete from visit_source where id in (select id from drop_visits)")
    db.execute("delete from visits where id in (select id from drop_visits)")
    db.execute("delete from urls where id in (select id from drop_urls)")
    db.commit()
    db.execute("vacuum")
    db.close()
    return result


def clean_side(path, table, columns, hit, dry):
    """Sweeps one of the smaller databases: deletes rows where any listed column hits."""
    if not os.path.exists(path):
        return 0
    db = sqlite3.connect(path)
    db.execute("pragma secure_delete=on")
    try:
        rows = db.execute(f"select rowid, {','.join(columns)} from {table}").fetchall()
    except sqlite3.Error:
        return 0
    ids = [r[0] for r in rows if hit(*[str(c) for c in r[1:]], url=next((str(c) for c in r[1:] if "://" in str(c)), None))]
    if not dry and ids:
        db.executemany(f"delete from {table} where rowid = ?", [(i,) for i in ids])
        db.commit()
        db.execute("vacuum")
    db.close()
    return len(ids)


def main():
    ap = argparse.ArgumentParser(prog="kings chrome history-clean")
    ap.add_argument("--profile", default="Default", help="folder, display name or e-mail (default: Default)")
    ap.add_argument("--dry-run", action="store_true", help="report what would go; changes nothing")
    ap.add_argument("--quit", action="store_true", help="close Chrome first and reopen it after")
    ap.add_argument("--no-reopen", action="store_true", help="with --quit, leave Chrome closed")
    ap.add_argument("--add", nargs="+", metavar="TERM", help="append patterns (prefix host: for a domain) and exit")
    args = ap.parse_args()

    if args.add:
        os.makedirs(os.path.dirname(PATTERNS), exist_ok=True)
        with open(PATTERNS, "a", encoding="utf-8") as f:
            f.write("".join(t + "\n" for t in args.add))
        print(f"Added {len(args.add)} pattern(s) to {PATTERNS}")
        return

    hit = matcher(*load_patterns())
    folder = profile_dir(args.profile)
    base = f"{CHROME}/{folder}"
    reopen = False
    if args.dry_run:
        work = tempfile.mkdtemp()
        for name in ("History", "Shortcuts", "Top Sites", "Favicons", "Network Action Predictor"):
            if os.path.exists(f"{base}/{name}"):
                shutil.copy(f"{base}/{name}", f"{work}/{name}")
        base = work
    elif chrome_running():
        if not args.quit:
            sys.exit("Chrome is open and keeps its history locked. Close it, or run with --quit.")
        quit_chrome()
        reopen = not args.no_reopen

    r = clean_history(f"{base}/History", hit, args.dry_run)
    side = {
        "address-bar shortcuts": clean_side(f"{base}/Shortcuts", "omni_box_shortcuts", ["text", "fill_into_edit", "url", "contents"], hit, args.dry_run),
        "top sites": clean_side(f"{base}/Top Sites", "top_sites", ["url", "title"], hit, args.dry_run),
        "favicon mappings": clean_side(f"{base}/Favicons", "icon_mapping", ["page_url"], hit, args.dry_run),
        "omnibox predictor": clean_side(f"{base}/Network Action Predictor", "network_action_predictor", ["user_text", "url"], hit, args.dry_run),
    }
    verb = "Would remove" if args.dry_run else "Removed"
    print(f"{verb} from {folder}: {r['urls']} pages, {r['visits']} visits, {r['searches']} searches, {r['downloads']} downloads")
    for k, v in side.items():
        print(f"  {k}: {v}")
    print("Top hosts: " + ", ".join(f"{h} ({n})" for h, n in r["hosts"]))
    if reopen:
        subprocess.run(["open", "-a", "Google Chrome"])


if __name__ == "__main__":
    main()
