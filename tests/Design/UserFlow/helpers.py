"""Builders shared by the user-flow tests: the engine, flow data, images and XML parsing."""
import importlib.util
import json
import os
import struct
import tempfile
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3] / "Scripts" / "Design" / "UserFlow"
SCRIPT = ROOT / "user_flow.py"
EXAMPLE = str(ROOT / "examples" / "sign-in" / "flow.json")


def load_module():
    spec = importlib.util.spec_from_file_location("kings_user_flow", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


uf = load_module()


def tiny_png(path, w=108, h=75):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    raw = b"".join(b"\x00" + b"\xff\xff\xff" * w for _ in range(h))
    with open(path, "wb") as fh:
        fh.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                 + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def base_data():
    """A valid flow: start -> screen -> decision -> (end_ok | dialog -> merge -> screen)."""
    return {
        "title": "Test flow",
        "nodes": {
            "start": {"type": "start", "at": [0, 0]},
            "m": {"type": "merge", "at": [1, 0]},
            "s": {"type": "screen", "title": "Form", "shows": ["Field"], "at": [2, 0]},
            "d": {"type": "decision", "label": "OK?", "at": [3, 0]},
            "done": {"type": "end_ok", "title": "Done", "at": [4, 0]},
            "err": {"type": "dialog", "title": "Error", "shows": ["Message"], "at": [3, 1]},
        },
        "edges": [
            {"from": "start", "to": "m"},
            {"from": "m", "to": "s"},
            {"from": "s", "to": "d", "label": "Send"},
            {"from": "d", "to": "done", "kind": "ok"},
            {"from": "d", "to": "err", "kind": "fail", "label": "No"},
            {"from": "err", "to": "m", "label": "OK"},
        ],
        "groups": {},
        "paths": {
            "T-1": {"title": "Happy", "steps": ["start", "s", "d", "done"]},
            "T-2": {"title": "Retry", "steps": ["s", "d", "err", "s"]},
        },
    }


def parallel_data():
    """base_data with two backend calls in one parallel group between the form and the decision."""
    d = base_data()
    d["nodes"]["a1"] = {"type": "backend", "title": "Call A", "text": "GET /a", "at": [2, 0]}
    d["nodes"]["a2"] = {"type": "backend", "title": "Call B", "text": "GET /b", "at": [2, 0]}
    d["nodes"]["s"]["at"] = [1, 0]
    d["nodes"]["m"]["at"] = [0, 1]
    d["nodes"]["start"]["at"] = [0, 0]
    d["nodes"]["d"]["at"] = [3, 0]
    d["nodes"]["done"]["at"] = [4, 0]
    d["nodes"]["err"]["at"] = [3, 1]
    d["groups"]["par"] = {"title": "In parallel", "parallel": True, "nodes": ["a1", "a2"], "note": "Both must answer."}
    d["edges"] = [
        {"from": "start", "to": "m"}, {"from": "m", "to": "s"},
        {"from": "s", "to": "par", "label": "Send"},
        {"from": "par", "to": "d"},
        {"from": "d", "to": "done", "label": "Yes"},
        {"from": "d", "to": "err", "label": "No"},
        {"from": "err", "to": "m", "label": "OK", "exit": "left", "entry": "bottom"}]
    d["paths"] = {"P-1": {"title": "Both calls", "steps": ["start", "s", "par", "d", "done"]},
                  "P-2": {"title": "Failure", "steps": ["s", "par", "d", "err", "s"]}}
    return d


def dense_flow(n=7):
    """n arrows from a column of cards to a column of cards in reverse order: they all cross one corridor."""
    nodes = {"start": {"type": "start", "at": [0, 0]}}
    edges = [{"from": "start", "to": "a0"}]
    for k in range(n):
        nodes[f"a{k}"] = {"type": "step", "title": f"A{k}", "at": [1, k]}
        nodes[f"b{k}"] = {"type": "end_ok", "title": f"B{k}", "at": [3, k]}
        edges.append({"from": f"a{k}", "to": f"b{n - 1 - k}", "exit": "right", "entry": "left"})
        if k:
            edges.append({"from": f"a{k - 1}", "to": f"a{k}", "exit": "bottom", "entry": "top"})
    return {"title": "Dense", "nodes": nodes, "edges": edges, "paths": {}}


def make_flow(data, base=None):
    return uf.Flow(data, base or tempfile.gettempdir())


def errors_of(data, base=None):
    return uf.check_flow(make_flow(data, base))[0]


def write_json(folder, data, name="f.json"):
    path = os.path.join(folder, name)
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(data, fh)
    return path


def parse(xml):
    root = ET.fromstring(xml)
    ids = [c.get("id") for c in root.iter("mxCell")]
    return root, ids


def values_of(xml):
    return [c.get("value") for c in parse(xml)[0].iter("mxCell")]


def segments(edge):
    p = edge["pts"]
    return list(zip(p, p[1:]))


def parallel_runs(scene, min_gap=22):
    """Pairs of arrows whose parallel stretches overlap and sit closer than min_gap (identical lines included),
    leaving out arrows of one colour that end at the same port: they may join right before it."""
    bad = []
    for n, e1 in enumerate(scene.edges):
        for e2 in scene.edges[n + 1:]:
            joined = (e1["to"] == e2["to"] and e1["kind"] == e2["kind"]
                      and e1.get("_entry_key") == e2.get("_entry_key"))
            for (a, b) in segments(e1):
                for (c, d) in segments(e2):
                    for axis in (0, 1):
                        o = 1 - axis  # axis 0: vertical stretches (same x), compare x and overlap in y
                        if abs(a[axis] - b[axis]) < .5 and abs(c[axis] - d[axis]) < .5:
                            overlap = min(max(a[o], b[o]), max(c[o], d[o])) - max(min(a[o], b[o]), min(c[o], d[o]))
                            gap = abs(a[axis] - c[axis])
                            if overlap > 1 and gap < min_gap and not (joined and gap < .5):
                                bad.append((e1["from"], e1["to"], e2["from"], e2["to"], gap))
    return bad
