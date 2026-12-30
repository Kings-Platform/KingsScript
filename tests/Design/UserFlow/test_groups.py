"""Scripts/Design/UserFlow/user_flow.py, compact groups: a group laid out as its own small grid, seen from the
main grid as one block on the row of its anchor member.

Scenario map:
  one group     doesn't take the height of the screens in its rows; the anchor stays on its row and members
                keep their order; doesn't push the rows when nothing is in its way; pushes the row when it
                would touch a node; renders without overlap
  several       members of different groups may share a cell; blocks start on the same left edge and don't
                overlap vertically; `beside` puts a block after another on the same rows and must name
                another compact group; blocks are pushed apart only where members collide; a frameless
                group draws no box and keeps its arrows
"""
import unittest

from .helpers import base_data, errors_of, make_flow, parse, uf


class CompactGroupTests(unittest.TestCase):
    def data(self, compact):
        nodes = {"start": {"type": "start", "at": [0, 0]},
                 "big": {"type": "screen", "title": "Big", "at": [1, 0]},
                 "tall": {"type": "screen", "title": "Tall", "at": [1, 1]},
                 "a": {"type": "step", "title": "A", "at": [3, 1]},
                 "b": {"type": "step", "title": "B", "at": [3, 2]},
                 "c": {"type": "step", "title": "C", "at": [4, 2]},
                 "end": {"type": "end_ok", "title": "End", "at": [5, 2]}}
        edges = [{"from": "start", "to": "big"}, {"from": "big", "to": "tall", "label": "Next", "exit": "bottom", "entry": "top"},
                 {"from": "tall", "to": "a", "label": "Go"}, {"from": "a", "to": "b", "label": "Then"},
                 {"from": "b", "to": "c"}, {"from": "c", "to": "end"}]
        g = {"title": "Box", "nodes": ["a", "b", "c"]}
        if compact:
            g.update({"compact": True, "anchor": "a"})
        return {"title": "t", "nodes": nodes, "edges": edges, "groups": {"box": g}, "paths": {}}

    def laid(self, compact):
        scene = uf.build_flow_scene(make_flow(self.data(compact)), True)
        scene.layout_fn({}, {})
        return scene

    def test_a_compact_group_does_not_take_the_height_of_the_screens_in_its_rows(self):
        # Given
        loose, tight = self.laid(False), self.laid(True)
        # When
        gap = lambda sc: sc.by_id["b"].cy - sc.by_id["a"].cy
        # Then
        self.assertLess(gap(tight), gap(loose))

    def test_the_anchor_stays_on_its_row_and_members_keep_their_order(self):
        # Given
        sc = self.laid(True)
        # When
        by_id = sc.by_id
        # Then
        self.assertAlmostEqual(by_id["a"].cy, by_id["tall"].cy)
        self.assertGreater(by_id["b"].cy, by_id["a"].cy)
        self.assertGreater(by_id["c"].cx, by_id["b"].cx)
        self.assertEqual(by_id["b"].cx, by_id["a"].cx)

    def test_a_compact_group_does_not_push_the_rows_when_nothing_is_in_its_way(self):
        # Given
        def rows(with_group):
            d = self.data(with_group)
            d["nodes"]["dlg"] = {"type": "dialog", "title": "Tall member", "at": [4, 1]}   # taller than the row above it
            d["edges"].append({"from": "a", "to": "dlg", "label": "Dlg", "exit": "top", "entry": "bottom"})
            d["groups"]["box"]["nodes"].append("dlg")
            if not with_group:
                d["groups"] = {}
            sc = uf.build_flow_scene(make_flow(d), True)
            sc.layout_fn({}, {})
            return sc.by_id["tall"].cy - sc.by_id["big"].cy
        # When
        with_group, without = rows(True), rows(False)
        # Then
        self.assertEqual(with_group, without)

    def test_a_compact_group_pushes_the_row_when_it_would_touch_a_node(self):
        # Given
        d = self.data(True)
        d["nodes"]["blocker"] = {"type": "screen", "title": "In the way", "at": [3, 0]}
        d["edges"].append({"from": "big", "to": "blocker", "label": "X"})
        sc = uf.build_flow_scene(make_flow(d), True)
        # When
        sc.layout_fn({}, {})
        # Then
        blocker, a = sc.by_id["blocker"], sc.by_id["a"]
        self.assertGreaterEqual(a.cy - a.ext["up"] - blocker.cy, blocker.h / 2)

    def test_a_compact_group_renders_without_overlap(self):
        # Given
        sc = uf.build_flow_scene(make_flow(self.data(True)), True)
        # When
        xml, _, _ = uf.render_scene(sc, "t")
        # Then
        parse(xml)
        rects = [i.rect for i in sc.insts]
        for n, r in enumerate(rects):
            for q in rects[n + 1:]:
                self.assertFalse(uf._hit(r, q))


class SeveralBlocksTests(unittest.TestCase):
    """Two frameless compact groups: each lane has its own column widths, left-aligned and never overlapping."""

    def data(self):
        nodes = {"s": {"type": "start", "at": [0, 0]}, "m": {"type": "merge", "at": [1, 1]},
                 "a1": {"type": "screen", "title": "A1", "at": [2, 0]}, "a2": {"type": "step", "title": "A2", "at": [3, 0]},
                 "a3": {"type": "end_ok", "title": "A3", "at": [3, 1]},
                 "b1": {"type": "step", "title": "B1", "at": [2, 2]}, "b2": {"type": "screen", "title": "B2", "at": [3, 2]},
                 "b3": {"type": "end_ok", "title": "B3", "at": [3, 3]}}
        edges = [{"from": "s", "to": "m"}, {"from": "m", "to": "a1", "exit": "top", "entry": "left"},
                 {"from": "m", "to": "b1", "exit": "bottom", "entry": "left"}, {"from": "a1", "to": "a2"},
                 {"from": "a2", "to": "a3", "exit": "bottom", "entry": "top"}, {"from": "b1", "to": "b2"},
                 {"from": "b2", "to": "b3", "exit": "bottom", "entry": "top"}]
        groups = {"ga": {"nodes": ["a1", "a2", "a3"], "compact": True, "frame": False, "anchor": "a1"},
                  "gb": {"nodes": ["b1", "b2", "b3"], "compact": True, "frame": False, "anchor": "b1"}}
        return {"title": "t", "nodes": nodes, "edges": edges, "groups": groups, "paths": {}}

    def laid(self, d=None):
        sc = uf.build_flow_scene(make_flow(d or self.data()), True)
        sc.layout_fn({}, {})
        return sc

    def test_members_of_different_groups_may_share_a_cell(self):
        # Given
        d = self.data()
        d["nodes"]["b1"]["at"] = [2, 0]
        d["groups"]["gb"]["anchor"] = "b1"
        d["nodes"]["b2"]["at"] = [3, 0]
        d["nodes"]["b3"]["at"] = [3, 1]
        # When
        errors = errors_of(d)
        # Then
        self.assertEqual(errors, [])

    def test_blocks_start_on_the_same_left_edge(self):
        # Given
        sc = self.laid()
        # When
        left = lambda ids: min(sc.by_id[k].cx - sc.by_id[k].w / 2 for k in ids)
        # Then
        self.assertAlmostEqual(left(("a1", "a2", "a3")), left(("b1", "b2", "b3")))

    def test_blocks_do_not_overlap_vertically(self):
        # Given
        sc = self.laid()
        # When
        a = [sc.by_id[k] for k in ("a1", "a2", "a3")]
        b = [sc.by_id[k] for k in ("b1", "b2", "b3")]
        # Then
        self.assertLess(max(i.cy + i.h / 2 for i in a), min(i.cy - i.h / 2 for i in b))

    def test_a_block_beside_another_starts_after_it_and_may_share_its_rows(self):
        # Given
        d = self.data()
        d["groups"]["gb"]["beside"] = "ga"
        d["nodes"]["b1"]["at"] = [2, 0]
        d["nodes"]["b2"]["at"] = [3, 0]
        d["nodes"]["b3"]["at"] = [3, 1]
        d["edges"][2] = {"from": "m", "to": "b1", "exit": "right", "entry": "left"}
        # When
        sc = self.laid(d)
        # Then
        a_right = max(sc.by_id[k].cx + sc.by_id[k].w / 2 for k in ("a1", "a2", "a3"))
        b_left = min(sc.by_id[k].cx - sc.by_id[k].w / 2 for k in ("b1", "b2", "b3"))
        self.assertGreaterEqual(b_left, a_right + uf.GAP_X - 1)
        self.assertEqual(sc.by_id["b1"].cy, sc.by_id["a1"].cy)

    def test_beside_must_name_another_compact_group(self):
        # Given
        d = self.data()
        d["groups"]["gb"]["beside"] = "nope"
        # When
        errors = errors_of(d)
        # Then
        self.assertTrue(any("beside" in e for e in errors))

    def test_blocks_are_pushed_apart_only_where_their_members_collide(self):
        # Given
        d = self.data()
        for k in ("b1", "b2", "b3"):
            d["nodes"][k]["at"][1] -= 1   # same rows as the first block: anchors one row apart
        d["nodes"]["b1"]["at"] = [2, 1]
        # When
        sc = self.laid(d)
        # Then
        a = [sc.by_id[k] for k in ("a1", "a2", "a3")]
        b = [sc.by_id[k] for k in ("b1", "b2", "b3")]
        for i in a:
            for j in b:
                self.assertFalse(uf._hit((i.cx - i.w / 2, i.cy - i.h / 2, i.cx + i.w / 2, i.cy + i.h / 2),
                                         (j.cx - j.w / 2, j.cy - j.h / 2, j.cx + j.w / 2, j.cy + j.h / 2)))

    def test_a_frameless_group_draws_no_box_and_keeps_the_arrows(self):
        # Given
        sc = uf.build_flow_scene(make_flow(self.data()), True)
        # When
        xml, _, _ = uf.render_scene(sc, "t")
        # Then
        self.assertNotIn(uf.C_GROUP, xml)
        self.assertNotIn(uf.C_GROUP_TAB, xml)
        self.assertEqual(xml.count('edge="1"'), 7)


if __name__ == "__main__":
    unittest.main()
