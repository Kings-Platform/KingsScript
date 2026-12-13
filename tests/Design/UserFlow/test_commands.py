"""Scripts/Design/UserFlow/user_flow.py, the command line (`kings user-flow <command>`) and the PNG export.

Scenario map:
  version        prints the format version alone (an integer, at least 1), exit 0, nothing on stderr
  wrong usage    no command, unknown command, missing flow, missing --out: exit 1, usage on stderr, nothing on
                 stdout, nothing written; a flow that can't be read fails with a message
  draw / paths   a flow with errors is refused and nothing is written; `paths --only` draws just the named
                 scenarios and an unknown one exits 1; without draw.io the .drawio files are written, the
                 PNG is not, and the command exits 1 saying so on stderr
  find draw.io   KINGS_DRAWIO (config.env) first, then the default path, then the PATH
  screens        the markdown table of screens and dialogs
  export         PNG size is read from the file and the export scale is capped; one failed export is retried
                 once, a success is not repeated, two failures give up
  entry point    running the script itself prints the version
"""
import contextlib
import io
import os
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

from .helpers import EXAMPLE, SCRIPT, base_data, tiny_png, uf, write_json


def run_main(argv):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        try:
            code = uf.main(argv)
        except SystemExit as exc:
            code = exc.code
    return code, out.getvalue(), err.getvalue()


class VersionTests(unittest.TestCase):
    def test_version_prints_only_the_format_version(self):
        # Given
        argv = ["version"]
        # When
        code, out, err = run_main(argv)
        # Then
        self.assertEqual(code, 0)
        self.assertEqual(out, f"{uf.FORMAT_VERSION}\n")
        self.assertEqual(err, "")

    def test_the_format_version_is_an_integer_starting_at_one(self):
        # Given
        version = uf.FORMAT_VERSION
        # When
        is_int = isinstance(version, int) and not isinstance(version, bool)
        # Then
        self.assertTrue(is_int)
        self.assertGreaterEqual(version, 1)

    def test_running_the_script_prints_the_version(self):
        # Given
        cmd = [sys.executable, str(SCRIPT), "version"]
        # When
        done = subprocess.run(cmd, capture_output=True, text=True)
        # Then
        self.assertEqual(done.returncode, 0)
        self.assertEqual(done.stdout, f"{uf.FORMAT_VERSION}\n")


class UsageTests(unittest.TestCase):
    def assert_usage_error(self, argv):
        code, out, err = run_main(argv)
        self.assertEqual(code, 1)
        self.assertEqual(out, "")
        self.assertIn("Usage: kings user-flow <command>", err)

    def test_no_command_exits_1_with_usage_on_stderr(self):
        # Given
        argv = []
        # When / Then
        self.assert_usage_error(argv)

    def test_unknown_command_exits_1_with_usage_on_stderr(self):
        # Given
        argv = ["explode"]
        # When / Then
        self.assert_usage_error(argv)

    def test_a_command_without_its_flow_exits_1_with_usage_on_stderr(self):
        # Given
        argvs = (["check"], ["screens"], ["draw"], ["paths"])
        # When / Then
        for argv in argvs:
            self.assert_usage_error(argv)

    def test_draw_without_out_exits_1_with_usage_on_stderr(self):
        # Given
        argv = ["draw", EXAMPLE]
        # When / Then
        self.assert_usage_error(argv)

    def test_the_usage_lists_every_command(self):
        # Given
        _, _, err = run_main([])
        # When
        listed = [c for c in ("draw", "paths", "check", "screens", "version") if f"  {c} " in err]
        # Then
        self.assertEqual(listed, ["draw", "paths", "check", "screens", "version"])

    def test_a_flow_that_cannot_be_read_exits_1_with_a_message(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            missing = os.path.join(tmp, "nope.json")
            # When
            code, out, err = run_main(["check", missing])
            # Then
            self.assertEqual(code, 1)
            self.assertEqual(out, "")
            self.assertIn("error:", err)


class DrawCommandTests(unittest.TestCase):
    def test_draw_without_drawio_writes_the_file_and_says_so(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(uf, "find_drawio", return_value=None):
            # When
            code, out, err = run_main(["draw", EXAMPLE, "--out", tmp, "--no-screens"])
            paths_code, _, _ = run_main(["paths", EXAMPLE, "--out", tmp, "--only", "SIGNIN-2", "--no-screens"])
            # Then
            self.assertEqual(code, 1)
            self.assertTrue(os.path.exists(os.path.join(tmp, "flow.drawio")))
            self.assertFalse(os.path.exists(os.path.join(tmp, "flow.png")))
            self.assertIn("draw.io desktop app not found", err)
            self.assertIn("KINGS_DRAWIO", err)
            self.assertNotIn("draw.io desktop app not found", out)
            self.assertEqual(paths_code, 1)
            self.assertTrue(os.path.exists(os.path.join(tmp, "SIGNIN-2.drawio")))
            self.assertFalse(os.path.exists(os.path.join(tmp, "SIGNIN-1.drawio")))

    def test_draw_with_drawio_exits_0_when_the_png_is_written(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(uf, "export_png", return_value=True):
            # When
            code, out, err = run_main(["draw", EXAMPLE, "--out", tmp, "--no-screens"])
            # Then
            self.assertEqual(code, 0)
            self.assertIn("flow.png", out)
            self.assertEqual(err, "")

    def test_draw_refuses_a_flow_with_errors(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            d = base_data()
            d["edges"].append({"from": "s", "to": "ghost"})
            p = write_json(tmp, d)
            # When
            code, _, _ = run_main(["draw", p, "--out", tmp])
            # Then
            self.assertEqual(code, 1)
            self.assertFalse(os.path.exists(os.path.join(tmp, "flow.drawio")))

    def test_paths_with_an_unknown_scenario_exits_1_and_writes_nothing(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            # When
            code, _, err = run_main(["paths", EXAMPLE, "--out", tmp, "--only", "NOPE"])
            # Then
            self.assertEqual(code, 1)
            self.assertIn("unknown scenario(s): NOPE", err)
            self.assertEqual(os.listdir(tmp), [])


class FindDrawioTests(unittest.TestCase):
    def test_kings_drawio_wins_over_the_default(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            app = os.path.join(tmp, "draw.io")
            open(app, "w").close()
            with mock.patch.dict(os.environ, {"KINGS_DRAWIO": app}):
                # When
                found = uf.find_drawio()
            # Then
            self.assertEqual(found, app)

    def test_a_configured_path_that_does_not_exist_falls_back_to_the_path_lookup(self):
        # Given
        with mock.patch.dict(os.environ, {"KINGS_DRAWIO": "/nowhere/draw.io"}), \
                mock.patch.object(uf, "DRAWIO_DEFAULT", "/nowhere/default"), \
                mock.patch.object(uf.shutil, "which", side_effect=lambda n: "/bin/" + n if n == "drawio" else None):
            # When
            found = uf.find_drawio()
        # Then
        self.assertEqual(found, "/bin/drawio")

    def test_nothing_found_returns_none(self):
        # Given
        with mock.patch.dict(os.environ, {"KINGS_DRAWIO": ""}), \
                mock.patch.object(uf, "DRAWIO_DEFAULT", "/nowhere/default"), \
                mock.patch.object(uf.shutil, "which", return_value=None):
            # When
            found = uf.find_drawio()
        # Then
        self.assertIsNone(found)


class ScreensCommandTests(unittest.TestCase):
    def test_screens_table(self):
        # Given
        argv = ["screens", EXAMPLE]
        # When
        code, text, _ = run_main(argv)
        # Then
        self.assertEqual(code, 0)
        self.assertIn("| Screen | Type | What it shows | Image | Reached from |", text)
        self.assertIn("| Sign in | screen |", text)
        self.assertIn("Wrong password (OK)", text)  # reached through a merge
        self.assertIn("| Account locked | dialog |", text)


class ExportTests(unittest.TestCase):
    def test_png_size_and_scale_limit(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            p = os.path.join(tmp, "a.png")
            tiny_png(p, 40, 30)
            # When
            size = uf.png_size(p)
        w, h = 12000, 5000
        scale = min(2.0, (uf.MAX_PIXELS / (w * h)) ** 0.5)
        # Then
        self.assertEqual(size, (40, 30))
        self.assertLess(w * scale * h * scale, 30_000_000)

    def run_export(self, results):
        calls = []
        with mock.patch.object(uf, "_export_once", side_effect=lambda *a: calls.append(a) or results[len(calls) - 1]), \
                mock.patch.object(uf, "find_drawio", return_value="/bin/true"):
            ok = uf.export_png("a.drawio", "a.png", 100, 100)
        return ok, len(calls)

    def test_one_failure_is_retried_once(self):
        # Given
        results = [False, True]
        # When
        outcome = self.run_export(results)
        # Then
        self.assertEqual(outcome, (True, 2))

    def test_success_is_not_repeated(self):
        # Given
        results = [True]
        # When
        outcome = self.run_export(results)
        # Then
        self.assertEqual(outcome, (True, 1))

    def test_two_failures_give_up(self):
        # Given
        results = [False, False]
        # When
        outcome = self.run_export(results)
        # Then
        self.assertEqual(outcome, (False, 2))


if __name__ == "__main__":
    unittest.main()
