"""Scripts/Chrome/History/history-clean.py: pattern file, matching, profile lookup and the cleaning of
Chrome's SQLite databases. Everything runs on throwaway files under a temp folder: the real Chrome
folder is replaced by a fake one, pgrep/osascript/open are mocked, nothing touches the user's browser.

Scenario map:
  load_patterns   comments and blank lines ignored, case lowered, host: split from substrings, missing file exits
  matcher         host: matches the domain and its subdomains, not look-alikes; substrings match URL,
                  title and term case-insensitively; no patterns match nothing
  profile_dir     folder name, display name and e-mail resolve; unknown profile and missing Chrome exit
  clean_history   dry run counts and changes nothing; a real run removes the pages, their visits and
                  related rows, searches and downloads, and keeps the rest
  clean_side      deletes only the rows that hit; dry run keeps them; a missing database or table is 0
  main            --add appends patterns; dry run reports from a copy and leaves the original;
                  open Chrome without --quit exits; --quit closes it and reopens it unless --no-reopen
"""
import contextlib
import importlib.util
import io
import json
import os
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[2] / "Scripts" / "Chrome" / "History" / "history-clean.py"


def load_module():
    spec = importlib.util.spec_from_file_location("history_clean", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def create_history(path, urls=(), visits=(), searches=(), downloads=()):
    """A History database with the tables the script touches: urls (id, url, title), visits (id, url),
    keyword_search_terms (url_id, term), downloads (id, tab_url, referrer, target_path)."""
    db = sqlite3.connect(path)
    db.executescript("""
        create table urls(id integer primary key, url text, title text);
        create table visits(id integer primary key, url integer);
        create table visit_source(id integer primary key, source integer);
        create table keyword_search_terms(url_id integer, term text);
        create table downloads(id integer primary key, tab_url text, referrer text, target_path text);
        create table downloads_url_chains(id integer, url text);
        create table content_annotations(visit_id integer, score real);
        create table meta(key text, value text);
    """)
    db.executemany("insert into urls values (?, ?, ?)", urls)
    for visit_id, url_id in visits:
        db.execute("insert into visits values (?, ?)", (visit_id, url_id))
        db.execute("insert into visit_source values (?, 0)", (visit_id,))
        db.execute("insert into content_annotations values (?, 1.0)", (visit_id,))
    db.executemany("insert into keyword_search_terms values (?, ?)", searches)
    db.executemany("insert into downloads values (?, ?, ?, ?)", downloads)
    for download in downloads:
        db.execute("insert into downloads_url_chains values (?, 'https://x')", (download[0],))
    db.execute("insert into meta values ('version', '1')")
    db.commit()
    db.close()


def count(path, table):
    db = sqlite3.connect(path)
    try:
        return db.execute(f"select count(*) from {table}").fetchone()[0]
    finally:
        db.close()


class TempCase(unittest.TestCase):
    def setUp(self):
        self.module = load_module()
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(lambda: __import__("shutil").rmtree(self.tmp, ignore_errors=True))
        self.module.PATTERNS = str(self.tmp / "patterns.txt")
        self.module.CHROME = str(self.tmp / "Chrome")

    def write_patterns(self, text):
        Path(self.module.PATTERNS).write_text(text, encoding="utf-8")


class TestLoadPatterns(TempCase):
    def test_load_patterns_splits_hosts_from_substrings_and_skips_comments(self):
        # Given
        self.write_patterns("# a comment\n\nHost:Example.com  # trailing\nSecret Topic\n   \n")
        # When
        subs, hosts = self.module.load_patterns()
        # Then
        self.assertEqual(subs, ["secret topic"])
        self.assertEqual(hosts, ["example.com"])

    def test_load_patterns_without_the_file_exits_with_the_path(self):
        # Given no pattern file
        # When / Then
        with self.assertRaises(SystemExit) as raised:
            self.module.load_patterns()
        self.assertIn(self.module.PATTERNS, str(raised.exception))


class TestMatcher(TempCase):
    def test_matcher_host_matches_the_domain_and_its_subdomains_only(self):
        # Given
        hit = self.module.matcher([], ["example.com"])
        # When / Then
        self.assertTrue(hit(url="https://example.com/a"))
        self.assertTrue(hit(url="https://www.example.com/a"))
        self.assertFalse(hit(url="https://notexample.com/a"))
        self.assertFalse(hit(url="https://example.com.evil.org/a"))

    def test_matcher_substring_matches_any_text_ignoring_case(self):
        # Given
        hit = self.module.matcher(["secret"], [])
        # When / Then
        self.assertTrue(hit("a SECRET page", None))
        self.assertTrue(hit(None, "x", "my Secret term"))
        self.assertFalse(hit("harmless", None))

    def test_matcher_without_patterns_matches_nothing(self):
        # Given
        hit = self.module.matcher([], [])
        # When / Then
        self.assertFalse(hit("anything", url="https://example.com"))


class TestProfileDir(TempCase):
    def make_chrome(self):
        Path(self.module.CHROME).mkdir(parents=True)
        info = {"Default": {"name": "Gui"}, "Profile 6": {"name": "Work", "user_name": "me@work.test"}}
        Path(self.module.CHROME, "Local State").write_text(json.dumps({"profile": {"info_cache": info}}))

    def test_profile_dir_accepts_folder_display_name_and_email(self):
        # Given
        self.make_chrome()
        # When / Then
        self.assertEqual(self.module.profile_dir("Profile 6"), "Profile 6")
        self.assertEqual(self.module.profile_dir("Work"), "Profile 6")
        self.assertEqual(self.module.profile_dir("me@work.test"), "Profile 6")

    def test_profile_dir_unknown_profile_exits_listing_the_known_ones(self):
        # Given
        self.make_chrome()
        # When / Then
        with self.assertRaises(SystemExit) as raised:
            self.module.profile_dir("Nope")
        self.assertIn("Profile not found: Nope", str(raised.exception))
        self.assertIn("Profile 6 (Work)", str(raised.exception))

    def test_profile_dir_without_chrome_data_exits(self):
        # Given no Chrome folder
        # When / Then
        with self.assertRaises(SystemExit) as raised:
            self.module.profile_dir("Default")
        self.assertIn("Chrome data not found", str(raised.exception))


class TestCleanHistory(TempCase):
    def setUp(self):
        super().setUp()
        self.db = str(self.tmp / "History")
        create_history(
            self.db,
            urls=[(1, "https://bad.com/a", "Bad"), (2, "https://good.org/b", "Good"), (3, "https://good.org/c", "About secret")],
            visits=[(10, 1), (11, 1), (12, 2), (13, 3)],
            searches=[(3, "secret recipe"), (2, "weather")],
            downloads=[(100, "https://bad.com/file", "", "/tmp/f.zip"), (101, "https://good.org/f", "", "/tmp/g.zip")],
        )
        self.hit = self.module.matcher(["secret"], ["bad.com"])

    def test_clean_history_dry_run_reports_and_changes_nothing(self):
        # Given the fixture
        # When
        result = self.module.clean_history(self.db, self.hit, dry=True)
        # Then
        self.assertEqual(result["urls"], 2)
        self.assertEqual(result["visits"], 3)
        self.assertEqual(result["searches"], 1)
        self.assertEqual(result["downloads"], 1)
        self.assertEqual(dict(result["hosts"]), {"bad.com": 1, "good.org": 1})
        self.assertEqual(count(self.db, "urls"), 3)
        self.assertEqual(count(self.db, "visits"), 4)

    def test_clean_history_removes_hits_with_their_rows_and_keeps_the_rest(self):
        # Given the fixture
        # When
        self.module.clean_history(self.db, self.hit, dry=False)
        # Then pages 1 (host) and 3 (title, and the page of a secret search) are gone with their visits and related rows
        db = sqlite3.connect(self.db)
        self.assertEqual([r[0] for r in db.execute("select id from urls")], [2])
        self.assertEqual([r[0] for r in db.execute("select id from visits")], [12])
        self.assertEqual([r[0] for r in db.execute("select id from visit_source")], [12])
        self.assertEqual([r[0] for r in db.execute("select visit_id from content_annotations")], [12])
        # the secret search term goes, the harmless one stays
        self.assertEqual([r[0] for r in db.execute("select term from keyword_search_terms")], ["weather"])
        # the bad.com download goes with its chain, the other stays
        self.assertEqual([r[0] for r in db.execute("select id from downloads")], [101])
        self.assertEqual([r[0] for r in db.execute("select id from downloads_url_chains")], [101])
        self.assertEqual(db.execute("select count(*) from meta").fetchone()[0], 1)
        db.close()

    def test_clean_history_without_hits_deletes_nothing(self):
        # Given patterns that match nothing
        hit = self.module.matcher(["zzz"], [])
        # When
        result = self.module.clean_history(self.db, hit, dry=False)
        # Then
        self.assertEqual(result["urls"], 0)
        self.assertEqual(count(self.db, "urls"), 3)
        self.assertEqual(count(self.db, "downloads"), 2)


class TestCleanSide(TempCase):
    def make_side(self):
        path = str(self.tmp / "Top Sites")
        db = sqlite3.connect(path)
        db.execute("create table top_sites(url text, title text)")
        db.executemany("insert into top_sites values (?, ?)", [("https://bad.com/", "x"), ("https://ok.org/", "y")])
        db.commit()
        db.close()
        return path

    def test_clean_side_deletes_only_the_rows_that_hit(self):
        # Given
        path = self.make_side()
        hit = self.module.matcher([], ["bad.com"])
        # When
        removed = self.module.clean_side(path, "top_sites", ["url", "title"], hit, dry=False)
        # Then
        self.assertEqual(removed, 1)
        self.assertEqual(count(path, "top_sites"), 1)

    def test_clean_side_dry_run_counts_but_keeps_the_rows(self):
        # Given
        path = self.make_side()
        hit = self.module.matcher([], ["bad.com"])
        # When
        removed = self.module.clean_side(path, "top_sites", ["url", "title"], hit, dry=True)
        # Then
        self.assertEqual(removed, 1)
        self.assertEqual(count(path, "top_sites"), 2)

    def test_clean_side_missing_database_or_table_is_zero(self):
        # Given
        path = self.make_side()
        hit = self.module.matcher([], ["bad.com"])
        # When / Then
        self.assertEqual(self.module.clean_side(str(self.tmp / "nope"), "top_sites", ["url"], hit, dry=False), 0)
        self.assertEqual(self.module.clean_side(path, "other_table", ["url"], hit, dry=False), 0)


class TestMain(TempCase):
    def run_main(self, *argv):
        out = io.StringIO()
        with mock.patch("sys.argv", ["history-clean", *argv]), contextlib.redirect_stdout(out):
            self.module.main()
        return out.getvalue()

    def make_chrome(self):
        profile = Path(self.module.CHROME, "Default")
        profile.mkdir(parents=True)
        Path(self.module.CHROME, "Local State").write_text(json.dumps({"profile": {"info_cache": {"Default": {"name": "Gui"}}}}))
        create_history(str(profile / "History"), urls=[(1, "https://bad.com/", "Bad")], visits=[(10, 1)])
        self.write_patterns("host:bad.com\n")
        return profile

    def test_main_add_appends_patterns_and_exits(self):
        # Given a pattern file in a folder that doesn't exist yet
        self.module.PATTERNS = str(self.tmp / "new" / "patterns.txt")
        # When
        output = self.run_main("--add", "host:a.com", "topic")
        # Then
        self.assertIn("Added 2 pattern(s)", output)
        self.assertEqual(Path(self.module.PATTERNS).read_text(), "host:a.com\ntopic\n")

    def test_main_dry_run_reports_from_a_copy_and_leaves_the_original(self):
        # Given
        profile = self.make_chrome()
        # When
        with mock.patch.object(self.module, "chrome_running", return_value=True):
            output = self.run_main("--dry-run")
        # Then
        self.assertIn("Would remove from Default: 1 pages, 1 visits, 0 searches, 0 downloads", output)
        self.assertIn("Top hosts: bad.com (1)", output)
        self.assertEqual(count(str(profile / "History"), "urls"), 1)

    def test_main_with_chrome_open_and_no_quit_exits_without_changes(self):
        # Given
        profile = self.make_chrome()
        # When / Then
        with mock.patch.object(self.module, "chrome_running", return_value=True), \
                mock.patch.object(self.module, "quit_chrome") as quit_chrome:
            with self.assertRaises(SystemExit) as raised:
                self.run_main()
        self.assertIn("Close it, or run with --quit", str(raised.exception))
        quit_chrome.assert_not_called()
        self.assertEqual(count(str(profile / "History"), "urls"), 1)

    def test_main_quit_cleans_and_reopens_chrome(self):
        # Given
        profile = self.make_chrome()
        # When
        with mock.patch.object(self.module, "chrome_running", return_value=True), \
                mock.patch.object(self.module, "quit_chrome") as quit_chrome, \
                mock.patch.object(self.module.subprocess, "run") as run:
            output = self.run_main("--quit")
        # Then
        quit_chrome.assert_called_once()
        run.assert_called_once_with(["open", "-a", "Google Chrome"])
        self.assertIn("Removed from Default: 1 pages", output)
        self.assertEqual(count(str(profile / "History"), "urls"), 0)

    def test_main_quit_with_no_reopen_leaves_chrome_closed(self):
        # Given
        self.make_chrome()
        # When
        with mock.patch.object(self.module, "chrome_running", return_value=True), \
                mock.patch.object(self.module, "quit_chrome"), \
                mock.patch.object(self.module.subprocess, "run") as run:
            self.run_main("--quit", "--no-reopen")
        # Then
        run.assert_not_called()

    def test_main_with_chrome_closed_cleans_without_asking_it_to_quit(self):
        # Given
        profile = self.make_chrome()
        # When
        with mock.patch.object(self.module, "chrome_running", return_value=False), \
                mock.patch.object(self.module, "quit_chrome") as quit_chrome, \
                mock.patch.object(self.module.subprocess, "run") as run:
            self.run_main()
        # Then
        quit_chrome.assert_not_called()
        run.assert_not_called()
        self.assertEqual(count(str(profile / "History"), "urls"), 0)


if __name__ == "__main__":
    unittest.main()
