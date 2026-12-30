"""Scripts/Design/UserFlow/user_flow.py, arrows: their colour, the ports they leave and arrive at, and the
routing of the lines.

Scenario map:
  colour       a plain yes / no after a decision is green / red (case and accents ignored); an explicit kind
               wins, other labels stay grey
  ports        arrows on one side leave from separate points; same colour into one node share a port,
               other colours don't; `exit_at` places the exit on a fraction of the side without moving the
               others; it must be a fraction
  routing      a busy corridor is widened and lanes keep their distance; a corridor where arrows had to
               share a line is widened and routed again; no arrows on top of each other in a real flow
"""
import unittest

from .helpers import EXAMPLE, base_data, dense_flow, errors_of, make_flow, parallel_runs, uf


class ArrowTests(unittest.TestCase):
    def test_yes_no_are_green_and_red_after_a_decision(self):
        # Given
        d = base_data()
        d["edges"][3] = {"from": "d", "to": "done", "label": "Sim"}
        d["edges"][4] = {"from": "d", "to": "err", "label": "Não."}
        # When
        flow = make_flow(d)
        # Then
        self.assertEqual([flow.kind(3), flow.kind(4)], ["ok", "fail"])
        for yes, no in (("Yes", "No"), ("yes", "NO"), ("sim", "nao")):
            d["edges"][3]["label"], d["edges"][4]["label"] = yes, no
            flow = make_flow(d)
            self.assertEqual([flow.kind(3), flow.kind(4)], ["ok", "fail"])

    def test_explicit_kind_wins_and_other_labels_stay_grey(self):
        # Given
        d = base_data()
        d["edges"][3] = {"from": "d", "to": "done", "label": "Yes", "kind": "normal"}
        d["edges"][4] = {"from": "d", "to": "err", "label": "No, cancel"}
        d["edges"][2]["label"] = "No"          # not after a decision: stays grey
        # When
        flow = make_flow(d)
        # Then
        self.assertEqual([flow.kind(2), flow.kind(3), flow.kind(4)], ["normal", "normal", "normal"])
        d["edges"][4]["kind"] = "special"
        self.assertEqual(make_flow(d).kind(4), "special")

    def test_arrows_on_one_side_leave_from_separate_points(self):
        # Given
        d = base_data()
        d["nodes"]["x"] = {"type": "step", "title": "X", "at": [4, 1]}
        d["nodes"]["y"] = {"type": "step", "title": "Y", "at": [4, 2]}
        d["edges"] += [{"from": "d", "to": "x", "exit": "right", "entry": "left"},
                       {"from": "d", "to": "y", "exit": "right", "entry": "left"},
                       {"from": "x", "to": "done"}, {"from": "y", "to": "done"}]
        scene = uf.build_flow_scene(make_flow(d), True)
        # When
        uf.render_scene(scene, "t")
        # Then
        starts = [e["_p0"] for e in scene.edges if e["from"] == "d" and e["_ex"] == "right"]
        self.assertEqual(len(starts), 3)
        self.assertEqual(len(set(starts)), 3)
        ys = sorted(p[1] for p in starts)
        self.assertTrue(all(b - a >= uf.PORT - 0.5 for a, b in zip(ys, ys[1:])))

    def test_same_colour_arrows_into_one_node_share_a_port_and_other_colours_do_not(self):
        # Given
        d = base_data()
        d["nodes"]["x"] = {"type": "step", "title": "X", "at": [0, 2]}
        d["nodes"]["y"] = {"type": "step", "title": "Y", "at": [0, 3]}
        d["edges"] += [{"from": "s", "to": "x"}, {"from": "x", "to": "m", "exit": "right", "entry": "left"},
                       {"from": "d", "to": "y"}, {"from": "y", "to": "m", "exit": "right", "entry": "left", "kind": "fail"}]
        scene = uf.build_flow_scene(make_flow(d), True)
        # When
        uf.render_scene(scene, "t")
        # Then
        left = {e["from"]: e["_p1"] for e in scene.edges if e["to"] == "m" and e["_en"] == "left"}
        self.assertEqual(set(left), {"start", "x", "y"})
        self.assertEqual(left["start"], left["x"])      # both grey: they join right before the merge
        self.assertNotEqual(left["start"], left["y"])   # red: its own point

    def test_a_busy_corridor_is_widened_and_lanes_keep_their_distance(self):
        # Given
        scene = uf.build_flow_scene(make_flow(dense_flow(7)), True)
        # When
        uf.render_scene(scene, "t")
        # Then
        self.assertEqual(scene.forced, [])
        self.assertEqual(parallel_runs(scene), [])

    def test_a_corridor_where_arrows_had_to_share_a_line_is_widened(self):
        # Given
        scene = uf.build_flow_scene(make_flow(base_data()), True)
        calls, widths = [], []
        real_layout, real_route = scene.layout_fn, uf.route_scene

        def layout(gx, gy):
            calls.append((dict(gx), dict(gy)))
            real_layout(gx, gy)
            widths.append(scene.gaps_x[0][1] - scene.gaps_x[0][0])

        def route(sc):
            real_route(sc)
            lo, hi = sc.gaps_x[0]
            sc.forced = [("v", (lo + hi) / 2)] if len(calls) == 1 else []

        scene.layout_fn = layout
        uf.route_scene = route
        # When
        try:
            uf.lay_out_and_route(scene)
        finally:
            uf.route_scene = real_route
        # Then
        self.assertEqual(len(calls), 2)
        self.assertEqual(calls[1][0], {(None, 0): uf.LANE})
        self.assertAlmostEqual(widths[1] - widths[0], uf.LANE)

    def test_real_flows_have_no_arrows_on_top_of_each_other(self):
        # Given
        flow = uf.Flow.load(EXAMPLE)
        scene = uf.build_flow_scene(flow, True)
        # When
        uf.render_scene(scene, "t")
        # Then
        self.assertEqual(parallel_runs(scene), [])
        for pid in flow.paths:
            sc = uf.build_path_scene(flow, pid, True)
            uf.render_scene(sc, "t")
            self.assertEqual(parallel_runs(sc), [], pid)


class PortPositionTests(unittest.TestCase):
    def data(self, exit_at=None):
        d = {"title": "t", "nodes": {"a": {"type": "screen", "title": "A", "at": [1, 1]},
                                     "b": {"type": "step", "title": "B", "at": [0, 0]},
                                     "c": {"type": "step", "title": "C", "at": [0, 1]}},
             "edges": [{"from": "c", "to": "a", "exit": "right", "entry": "left"},
                       {"from": "a", "to": "b", "exit": "left", "entry": "bottom"}],
             "groups": {}, "paths": {}}
        if exit_at is not None:
            d["edges"][1]["exit_at"] = exit_at
        return d

    def ports(self, exit_at=None):
        sc = uf.build_flow_scene(make_flow(self.data(exit_at)), True)
        uf.lay_out_and_route(sc)
        return sc.edges[0]["_p1"], sc.edges[1]["_p0"], sc.by_id["a"].rect

    def test_exit_at_puts_the_exit_on_a_fraction_of_the_side(self):
        # Given
        exit_at = 0.25
        # When
        arrive, leave, (x1, y1, x2, y2) = self.ports(exit_at)
        # Then
        self.assertAlmostEqual(leave[1], y1 + 0.25 * (y2 - y1))
        self.assertLess(leave[1], arrive[1])   # above the arrow that arrives on the same side
        self.assertEqual(leave[0], x1)

    def test_the_other_arrows_do_not_move_when_one_is_placed(self):
        # Given
        exit_at = 0.25
        # When
        arrive, _, (x1, y1, x2, y2) = self.ports(exit_at)
        # Then
        self.assertAlmostEqual(arrive[1], (y1 + y2) / 2)

    def test_exit_at_must_be_a_fraction(self):
        # Given
        out_of_range, in_range = self.data(1.5), self.data(0.5)
        # When
        bad, good = errors_of(out_of_range), errors_of(in_range)
        # Then
        self.assertTrue(any("exit_at" in e for e in bad))
        self.assertFalse(any("exit_at" in e for e in good))


if __name__ == "__main__":
    unittest.main()
