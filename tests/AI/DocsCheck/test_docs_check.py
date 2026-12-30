"""Scripts/AI/DocsCheck/docs-check.py: which files of a project are checked. The project is a temp folder
and the machine-wide files are left out.

Scenario map:
  instructions   a broken link in AGENTS.md or in CLAUDE.md is a problem; a project with neither is fine
"""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[3] / "Scripts" / "AI" / "DocsCheck" / "docs-check.py"


class InstructionFileTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        (self.root / "docs").mkdir()
        (self.root / "docs" / "README.md").write_text("# Docs\n", encoding="utf-8")

    def check(self):
        return subprocess.run([sys.executable, str(SCRIPT), "--root", str(self.root), "--no-global"],
                              capture_output=True, text=True)

    def test_a_broken_link_in_either_file_is_a_problem(self):
        for name in ("AGENTS.md", "CLAUDE.md"):
            with self.subTest(name=name):
                # Given
                file = self.root / name
                file.write_text("[guide](docs/missing.md)\n", encoding="utf-8")

                # When
                result = self.check()
                file.unlink()

                # Then
                self.assertEqual(result.returncode, 1)
                self.assertIn(name, result.stdout)

    def test_a_project_without_instructions_is_fine(self):
        # When
        result = self.check()

        # Then
        self.assertEqual(result.returncode, 0)
        self.assertIn("no problems", result.stdout)


if __name__ == "__main__":
    unittest.main()
