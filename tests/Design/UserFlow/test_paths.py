"""Scripts/Design/UserFlow/user_flow.py, scenarios (`paths`): how a scenario's steps become drawn items and
arrows, and how the error codes of screens and arrows are shown.

Scenario map:
  resolve        a hop goes through merges; direct edge; no edge; the last label and the first special kind
                 name the hop; merges are not drawn in a scenario
  decision codes the codes of a decision show only when the failure exit is taken
  screen codes   in the full flow on the screen; in a scenario only on a screen it reaches; the scenario
                 may choose some; a decision's codes follow the failure; codes beside the screen keep the
                 arrow free
  arrow codes    drawn once beside the arrow; tags keep clear of nodes and arrows; a scenario shows the
                 codes of the arrow it takes (or chosen ones); room is left for the tags
"""
import unittest

from .helpers import base_data, make_flow, uf, values_of


def reached(scene, nid):
    return next(i for i in scene.insts if i.nid == nid)


class ResolveTests(unittest.TestCase):
    def test_path_goes_through_merges(self):
        # Given
        flow = make_flow(base_data())
        # When
        chain = flow.resolve("err", "s")
        # Then
        self.assertEqual([flow.edges[i]["to"] for i in chain], ["m", "s"])
        self.assertEqual(flow.chain_style(chain), ("OK", "normal"))

    def test_direct_edge_and_missing_edge(self):
        # Given
        flow = make_flow(base_data())
        # When
        direct = flow.resolve("s", "d")
        missing = flow.resolve("s", "done")
        # Then
        self.assertEqual(len(direct), 1)
        self.assertIsNone(missing)

    def test_chain_style_takes_last_label_and_first_special_kind(self):
        # Given
        d = base_data()
        d["edges"][4]["kind"] = "restart"
        flow = make_flow(d)
        # When
        style = flow.chain_style(flow.resolve("d", "err"))
        # Then
        self.assertEqual(style, ("No", "restart"))

    def test_the_last_label_of_a_hop_through_merges_names_it(self):
        # Given
        d = base_data()
        d["edges"][5]["label"] = "Retry"    # err -> m
        d["edges"][1]["label"] = "Open"     # m -> s
        flow = make_flow(d)
        # When
        label = flow.chain_style(flow.resolve("err", "s"))[0]
        # Then
        self.assertEqual(label, "Open")

    def test_merges_are_not_drawn_in_paths(self):
        # Given
        flow = make_flow(base_data())
        # When
        scene = uf.build_path_scene(flow, "T-2", True)
        # Then
        self.assertEqual([i.nid for i in scene.insts], ["s", "d", "err", "s"])
        self.assertEqual([(e["label"], e["kind"]) for e in scene.edges],
                         [("Send", "normal"), ("No", "fail"), ("OK", "normal")])

    def test_codes_show_only_when_the_failure_is_taken(self):
        # Given
        d = base_data()
        d["nodes"]["d"]["codes"] = ["E1", "E2"]
        d["paths"]["T-2"]["codes"] = {"d": ["E1"]}
        flow = make_flow(d)
        # When
        ok = uf.build_path_scene(flow, "T-1", True)
        fail = uf.build_path_scene(flow, "T-2", True)
        # Then
        self.assertEqual(reached(ok, "d").codes, [])
        self.assertEqual(reached(fail, "d").codes, ["E1"])

    def test_scenarios_use_the_default_colour_and_codes_follow_the_failure(self):
        # Given
        d = base_data()
        d["nodes"]["d"]["codes"] = ["E1"]
        d["edges"][3] = {"from": "d", "to": "done", "label": "Yes"}
        d["edges"][4] = {"from": "d", "to": "err", "label": "No"}
        flow = make_flow(d)
        # When
        ok = uf.build_path_scene(flow, "T-1", True)
        bad = uf.build_path_scene(flow, "T-2", True)
        # Then
        self.assertEqual([e["kind"] for e in ok.edges], ["normal", "normal", "ok"])
        self.assertEqual(reached(ok, "d").codes, [])
        self.assertEqual([e["kind"] for e in bad.edges], ["normal", "fail", "normal"])
        self.assertEqual(reached(bad, "d").codes, ["E1"])


class ScreenCodeTests(unittest.TestCase):
    def data(self):
        d = base_data()
        d["nodes"]["err"]["codes"] = ["E1", "E2", "E3"]
        return d

    def test_a_screen_or_dialog_carries_its_codes_in_the_full_flow(self):
        # Given
        scene = uf.build_flow_scene(make_flow(self.data()), True)
        # When
        xml, _, _ = uf.render_scene(scene, "t")
        # Then
        err = scene.by_id["err"]
        self.assertEqual(err.codes, ["E1", "E2", "E3"])
        self.assertEqual([b[0] for b in err.blocks], ["codes"])
        for code in ("E1", "E2", "E3"):
            self.assertIn(code, values_of(xml))

    def test_scenarios_show_the_codes_on_the_screen_that_is_reached(self):
        # Given
        flow = make_flow(self.data())
        # When
        reaches = uf.build_path_scene(flow, "T-2", True)
        skips = uf.build_path_scene(flow, "T-1", True)   # never reaches the dialog: no tags
        # Then
        self.assertEqual(reached(reaches, "err").codes, ["E1", "E2", "E3"])
        self.assertTrue(all(not i.codes for i in skips.insts))

    def test_a_path_chooses_which_codes_of_the_screen_it_shows(self):
        # Given
        d = self.data()
        d["paths"]["T-2"]["codes"] = {"err": ["E2"]}
        # When
        scene = uf.build_path_scene(make_flow(d), "T-2", True)
        # Then
        self.assertEqual(reached(scene, "err").codes, ["E2"])

    def test_codes_of_a_decision_still_follow_the_failure_taken(self):
        # Given
        d = self.data()
        d["nodes"]["d"]["codes"] = ["D1"]
        flow = make_flow(d)
        # When
        ok = uf.build_path_scene(flow, "T-1", True)
        fail = uf.build_path_scene(flow, "T-2", True)
        # Then
        self.assertEqual(reached(ok, "d").codes, [])
        self.assertEqual(reached(fail, "d").codes, ["D1"])

    def test_codes_on_the_side_keep_the_arrow_free(self):
        # Given
        d = self.data()
        d["nodes"]["err"]["codes_at"] = "right"
        scene = uf.build_flow_scene(make_flow(d), True)
        # When
        uf.render_scene(scene, "t")
        # Then
        for e in scene.edges:
            if e["to"] == "err":
                self.assertEqual(e["_en"], "top")
                for (xa, ya), (xb, yb) in zip(e["pts"], e["pts"][1:]):
                    for i in scene.insts:
                        if i.nid == "err":
                            for blk in i.blocks:
                                x1, y1, x2, y2 = uf.block_rect(i, blk)
                                self.assertFalse(min(xa, xb) < x2 and max(xa, xb) > x1 and min(ya, yb) < y2 and max(ya, yb) > y1)


class EdgeCodeTests(unittest.TestCase):
    def data(self):
        d = base_data()
        d["edges"][4]["codes"] = ["E1", "E2", "E3", "E4", "E5"]
        return d

    def tags_of(self, scene):
        return [e["codes"] for e in scene.edges]

    def test_the_codes_of_an_arrow_are_drawn_once_beside_it(self):
        # Given
        scene = uf.build_flow_scene(make_flow(self.data()), True)
        # When
        xml, _, _ = uf.render_scene(scene, "t")
        # Then
        values = values_of(xml)
        for code in ("E1", "E2", "E3", "E4", "E5"):
            self.assertEqual(values.count(code), 1)

    def test_the_tags_keep_clear_of_nodes_and_arrows(self):
        # Given
        scene = uf.build_flow_scene(make_flow(self.data()), True)
        uf.render_scene(scene, "t")
        edge = next(e for e in scene.edges if e["codes"])
        bw, bh = uf.tags_size(len(edge["codes"]))
        rects = []
        for i in scene.insts:
            rects.append(i.rect)
            rects.extend(uf.block_rect(i, b) for b in i.blocks)
        # When
        r = uf.place_tags(edge, scene.edges, [], rects)
        # Then
        self.assertEqual((round(r[2] - r[0]), round(r[3] - r[1])), (round(bw), round(bh)))
        self.assertFalse(any(uf._hit(r, q) for q in rects))
        self.assertFalse(any(uf._seg_in_rect(e, r) for e in scene.edges))

    def test_a_scenario_shows_the_codes_of_the_arrow_it_takes_and_may_choose_some(self):
        # Given
        d = self.data()
        d["paths"]["T-2"]["codes"] = {"d": ["E2"]}
        chosen = uf.build_path_scene(make_flow(d), "T-2", True)
        d["paths"]["T-2"].pop("codes")
        # When
        all_codes = uf.build_path_scene(make_flow(d), "T-2", True)
        untaken = uf.build_path_scene(make_flow(d), "T-1", True)
        # Then
        self.assertEqual(self.tags_of(chosen), [[], ["E2"], []])
        self.assertEqual(self.tags_of(all_codes)[1], ["E1", "E2", "E3", "E4", "E5"])
        self.assertTrue(all(not i.codes for i in all_codes.insts))   # the decision itself carries none
        self.assertEqual(self.tags_of(untaken), [[], [], []])

    def test_a_scenario_with_codes_leaves_room_for_the_tags(self):
        # Given
        scene = uf.build_path_scene(make_flow(self.data()), "T-2", True)
        # When
        uf.render_scene(scene, "t")
        # Then
        a, b = scene.insts[1], scene.insts[2]
        self.assertGreaterEqual(b.cx - a.cx - (a.w + b.w) / 2, uf.tags_size(5)[0] + 50)


if __name__ == "__main__":
    unittest.main()
