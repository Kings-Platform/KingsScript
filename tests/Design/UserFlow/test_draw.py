"""Scripts/Design/UserFlow/user_flow.py, drawing: the XML the diagram is rendered to, screens versus
placeholders, text, node sizes and the spacing between columns.

Scenario map:
  images        with images drawn, with --no-screens a placeholder instead; the placeholder has the size of
                the screen it stands for, a title, bullets and a dimmed window frame behind a dialog
  XML           valid with unique ids and connected edges (a sample flow and the bundled example, full and
                per scenario); special characters escaped; text at least 16px
  geometry      every arrow orthogonal; no arrow crosses a node
  diamonds      only two diamond sizes whatever the text or arrows
  spacing       gap_x moves the columns; a question widens its column little
"""
import json
import os
import re
import tempfile
import unittest

from .helpers import EXAMPLE, base_data, make_flow, parse, tiny_png, uf, values_of


class DrawTests(unittest.TestCase):
    def render(self, flow, no_screens=False, path=None):
        scene = uf.build_path_scene(flow, path, no_screens) if path else uf.build_flow_scene(flow, no_screens)
        return uf.render_scene(scene, scene.title)

    def test_placeholder_mode_draws_no_images(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            tiny_png(os.path.join(tmp, "a.png"))
            d = base_data()
            d["nodes"]["s"]["image"] = "a.png"
            flow = make_flow(d, tmp)
            # When
            with_img, _, _ = self.render(flow)
            without, _, _ = self.render(flow, no_screens=True)
            # Then
            self.assertIn("shape=image", with_img)
            self.assertNotIn("shape=image", without)

    def test_placeholder_has_title_bullets_and_window_frame(self):
        # Given
        flow = make_flow(base_data())
        # When
        xml, _, _ = self.render(flow, no_screens=True)
        # Then
        self.assertIn("Form", xml)
        self.assertIn("&amp;#8226; Field", xml.replace("&#8226;", "&amp;#8226;"))
        self.assertIn("fillColor=#9C9EA3", xml)  # dimmed frame behind the dialog

    def test_placeholder_has_the_size_of_the_screen_with_image(self):
        # Given
        with tempfile.TemporaryDirectory() as tmp:
            tiny_png(os.path.join(tmp, "a.png"), 1080, 752)
            d = base_data()
            d["nodes"]["s"]["image"] = "a.png"
            flow = make_flow(d, tmp)
            # When
            sizes = []
            for no in (False, True):
                inst = uf.build_flow_scene(flow, no).by_id["s"]
                sizes.append((inst.w, inst.h))
            # Then
            self.assertEqual(sizes[0], sizes[1])
            self.assertEqual(sizes[0], (520, round(520 * 752 / 1080)))

    def test_xml_is_valid_with_unique_ids_and_connected_edges(self):
        # Given
        with open(EXAMPLE, encoding="utf-8") as fh:
            example = json.load(fh)
        for data in (base_data(), example):
            flow = make_flow(data, os.path.dirname(EXAMPLE))
            for path in [None] + list(flow.paths):
                # When
                xml, w, h = self.render(flow, True, path)
                # Then
                root, ids = parse(xml)
                self.assertEqual(len(ids), len(set(ids)))
                for c in root.iter("mxCell"):
                    for key in ("source", "target"):
                        if c.get(key):
                            self.assertIn(c.get(key), ids)
                self.assertGreater(w, 0)
                self.assertGreater(h, 0)

    def test_special_characters_are_escaped(self):
        # Given
        d = base_data()
        d["title"] = 'A & B <flow> "x"'
        d["nodes"]["s"]["title"] = "Tom & <Jerry>"
        d["nodes"]["s"]["shows"] = ["Línea con acentuação & <b>"]
        d["edges"][2]["label"] = "Enviar & fechar"
        # When
        xml, _, _ = self.render(make_flow(d), True)
        # Then
        values = values_of(xml)
        self.assertTrue(any("Tom &amp; &lt;Jerry&gt;" in (v or "") for v in values))
        self.assertTrue(any("acentuação &amp; &lt;b&gt;" in (v or "") for v in values))
        self.assertIn("Enviar &amp; fechar", values)

    def test_text_is_at_least_16px(self):
        # Given
        flow = make_flow(base_data())
        # When
        xml, _, _ = self.render(flow, True)
        # Then
        sizes = [int(m) for m in re.findall(r"fontSize=(\d+)", xml)]
        self.assertTrue(sizes)
        self.assertGreaterEqual(min(sizes), 16)

    def test_edges_are_orthogonal(self):
        # Given
        scene = uf.build_flow_scene(make_flow(base_data()), True)
        # When
        uf.render_scene(scene, "t")
        # Then
        for e in scene.edges:
            for (xa, ya), (xb, yb) in zip(e["pts"], e["pts"][1:]):
                self.assertTrue(abs(xa - xb) < 0.5 or abs(ya - yb) < 0.5, e["pts"])

    def test_no_edge_crosses_a_node(self):
        # Given
        scene = uf.build_flow_scene(uf.Flow.load(EXAMPLE), True)
        # When
        uf.render_scene(scene, "t")
        # Then
        for e in scene.edges:
            for (xa, ya), (xb, yb) in zip(e["pts"], e["pts"][1:]):
                for i in scene.insts:
                    if i.id in (e["from"], e["to"]):
                        continue
                    x1, y1, x2, y2 = i.rect
                    hit = min(xa, xb) < x2 - 1 and max(xa, xb) > x1 + 1 and min(ya, yb) < y2 - 1 and max(ya, yb) > y1 + 1
                    self.assertFalse(hit, f"{e['from']}->{e['to']} crosses {i.id}")


class DiamondSizeTests(unittest.TestCase):
    def test_only_two_diamond_sizes_whatever_the_text_or_the_arrows(self):
        # Given
        d = base_data()
        d["nodes"]["d"]["label"] = "Long?"
        d["nodes"]["q"] = {"type": "decision", "label": "", "question": "A rather long question to answer?", "at": [3, 2]}
        d["nodes"]["x"] = {"type": "end_ok", "title": "X", "at": [4, 2]}
        d["nodes"]["m2"] = {"type": "merge", "at": [2, 1]}
        d["edges"] += [{"from": "err", "to": "q", "label": "More"}, {"from": "q", "to": "x", "label": "A"},
                       {"from": "q", "to": "m2", "label": "B"}, {"from": "q", "to": "m", "label": "C", "exit": "bottom"},
                       {"from": "m2", "to": "s", "label": "R"}, {"from": "m2", "to": "m", "label": "S"}]
        scene = uf.build_flow_scene(make_flow(d), True)
        # When
        uf.render_scene(scene, "t")
        # Then
        sizes = {(i.type, i.w, i.h) for i in scene.insts if i.type in ("decision", "merge")}
        self.assertEqual(sizes, {("decision", uf.DECISION_SIZE, uf.DECISION_SIZE), ("merge", uf.MERGE_SIZE, uf.MERGE_SIZE)})


class SpacingTests(unittest.TestCase):
    def test_gap_x_tightens_or_loosens_the_columns(self):
        # Given
        d = base_data()
        wide = uf.build_flow_scene(make_flow(d), True)
        wide.layout_fn({}, {})
        d["gap_x"] = 90
        # When
        tight = uf.build_flow_scene(make_flow(d), True)
        tight.layout_fn({}, {})
        # Then
        far = lambda sc: max(i.cx for i in sc.insts)
        self.assertLess(far(tight), far(wide))

    def test_neighbours_on_a_row_stay_gap_x_apart_despite_a_wide_item_in_their_column(self):
        # Given
        d = base_data()
        d["nodes"]["d"]["label"] = ""
        d["nodes"]["err"] = {"type": "end_bad", "title": "A very long error title that makes this card wide", "at": [3, 1]}
        d["edges"] = [{"from": "s", "to": "d"}, {"from": "d", "to": "done", "kind": "ok"},
                      {"from": "d", "to": "err", "kind": "fail"}]
        d["paths"] = {}
        # When
        scene = uf.build_flow_scene(make_flow(d), True)
        scene.layout_fn({}, {})
        # Then
        by = scene.by_id
        gap = lambda a, b: (by[b].cx - by[b].w / 2) - (by[a].cx + by[a].w / 2)
        self.assertGreater(by["err"].w, by["d"].w * 2)
        self.assertAlmostEqual(gap("d", "done"), uf.GAP_X, delta=1)
        self.assertAlmostEqual(gap("s", "d"), uf.GAP_X, delta=1)

    def test_a_question_does_not_widen_the_column_much(self):
        # Given
        d = base_data()
        d["nodes"]["d"].update({"label": "", "question": "Is there a payment pending today?"})
        # When
        scene = uf.build_flow_scene(make_flow(d), True)
        # Then
        self.assertLessEqual(scene.by_id["d"].hover, uf.QUESTION_W / 2 + 10)


if __name__ == "__main__":
    unittest.main()
