"""Scripts/Design/UserFlow/user_flow.py, `check`: what makes a flow invalid, what is only a warning, and the
coverage report. Flows are small dicts built in memory (helpers.py); only the command tests touch a temp folder.

Scenario map:
  valid flow      no errors; the bundled example has no errors and full scenario coverage
  references      edge to an unknown node, scenario step or group member that doesn't exist
  reachability    a step that nothing leads to, a dead end that isn't an end, ends without exits are fine
  decisions       a decision needs two exits
  scenarios       two consecutive steps need an edge between them
  images          a missing file for a node or a scenario, one image per appearance, an existing file
  node fields     no start, unknown type, two nodes on one cell, bad side, bad kind, codes not a list
  coverage        edges no scenario goes through are listed by readable names; `check` prints them, exit 0/1
  warnings        crowded nodes (arriving/leaving), hidden arrows ignored, a warning keeps exit 0, samples
                  are not crowded; unlabeled diamond/merge exits and who is excused; two screens, same codes;
                  a diamond label too long for the diamond
"""
import contextlib
import io
import json
import os
import tempfile
import unittest

from .helpers import EXAMPLE, base_data, errors_of, make_flow, tiny_png, uf, write_json


class CheckTests(unittest.TestCase):
    def test_valid_flow_has_no_errors(self):
        # Given
        data = base_data()
        # When
        errors = errors_of(data)
        # Then
        self.assertEqual(errors, [])

    def test_example_has_no_errors_and_full_coverage(self):
        # Given
        flow = uf.Flow.load(EXAMPLE)
        # When
        errors, cov = uf.check_flow(flow)
        # Then
        self.assertEqual(errors, [])
        self.assertEqual(cov["uncovered"], [])

    def test_unknown_edge_reference(self):
        # Given
        d = base_data()
        d["edges"].append({"from": "s", "to": "ghost"})
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("unknown node 'ghost'" in e for e in errors))

    def test_unknown_path_step_and_group_member(self):
        # Given
        d = base_data()
        d["paths"]["T-1"]["steps"].append("ghost")
        d["groups"]["g"] = {"title": "G", "nodes": ["ghost2"]}
        # When
        errs = errors_of(d)
        # Then
        self.assertTrue(any("unknown step 'ghost'" in e for e in errs))
        self.assertTrue(any("unknown node 'ghost2'" in e for e in errs))

    def test_unreachable_step(self):
        # Given
        d = base_data()
        d["nodes"]["lost"] = {"type": "screen", "title": "Lost", "at": [5, 0]}
        d["edges"].append({"from": "lost", "to": "done"})
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("'lost' cannot be reached" in e for e in errors))

    def test_dead_end_that_is_not_an_end(self):
        # Given
        d = base_data()
        d["edges"] = [e for e in d["edges"] if e["from"] != "err"]
        d["paths"] = {}
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("'err' has no way out" in e for e in errors))

    def test_end_nodes_may_have_no_exit(self):
        # Given
        d = base_data()
        d["nodes"]["bad"] = {"type": "end_bad", "title": "Stop", "at": [4, 1]}
        d["edges"].append({"from": "err", "to": "bad"})
        # When
        errors = errors_of(d)
        # Then
        self.assertFalse(any("'bad'" in e for e in errors))

    def test_decision_needs_two_exits(self):
        # Given
        d = base_data()
        d["edges"] = [e for e in d["edges"] if not (e["from"] == "d" and e["to"] == "err")]
        d["edges"].append({"from": "err", "to": "done"})
        d["paths"] = {}
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("decision 'd' has 1 exit" in e for e in errors))

    def test_path_with_missing_edge(self):
        # Given
        d = base_data()
        d["paths"]["T-3"] = {"title": "Jump", "steps": ["s", "done"]}
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("path 'T-3': no edge between 's' and 'done'" in e for e in errors))

    def test_missing_image_file(self):
        # Given
        d = base_data()
        d["nodes"]["s"]["image"] = "nope.png"
        d["paths"]["T-1"]["images"] = {"s": "nope2.png"}
        # When
        errs = errors_of(d)
        # Then
        self.assertTrue(any("node 's': image file not found" in e for e in errs))
        self.assertTrue(any("path 'T-1': image file not found" in e for e in errs))

    def test_one_image_per_appearance(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            for name in ("a.png", "b.png"):
                tiny_png(os.path.join(tmp, name))
            d = base_data()
            d["paths"]["T-2"]["images"] = {"s": ["a.png", "b.png"]}
            # When
            errors = errors_of(d, tmp)
            scene = uf.build_path_scene(make_flow(d, tmp), "T-2", False)
            shown = [os.path.basename(i.image) for i in scene.insts if i.image]
            d["paths"]["T-2"]["images"] = {"s": ["a.png"]}
            short = errors_of(d, tmp)
            # Then
            self.assertEqual(errors, [])
            self.assertEqual(shown, ["a.png", "b.png"])
            self.assertTrue(any("1 images for 's', which appears 2" in e for e in short))

    def test_existing_image_is_accepted(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            tiny_png(os.path.join(tmp, "a.png"))
            d = base_data()
            d["nodes"]["s"]["image"] = "a.png"
            # When
            errors = errors_of(d, tmp)
            # Then
            self.assertEqual(errors, [])

    def test_missing_start_bad_type_and_duplicate_position(self):
        # Given
        d = base_data()
        d["nodes"]["start"]["type"] = "screen"
        d["nodes"]["err"]["at"] = [3, 0]
        d["nodes"]["x"] = {"type": "blob", "at": [9, 9]}
        # When
        errs = errors_of(d)
        # Then
        self.assertTrue(any("no start node" in e for e in errs))
        self.assertTrue(any("same 'at'" in e for e in errs))
        self.assertTrue(any("unknown type 'blob'" in e for e in errs))

    def test_bad_side_and_kind(self):
        # Given
        d = base_data()
        d["edges"][0]["exit"] = "middle"
        d["edges"][1]["kind"] = "purple"
        # When
        errs = errors_of(d)
        # Then
        self.assertTrue(any("'exit' must be" in e for e in errs))
        self.assertTrue(any("unknown kind" in e for e in errs))

    def test_codes_must_be_a_list_of_strings(self):
        # Given
        d = base_data()
        d["edges"][4]["codes"] = "E1"
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("'codes' must be a list" in e for e in errors))

    def test_a_note_node_is_refused(self):
        # Given
        d = base_data()
        d["nodes"]["n"] = {"type": "note", "text": "loose", "at": [5, 5]}
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("'note' is no longer a node type" in e for e in errors))


class CoverageTests(unittest.TestCase):
    def test_uncovered_edges_are_listed_by_readable_names(self):
        # Given
        d = base_data()
        del d["paths"]["T-2"]
        flow = make_flow(d)
        # When
        errors, cov = uf.check_flow(flow)
        names = [flow.edge_name(i) for i in cov["uncovered"]]
        # Then
        self.assertEqual(errors, [])
        self.assertEqual(sorted(names), ["Error -> m [OK]", "OK? -> Error [No]"])

    def test_check_command_prints_coverage_and_exit_code(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            d = base_data()
            del d["paths"]["T-2"]
            p = write_json(tmp, d)
            out = io.StringIO()
            # When
            with contextlib.redirect_stdout(out):
                code = uf.main(["check", p])
            d["edges"].append({"from": "s", "to": "ghost"})
            write_json(tmp, d)
            with contextlib.redirect_stdout(io.StringIO()):
                broken = uf.main(["check", p])
            # Then
            self.assertEqual(code, 0)
            self.assertIn("Edges no scenario goes through", out.getvalue())
            self.assertEqual(broken, 1)


class CrowdWarningTests(unittest.TestCase):
    def crowded(self, arriving=3, leaving=4):
        nodes = {"start": {"type": "start", "at": [0, 0]},
                 "hub": {"type": "merge", "title": "Hub", "at": [3, 2]}}
        edges = []
        for k in range(arriving):
            nodes[f"in{k}"] = {"type": "step", "title": f"In {k}", "at": [1, k]}
            edges.append({"from": "start", "to": f"in{k}"} if k == 0 else {"from": f"in{k - 1}", "to": f"in{k}"})
            edges.append({"from": f"in{k}", "to": "hub"})
        for k in range(leaving):
            nodes[f"out{k}"] = {"type": "end_ok", "title": f"Out {k}", "at": [5, k]}
            edges.append({"from": "hub", "to": f"out{k}", "label": f"Go {k}"})
        return {"title": "t", "nodes": nodes, "edges": edges, "paths": {}}

    def warnings(self, data):
        return uf.check_flow(make_flow(data))[1]["warnings"]

    def test_more_than_two_arriving_or_three_leaving_is_a_warning_naming_the_node(self):
        # Given
        data = self.crowded()
        # When
        w = self.warnings(data)
        # Then
        self.assertEqual(len(w), 2)
        self.assertTrue(any("Hub" in x and "3 arrows arriving" in x for x in w))
        self.assertTrue(any("Hub" in x and "4 arrows leaving" in x for x in w))

    def test_two_arriving_and_three_leaving_are_fine(self):
        # Given
        data = self.crowded(2, 3)
        # When
        w = self.warnings(data)
        # Then
        self.assertEqual(w, [])

    def test_hidden_arrows_are_not_counted(self):
        # Given
        d = self.crowded(2, 3)
        d["edges"].append({"from": "hub", "to": "out0", "hidden": True})
        d["edges"].append({"from": "in0", "to": "hub", "hidden": True})
        # When
        w = self.warnings(d)
        # Then
        self.assertEqual(w, [])

    def test_a_warning_does_not_fail_the_check(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            p = write_json(tmp, self.crowded())
            out = io.StringIO()
            # When
            with contextlib.redirect_stdout(out):
                code = uf.main(["check", p])
            # Then
            self.assertEqual(code, 0)
            self.assertIn("WARNINGS (2)", out.getvalue())

    def test_the_sample_flows_are_not_crowded(self):
        # Given
        with open(EXAMPLE, encoding="utf-8") as fh:
            data = json.load(fh)
        # When
        w = self.warnings(data)
        # Then
        self.assertEqual(w, [])


class UnlabeledExitTests(unittest.TestCase):
    def warnings(self, d):
        return [w for w in uf.check_flow(make_flow(d))[1]["warnings"] if "no label" in w]

    def fork(self, kind_a=None, label_a=None, node_label=""):
        d = base_data()
        d["nodes"]["q"] = {"type": "decision", "label": node_label, "title": "Which?", "at": [3, 2]}
        d["nodes"]["x"] = {"type": "step", "title": "X", "at": [4, 2]}
        d["nodes"]["y"] = {"type": "step", "title": "Y", "at": [4, 3]}
        d["edges"] += [{"from": "x", "to": "m"}, {"from": "y", "to": "m"}]
        d["edges"] += [{"from": "err", "to": "q", "label": "More"}]
        a = {"from": "q", "to": "x"}
        if kind_a:
            a["kind"] = kind_a
        if label_a:
            a["label"] = label_a
        d["edges"] += [a, {"from": "q", "to": "y", "label": "Other"}]
        return d

    def test_a_diamond_exit_without_a_label_is_a_warning(self):
        # Given
        d = self.fork()
        # When
        w = self.warnings(d)
        # Then
        self.assertEqual(len(w), 1)
        self.assertIn("Which?", w[0])
        self.assertIn("Which? -> X", w[0])

    def test_labelled_exits_are_fine(self):
        # Given
        d = self.fork(label_a="One")
        # When
        w = self.warnings(d)
        # Then
        self.assertEqual(w, [])

    def test_the_green_and_red_exits_of_an_ok_diamond_need_no_label(self):
        # Given
        d = base_data()   # d is the "OK?" diamond: one green, one red
        d["edges"][4].pop("label")
        # When
        w = self.warnings(d)
        # Then
        self.assertEqual(w, [])

    def test_green_or_red_does_not_excuse_a_diamond_without_the_ok_label(self):
        # Given
        d = self.fork(kind_a="ok")
        # When
        w = self.warnings(d)
        # Then
        self.assertEqual(len(w), 1)

    def test_an_arrow_into_an_end_needs_no_label(self):
        # Given
        d = self.fork(label_a="One")
        d["nodes"]["y"] = {"type": "end_ok", "title": "Y", "at": [4, 3]}
        d["edges"] = [e for e in d["edges"] if e["from"] != "y"]
        for e in d["edges"]:
            if e["from"] == "q" and e["to"] == "y":
                e.pop("label")
        # When
        w = self.warnings(d)
        # Then
        self.assertEqual(w, [])

    def test_a_merge_with_several_exits_must_label_them_and_hidden_ones_do_not_count(self):
        # Given
        d = base_data()
        d["edges"].append({"from": "m", "to": "err"})
        # When
        shown = self.warnings(d)
        d["edges"][-1]["hidden"] = True
        hidden = self.warnings(d)
        # Then
        self.assertEqual(len(shown), 2)   # m -> s and m -> err
        self.assertEqual(hidden, [])


class RepeatedCodesWarningTests(unittest.TestCase):
    def test_two_screens_with_the_same_codes_are_a_warning(self):
        # Given
        d = base_data()
        d["nodes"]["err"]["codes"] = ["E1", "E2"]
        d["nodes"]["other"] = {"type": "dialog", "title": "Other", "codes": ["E2", "E1"], "at": [2, 1]}
        d["edges"].append({"from": "d", "to": "other", "label": "Maybe"})
        d["edges"].append({"from": "other", "to": "m", "label": "OK"})
        # When
        same = uf.check_flow(make_flow(d))[1]["warnings"]
        d["nodes"]["other"]["codes"] = ["E3"]
        different = uf.check_flow(make_flow(d))[1]["warnings"]
        # Then
        self.assertTrue(any("err, other" in x and "same codes" in x for x in same))
        self.assertFalse(any("same codes" in x for x in different))


class DiamondLabelWarningTests(unittest.TestCase):
    def test_a_label_too_long_for_the_diamond_is_a_warning(self):
        # Given
        d = base_data()
        d["nodes"]["d"]["label"] = "Certificate valid?"
        # When
        w = uf.check_flow(make_flow(d))[1]["warnings"]
        # Then
        self.assertTrue(any("does not fit in the diamond" in x for x in w))


if __name__ == "__main__":
    unittest.main()
