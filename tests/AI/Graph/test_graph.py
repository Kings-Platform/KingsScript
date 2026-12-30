"""Scripts/AI/Graph/graph.py: the arguments and paths, the graph model, the staleness header and each
subcommand's output. Graphs are small JSON files built in a temp folder, repositories are real throwaway
git repos, and graphify is a mock: the real tool never runs.

Scenario map:
  arguments      --graph is pulled out before or after the subcommand; without a folder it exits
  graph folder   flag, then KINGS_GRAPH_DIR, then <git root>/graphify-out; outside a repo it exits;
                 graph.json found direct or nested in graphify-out/; SOURCE.json found next to the
                 graph or, for older layouts, next to graphify-out/
  Graph          non-code nodes dropped; `edges` or `links`; only an implements target is a protocol
  resolve/pick   exact label wins, substring fallback, several candidates -> list and exit, none -> exit
  staleness      no SOURCE.json, source path gone, same commit, commits behind with changed files,
                 uncommitted changes, graphify's own stamp as the fallback
  find           matches with their location and id, placeholders counted but omitted
  impact         incoming edges level by level up to the depth, nothing depending -> says so
  deps           stored vs init-only dependencies, built inside the init, parents, methods, users
  info           missing graph, node and edge counts
  update         not a git repo, graphify missing, extract flow (stamps SOURCE.json), extract failure,
                 legacy flow (only into the target's graphify-out), a leaked cache is moved
  main           no args -> usage exit 1, help -> exit 0, unknown command or missing argument -> usage
"""
import contextlib
import importlib.util
import io
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[3] / "Scripts" / "AI" / "Graph" / "graph.py"


def load_module():
    spec = importlib.util.spec_from_file_location("kings_graph", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def node(nid, label, source_file="Sources/App/%s.swift", location="L1", **extra):
    return {"id": nid, "label": label, "source_file": source_file % label if "%s" in (source_file or "") else source_file,
            "source_location": location, **extra}


def edge(source, target, relation, source_file=None, location="L1", **extra):
    return {"source": source, "target": target, "relation": relation, "source_file": source_file,
            "source_location": location, **extra}


# A Swift mini-project: Service (a class with a stored Api, an init-only Clock, and a default Logger
# built in its init) conforming to Runnable; Screen uses Service; ServiceTests touches it.
GRAPH = {
    "nodes": [
        node("service", "Service"), node("api", "Api"), node("clock", "Clock"), node("logger", "Logger"),
        node("runnable", "Runnable"), node("screen", "Screen"),
        node("service_init", ".init()", source_file="Sources/App/Service.swift", location="L5"),
        node("service_run", "run()", source_file="Sources/App/Service.swift", location="L12"),
        node("tests", "ServiceTests", source_file="Tests/ServiceTests.swift"),
        node("placeholder", "ApiPlaceholder", source_file=None),
        node("doc", "Readme", source_file="README.md", file_type="document"),
    ],
    "edges": [
        edge("service", "runnable", "implements", location="L1"),
        edge("service", "api", "references", context="field", location="L2"),
        edge("service", "service_init", "method", location="L5"),
        edge("service", "service_run", "method", location="L12"),
        edge("service_init", "api", "references", context="parameter_type", location="L5"),
        edge("service_init", "clock", "references", context="parameter_type", location="L5"),
        edge("service_init", "logger", "calls", location="L6"),
        edge("screen", "service", "references", source_file="Sources/App/Screen.swift", location="L9"),
        edge("tests", "service", "references", source_file="Tests/ServiceTests.swift", location="L3"),
        edge("api", "clock", "references", source_file="Sources/App/Api.swift", location="L7"),
    ],
}


class TempCase(unittest.TestCase):
    def setUp(self):
        self.module = load_module()
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(lambda: __import__("shutil").rmtree(self.tmp, ignore_errors=True))
        env = mock.patch.dict(os.environ, {"GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@e.test",
                                           "GIT_COMMITTER_NAME": "T", "GIT_COMMITTER_EMAIL": "t@e.test",
                                           "GIT_CONFIG_NOSYSTEM": "1", "HOME": str(self.tmp)})
        env.start()
        self.addCleanup(env.stop)
        os.environ.pop("KINGS_GRAPH_DIR", None)

    def git(self, *args, cwd=None):
        subprocess.run(["git", *args], cwd=cwd or self.repo, check=True, capture_output=True)

    def make_repo(self):
        self.repo = self.tmp / "repo"
        self.repo.mkdir()
        self.git("init", "-q", "-b", "main")
        (self.repo / "A.swift").write_text("one\n")
        self.git("add", ".")
        self.git("commit", "-q", "-m", "first")
        return self.repo

    def head(self):
        return subprocess.run(["git", "rev-parse", "HEAD"], cwd=self.repo, capture_output=True, text=True).stdout.strip()

    def write_graph(self, data=GRAPH, folder=None):
        folder = Path(folder or self.tmp / "graphs")
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "graph.json").write_text(json.dumps(data))
        return folder

    def write_source(self, folder, commit, target):
        (folder / "SOURCE.json").write_text(json.dumps(
            {"commit": commit, "branch": "main", "generated_at": "2026-01-01 10:00:00", "target": str(target)}))

    def load(self, data=GRAPH):
        return self.module.Graph(str(self.write_graph(data) / "graph.json"))

    def capture(self, function, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            function(*args)
        return out.getvalue()


class TestPaths(TempCase):
    def test_split_graph_flag_works_before_and_after_the_subcommand(self):
        # Given / When / Then
        self.assertEqual(self.module.split_graph_flag(["--graph", "d", "info"]), (["info"], "d"))
        self.assertEqual(self.module.split_graph_flag(["deps", "X", "--graph", "d"]), (["deps", "X"], "d"))
        self.assertEqual(self.module.split_graph_flag(["info"]), (["info"], None))

    def test_split_graph_flag_without_a_folder_exits(self):
        # Given / When / Then
        with self.assertRaises(SystemExit) as raised:
            self.module.split_graph_flag(["info", "--graph"])
        self.assertEqual(str(raised.exception), "--graph needs a folder")

    def test_resolve_graph_dir_prefers_the_flag_then_the_environment_then_the_repo(self):
        # Given
        root = self.tmp / "root"
        # When / Then
        self.assertEqual(self.module.resolve_graph_dir("~/x"), str(self.tmp / "x"))
        with mock.patch.dict(os.environ, {"KINGS_GRAPH_DIR": "/env/graph"}):
            self.assertEqual(self.module.resolve_graph_dir(None, str(root)), "/env/graph")
            self.assertEqual(self.module.resolve_graph_dir("/flag", str(root)), "/flag")
        self.assertEqual(self.module.resolve_graph_dir(None, str(root)), str(root / "graphify-out"))

    def test_resolve_graph_dir_outside_a_repo_exits(self):
        # Given a cwd that is not a repository
        os.chdir(self.tmp)
        self.addCleanup(os.chdir, "/")
        # When / Then
        with mock.patch.dict(os.environ, {"GIT_CEILING_DIRECTORIES": str(self.tmp.parent)}):
            with self.assertRaises(SystemExit) as raised:
                self.module.resolve_graph_dir(None)
        self.assertIn("not inside a git repo", str(raised.exception))

    def test_graph_file_accepts_the_direct_and_the_nested_layout(self):
        # Given
        direct, nested = self.tmp / "direct", self.tmp / "nested"
        direct.mkdir()
        (direct / "graph.json").write_text("{}")
        (nested / "graphify-out").mkdir(parents=True)
        (nested / "graphify-out" / "graph.json").write_text("{}")
        # When / Then
        self.assertEqual(self.module.graph_file(str(direct)), str(direct / "graph.json"))
        self.assertEqual(self.module.graph_file(str(nested)), str(nested / "graphify-out" / "graph.json"))
        self.assertEqual(self.module.graph_file(str(self.tmp / "none")), str(self.tmp / "none" / "graph.json"))

    def test_existing_source_file_falls_back_to_the_one_next_to_graphify_out(self):
        # Given an older layout: SOURCE.json beside graphify-out/, none inside it
        out = self.tmp / "proj" / "graphify-out"
        out.mkdir(parents=True)
        (self.tmp / "proj" / "SOURCE.json").write_text("{}")
        graph = str(out / "graph.json")
        # When / Then
        self.assertEqual(self.module.existing_source_file(graph), str(self.tmp / "proj" / "SOURCE.json"))
        (out / "SOURCE.json").write_text("{}")
        self.assertEqual(self.module.existing_source_file(graph), str(out / "SOURCE.json"))


class TestGraphModel(TempCase):
    def test_graph_keeps_code_nodes_and_reads_links_when_there_are_no_edges(self):
        # Given a node-link graph
        data = {"nodes": GRAPH["nodes"], "links": GRAPH["edges"]}
        # When
        g = self.load(data)
        # Then
        self.assertNotIn("doc", g.by_id)
        self.assertEqual(len(g.edges), len(GRAPH["edges"]))
        self.assertEqual(g.extensions, [".swift"])
        self.assertTrue(g.is_swift())

    def test_graph_only_the_target_of_implements_is_a_protocol(self):
        # Given
        g = self.load()
        # When / Then
        self.assertEqual(g.kind("runnable"), "protocol")
        self.assertEqual(g.kind("service"), "class/struct")

    def test_resolve_prefers_the_exact_label_and_falls_back_to_substring(self):
        # Given
        g = self.load()
        # When / Then
        self.assertEqual([n["id"] for n in g.resolve("Api")], ["api"])
        self.assertEqual([n["id"] for n in g.resolve("servi")], ["service", "tests"])

    def test_pick_with_several_candidates_lists_them_and_exits(self):
        # Given "Se" matches Service and ServiceTests
        g = self.load()
        # When / Then
        with self.assertRaises(SystemExit) as raised:
            self.module.pick(g, "Serv")
        self.assertIn("'Serv' is ambiguous — 2 candidates", str(raised.exception))
        self.assertIn("Sources/App/Service.swift:L1", str(raised.exception))

    def test_pick_with_no_match_exits_with_a_hint(self):
        # Given
        g = self.load()
        # When / Then
        with self.assertRaises(SystemExit) as raised:
            self.module.pick(g, "Nope")
        self.assertEqual(str(raised.exception), "nothing found for 'Nope'. Try: kings graph find Nope")

    def test_pick_exact_label_wins_over_longer_names(self):
        # Given Service is also a substring of ServiceTests
        g = self.load()
        # When / Then
        self.assertEqual(self.module.pick(g, "Service")["id"], "service")


class TestStaleness(TempCase):
    def test_staleness_without_a_source_asks_for_an_update(self):
        # Given a graph with no SOURCE.json and no stamp
        g = self.load()
        # When / Then
        self.assertEqual(self.module.staleness_lines(g), ["! graph has no SOURCE.json — origin unknown. Run: kings graph update"])

    def test_staleness_uses_the_graphify_stamp_when_there_is_no_source(self):
        # Given
        g = self.load({**GRAPH, "built_at_commit": "abcdef1234567890"})
        # When
        lines = self.module.staleness_lines(g)
        # Then the commit is shown, and the target (not a git dir) is reported as unknown
        self.assertEqual(len(lines), 1)
        self.assertIn("staleness unknown", lines[0])

    def test_staleness_with_a_missing_source_path(self):
        # Given
        folder = self.write_graph()
        self.write_source(folder, "abc", self.tmp / "gone")
        # When
        lines = self.module.staleness_lines(self.module.Graph(str(folder / "graph.json")))
        # Then
        self.assertEqual(lines, [f"! graph source path no longer exists: {self.tmp / 'gone'} — staleness unknown"])

    def test_staleness_at_the_same_commit(self):
        # Given
        repo = self.make_repo()
        folder = self.write_graph()
        self.write_source(folder, self.head(), repo)
        # When
        lines = self.module.staleness_lines(self.module.Graph(str(folder / "graph.json")))
        # Then
        self.assertIn("graph generated from main @ " + self.head()[:10], lines[0])
        self.assertEqual(lines[1], "working tree is AT THE SAME commit as the graph")
        self.assertEqual(len(lines), 2)

    def test_staleness_behind_reports_commits_changed_files_and_uncommitted_changes(self):
        # Given a graph from the first commit, a later commit touching a .swift file, and a dirty file
        repo = self.make_repo()
        old = self.head()
        (repo / "A.swift").write_text("two\n")
        self.git("commit", "-qam", "second")
        (repo / "A.swift").write_text("three\n")
        folder = self.write_graph()
        self.write_source(folder, old, repo)
        # When
        lines = self.module.staleness_lines(self.module.Graph(str(folder / "graph.json")))
        # Then
        self.assertIn("! working tree is at main @ " + self.head()[:10] + " — 1 commit(s) ahead, 0 behind", lines)
        self.assertIn("! 1 .swift file(s) changed since generation — treat the graph as a HINT, confirm in the code", lines)
        self.assertIn("! 1 .swift file(s) modified and uncommitted — invisible to the graph", lines)


class TestCommands(TempCase):
    def test_find_lists_definitions_and_counts_the_placeholders(self):
        # Given
        g = self.load()
        # When
        output = self.capture(self.module.cmd_find, g, "api")
        # Then
        self.assertIn("## 'api' — 1 node(s) with a definition (1 placeholder(s) omitted)", output)
        self.assertIn("Sources/App/Api.swift:L1", output)
        self.assertIn("id=api", output)
        self.assertNotIn("ApiPlaceholder", output)

    def test_find_marks_protocols(self):
        # Given
        g = self.load()
        # When
        output = self.capture(self.module.cmd_find, g, "Runnable")
        # Then
        self.assertIn("[protocol]", output)

    def test_impact_walks_incoming_edges_up_to_the_depth(self):
        # Given Clock <- Api <- Service <- Screen / ServiceTests
        g = self.load()
        # When
        shallow = self.capture(self.module.cmd_impact, g, "Clock", 1)
        deep = self.capture(self.module.cmd_impact, g, "Clock", 2)
        # Then
        self.assertIn("## Blast radius of Clock (depth 1)", shallow)
        self.assertNotIn("Screen", shallow)
        self.assertIn("d1 references", deep)
        self.assertIn("Api", deep)

    def test_impact_with_nothing_depending_says_so(self):
        # Given Screen has no incoming edge
        g = self.load()
        # When
        output = self.capture(self.module.cmd_impact, g, "Screen")
        # Then
        self.assertIn("nothing depends on this in the graph", output)

    def test_deps_splits_stored_init_only_and_built_dependencies(self):
        # Given
        g = self.load()
        # When
        output = self.capture(self.module.cmd_deps, g, "Service")
        # Then
        self.assertIn("## Service  [class/struct]", output)
        self.assertIn("implements  Runnable", output)
        self.assertRegex(output, r"stored\s+Api\b(?!.*\[not from init\])")
        self.assertRegex(output, r"INIT ONLY\s+Clock\b")
        self.assertIn("### Built inside the init (fallback / default)", output)
        self.assertIn("Logger", output)
        self.assertIn("### Methods (2)", output)
        self.assertIn("Tests/ServiceTests.swift", output)
        self.assertIn("### Who uses Service (2 file(s))", output)

    def test_deps_marks_a_stored_dependency_that_does_not_come_from_the_init(self):
        # Given Api stored but not a parameter of the init
        data = {"nodes": GRAPH["nodes"], "edges": [e for e in GRAPH["edges"]
                                                    if not (e["source"] == "service_init" and e["target"] == "api")]}
        g = self.load(data)
        # When
        output = self.capture(self.module.cmd_deps, g, "Service")
        # Then
        self.assertRegex(output, r"stored\s+Api\b.*\[not from init\]")

    def test_deps_without_project_dependencies_says_so(self):
        # Given Logger has no outgoing edges
        g = self.load()
        # When
        output = self.capture(self.module.cmd_deps, g, "Logger")
        # Then
        self.assertIn("(no dependency on a type defined in the project)", output)
        self.assertIn("nothing found in the graph — probably doesn't exist yet", output)

    def test_deps_warns_when_the_project_is_not_swift(self):
        # Given
        nodes = [dict(n, source_file=(n["source_file"] or "").replace(".swift", ".py") or None) for n in GRAPH["nodes"]]
        g = self.load({"nodes": nodes, "edges": GRAPH["edges"]})
        # When
        output = self.capture(self.module.cmd_deps, g, "Logger")
        # Then
        self.assertIn("deps is tuned for Swift projects", output)

    def test_info_reports_a_missing_graph(self):
        # Given
        # When
        output = self.capture(self.module.cmd_info, str(self.tmp / "none"))
        # Then
        self.assertEqual(output, f"graph missing: {self.tmp / 'none' / 'graph.json'}\n")

    def test_info_reports_counts_and_tokens(self):
        # Given
        folder = self.write_graph({**GRAPH, "input_tokens": 7, "output_tokens": 3})
        # When
        output = self.capture(self.module.cmd_info, str(folder))
        # Then
        self.assertIn(f"{len(GRAPH['nodes'])} nodes · {len(GRAPH['edges'])} edges", output)
        self.assertIn("LLM tokens spent: 7 in / 3 out", output)


class TestUpdate(TempCase):
    # graphify is played by a mock of subprocess.run: `--help` lists (or not) `extract`, and the work
    # command writes graph.json where --out (or the target) says. Anything else (git) runs for real.
    def run_update(self, extract=True, rc=0, writes_graph=True, leaks_cache=False, graph_flag=None, exe="graphify-bin"):
        real_run = subprocess.run
        calls = []

        def fake_run(cmd, **kwargs):
            if cmd[0] != "graphify-bin":
                return real_run(cmd, **kwargs)
            calls.append(cmd)
            if cmd[1] == "--help":
                text = "Commands:\n  extract  x\n  update  y\n" if extract else "Commands:\n  update  y\n"
                return subprocess.CompletedProcess(cmd, 0, stdout=text, stderr="")
            target = Path(cmd[2])
            out = (Path(cmd[cmd.index("--out") + 1]) if cmd[1] == "extract" else target) / "graphify-out"
            if rc == 0 and writes_graph:
                out.mkdir(parents=True, exist_ok=True)
                (out / "graph.json").write_text(json.dumps(GRAPH))
            if leaks_cache and cmd[1] == "extract":
                (target / "graphify-out" / "cache").mkdir(parents=True)
                (target / "graphify-out" / "cache" / "k.json").write_text("{}")
            return subprocess.CompletedProcess(cmd, rc)

        which = (lambda name: exe) if exe else (lambda name: None)
        stdout, stderr = io.StringIO(), io.StringIO()
        with mock.patch.object(self.module.subprocess, "run", side_effect=fake_run), \
                mock.patch.object(self.module.shutil, "which", side_effect=which), \
                contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            try:
                self.module.cmd_update(graph_flag, str(self.repo))
                error = None
            except SystemExit as raised:
                error = str(raised)
        return calls, stdout.getvalue(), stderr.getvalue(), error

    def test_update_outside_a_git_repo_exits(self):
        # Given a folder without .git
        self.repo = self.tmp / "plain"
        self.repo.mkdir()
        # When
        calls, _, _, error = self.run_update()
        # Then
        self.assertIn("doesn't look like a git repo", error)
        self.assertEqual(calls, [])

    def test_update_without_graphify_exits_with_the_install_hint(self):
        # Given
        self.make_repo()
        os.environ["HOME"] = str(self.tmp / "empty-home")
        # When
        calls, _, _, error = self.run_update(exe=None)
        # Then
        self.assertIn("graphify not found on PATH", error)
        self.assertEqual(calls, [])

    def test_update_extracts_into_the_graph_folder_and_stamps_the_source(self):
        # Given
        self.make_repo()
        graph_dir = self.tmp / "out" / "graphify-out"
        # When
        calls, stdout, stderr, error = self.run_update(graph_flag=str(graph_dir))
        # Then
        self.assertIsNone(error)
        self.assertEqual(calls[1], ["graphify-bin", "extract", str(self.repo), "--code-only", "--no-cluster", "--out", str(self.tmp / "out")])
        source = json.loads((graph_dir / "SOURCE.json").read_text())
        self.assertEqual((source["branch"], source["commit"], source["target"]), ("main", self.head(), str(self.repo)))
        self.assertEqual(source["command"], "graphify extract --code-only --no-cluster")
        self.assertIn("SOURCE.json stamped: main @ " + self.head()[:10], stdout)
        self.assertEqual(stdout.count("\n"), 1)

    def test_update_warns_about_uncommitted_changes(self):
        # Given
        repo = self.make_repo()
        (repo / "A.swift").write_text("dirty\n")
        # When
        _, _, stderr, error = self.run_update(graph_flag=str(self.tmp / "g"))
        # Then
        self.assertIsNone(error)
        self.assertIn("! 1 file(s) modified and uncommitted.", stderr)

    def test_update_failure_exits_and_leaves_no_source_file(self):
        # Given
        self.make_repo()
        graph_dir = self.tmp / "g"
        # When
        _, _, _, error = self.run_update(rc=2, graph_flag=str(graph_dir))
        # Then
        self.assertIn("graphify extract failed (rc=2) — SOURCE.json was not updated", error)
        self.assertFalse((graph_dir / "SOURCE.json").exists())

    def test_update_that_produces_no_graph_exits(self):
        # Given graphify "succeeds" without writing a graph
        self.make_repo()
        # When
        _, _, _, error = self.run_update(writes_graph=False, graph_flag=str(self.tmp / "g"))
        # Then
        self.assertIn("graphify finished but no graph.json", error)

    def test_update_moves_a_cache_that_leaked_into_the_target(self):
        # Given graphify leaves graphify-out/cache inside the repo
        repo = self.make_repo()
        graph_dir = self.tmp / "g" / "graphify-out"
        # When
        _, _, stderr, error = self.run_update(leaks_cache=True, graph_flag=str(graph_dir))
        # Then
        self.assertIsNone(error)
        self.assertFalse((repo / "graphify-out").exists())
        self.assertTrue((graph_dir / "cache" / "k.json").exists())
        self.assertIn("leaked into", stderr)

    def test_update_with_an_old_graphify_only_writes_into_the_target(self):
        # Given a graphify without `extract`, and a graph folder elsewhere
        self.make_repo()
        # When
        calls, _, _, error = self.run_update(extract=False, graph_flag=str(self.tmp / "elsewhere"))
        # Then
        self.assertIn("this graphify has no `extract`", error)
        self.assertEqual([c[1] for c in calls], ["--help"])

    def test_update_with_an_old_graphify_updates_the_targets_own_graph(self):
        # Given
        repo = self.make_repo()
        # When
        calls, _, _, error = self.run_update(extract=False)
        # Then
        self.assertIsNone(error)
        self.assertEqual(calls[1], ["graphify-bin", "update", str(repo)])
        source = json.loads((repo / "graphify-out" / "SOURCE.json").read_text())
        self.assertEqual(source["command"], "graphify update")


class TestMain(TempCase):
    def run_main(self, *argv):
        out = io.StringIO()
        code = None
        with mock.patch("sys.argv", ["graph", *argv]), contextlib.redirect_stdout(out):
            try:
                self.module.main()
            except SystemExit as raised:
                code = raised.code
        return code, out.getvalue()

    def test_main_without_arguments_prints_usage_and_exits_1(self):
        # Given / When
        code, output = self.run_main()
        # Then
        self.assertEqual(code, 1)
        self.assertIn("Usage: kings graph <subcommand>", output)

    def test_main_help_prints_usage_and_exits_0(self):
        # Given / When
        code, output = self.run_main("help")
        # Then
        self.assertEqual(code, 0)
        self.assertIn("Usage: kings graph <subcommand>", output)

    def test_main_unknown_command_and_missing_argument_exit_with_usage(self):
        # Given / When / Then
        for argv in (["nope"], ["deps"], ["find"], ["impact"]):
            code, _ = self.run_main(*argv)
            self.assertTrue(str(code).startswith("Usage: kings graph"), argv)

    def test_main_runs_find_against_the_graph_folder_with_the_header(self):
        # Given
        folder = self.write_graph()
        # When
        code, output = self.run_main("find", "Service", "--graph", str(folder))
        # Then
        self.assertIsNone(code)
        self.assertIn("# ! graph has no SOURCE.json", output)
        self.assertIn("## 'Service' — 2 node(s) with a definition", output)

    def test_main_without_a_graph_exits_with_the_update_hint(self):
        # Given
        # When
        code, _ = self.run_main("find", "x", "--graph", str(self.tmp / "none"))
        # Then
        self.assertIn("Run: kings graph update", code)

    def test_main_impact_depth_is_read_from_the_arguments(self):
        # Given
        folder = self.write_graph()
        # When
        _, output = self.run_main("impact", "Clock", "1", "--graph", str(folder))
        # Then
        self.assertIn("(depth 1)", output)


if __name__ == "__main__":
    unittest.main()
