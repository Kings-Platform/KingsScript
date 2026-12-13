"""Scripts/Design/UserFlow/user_flow.py, special elements: notes, parallel groups and return cards.

Scenario map:
  notes           a step's note is drawn once and joined by a dotted line; it never overlaps a neighbour;
                  step notes stay out of scenarios, a scenario's own note hangs from its last step
  parallel group  members share one cell (else an error); an arrow into the group reaches its members;
                  the group is entered and left once, drawn as a box; it can be a scenario step, but only
                  a parallel group can
  return card     may stop the flow, a hidden edge lets scenarios go on; drawn dashed with two lines; a
                  scenario draws it
"""
import unittest

from .helpers import base_data, errors_of, make_flow, parallel_data, parse, uf, values_of


class NoteTests(unittest.TestCase):
    def test_a_note_belongs_to_a_step_and_is_joined_by_a_dotted_line(self):
        # Given
        d = base_data()
        d["nodes"]["s"]["note"] = "Rule: three tries."
        # When
        xml, _, _ = uf.render_scene(uf.build_flow_scene(make_flow(d), True), "t")
        # Then
        root, ids = parse(xml)
        dotted = [c for c in root.iter("mxCell") if "dashPattern=2 4" in (c.get("style") or "")]
        self.assertIn("Rule: three tries.", values_of(xml))
        self.assertEqual(len(dotted), 1)
        self.assertIn(dotted[0].get("source"), ids)
        self.assertIn(dotted[0].get("target"), ids)

    def test_the_note_never_overlaps_a_neighbour(self):
        # Given
        d = base_data()
        d["nodes"]["s"]["note"] = "A long rule that wraps over several lines because it explains something."
        scene = uf.build_flow_scene(make_flow(d), True)
        # When
        uf.render_scene(scene, "t")
        # Then
        boxes = []
        for i in scene.insts:
            x1, y1, x2, y2 = i.rect
            boxes.append((i.id, (x1, y1, x2, y2)))
            boxes.extend((i.id + ":" + b[0], uf.block_rect(i, b)) for b in i.blocks)
        for n, (ia, a) in enumerate(boxes):
            for ib, b in boxes[n + 1:]:
                if ia.split(":")[0] == ib.split(":")[0]:
                    continue
                self.assertFalse(uf._hit(a, b), f"{ia} overlaps {ib}")

    def test_notes_of_steps_stay_out_of_scenarios(self):
        # Given
        d = base_data()
        d["nodes"]["s"]["note"] = "Rule of the step."
        without = uf.build_path_scene(make_flow(d), "T-1", True)
        d["paths"]["T-1"]["note"] = "Rule of the scenario."
        # When
        with_own = uf.build_path_scene(make_flow(d), "T-1", True)
        # Then
        self.assertTrue(all(not i.note for i in without.insts))
        self.assertEqual([i.note for i in with_own.insts], ["", "", "", "Rule of the scenario."])

    def test_a_scenario_note_hangs_from_the_last_step(self):
        # Given
        d = base_data()
        d["paths"]["T-1"]["note"] = "Why this matters."
        # When
        scene = uf.build_path_scene(make_flow(d), "T-1", True)
        # Then
        self.assertEqual(scene.insts[-1].note, "Why this matters.")
        self.assertEqual(len(scene.insts), 4)


class ParallelGroupTests(unittest.TestCase):
    def test_the_members_of_a_parallel_group_share_a_cell_and_the_group_is_a_valid_end_of_an_arrow(self):
        # Given
        flow = make_flow(parallel_data())
        # When
        errs, cov = uf.check_flow(flow)
        # Then
        self.assertEqual(errs, [])
        self.assertEqual(cov["uncovered"], [])

    def test_members_in_different_cells_are_an_error(self):
        # Given
        d = parallel_data()
        d["nodes"]["a2"]["at"] = [2, 1]
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("share one 'at'" in e for e in errors))

    def test_a_member_with_no_arrow_in_is_reached_through_the_group(self):
        # Given
        flow = make_flow(parallel_data())
        # When
        pairs = {(a, b) for a, b, _ in flow.expanded_edges()}
        # Then
        self.assertIn(("s", "a1"), pairs)
        self.assertIn(("s", "a2"), pairs)
        self.assertIn(("a1", "d"), pairs)
        self.assertIn(("a2", "d"), pairs)

    def test_the_group_is_entered_once_and_left_once(self):
        # Given
        scene = uf.build_flow_scene(make_flow(parallel_data()), True)
        # When
        xml, _, _ = uf.render_scene(scene, "t")
        # Then
        into = [e for e in scene.edges if e["to"] == "par"]
        out = [e for e in scene.edges if e["from"] == "par"]
        self.assertEqual((len(into), len(out)), (1, 1))
        a1, a2 = scene.by_id["a1"], scene.by_id["a2"]
        self.assertGreater(a2.cy, a1.cy)                       # stacked in one cell
        self.assertAlmostEqual(a1.cx, a2.cx)
        box = scene.groups[0]["rect"]
        self.assertLess(box[0], a1.rect[0])
        self.assertAlmostEqual(into[0]["pts"][-1][0], box[0], places=0)   # ends on the box, not on a card
        self.assertAlmostEqual(out[0]["pts"][0][0], box[2], places=0)
        parse(xml)

    def test_a_parallel_group_can_be_a_step_of_a_scenario(self):
        # Given
        flow = make_flow(parallel_data())
        # When
        scene = uf.build_path_scene(flow, "P-1", True)
        xml, _, _ = uf.render_scene(scene, "t")
        # Then
        pg = scene.insts[2]
        values = values_of(xml)
        self.assertEqual([i.nid for i in scene.insts], ["start", "s", "par", "d", "done"])
        self.assertEqual(pg.type, "pgroup")
        self.assertEqual(len(pg.children), 2)
        self.assertIn("In parallel", values)
        self.assertTrue(any("Call A" in (v or "") for v in values))

    def test_only_a_parallel_group_can_be_a_step(self):
        # Given
        d = parallel_data()
        d["groups"]["plain"] = {"title": "Plain", "nodes": ["done"]}
        d["paths"]["P-3"] = {"title": "x", "steps": ["s", "plain"]}
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("only a parallel group can be a step" in e for e in errors))


class ReturnCardTests(unittest.TestCase):
    def data(self):
        d = base_data()
        d["nodes"]["back"] = {"type": "return", "title": "Back to the form", "text": "Nothing changes", "at": [4, 1]}
        d["edges"][5] = {"from": "err", "to": "back", "label": "OK"}
        d["edges"].append({"from": "back", "to": "s", "hidden": True})
        d["paths"]["T-2"] = {"title": "Retry", "steps": ["s", "d", "err", "back", "s"]}
        return d

    def test_a_return_card_may_stop_the_flow_and_a_hidden_edge_lets_scenarios_go_on(self):
        # Given
        d = self.data()
        with_hidden = errors_of(d)
        d["edges"].pop()   # without the hidden edge the scenario cannot continue after it
        # When
        without_hidden = errors_of(d)
        # Then
        self.assertEqual(with_hidden, [])
        self.assertTrue(any("no edge between 'back' and 's'" in e for e in without_hidden))

    def test_a_return_card_is_a_dashed_neutral_card_with_two_lines(self):
        # Given
        scene = uf.build_flow_scene(make_flow(self.data()), True)
        # When
        xml, _, _ = uf.render_scene(scene, "t")
        # Then
        cells = [c for c in parse(xml)[0].iter("mxCell") if "Back to the form" in (c.get("value") or "")]
        self.assertEqual(len(cells), 1)
        self.assertIn("dashed=1", cells[0].get("style"))
        self.assertIn("Nothing changes", cells[0].get("value"))

    def test_a_scenario_draws_the_return_card(self):
        # Given
        flow = make_flow(self.data())
        # When
        scene = uf.build_path_scene(flow, "T-2", True)
        # Then
        self.assertEqual([i.nid for i in scene.insts], ["s", "d", "err", "back", "s"])


if __name__ == "__main__":
    unittest.main()
