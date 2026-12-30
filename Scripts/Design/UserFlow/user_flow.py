#!/usr/bin/env python3
# `kings user-flow <command>`: draws a user flow from one JSON file, checks it, and draws each test scenario's path.
# Python 3.10+, standard library only. PNG export needs the draw.io desktop app.
from __future__ import annotations

import argparse
import base64
import heapq
import html
import json
import math
import os
import shutil
import struct
import subprocess
import sys
import time
import unicodedata
from bisect import bisect_left
from xml.sax.saxutils import escape

NODE_TYPES = {"start", "screen", "dialog", "loading", "decision", "merge", "backend", "component",
              "step", "end_ok", "end_bad", "return"}
SCREEN_TYPES = {"screen", "dialog", "loading"}
END_TYPES = {"end_ok", "end_bad"}
LEAF_TYPES = END_TYPES | {"return"}   # nodes the flow may stop at: an end, or a pointer back to a screen drawn elsewhere
EDGE_KINDS = {"normal", "ok", "fail", "special", "restart"}
SIDES = {"left": 2, "bottom": 1, "right": 0, "top": 3}
DIRS = [(1, 0), (0, 1), (-1, 0), (0, -1)]  # right, down, left, up
# The draw.io desktop app; KINGS_DRAWIO in config.env overrides it.
DRAWIO_DEFAULT = "/Applications/draw.io.app/Contents/MacOS/draw.io"
# Format version of the flow files this engine reads; callers check the minimum they need.
FORMAT_VERSION = 1
USAGE = """Usage: kings user-flow <command>

Commands:
  draw    <flow.json> --out DIR [--no-screens]                  full flow  -> flow.drawio + flow.png
  paths   <flow.json> --out DIR [--only ID,...] [--no-screens]  one <ID>.drawio + <ID>.png per scenario
  check   <flow.json>                                           errors (exit 1) and scenario coverage
  screens <flow.json>                                           markdown table of every screen and dialog
  version                                                       the flow format version this engine reads"""
MAX_PIXELS = 25_000_000

# ---- palette
C_BG, C_FRAME, C_TAB = "#FBFBFB", "#E0E0E0", "#CEC2C4"
C_GROUP, C_GROUP_LINE, C_GROUP_TAB = "#F1F1F1", "#DADADA", "#E4DCDE"
C_TEXT = "#222222"
LINE = {"normal": ("#B4B4B4", False), "ok": ("#14AE5C", False), "fail": ("#E5512E", False),
        "special": ("#9747FF", False), "restart": ("#B4B4B4", True)}
CARD = {"backend": ("#BDE3FF", "#8DB8D9"), "component": ("#AFF4E3", "#7FCDB8"),
        "step": ("#E6E6E6", "#BDBDBD"), "end_ok": ("#AFF4C6", "#66B98A"),
        "end_bad": ("#FFC7C1", "#E08A82"), "return": ("#F4F4F4", "#B0B0B0")}

# ---- geometry constants
STUB = 30            # straight piece every arrow keeps when it leaves or reaches a node
LANE = 24            # distance between two parallel lines in the same corridor
PORT = 26            # distance between two arrows on the same side of a node
DECISION_SIZE, MERGE_SIZE = 100, 56   # the only two diamond sizes: a choice (text or question) and a connector
GAP_X, GAP_Y = 100, 90
QUESTION_W = 150     # a question beside a decision wraps at this width, so it never widens the column much
EDGE_TAGS_PER_ROW = 3
GROUP_PAD, GROUP_TAB = 32, 40
BORDER = 22          # arrows keep this far from the border of a group when they run along it
STACK_GAP = 28       # between the cards of a parallel group
NOTE_GAP = 30        # between a step and the note attached to it
TAG_W, TAG_H = 88, 38
FONT = 17

MAX_ARRIVING, MAX_LEAVING = 2, 3   # `check` warns above these (drawn arrows only)
YES_WORDS = {"sim", "yes"}
NO_WORDS = {"nao", "no"}


# ============================================================================ helpers
class FlowError(Exception):
    pass


def as_list(value) -> list:
    return value if isinstance(value, list) else [value]


# Rough text width in px (Helvetica-like).
def tw(text: str, size: int = FONT, bold: bool = False) -> float:
    total = 0.0
    for ch in text:
        if ch in "il.,:;!|'` ":
            total += 0.3
        elif ch in "mwMW":
            total += 0.88
        elif ch.isupper() or ch.isdigit():
            total += 0.64
        else:
            total += 0.54
    return total * size * (1.07 if bold else 1.0)


def wrap(text: str, width: float, size: int = FONT, bold: bool = False) -> list[str]:
    lines: list[str] = []
    for para in str(text).split("\n"):
        cur = ""
        for word in para.split():
            trial = (cur + " " + word).strip()
            if cur and tw(trial, size, bold) > width:
                lines.append(cur)
                cur = word
            else:
                cur = trial
        lines.append(cur)
    return lines


def png_size(path: str) -> tuple[int, int]:
    with open(path, "rb") as fh:
        head = fh.read(24)
    if head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        raise FlowError(f"not a PNG: {path}")
    return struct.unpack(">II", head[16:24])


def attr(value: str) -> str:
    return escape(value, {'"': "&quot;", "\n": "&#10;"})


# HTML-escapes user text for an html=1 label.
def h(text) -> str:
    return html.escape(str(text), quote=False)


def name_of(node: dict, nid: str) -> str:
    return node.get("title") or node.get("question") or node.get("label") or nid


# ============================================================================ flow model
# Lower-case letters only, no accents: 'Não!' -> 'nao'.
def plain_word(label: str) -> str:
    norm = unicodedata.normalize("NFD", str(label).lower())
    return "".join(c for c in norm if c.isalpha())


# Colour of an arrow: the explicit kind, else green for a plain yes and red for a plain no after a decision.
def effective_kind(edge: dict, source_type: str) -> str:
    if edge.get("kind"):
        return edge["kind"]
    if source_type == "decision":
        word = plain_word(edge.get("label") or "")
        if word in YES_WORDS:
            return "ok"
        if word in NO_WORDS:
            return "fail"
    return "normal"


class Flow:
    def __init__(self, data: dict, base_dir: str):
        self.data = data
        self.base = base_dir
        self.title = data.get("title", "Flow")
        self.screen_width = int(data.get("screen_width", 520))
        self.nodes: dict = data.get("nodes", {}) or {}
        self.edges: list = data.get("edges", []) or []
        self.groups: dict = data.get("groups", {}) or {}
        self.paths: dict = data.get("paths", {}) or {}
        self.out_edges: dict[str, list[int]] = {}
        self.in_edges: dict[str, list[int]] = {}
        for i, e in enumerate(self.edges):
            self.out_edges.setdefault(e.get("from"), []).append(i)
            self.in_edges.setdefault(e.get("to"), []).append(i)

    @staticmethod
    def load(path: str) -> "Flow":
        try:
            with open(path, encoding="utf-8") as fh:
                data = json.load(fh)
        except (OSError, json.JSONDecodeError) as exc:
            raise FlowError(f"cannot read {path}: {exc}")
        if not isinstance(data, dict):
            raise FlowError("the flow file must be a JSON object")
        return Flow(data, os.path.dirname(os.path.abspath(path)))

    def ntype(self, nid: str) -> str:
        return self.nodes.get(nid, {}).get("type", "")

    def title_of(self, nid: str) -> str:
        if nid in self.nodes:
            return name_of(self.nodes[nid], nid)
        if nid in self.groups:
            return self.groups[nid].get("title") or nid
        return str(nid)

    def kind(self, ei: int) -> str:
        e = self.edges[ei]
        return effective_kind(e, self.ntype(e.get("from")))

    def image_path(self, rel: str | None) -> str | None:
        if not rel:
            return None
        return rel if os.path.isabs(rel) else os.path.join(self.base, rel)

    # Height / width of a screen: from the first image found, else a 1080x752 default.
    def ratio(self) -> float:
        cands = [n.get("image") for n in self.nodes.values()]
        for p in self.paths.values():
            cands += [rel for value in (p.get("images") or {}).values() for rel in as_list(value)]
        for rel in cands:
            path = self.image_path(rel)
            if path and os.path.exists(path):
                try:
                    w, hh = png_size(path)
                    return hh / w
                except FlowError:
                    pass
        return 752 / 1080

    # Edge indices that lead from a to b, going through merge nodes only.
    def resolve(self, a: str, b: str) -> list[int] | None:
        seen: set[str] = set()

        def walk(cur: str) -> list[int] | None:
            for ei in self.out_edges.get(cur, []):
                e = self.edges[ei]
                if e.get("to") == b:
                    return [ei]
            for ei in self.out_edges.get(cur, []):
                nxt = self.edges[ei].get("to")
                if self.ntype(nxt) == "merge" and nxt not in seen:
                    seen.add(nxt)
                    rest = walk(nxt)
                    if rest is not None:
                        return [ei] + rest
            return None

        return walk(a)

    # Label and colour of a hop through merges: the last label is the most specific one.
    def chain_style(self, chain: list[int]) -> tuple[str, str]:
        label = next((self.edges[i].get("label") for i in reversed(chain) if self.edges[i].get("label")), "")
        kind = next((self.kind(i) for i in chain if self.kind(i) != "normal"), "normal")
        return label, kind

    def chain_codes(self, chain: list[int]) -> list[str]:
        out: list[str] = []
        for i in chain:
            out += [c for c in (self.edges[i].get("codes") or []) if c not in out]
        return out

    def edge_name(self, ei: int) -> str:
        e = self.edges[ei]
        lab = f" [{e['label']}]" if e.get("label") else ""
        return f"{self.title_of(e.get('from'))} -> {self.title_of(e.get('to'))}{lab}"

    # Edges between nodes only: an arrow into a group goes to the members with nothing coming from inside it, one out of a group leaves from the members with no way on inside it.
    def expanded_edges(self) -> list[tuple[str, str, int]]:
        members = {gid: list(g.get("nodes", [])) for gid, g in self.groups.items()}

        def ends(x: str, role: str) -> list[str]:
            if x in self.nodes:
                return [x]
            if x not in members:
                return []
            ms = members[x]
            res = []
            for m in ms:
                idx = self.out_edges.get(m, []) if role == "from" else self.in_edges.get(m, [])
                others = [self.edges[i].get("to" if role == "from" else "from") for i in idx]
                if not any(o in ms for o in others):
                    res.append(m)
            return res or ms

        out = []
        for i, e in enumerate(self.edges):
            for a in ends(e.get("from"), "from"):
                for b in ends(e.get("to"), "to"):
                    out.append((a, b, i))
        return out


# ============================================================================ check
def check_flow(flow: Flow) -> tuple[list[str], dict]:
    errors: list[str] = []
    nodes = flow.nodes
    if not nodes:
        errors.append("the flow has no nodes")
    parallel_cells = {m for g in flow.groups.values() if g.get("parallel") for m in g.get("nodes", [])}
    own_grid = {m: gid for gid, g in flow.groups.items() if g.get("compact") for m in g.get("nodes", [])}
    seen_at: dict = {}
    for nid, n in nodes.items():
        t = n.get("type")
        if t == "note":
            errors.append(f"node '{nid}': 'note' is no longer a node type; put the text in the 'note' field of the step it explains")
        elif t not in NODE_TYPES:
            errors.append(f"node '{nid}': unknown type '{t}'")
        at = n.get("at")
        if not (isinstance(at, list) and len(at) == 2 and all(isinstance(v, int) for v in at)):
            errors.append(f"node '{nid}': 'at' must be [column, row] with integers")
        elif (tuple(at), own_grid.get(nid)) in seen_at and not (
                nid in parallel_cells and seen_at[(tuple(at), own_grid.get(nid))] in parallel_cells):
            errors.append(f"node '{nid}': same 'at' as '{seen_at[(tuple(at), own_grid.get(nid))]}'")
        else:
            seen_at.setdefault((tuple(at), own_grid.get(nid)), nid)
        rel = n.get("image")
        if rel and not os.path.exists(flow.image_path(rel)):
            errors.append(f"node '{nid}': image file not found: {rel}")
    for gid, g in flow.groups.items():
        if gid in nodes:
            errors.append(f"group '{gid}': same id as a node")
        for m in g.get("nodes", []):
            if m not in nodes:
                errors.append(f"group '{gid}': unknown node '{m}'")
        if g.get("parallel"):
            ats = {tuple(nodes[m].get("at", ())) for m in g.get("nodes", []) if m in nodes}
            if len(ats) > 1:
                errors.append(f"group '{gid}': the nodes of a parallel group must share one 'at'")
    for gid, g in flow.groups.items():
        if g.get("beside") is not None and not (g["beside"] in flow.groups and flow.groups[g["beside"]].get("compact")
                                               and g["beside"] != gid):
            errors.append(f"group '{gid}': 'beside' must name another compact group")
    ends_ok = set(nodes) | set(flow.groups)
    for i, e in enumerate(flow.edges):
        label = f"edge {i + 1} ({e.get('from')} -> {e.get('to')})"
        for key in ("from", "to"):
            if e.get(key) not in ends_ok:
                errors.append(f"{label}: unknown node '{e.get(key)}' in '{key}'")
        if e.get("kind") is not None and e.get("kind") not in EDGE_KINDS:
            errors.append(f"{label}: unknown kind '{e.get('kind')}'")
        for key in ("exit", "entry"):
            if key in e and e[key] not in SIDES:
                errors.append(f"{label}: '{key}' must be left, right, top or bottom")
        for key in ("exit_at", "entry_at"):
            if key in e and not (isinstance(e[key], (int, float)) and not isinstance(e[key], bool) and 0 <= e[key] <= 1):
                errors.append(f"{label}: '{key}' must be a number from 0 to 1 (a fraction of the side)")
        for p in e.get("via", []) or []:
            if not (isinstance(p, list) and len(p) == 2):
                errors.append(f"{label}: 'via' points must be [column, row]")
        if "codes" in e and not (isinstance(e["codes"], list) and all(isinstance(c, str) for c in e["codes"])):
            errors.append(f"{label}: 'codes' must be a list of strings")
    valid = [i for i, e in enumerate(flow.edges) if e.get("from") in ends_ok and e.get("to") in ends_ok]
    xedges = [x for x in flow.expanded_edges() if x[2] in valid]
    succ: dict[str, list[str]] = {}
    for a, b, _ in xedges:
        succ.setdefault(a, []).append(b)
    starts = [nid for nid, n in nodes.items() if n.get("type") == "start"]
    if not starts:
        errors.append("the flow has no start node")
    reach = set(starts)
    queue = list(starts)
    while queue:
        cur = queue.pop()
        for nxt in succ.get(cur, []):
            if nxt not in reach:
                reach.add(nxt)
                queue.append(nxt)
    for nid, n in nodes.items():
        t = n.get("type")
        if starts and nid not in reach:
            errors.append(f"step '{nid}' cannot be reached from a start")
        if not succ.get(nid) and t not in LEAF_TYPES:
            errors.append(f"step '{nid}' has no way out and is not an end")
        if t == "decision":
            exits = [ei for ei in flow.out_edges.get(nid, []) if ei in valid]
            if len(exits) < 2:
                errors.append(f"decision '{nid}' has {len(exits)} exit(s); needs at least 2")
    used: set[int] = set()
    for pid, p in flow.paths.items():
        steps = p.get("steps", [])
        bad = False
        for s in steps:
            if s in flow.groups:
                if not flow.groups[s].get("parallel"):
                    errors.append(f"path '{pid}': step '{s}' is a group; only a parallel group can be a step")
                    bad = True
            elif s not in nodes:
                errors.append(f"path '{pid}': unknown step '{s}'")
                bad = True
        for nid, value in (p.get("images") or {}).items():
            if nid not in nodes:
                errors.append(f"path '{pid}': image for unknown node '{nid}'")
                continue
            if isinstance(value, list) and len(value) != steps.count(nid):
                errors.append(f"path '{pid}': {len(value)} images for '{nid}', which appears {steps.count(nid)} time(s)")
            for rel in as_list(value):
                if rel and not os.path.exists(flow.image_path(rel)):
                    errors.append(f"path '{pid}': image file not found: {rel}")
        if bad:
            continue
        real = [s for s in steps if flow.ntype(s) != "merge"]
        if len(real) < 2:
            errors.append(f"path '{pid}': needs at least two steps that are not merges")
        for a, b in zip(real, real[1:]):
            chain = flow.resolve(a, b)
            if chain is None:
                errors.append(f"path '{pid}': no edge between '{a}' and '{b}'")
            else:
                used.update(chain)
    uncovered = [i for i in valid if i not in used]
    warnings: list[str] = []
    arriving: dict[str, int] = {}
    leaving: dict[str, int] = {}
    for i in valid:
        e = flow.edges[i]
        if e.get("hidden"):
            continue
        arriving[e["to"]] = arriving.get(e["to"], 0) + 1
        leaving[e["from"]] = leaving.get(e["from"], 0) + 1
    for nid, n in arriving.items():
        if n > MAX_ARRIVING:
            warnings.append(f"'{flow.title_of(nid)}' ({nid}) has {n} arrows arriving; gather them first in small merge "
                            f"diamonds (at most {MAX_ARRIVING} per node)")
    for nid, n in leaving.items():
        if n > MAX_LEAVING:
            warnings.append(f"'{flow.title_of(nid)}' ({nid}) has {n} arrows leaving; send each area's exits through a "
                            f"small merge diamond (at most {MAX_LEAVING} per node)")
    for nid, n in nodes.items():
        if n.get("type") == "decision" and n.get("label") and tw(n["label"], 18, True) > DECISION_SIZE * 0.62:
            warnings.append(f"decision '{nid}': the label '{n['label']}' does not fit in the diamond; keep it to a few "
                            f"characters (`OK?`) and put the question in 'question'")
    warnings += unlabeled_exit_warnings(flow, valid)
    warnings += repeated_codes_warnings(flow)
    return errors, {"used": used, "uncovered": uncovered, "total": len(valid), "warnings": warnings}


# A diamond with several exits names each one; the green and red exits of an `OK?` diamond are the exception, their colour is the label.
def unlabeled_exit_warnings(flow: Flow, valid: list[int]) -> list[str]:
    out = []
    for nid, n in flow.nodes.items():
        if n.get("type") not in ("decision", "merge"):
            continue
        exits = [i for i in flow.out_edges.get(nid, []) if i in valid and not flow.edges[i].get("hidden")]
        if len(exits) < 2:
            continue
        bare = [i for i in exits if not flow.edges[i].get("label")
                and flow.ntype(flow.edges[i].get("to")) not in END_TYPES
                and not (n.get("label") and flow.kind(i) in ("ok", "fail"))]
        for i in bare:
            out.append(f"'{flow.title_of(nid)}' ({nid}) has several exits and this one has no label: "
                       f"{flow.edge_name(i)}")
    return out


# Two screens with the same list of codes: the codes belong on the arrow that produces them.
def repeated_codes_warnings(flow: Flow) -> list[str]:
    seen: dict[tuple, list[str]] = {}
    for nid, n in flow.nodes.items():
        codes = tuple(sorted(n.get("codes") or []))
        if codes and n.get("type") in SCREEN_TYPES:
            seen.setdefault(codes, []).append(nid)
    return [f"{', '.join(ids)} carry the same codes ({', '.join(c)}); show them once with 'codes' on the arrow "
            f"that leads to those screens" for c, ids in seen.items() if len(ids) > 1]


def cmd_check(flow: Flow) -> int:
    errors, cov = check_flow(flow)
    if errors:
        print(f"ERRORS ({len(errors)})")
        for e in errors:
            print(f"  - {e}")
    else:
        print("No errors.")
    if cov["warnings"]:
        print(f"\nWARNINGS ({len(cov['warnings'])}), not errors")
        for w in cov["warnings"]:
            print(f"  - {w}")
    print(f"\nCoverage: {cov['total'] - len(cov['uncovered'])} of {cov['total']} edges are walked by a scenario "
          f"({len(flow.paths)} scenarios).")
    if cov["uncovered"]:
        print("Edges no scenario goes through:")
        for ei in cov["uncovered"]:
            print(f"  - {flow.edge_name(ei)}")
    return 1 if errors else 0


# ============================================================================ screens table
def cmd_screens(flow: Flow) -> int:
    def cell(s: str) -> str:
        return s.replace("|", "\\|").replace("\n", " ")

    print(f"# Screens of {flow.title}\n")
    print("| Screen | Type | What it shows | Image | Reached from |")
    print("|---|---|---|---|---|")
    for nid, n in flow.nodes.items():
        if n.get("type") not in SCREEN_TYPES:
            continue
        ways: dict[str, list[str]] = {}

        def back(cur: str, seen: set, label: str):
            for ei in flow.in_edges.get(cur, []):
                e = flow.edges[ei]
                if e.get("hidden"):
                    continue
                src = e.get("from")
                lab = label or e.get("label") or ""
                if flow.ntype(src) == "merge":
                    if src not in seen:
                        back(src, seen | {src}, lab)
                else:
                    t = flow.title_of(src)
                    if t not in ways.setdefault(lab, []):
                        ways[lab].append(t)

        back(nid, {nid}, "")
        # An action open from many places is described by the action alone.
        sources = [lab if lab and len(names) > 2 else ", ".join(f"{t} ({lab})" if lab else t for t in names)
                   for lab, names in ways.items()]
        shows = "; ".join(n.get("shows", [])) or n.get("text", "")
        img = "yes" if n.get("image") else "no"
        print(f"| {cell(name_of(n, nid))} | {n.get('type')} | {cell(shows)} | {img} | {cell(', '.join(sources) or '-')} |")
    return 0


# ============================================================================ scene
# One drawn item: a node of the flow, or one occurrence of a node in a path.
class Inst:

    def __init__(self, iid: str, node: dict, nid: str):
        self.id = iid
        self.nid = nid
        self.node = node
        self.type = node.get("type", "step")
        self.title = node.get("title", "")
        self.text = node.get("text", "")
        self.shows = list(node.get("shows", []) or [])
        self.image: str | None = None
        self.codes: list[str] = list(node.get("codes", []) or [])
        self.question = node.get("question", "")
        self.question_at = node.get("question_at", "above")
        self.codes_at = node.get("codes_at", "below")
        self.note = node.get("note", "")
        self.note_at = node.get("note_at", "below")
        self.label = node.get("label", "")
        self.at = tuple(node.get("at", (0, 0)))
        self.w = self.h = 0
        self.dy = 0.0                  # offset inside a stacked (parallel) group
        self.children: list["Inst"] = []
        self.ext = {"left": 0, "right": 0, "up": 0, "down": 0}
        self.hover = 0.0               # half width of the widest block above or below the node
        self.blocks: list[tuple] = []  # (kind, side, offset, w, h, payload)
        self.cx = self.cy = 0.0

    @property
    def rect(self):
        return (self.cx - self.w / 2, self.cy - self.h / 2, self.cx + self.w / 2, self.cy + self.h / 2)

    @property
    def at_in(self):
        return self.at

    @property
    def at_out(self):
        return self.at


# A group seen as the end of an arrow: the box drawn around its members.
class GBox:

    type = "group"

    def __init__(self, gid: str, g: dict, members: list[Inst]):
        self.id = gid
        self.nid = gid
        self.g = g
        cols = [m.at[0] for m in members]
        rows = [m.at[1] for m in members]
        mid = sum(rows) / len(rows)
        self.at_in = (min(cols), mid)
        self.at_out = (max(cols), mid)
        self.at = ((min(cols) + max(cols)) / 2, mid)
        self.ext = {"left": 0, "right": 0, "up": 0, "down": 0}
        self.blocks: list[tuple] = []

    @property
    def rect(self):
        return self.g["rect"]

    @property
    def cx(self):
        r = self.rect
        return (r[0] + r[2]) / 2

    @property
    def cy(self):
        r = self.rect
        return (r[1] + r[3]) / 2

    @property
    def w(self):
        r = self.rect
        return r[2] - r[0]

    @property
    def h(self):
        r = self.rect
        return r[3] - r[1]


class Scene:
    def __init__(self, title: str, flow: Flow):
        self.title = title
        self.flow = flow
        self.insts: list[Inst] = []
        self.by_id: dict = {}          # Inst and GBox by id: the possible ends of an arrow
        self.edges: list[dict] = []    # from, to (ids), label, kind, exit, entry, via
        self.groups: list[dict] = []   # id, title, members (inst ids), parallel, note...
        self.mapper = None             # (col,row) -> px, grid layouts only
        self.layout_fn = None          # (extra_gap_x, extra_gap_y) -> None
        self.grid = False
        self.gaps_x: list[tuple[float, float]] = []
        self.gaps_y: list[tuple[float, float]] = []
        self.gap_keys_x: list = []
        self.gap_keys_y: list = []
        self.forced: list[tuple[str, float]] = []

    def add(self, inst: Inst):
        self.insts.append(inst)
        self.by_id[inst.id] = inst


def measure(inst: Inst, sw: int, sh: int):
    t = inst.type
    if t in SCREEN_TYPES:
        inst.w, inst.h = sw, sh
    elif t == "start":
        inst.w = inst.h = 120
    elif t == "decision":
        inst.w = inst.h = DECISION_SIZE
    elif t == "merge":
        inst.w = inst.h = MERGE_SIZE
    elif t == "pgroup":
        for c in inst.children:
            measure(c, sw, sh)
        inst.w = int(max(c.w for c in inst.children) + 2 * GROUP_PAD)
        inst.h = int(sum(c.h for c in inst.children) + STACK_GAP * (len(inst.children) - 1) + 2 * GROUP_PAD)
    else:  # card types
        title = inst.title or ("End" if t in END_TYPES else "")
        w = max(250, tw(title, 18, True) + 60)
        body = wrap(inst.text, 280, FONT) if inst.text else []
        w = max(w, min(340, max([tw(x, FONT) for x in body] + [0]) + 60))
        inst.w = int(w)
        inst.h = 30 + 25 * (1 + len(body)) + 6
    # attachments around the node
    side_off = {"left": 0, "right": 0, "up": 0, "down": 0}
    key = {"above": "up", "below": "down", "left": "left", "right": "right"}
    inst.blocks = []
    if inst.question:
        side = key.get(inst.question_at, "up")
        lines = wrap(inst.question, QUESTION_W, FONT)
        bw = min(QUESTION_W + 12, max(tw(x, FONT) for x in lines) + 12)
        bh = 25 * len(lines)
        _place(inst, "question", side, side_off, bw, bh, inst.question)
    if inst.codes:
        side = key.get(inst.codes_at, "down")
        per = 2
        cols = min(per, len(inst.codes))
        rows = math.ceil(len(inst.codes) / per)
        bw = cols * TAG_W + (cols - 1) * 8
        bh = rows * TAG_H + (rows - 1) * 8
        _place(inst, "codes", side, side_off, bw, bh, inst.codes)
    if inst.note:
        side = key.get(inst.note_at, "down")
        bw, bh = note_size(inst.note)
        _place(inst, "note", side, side_off, bw, bh, inst.note, NOTE_GAP)
    if t == "pgroup":
        side_off["up"] += GROUP_TAB
    inst.ext = {"left": side_off["left"], "right": side_off["right"],
                "up": side_off["up"], "down": side_off["down"]}
    inst.hover = max([b[3] / 2 for b in inst.blocks if b[1] in ("up", "down")] + [0])


def note_size(text: str) -> tuple[float, float]:
    lines = wrap(text, 300, FONT)
    return min(340, max(tw(x, FONT) for x in lines) + 34), 25 * len(lines) + 20


def _place(inst: Inst, kind: str, side: str, side_off: dict, bw: float, bh: float, payload, gap: float = 12):
    off = side_off[side]
    inst.blocks.append((kind, side, off + gap, bw, bh, payload))
    side_off[side] = off + gap + (bh if side in ("up", "down") else bw)


def block_rect(inst: Inst, blk) -> tuple[float, float, float, float]:
    kind, side, off, bw, bh, _ = blk
    x1, y1, x2, y2 = inst.rect
    if side == "up":
        base = y1 - (GROUP_TAB if inst.type == "pgroup" else 0)
        return (inst.cx - bw / 2, base - off - bh, inst.cx + bw / 2, base - off)
    if side == "down":
        return (inst.cx - bw / 2, y2 + off, inst.cx + bw / 2, y2 + off + bh)
    if side == "left":
        return (x1 - off - bw, inst.cy - bh / 2, x1 - off, inst.cy + bh / 2)
    return (x2 + off, inst.cy - bh / 2, x2 + off + bw, inst.cy + bh / 2)


# ---- sides and ports ---------------------------------------------------------
def default_sides(a_at, b_at):
    dc, dr = b_at[0] - a_at[0], b_at[1] - a_at[1]
    if abs(dr) < 0.75 and dc != 0:
        return ("right", "left") if dc > 0 else ("left", "right")
    if abs(dc) < 0.75:
        return ("bottom", "top") if dr > 0 else ("top", "bottom")
    ex = "right" if dc > 0 else "left"
    return ex, ("top" if dr > 0 else "bottom")


# Side where every arrow leaves and arrives, and the ports each side holds in order; the arrow whose other end is level with the node gets the middle port, so it stays straight.
def plan_sides(scene: Scene):
    for e in scene.edges:
        a, b = scene.by_id[e["from"]], scene.by_id[e["to"]]
        ds = default_sides(a.at_out, b.at_in)
        e["_ex"], e["_en"] = e.get("exit") or ds[0], e.get("entry") or ds[1]
    scene.slots = {}
    for e in scene.edges:
        scene.slots.setdefault((e["from"], e["_ex"]), []).append(
            {"ends": [(e, "exit")], "key": None, "frac": e.get("exit_at")})
        lst = scene.slots.setdefault((e["to"], e["_en"]), [])
        for s in lst:
            if s["key"] == e["kind"] and s.get("frac") is None and e.get("entry_at") is None:
                s["ends"].append((e, "entry"))
                break
        else:
            lst.append({"ends": [(e, "entry")], "key": e["kind"], "frac": e.get("entry_at")})
    for (aid, side), lst in scene.slots.items():
        a = scene.by_id[aid]
        horizontal = side in ("left", "right")
        axis = 1 if horizontal else 0

        def other(slot):
            vals = []
            for e, role in slot["ends"]:
                via = e.get("via")
                if via:
                    vals.append((via[0] if role == "exit" else via[-1])[1 - axis])
                else:
                    o = scene.by_id[e["to"] if role == "exit" else e["from"]]
                    vals.append((o.at_in if role == "exit" else o.at_out)[axis])
            return sum(vals) / len(vals)

        fixed = [s for s in lst if s.get("frac") is not None]   # placed by `exit_at` / `entry_at`, not in the order
        auto = [s for s in lst if s.get("frac") is None]
        auto.sort(key=other)
        own = a.at[axis]
        level = next((k for k, s in enumerate(auto) if abs(other(s) - own) < 0.5), None)
        n = len(auto)
        for k, s in enumerate(auto):
            s["off"] = (k - level) if level is not None else (k - (n - 1) / 2)
        for s in fixed:
            s["off"] = 0


# Makes a node big enough to hold, PORT apart, the arrows on its busiest side.
def grow_for_ports(scene: Scene):
    for (aid, side), lst in scene.slots.items():
        a = scene.by_id[aid]
        if not isinstance(a, Inst) or len(lst) < 2 or a.type in ("decision", "merge"):
            continue
        reach = max([abs(s["off"]) for s in lst if s.get("frac") is None] or [0])
        need = PORT * 2 * reach + (44 if a.type in ("decision", "merge") else 36)
        if a.type in ("decision", "merge"):
            a.w = a.h = int(max(a.w, need))
        elif a.type == "start":
            continue
        elif side in ("left", "right"):
            a.h = int(max(a.h, need))
        else:
            a.w = int(max(a.w, need))


def port_point(a, side: str, off: float):
    x1, y1, x2, y2 = a.rect
    cx, cy = (x1 + x2) / 2, (y1 + y2) / 2
    shape = a.type if isinstance(a, Inst) else "group"
    if shape in ("decision", "merge"):
        half = (x2 - x1) / 2
        d = half * (1 - min(abs(off), half) / half)
        return {"left": (cx - d, cy + off), "right": (cx + d, cy + off),
                "top": (cx + off, cy - d), "bottom": (cx + off, cy + d)}[side]
    if shape == "start":
        r = (x2 - x1) / 2
        d = math.sqrt(max(r * r - off * off, 0))
        return {"left": (cx - d, cy + off), "right": (cx + d, cy + off),
                "top": (cx + off, cy - d), "bottom": (cx + off, cy + d)}[side]
    return {"left": (x1, cy + off), "right": (x2, cy + off), "top": (cx + off, y1), "bottom": (cx + off, y2)}[side]


# Gives every arrow its own point on a node's side; arrows of one colour reaching the same node share a point, so they join right before it.
def assign_ports(scene: Scene):
    for (aid, side), lst in scene.slots.items():
        a = scene.by_id[aid]
        for slot in lst:
            off = slot["off"] * PORT
            if slot.get("frac") is not None:   # a fraction of the side, from its top (left, right) or its left (top, bottom)
                x1, y1, x2, y2 = a.rect
                off = (slot["frac"] - 0.5) * ((y2 - y1) if side in ("left", "right") else (x2 - x1))
            pt = port_point(a, side, off)
            for e, role in slot["ends"]:
                e["_p0" if role == "exit" else "_p1"] = pt
                if role == "entry":
                    e["_entry_key"] = (round(pt[0]), round(pt[1]))


def tags_size(n: int, per: int = EDGE_TAGS_PER_ROW) -> tuple[float, float]:
    cols = min(per, n)
    rows = math.ceil(n / per)
    return cols * TAG_W + (cols - 1) * 8, rows * TAG_H + (rows - 1) * 8


# ---- grid layout -------------------------------------------------------------
# Sizes and centres of a grid of cells: column widths and row heights come from the largest item, so nothing overlaps; a column with nothing in it still takes its gap.
def solve_grid(scene: Scene, insts: list, cols: list, rows: list, label_w: dict, gap_x: float, gap_y: float,
               padded: list, extra_gx: dict, extra_gy: dict, scope=None, overrides: bool = True) -> dict:
    ci = {c: n for n, c in enumerate(cols)}
    ri = {r: n for n, r in enumerate(rows)}
    ncol, nrow = len(cols), len(rows)
    L = [0.0] * ncol
    R = [0.0] * ncol
    U = [0.0] * nrow
    D = [0.0] * nrow
    gx = [float(gap_x)] * ncol
    gy = [float(gap_y)] * nrow
    cl: dict = {}    # per cell (column, row): how far its widest item reaches left and right of the cell's centre
    cr: dict = {}
    wid: dict = {}   # per (gap, row): room an arrow label or code tag asks for on that row
    member: dict[str, list] = {}
    for g in padded:
        ms = [scene.by_id[m] for m in g["members"]]
        g["bounds"] = (min(m.at[0] for m in ms), max(m.at[0] for m in ms),
                       min(m.at[1] for m in ms), max(m.at[1] for m in ms))
        if g.get("parallel"):
            total = sum(m.h for m in ms) + STACK_GAP * (len(ms) - 1)
            y = -total / 2
            for m in ms:
                m.dy = y + m.h / 2
                y += m.h + STACK_GAP
        for m in ms:
            member.setdefault(m.id, []).append(g)
    for i in insts:
        c, r = ci[i.at[0]], ri[i.at[1]]
        l = max(i.w / 2 + i.ext["left"], i.hover)
        rr = max(i.w / 2 + i.ext["right"], i.hover)
        u = i.h / 2 + i.ext["up"] - i.dy
        d = i.h / 2 + i.ext["down"] + i.dy
        for g in member.get(i.id, []):
            c0, c1, r0, r1 = g["bounds"]
            ex = g.get("extra", {})
            if i.at[0] == c0:
                l += GROUP_PAD + ex.get("left", 0)
            if i.at[0] == c1:
                rr += GROUP_PAD + ex.get("right", 0)
            if i.at[1] == r0:
                u += GROUP_PAD + GROUP_TAB + ex.get("up", 0)
            if i.at[1] == r1:
                d += GROUP_PAD + ex.get("down", 0)
        L[c] = max(L[c], l)
        R[c] = max(R[c], rr)
        cl[(c, r)] = max(cl.get((c, r), 0.0), l)
        cr[(c, r)] = max(cr.get((c, r), 0.0), rr)
        U[r] = max(U[r], u)
        D[r] = max(D[r], d)
    ids = {i.id for i in insts}
    for e in scene.edges:
        if e["from"] not in ids or e["to"] not in ids:
            continue
        a, b = scene.by_id[e["from"]], scene.by_id[e["to"]]
        if isinstance(a, Inst) and isinstance(b, Inst) and a.at[1] == b.at[1] and abs(ci[a.at[0]] - ci[b.at[0]]) == 1:
            k = min(ci[a.at[0]], ci[b.at[0]])
            w = max(label_w.get(id(e), 0) + 70 if e.get("label") else 0,
                    tags_size(len(e["codes"]))[0] + 50 if e.get("codes") else 0)
            gx[k] = max(gx[k], w)
            wid[(k, ri[a.at[1]])] = max(wid.get((k, ri[a.at[1]]), 0.0), w)
    base = [float(gap_x)] * ncol
    ovr: set = set()
    if overrides:
        for key, arr in (("col_gaps", gx), ("row_gaps", gy)):
            for k, v in (scene.flow.data.get(key) or {}).items():
                if str(k).isdigit() and int(k) < len(arr):
                    arr[int(k)] = float(v)
                    if key == "col_gaps":
                        base[int(k)] = float(v)
                        ovr.add(int(k))
    for k, v in extra_gx.items():
        if k[0] == scope and k[1] < ncol:
            gx[k[1]] += v
    for k, v in extra_gy.items():
        if k[0] == scope and k[1] < nrow:
            gy[k[1]] += v
    return {"ci": ci, "ri": ri, "L": L, "R": R, "U": U, "D": D, "gx": gx, "gy": gy, "cl": cl, "cr": cr,
            "wid": wid, "base": base, "ovr": ovr, "ex": [extra_gx.get((scope, k), 0.0) for k in range(ncol)]}


# Centres of the cells along one axis, and their low and high edges.
def place_axis(low, high, gaps):
    centres = [low[0]]
    for k in range(1, len(low)):
        centres.append(centres[-1] + high[k - 1] + gaps[k - 1] + low[k])
    return centres, [centres[k] - low[k] for k in range(len(low))], [centres[k] + high[k] for k in range(len(low))]


# Column centres where only items on the same row keep each other apart: the gap between two cards on a row stays the
# reference gap (or the room their label asks for), however wide something on another row is. Columns with no row in
# common fall back to the columns' overall extents; the corridor widening the router asks for is added on top.
def place_columns(L, R, gx, cl, cr, wid, base, ovr, ex, zero, nrow):
    ncol = len(L)

    def gap(j, k, r):
        return max((0.0 if m in zero else base[m] if m in ovr else max(base[m], wid.get((m, r), 0.0))) for m in range(j, k))

    cx = [L[0]]
    for k in range(1, ncol):
        need, shared = None, False
        for r in range(nrow):
            if (k, r) not in cl:
                continue
            for j in range(k):
                if (j, r) in cr:
                    shared = shared or j == k - 1
                    reach = cx[j] + cr[(j, r)] + gap(j, k, r) + cl[(k, r)]
                    need = reach if need is None else max(need, reach)
        whole = cx[k - 1] + R[k - 1] + gx[k - 1] + L[k]
        cx.append((need if shared else whole if need is None else max(need, whole)) + ex[k - 1])
    return cx


# What is free of every item, row by row, between column k and k+1: from the farthest right edge at or before k to the
# nearest left edge after it. Where wide items on other rows reach over, there is no such strip and it is a point.
def free_strips(cx, cl, cr, ncol, L, R):
    strips = []
    for k in range(ncol - 1):
        a = max([cx[c] + v for (c, _), v in cr.items() if c <= k] or [cx[k] + R[k]])
        b = min([cx[c] - v for (c, _), v in cl.items() if c > k] or [cx[k + 1] - L[k + 1]])
        strips.append((a, b) if a <= b else ((a + b) / 2, (a + b) / 2))
    return strips


# A compact group has its own small grid, seen from the main grid as one block on the row of its anchor member; positions are relative to the anchor and left edge.
def group_block(scene: Scene, g: dict, label_w: dict, extra_gx: dict, extra_gy: dict) -> dict:
    ms = [scene.by_id[m] for m in g["members"]]
    cols = sorted({m.at[0] for m in ms})
    rows = sorted({m.at[1] for m in ms})
    flow = scene.flow
    gap_x = g.get("gap_x") or flow.data.get("gap_x", GAP_X)
    gap_y = g.get("gap_y") or flow.data.get("gap_y", GAP_Y)
    sg = solve_grid(scene, ms, cols, rows, label_w, gap_x, gap_y, [], extra_gx, extra_gy, scope=g["id"], overrides=False)
    xs, xl, xr = place_axis(sg["L"], sg["R"], sg["gx"])
    ys, yt, yb = place_axis(sg["U"], sg["D"], sg["gy"])
    ex = g.get("extra", {})
    pad, tab = (GROUP_PAD, GROUP_TAB) if g.get("frame", True) else (0, 0)
    left = xl[0] - pad - ex.get("left", 0)
    right = xr[-1] + pad + ex.get("right", 0)
    top = yt[0] - pad - tab - ex.get("up", 0)
    bottom = yb[-1] + pad + ex.get("down", 0)
    anchor = scene.by_id[g["anchor"]] if g.get("anchor") in scene.by_id else ms[0]
    ay = ys[sg["ri"][anchor.at[1]]]
    return {"g": g, "ms": ms, "sg": sg, "xs": xs, "ys": ys, "xl": xl, "xr": xr, "yt": yt, "yb": yb, "left": left,
            "width": right - left, "up": ay - top, "down": bottom - ay, "ay": ay, "c0": min(cols), "c1": max(cols),
            "anchor": anchor}


def layout_grid(scene: Scene, edge_label_w: dict, extra_gx=None, extra_gy=None):
    extra_gx, extra_gy = extra_gx or {}, extra_gy or {}
    flow = scene.flow
    insts = scene.insts
    ncol = max(i.at[0] for i in insts) + 1
    nrow = max(i.at[1] for i in insts) + 1
    blocks = [group_block(scene, g, edge_label_w, extra_gx, extra_gy) for g in scene.groups if g.get("compact")]
    inner = {m.id for b in blocks for m in b["ms"]}
    main = [i for i in insts if i.id not in inner]
    cols, rows = list(range(ncol)), list(range(nrow))
    mg = solve_grid(scene, main, cols, rows, edge_label_w, flow.data.get("gap_x", GAP_X), flow.data.get("gap_y", GAP_Y),
                    [g for g in scene.groups if not g.get("compact")], extra_gx, extra_gy)
    L, R, U, D, gx, gy = mg["L"], mg["R"], mg["U"], mg["D"], mg["gx"], mg["gy"]
    cl, cr, wid = mg["cl"], mg["cr"], mg["wid"]
    zero: set = set()
    by_gid = {b["g"]["id"]: b for b in blocks}

    def left_edge(b, cx):   # a block sits on its first column, or right after the block it is beside
        ref = by_gid.get(b["g"].get("beside"))
        return left_edge(ref, cx) + ref["width"] + GAP_X if ref else cx[b["c0"]] - L[b["c0"]]

    def rects_of(b, x1, cy_row):
        x0, dy, sg = x1 - b["left"], cy_row - b["ay"], b["sg"]
        out = []
        for m in b["ms"]:
            x, y = x0 + b["xs"][sg["ci"][m.at[0]]], dy + b["ys"][sg["ri"][m.at[1]]]
            hw = max(m.w / 2 + m.ext["left"], m.hover)
            hr = max(m.w / 2 + m.ext["right"], m.hover)
            out.append((x - hw, y - m.h / 2 - m.ext["up"], x + hr, y + m.h / 2 + m.ext["down"]))
        return out

    for b in blocks:   # the block is one wide item on its first column; the columns it spans fold into it
        if b["g"].get("beside"):
            continue
        c0, c1, r = b["c0"], b["c1"], b["anchor"].at[1]
        L[c0] = max(L[c0], b["width"] / 2)
        R[c0] = max(R[c0], b["width"] / 2)
        cl[(c0, r)] = L[c0]   # the block is laid from the column's left edge
        cr[(c0, r)] = max(b["width"] - L[c0], 0.0)
        for k in range(c0 + 1, c1 + 1):
            if not any(i.at[0] == k for i in main):
                L[k] = R[k] = 0.0
                gx[k - 1] = 0.0
                zero.add(k - 1)
    for e in scene.edges:   # an arrow between the main grid and the first column of a block keeps room for its label
        a, b = scene.by_id[e["from"]], scene.by_id[e["to"]]
        if (a.id in inner) != (b.id in inner) and isinstance(a, Inst) and isinstance(b, Inst):
            out_, in_ = (b, a) if a.id in inner else (a, b)
            blk = next(x for x in blocks if in_.id in {m.id for m in x["ms"]})
            if out_.at[0] == blk["c0"] - 1 and in_.at[0] == blk["c0"]:
                k = out_.at[0]
                w = max(edge_label_w.get(id(e), 0) + 70 if e.get("label") else 0,
                        tags_size(len(e["codes"]))[0] + 50 if e.get("codes") else 0)
                gx[k] = max(gx[k], w)
                for row in (out_.at[1], blk["anchor"].at[1]):
                    wid[(k, row)] = max(wid.get((k, row), 0.0), w)
    cx = place_columns(L, R, gx, cl, cr, wid, mg["base"], mg["ovr"], mg["ex"], zero, nrow)
    for _ in range(24):   # a block overflows its row freely; a row grows only where the block would touch a node
        cy, tops, bots = place_axis(U, D, gy)
        grown = False
        for b in blocks:
            r = b["anchor"].at[1]
            x1 = left_edge(b, cx)
            x2 = x1 + b["width"]
            for i in main:
                ix1 = cx[i.at[0]] - max(i.w / 2 + i.ext["left"], i.hover)
                ix2 = cx[i.at[0]] + max(i.w / 2 + i.ext["right"], i.hover)
                if ix2 <= x1 or ix1 >= x2:
                    continue
                iy1 = cy[i.at[1]] + i.dy - i.h / 2 - i.ext["up"]
                iy2 = cy[i.at[1]] + i.dy + i.h / 2 + i.ext["down"]
                top, bottom = cy[r] - b["up"], cy[r] + b["down"]
                if i.at[1] < r and iy2 + GAP_Y / 2 > top:
                    U[r] += iy2 + GAP_Y / 2 - top
                    grown = True
                elif i.at[1] > r and iy1 - GAP_Y / 2 < bottom:
                    D[r] += bottom - (iy1 - GAP_Y / 2)
                    grown = True
        ordered = sorted(blocks, key=lambda q: q["anchor"].at[1])
        pushed = False
        for j, b2 in enumerate(ordered):   # blocks never overlap each other, member by member
            r2 = b2["anchor"].at[1]
            rs2 = rects_of(b2, left_edge(b2, cx), cy[r2])
            for b in ordered[:j]:
                r = b["anchor"].at[1]
                if r == r2:
                    continue
                need = 0.0
                for a in rects_of(b, left_edge(b, cx), cy[r]):
                    for c in rs2:
                        if a[2] <= c[0] or c[2] <= a[0] or c[3] <= a[1]:
                            continue
                        need = max(need, a[3] + GAP_Y - c[1])
                if need > 0:
                    U[r2] += need
                    grown = pushed = True
                    break
            if pushed:
                break
        if not grown:
            break
    for i in main:
        i.cx, i.cy = cx[i.at[0]], cy[i.at[1]] + i.dy
    strips = free_strips(cx, cl, cr, ncol, L, R)
    lefts = [cx[0] - L[0]] + [b for _, b in strips]
    rights = [a for a, _ in strips] + [cx[-1] + R[-1]]
    scene.mapper = lambda col, row: (_frac(col, cx, lefts, rights, GAP_X), _frac(row, cy, tops, bots, GAP_Y))
    scene.gaps_x = list(strips)
    scene.gaps_y = [(bots[k], tops[k + 1]) for k in range(nrow - 1)]
    scene.gap_keys_x = [(None, k) for k in range(ncol - 1)]
    scene.gap_keys_y = [(None, k) for k in range(nrow - 1)]
    for b in blocks:
        r = b["anchor"].at[1]
        x0 = left_edge(b, cx) - b["left"]
        dy = cy[r] - b["ay"]
        sg = b["sg"]
        for m in b["ms"]:
            m.cx, m.cy = x0 + b["xs"][sg["ci"][m.at[0]]], dy + b["ys"][sg["ri"][m.at[1]]]
        gid = b["g"]["id"]
        for k in range(len(b["xs"]) - 1):
            scene.gaps_x.append((x0 + b["xr"][k], x0 + b["xl"][k + 1]))
            scene.gap_keys_x.append((gid, k))
        for k in range(len(b["ys"]) - 1):
            scene.gaps_y.append((dy + b["yb"][k], dy + b["yt"][k + 1]))
            scene.gap_keys_y.append((gid, k))


# Grid coordinate to px: integers are cell centres, fractions fall inside the gap that follows.
def _frac(f: float, centres, lows, highs, gap):
    n = len(centres)
    k = math.floor(f)
    q = f - k
    if q == 0:
        if 0 <= k < n:
            return centres[k]
        return lows[0] + k * gap if k < 0 else highs[-1] + (k - n + 1) * gap
    if k < 0:
        return lows[0] + f * gap
    if k >= n - 1:
        return highs[-1] + (f - (n - 1)) * gap
    return highs[k] + q * (lows[k + 1] - highs[k])


# Space between step k and step k+1 of a scenario: room for the label and the arrow's tags.
def hop_gap(scene: Scene, label_w: dict, k: int) -> float:
    codes = scene.edges[k].get("codes") if k < len(scene.edges) else None
    return max(GAP_X, label_w.get(k, 0) + 80, tags_size(len(codes))[0] + 50 if codes else 0)


# Left to right, wrapping into rows; used for scenario paths.
def layout_rows(scene: Scene, label_w: dict, max_w: int = 1800, max_n: int = 5):
    insts = scene.insts
    rows: list[list[Inst]] = [[]]
    width = 0.0
    for idx, i in enumerate(insts):
        iw = max(i.w + i.ext["left"] + i.ext["right"], 2 * i.hover)
        gap = hop_gap(scene, label_w, idx - 1) if rows[-1] else 0
        if rows[-1] and (width + gap + iw > max_w or len(rows[-1]) >= max_n):
            rows.append([])
            width = 0.0
            gap = 0
        rows[-1].append(i)
        width += gap + iw
    gaps_x, gaps_y = [], []
    prev_bottom = None
    for row in rows:
        up = max(i.h / 2 + i.ext["up"] for i in row)
        down = max(i.h / 2 + i.ext["down"] for i in row)
        if prev_bottom is not None:
            y = prev_bottom + GAP_Y + up
            gaps_y.append((prev_bottom, prev_bottom + GAP_Y))
        else:
            y = up
        x = 0.0
        for n, i in enumerate(row):
            idx = insts.index(i)
            if n:
                gap = hop_gap(scene, label_w, idx - 1)
                gaps_x.append((x, x + gap))
                x += gap
            x += max(i.ext["left"] + i.w / 2, i.hover)
            i.cx, i.cy = x, y
            x += max(i.w / 2 + i.ext["right"], i.hover)
        prev_bottom = y + down
    scene.gaps_x, scene.gaps_y = gaps_x, gaps_y


# ============================================================================ routing
# A* over a grid of lines; two arrows never run on the same line unless they end at the same port with the same colour.
class Router:

    BEND, CROSS, JUNCTION, OVERLAP, SHARE, NEAR = 70, 100, 150, 2500, 25, 700

    def __init__(self, xs, ys, hard, groups):
        self.xs, self.ys = xs, ys
        self.ix = {round(x, 1): i for i, x in enumerate(xs)}
        self.iy = {round(y, 1): i for i, y in enumerate(ys)}
        self.hard = hard      # rects (x1,y1,x2,y2), inflated
        self.groups = groups  # [(rect, set(ids))]
        self.cache: dict = {}
        self.steps: dict = {}
        self.pts: dict = {}
        self.near_x = [[m for m, v in enumerate(xs) if m != n and abs(v - x) < LANE] for n, x in enumerate(xs)]
        self.near_y = [[m for m, v in enumerate(ys) if m != n and abs(v - y) < LANE] for n, y in enumerate(ys)]

    def idx(self, x, y):
        return self.ix[round(x, 1)], self.iy[round(y, 1)]

    def base(self, i, j, d, owner_ids):
        key = (i, j, d, owner_ids)
        if key in self.cache:
            return self.cache[key]
        dx, dy = DIRS[d]
        i2, j2 = i + dx, j + dy
        res = None
        if 0 <= i2 < len(self.xs) and 0 <= j2 < len(self.ys):
            xa, ya, xb, yb = self.xs[i], self.ys[j], self.xs[i2], self.ys[j2]
            lo_x, hi_x, lo_y, hi_y = min(xa, xb), max(xa, xb), min(ya, yb), max(ya, yb)
            blocked = False
            for (rx1, ry1, rx2, ry2) in self.hard:
                if lo_x < rx2 and hi_x > rx1 and lo_y < ry2 and hi_y > ry1 and not (
                        lo_x == hi_x and (lo_x <= rx1 or lo_x >= rx2)) and not (
                        lo_y == hi_y and (lo_y <= ry1 or lo_y >= ry2)):
                    blocked = True
                    break
            if not blocked:
                cost = (hi_x - lo_x) + (hi_y - lo_y)
                for (gx1, gy1, gx2, gy2), members in self.groups:
                    # a line never runs along the border of a group, inside or outside it
                    if lo_x == hi_x and min(abs(lo_x - gx1), abs(lo_x - gx2)) < BORDER:
                        cost += 4 * max(0, min(hi_y, gy2) - max(lo_y, gy1))
                    elif lo_y == hi_y and min(abs(lo_y - gy1), abs(lo_y - gy2)) < BORDER:
                        cost += 4 * max(0, min(hi_x, gx2) - max(lo_x, gx1))
                    if members & owner_ids:
                        continue
                    if lo_y == hi_y and gy1 < lo_y < gy2:
                        cost += 1.5 * max(0, min(hi_x, gx2) - max(lo_x, gx1))
                    elif lo_x == hi_x and gx1 < lo_x < gx2:
                        cost += 1.5 * max(0, min(hi_y, gy2) - max(lo_y, gy1))
                res = (i2, j2, cost)
        self.cache[key] = res
        return res

    # Same colour and same port of the target: the arrows may join right before it.
    @staticmethod
    def shares(owner, other) -> bool:
        return owner[3] == other[3] and owner[2] == other[2]

    def dyn(self, i, j, d, i2, j2, owner):
        axis = "h" if d in (0, 2) else "v"
        c = 0.0
        sk = (axis, j if axis == "h" else i, min(i, i2) if axis == "h" else min(j, j2))
        for o in self.steps.get(sk, ()):
            c += self.SHARE if self.shares(owner, o) else self.OVERLAP
        for m in (self.near_y[j] if axis == "h" else self.near_x[i]):
            if self.steps.get((axis, m, sk[2])):
                c += self.NEAR
        for o, axes in self.pts.get((i2, j2), ()):
            if not self.shares(owner, o):
                c += self.JUNCTION if len(axes) > 1 else (self.CROSS if axis not in axes else self.OVERLAP / 4)
        return c

    def route(self, a, b, d0, ed, owner, owner_ids):
        ia, ja = self.idx(*a)
        ib, jb = self.idx(*b)
        if (ia, ja) == (ib, jb):
            return [a]
        start = (ia, ja, d0)
        best = {start: 0.0}
        prev: dict = {}
        goal_px = (self.xs[ib], self.ys[jb])
        pq = [(abs(self.xs[ia] - goal_px[0]) + abs(self.ys[ja] - goal_px[1]), 0.0, start)]
        end = None
        while pq:
            f, g, st = heapq.heappop(pq)
            if g > best.get(st, 1e18):
                continue
            i, j, d = st
            if (i, j) == (ib, jb):
                end = st
                break
            for nd in (d, (d + 1) % 4, (d + 3) % 4):
                bs = self.base(i, j, nd, owner_ids)
                if bs is None:
                    continue
                i2, j2, cost = bs
                c = cost + self.dyn(i, j, nd, i2, j2, owner)
                if nd != d:
                    c += self.BEND
                    for o, axes in self.pts.get((i, j), ()):
                        if not self.shares(owner, o):
                            c += self.JUNCTION
                if (i2, j2) == (ib, jb) and nd != ed:
                    c += self.BEND
                ns = (i2, j2, nd)
                ng = g + c
                if ng < best.get(ns, 1e18):
                    best[ns] = ng
                    prev[ns] = st
                    hh = abs(self.xs[i2] - goal_px[0]) + abs(self.ys[j2] - goal_px[1])
                    heapq.heappush(pq, (ng + hh, ng, ns))
        if end is None:
            return None
        cells = [end]
        while cells[-1] in prev:
            cells.append(prev[cells[-1]])
        cells.reverse()
        return [(self.xs[i], self.ys[j]) for i, j, _ in cells]

    # Records the unit steps and points used by a polyline whose corners are on grid lines.
    def register(self, pts, owner):
        grid = [self.idx(x, y) for x, y in pts]
        for n, (i, j) in enumerate(grid):
            axes = set()
            if n > 0:
                pi, pj = grid[n - 1]
                axes.add("h" if pj == j else "v")
            if n + 1 < len(grid):
                ni, nj = grid[n + 1]
                axes.add("h" if nj == j else "v")
            if n in (0, len(grid) - 1):
                axes = {"h", "v"}
            self.pts.setdefault((i, j), []).append((owner, axes))
        for (i1, j1), (i2, j2) in zip(grid, grid[1:]):
            if j1 == j2:
                for i in range(min(i1, i2), max(i1, i2)):
                    self.steps.setdefault(("h", j1, i), []).append(owner)
            else:
                for j in range(min(j1, j2), max(j1, j2)):
                    self.steps.setdefault(("v", i1, j), []).append(owner)

    # Places where two arrows had to run on one line: the corridor is too narrow there.
    def forced(self) -> list[tuple[str, float]]:
        out = []
        for (axis, fixed, _), owners in self.steps.items():
            for n, o in enumerate(owners):
                if any(not self.shares(o, p) for p in owners[n + 1:]):
                    out.append(("v", self.xs[fixed]) if axis == "v" else ("h", self.ys[fixed]))
                    break
        return out


def simplify(pts):
    out = []
    for p in pts:
        if out and abs(out[-1][0] - p[0]) < 0.5 and abs(out[-1][1] - p[1]) < 0.5:
            continue
        out.append(p)
    changed = True
    while changed:
        changed = False
        for k in range(1, len(out) - 1):
            a, b, c = out[k - 1], out[k], out[k + 1]
            if (abs(a[0] - b[0]) < 0.5 and abs(b[0] - c[0]) < 0.5) or (abs(a[1] - b[1]) < 0.5 and abs(b[1] - c[1]) < 0.5):
                del out[k]
                changed = True
                break
    return out


def via_polyline(a2, vias, b2, d0, ed):
    pts = [a2]
    cur = a2
    dirn = d0
    seq = vias + [b2]
    for n, q in enumerate(seq):
        last = n == len(seq) - 1
        if abs(cur[0] - q[0]) < 0.5 or abs(cur[1] - q[1]) < 0.5:
            pts.append(q)
        else:
            if last:  # arrive along the entry axis
                corner = (cur[0], q[1]) if ed in (0, 2) else (q[0], cur[1])
            else:
                ahead = (q[0] - cur[0]) * DIRS[dirn][0] + (q[1] - cur[1]) * DIRS[dirn][1] > 0
                same_first = (q[0], cur[1]) if dirn in (0, 2) else (cur[0], q[1])
                turn_first = (cur[0], q[1]) if dirn in (0, 2) else (q[0], cur[1])
                corner = same_first if ahead else turn_first
            pts.extend([corner, q])
        prev = pts[-2]
        if abs(prev[0] - q[0]) > 0.5:
            dirn = 0 if q[0] > prev[0] else 2
        elif abs(prev[1] - q[1]) > 0.5:
            dirn = 1 if q[1] > prev[1] else 3
        cur = q
    return pts


# Lines the router may use: every required coordinate, lanes inside each corridor, a few lines around each node's centre, and lanes outside everything.
def lane_lines(required, gaps, centres, lo, hi):
    out = sorted({round(v, 1) for v in required})

    def add(v):
        v = round(v, 1)
        k = bisect_left(out, v)
        near = [out[m] for m in (k - 1, k) if 0 <= m < len(out)]
        if all(abs(v - x) >= LANE for x in near):
            out.insert(k, v)

    for a, b in gaps:
        usable = b - a - 2 * STUB
        if usable < 0:
            continue
        n = int(usable // LANE) + 1
        mid = (a + b) / 2
        for j in range(n):
            add(mid + (j - (n - 1) / 2) * LANE)
    for c in sorted({round(c) for c in centres}):
        add(c)
        add(c - LANE)
        add(c + LANE)
    for j in range(6):
        add(lo - 40 - LANE * j)
        add(hi + 40 + LANE * j)
    return out


# STUB clear of the side of the node, in line with the port (a diamond's port sits inside its box).
def stub_point(anchor, side: str, port):
    x1, y1, x2, y2 = anchor.rect
    if side == "left":
        return (x1 - STUB, port[1])
    if side == "right":
        return (x2 + STUB, port[1])
    if side == "top":
        return (port[0], y1 - STUB)
    return (port[0], y2 + STUB)


# Fills scene.edges[*]['pts'] (polyline in px) and scene.forced (corridors that were too narrow).
def route_scene(scene: Scene):
    insts = scene.insts
    hard = []
    for i in insts:
        x1, y1, x2, y2 = i.rect
        if i.type == "pgroup":
            y1 -= GROUP_TAB
        hard.append((x1 - 12, y1 - 12, x2 + 12, y2 + 12))
        for blk in i.blocks:
            bx1, by1, bx2, by2 = block_rect(i, blk)
            hard.append((bx1 - 4, by1 - 4, bx2 + 4, by2 + 4))
    for g in scene.groups:
        nr = g.get("note_rect")
        if nr:
            hard.append((nr[0] - 4, nr[1] - 4, nr[2] + 4, nr[3] + 4))
        if not g.get("frame", True):
            continue
        gx1, gy1 = g["rect"][0], g["rect"][1]
        hard.append((gx1 - 4, gy1 - GROUP_TAB - 4, gx1 + max(200, tw(g["title"], 19, True) + 40) + 4, gy1 + 2))
    assign_ports(scene)
    prepared = []
    req_x: list[float] = []
    req_y: list[float] = []
    for e in scene.edges:
        p0, p1 = e["_p0"], e["_p1"]
        ex, en = e["_ex"], e["_en"]
        d0 = SIDES[ex]
        ed = (SIDES[en] + 2) % 4
        a2 = stub_point(scene.by_id[e["from"]], ex, p0)
        b2 = stub_point(scene.by_id[e["to"]], en, p1)
        vias = [scene.mapper(c, r) for c, r in (e.get("via") or [])]
        e["_g"] = (p0, a2, b2, p1, d0, ed, vias)
        poly = via_polyline(a2, vias, b2, d0, ed) if vias else None
        e["_poly"] = poly
        for x, y in (poly or [a2, b2]):
            req_x.append(x)
            req_y.append(y)
        prepared.append(e)
    lo_x = min([r[0] for r in hard] + req_x)
    hi_x = max([r[2] for r in hard] + req_x)
    lo_y = min([r[1] for r in hard] + req_y)
    hi_y = max([r[3] for r in hard] + req_y)
    xs = lane_lines(req_x, scene.gaps_x, [i.cx for i in insts], lo_x, hi_x)
    ys = lane_lines(req_y, scene.gaps_y, [i.cy for i in insts], lo_y, hi_y)
    groups = [(g["rect"], set(g["members"]) | {g["id"]}) for g in scene.groups if g.get("frame", True)]
    router = Router(xs, ys, hard, groups)

    def owner_of(e):
        return (e["from"], e["to"], e["kind"], e.get("_entry_key"))

    for e in prepared:
        if e["_poly"]:
            router.register(e["_poly"], owner_of(e))
    pending = [e for e in prepared if not e["_poly"]]
    pending.sort(key=lambda e: abs(e["_g"][1][0] - e["_g"][2][0]) + abs(e["_g"][1][1] - e["_g"][2][1]))
    for e in pending:
        p0, a2, b2, p1, d0, ed, _ = e["_g"]
        owner = owner_of(e)
        poly = router.route(a2, b2, d0, ed, owner, frozenset(owner[:2]))
        if poly is None:
            poly = [a2, (b2[0], a2[1]), b2]  # unroutable: fall back to an L
            print(f"warning: could not route {e['from']} -> {e['to']} cleanly", file=sys.stderr)
        router.register(poly, owner)
        e["_poly"] = poly
    for e in prepared:
        p0, a2, b2, p1, d0, ed, _ = e["_g"]
        e["pts"] = simplify([p0] + e["_poly"] + [p1])
    scene.forced = router.forced()


# ============================================================================ drawio output
class Canvas:
    def __init__(self):
        self.cells: list[str] = []
        self.n = 1

    def vertex(self, style, x, y, w, h, value="", parent="1") -> str:
        self.n += 1
        cid = f"n{self.n}"
        self.cells.append(f'<mxCell id="{cid}" value="{attr(value)}" style="{style}" vertex="1" parent="{parent}">'
                          f'<mxGeometry x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" as="geometry"/></mxCell>')
        return cid

    def edge(self, style, src, dst, pts) -> str:
        self.n += 1
        cid = f"n{self.n}"
        mid = "".join(f'<mxPoint x="{x:.1f}" y="{y:.1f}"/>' for x, y in pts[1:-1])
        self.cells.append(
            f'<mxCell id="{cid}" style="{style}" edge="1" parent="1" source="{src}" target="{dst}">'
            f'<mxGeometry relative="1" as="geometry">'
            f'<mxPoint x="{pts[0][0]:.1f}" y="{pts[0][1]:.1f}" as="sourcePoint"/>'
            f'<mxPoint x="{pts[-1][0]:.1f}" y="{pts[-1][1]:.1f}" as="targetPoint"/>'
            f'<Array as="points">{mid}</Array></mxGeometry></mxCell>')
        return cid

    def xml(self) -> str:
        return ('<mxfile host="user-flow"><diagram name="Flow" id="flow"><mxGraphModel dx="1400" dy="900" grid="0" '
                'page="0" pageScale="1" background="#FFFFFF" math="0" shadow="0"><root><mxCell id="0"/>'
                '<mxCell id="1" parent="0"/>' + "".join(self.cells) + "</root></mxGraphModel></diagram></mxfile>")


def text_style(size=FONT, bold=False, align="center", valign="middle", color=C_TEXT, fill=None):
    s = (f"text;html=1;whiteSpace=wrap;overflow=hidden;align={align};verticalAlign={valign};"
         f"fontSize={size};fontColor={color};spacing=0;")
    if bold:
        s += "fontStyle=1;"
    s += f"fillColor={fill};strokeColor=none;" if fill else "fillColor=none;strokeColor=none;"
    return s


def bullets(items) -> str:
    return "<br>".join("&#8226; " + h(x) for x in items)


def draw_screen(cv: Canvas, inst: Inst, image_b64: str | None) -> str:
    x1, y1, x2, y2 = inst.rect
    w, hh = inst.w, inst.h
    base = "rounded=1;arcSize=2;html=1;shadow=1;strokeWidth=2;"
    if image_b64:
        outer = cv.vertex(base + "fillColor=#FFFFFF;strokeColor=#D0D0D0;", x1, y1, w, hh)
        cv.vertex(f"shape=image;html=1;imageAspect=0;image=data:image/png,{image_b64};", x1, y1, w, hh)
        return outer
    dim = inst.type == "dialog"
    fill, bar, line = ("#9C9EA3", "#85878C", "#7E8085") if dim else ("#FFFFFF", "#E9EBEE", "#C8CCD1")
    outer = cv.vertex(base + f"fillColor={fill};strokeColor={line};", x1, y1, w, hh)
    cv.vertex(f"rounded=0;html=1;fillColor={bar};strokeColor=none;", x1 + 2, y1 + 2, w - 4, 30)
    for k in range(3):
        cv.vertex(f"ellipse;html=1;fillColor={'#B5B7BB' if dim else '#C4C8CE'};strokeColor=none;",
                  x1 + 14 + 18 * k, y1 + 12, 10, 10)
    if inst.type == "dialog":
        for k, frac in enumerate((0.55, 0.38, 0.62)):
            cv.vertex("rounded=1;arcSize=30;html=1;fillColor=#A9ABB0;strokeColor=none;",
                      x1 + 26, y1 + 54 + 28 * k, (w - 52) * frac, 14)
        dw, dh = w * 0.78, hh * 0.60
        dx, dy = x1 + (w - dw) / 2, y1 + hh * 0.30
        cv.vertex("rounded=1;arcSize=2;html=1;shadow=1;fillColor=#FFFFFF;strokeColor=#D0D0D0;strokeWidth=2;", dx, dy, dw, dh)
        cv.vertex(text_style(21, True, "left", "top"), dx + 22, dy + 16, dw - 44, 32, h(inst.title))
        cv.vertex(text_style(18, False, "left", "top", "#444444"), dx + 22, dy + 54, dw - 44, dh - 104, bullets(inst.shows))
        cv.vertex("rounded=1;arcSize=20;html=1;fillColor=#3A3A3A;strokeColor=none;", dx + dw - 100, dy + dh - 44, 78, 28)
        return outer
    cv.vertex(text_style(26, True, "left", "top"), x1 + 26, y1 + 46, w - 52, 42, h(inst.title))
    if inst.type == "loading":
        sx, sy = x1 + w / 2 - 36, y1 + hh * 0.38
        cv.vertex("ellipse;html=1;fillColor=none;strokeColor=#E1E4E8;strokeWidth=8;", sx, sy, 72, 72)
        cv.vertex("shape=mxgraph.basic.arc;html=1;fillColor=none;strokeColor=#6B7280;strokeWidth=8;"
                  "startAngle=0.75;endAngle=0.05;", sx, sy, 72, 72)
        if inst.shows:
            cv.vertex(text_style(20, False, "center", "top", "#444444"), x1 + 26, sy + 92, w - 52, hh - (sy - y1) - 100,
                      bullets(inst.shows))
        return outer
    cv.vertex(text_style(20, False, "left", "top", "#444444"), x1 + 26, y1 + 100, w - 52, hh - 110, bullets(inst.shows))
    return outer


# A parallel group shown as one step of a scenario: a box with its cards stacked inside.
def draw_pgroup(cv: Canvas, inst: Inst) -> str:
    x1, y1, x2, y2 = inst.rect
    box = cv.vertex(f"rounded=1;arcSize=2;html=1;fillColor={C_GROUP};strokeColor={C_GROUP_LINE};strokeWidth=2;",
                    x1, y1, inst.w, inst.h)
    gw = max(200, tw(inst.title, 19, True) + 40)
    cv.vertex(f"rounded=1;arcSize=14;html=1;fillColor={C_GROUP_TAB};strokeColor={C_GROUP_LINE};strokeWidth=2;"
              f"fontSize=19;fontStyle=1;fontColor={C_TEXT};align=left;spacingLeft=14;", x1, y1 - 36, gw, 36, h(inst.title))
    y = y1 + GROUP_PAD
    for c in inst.children:
        c.cx, c.cy = inst.cx, y + c.h / 2
        draw_node(cv, c, None)
        y += c.h + STACK_GAP
    return box


def draw_node(cv: Canvas, inst: Inst, image_b64: str | None) -> str:
    t = inst.type
    x1, y1, x2, y2 = inst.rect
    w, hh = inst.w, inst.h
    if t in SCREEN_TYPES:
        return draw_screen(cv, inst, image_b64)
    if t == "pgroup":
        return draw_pgroup(cv, inst)
    if t == "start":
        return cv.vertex("ellipse;html=1;fillColor=#AFF4C6;strokeColor=#66B98A;strokeWidth=3;fontSize=20;"
                         f"fontColor={C_TEXT};", x1, y1, w, hh, h(inst.title or "Start"))
    if t == "decision":
        return cv.vertex("rhombus;html=1;fillColor=#FFEEBB;strokeColor=#D6C78C;strokeWidth=3;fontSize=18;fontStyle=1;"
                         f"fontColor=#333333;whiteSpace=wrap;", x1, y1, w, hh, h(inst.label))
    if t == "merge":
        return cv.vertex("rhombus;html=1;fillColor=#FFEEBB;strokeColor=#D6C78C;strokeWidth=3;", x1, y1, w, hh)
    fill, stroke = CARD[t]
    title = inst.title or ("End" if t in END_TYPES else "")
    value = f"<b>{h(title)}</b>" + (f"<br>{h(inst.text)}" if inst.text else "")
    dash = "dashed=1;dashPattern=8 6;" if t == "return" else ""
    return cv.vertex(f"rounded=1;arcSize=8;html=1;fillColor={fill};strokeColor={stroke};strokeWidth=3;fontSize=17;{dash}"
                     f"fontColor={C_TEXT};whiteSpace=wrap;align=center;verticalAlign=middle;", x1, y1, w, hh, value)


NOTE_STYLE = (f"rounded=1;arcSize=4;html=1;fillColor=#FFFFFF;strokeColor=#BDBDBD;strokeWidth=2;fontSize={FONT};"
              f"fontColor={C_TEXT};whiteSpace=wrap;align=left;verticalAlign=middle;spacingLeft=12;spacingRight=10;")
DOTTED = "edgeStyle=none;html=1;endArrow=none;dashed=1;dashPattern=2 4;strokeWidth=2;strokeColor=#9E9E9E;"


# A note beside its step, joined to it by a thin dotted line.
def draw_note(cv: Canvas, owner_id: str, owner_rect, rect, text: str):
    nid = cv.vertex(NOTE_STYLE, rect[0], rect[1], rect[2] - rect[0], rect[3] - rect[1], h(text))
    ox, oy = (owner_rect[0] + owner_rect[2]) / 2, (owner_rect[1] + owner_rect[3]) / 2
    nx, ny = (rect[0] + rect[2]) / 2, (rect[1] + rect[3]) / 2
    if abs(ny - oy) >= abs(nx - ox):  # above or below
        a = (ox, owner_rect[3] if ny > oy else owner_rect[1])
        b = (nx, rect[1] if ny > oy else rect[3])
    else:
        a = (owner_rect[2] if nx > ox else owner_rect[0], oy)
        b = (rect[0] if nx > ox else rect[2], ny)
    cv.edge(DOTTED, owner_id, nid, [a, b])


def draw_tags(cv: Canvas, codes: list, x: float, y: float, per: int):
    for n, code in enumerate(codes):
        r, c = divmod(n, per)
        cv.vertex(f"rounded=1;arcSize=14;html=1;fillColor=#E4CBFF;strokeColor=#B38AE0;strokeWidth=3;fontSize=17;"
                  f"fontColor={C_TEXT};", x + c * (TAG_W + 8), y + r * (TAG_H + 8), TAG_W, TAG_H, h(code))


def draw_attachments(cv: Canvas, inst: Inst, ids: dict):
    for blk in inst.blocks:
        kind, side, off, bw, bh, payload = blk
        x1, y1, x2, y2 = block_rect(inst, blk)
        if kind == "question":
            align = "left" if side == "right" else "right" if side == "left" else "center"
            cv.vertex(text_style(FONT, False, align, "middle"), x1, y1, bw, bh, "<br>".join(h(l) for l in wrap(payload, QUESTION_W, FONT)))
        elif kind == "note":
            owner = inst.rect
            if inst.type == "pgroup":
                owner = (owner[0], owner[1] - GROUP_TAB, owner[2], owner[3])
            draw_note(cv, ids[inst.id], owner, (x1, y1, x2, y2), payload)
        else:
            draw_tags(cv, payload, x1, y1, 2)


def edge_style(kind, a, b, p0, p1):
    color, dashed = LINE[kind]

    def rel(anchor, p):
        x1, y1, x2, y2 = anchor.rect
        return (p[0] - x1) / (x2 - x1), (p[1] - y1) / (y2 - y1)

    ex, ey = rel(a, p0)
    nx, ny = rel(b, p1)
    s = (f"edgeStyle=none;rounded=1;arcSize=40;html=1;endArrow=open;endFill=0;endSize=12;strokeWidth=3;"
         f"strokeColor={color};exitX={ex:.4f};exitY={ey:.4f};exitDx=0;exitDy=0;exitPerimeter=0;"
         f"entryX={nx:.4f};entryY={ny:.4f};entryDx=0;entryDy=0;entryPerimeter=0;")
    if dashed:
        s += "dashed=1;dashPattern=8 6;"
    return s


# Picks a spot for the edge label: on a long segment, not on another arrow, away from every node.
def place_label(scene: Scene, e, all_edges, taken: list, rects: list):
    text = e.get("label")
    if not text:
        return None
    lw, lh = tw(text, 17) + 22, 30
    pts = e["pts"]
    segs = []
    for k in range(len(pts) - 1):
        (xa, ya), (xb, yb) = pts[k], pts[k + 1]
        length = abs(xa - xb) + abs(ya - yb)
        horiz = abs(ya - yb) < 0.5
        need = lw + 40 if horiz else lh + 30
        shared = 0
        for o in all_edges:
            if o is e:
                continue
            op = o["pts"]
            for m in range(len(op) - 1):
                if _overlap((xa, ya, xb, yb), (op[m][0], op[m][1], op[m + 1][0], op[m + 1][1])):
                    shared += 1
        segs.append((shared, (0 if horiz else 1, -length), length >= need, k))
    best = None
    src = scene.by_id[e["from"]]
    branches = sum(1 for o in all_edges if o["from"] == e["from"]) > 1
    # an exit of a diamond is named where it starts: the first segment that has room for the label
    near_start = src.type in ("decision", "merge") and branches
    order = (lambda s: (not s[2], s[0], s[3])) if near_start else (lambda s: (not s[2], s[0], s[1]))
    for shared, neg, ok, k in sorted(segs, key=order):
        (xa, ya), (xb, yb) = pts[k], pts[k + 1]
        cx, cy = (xa + xb) / 2, (ya + yb) / 2
        if near_start and k == 0:
            length = abs(xa - xb) + abs(ya - yb)
            t = min(length / 2, (lw / 2 if abs(ya - yb) < 0.5 else lh / 2) + 40)
            horiz = abs(ya - yb) < 0.5
            cx = xa + ((t if xb > xa else -t) if horiz else 0)
            cy = ya + (0 if horiz else (t if yb > ya else -t))
        r = (cx - lw / 2, cy - lh / 2, cx + lw / 2, cy + lh / 2)
        if any(_hit(r, q, 4) for q in rects) or any(_hit(r, q, 2) for q in taken):
            continue
        if any(_seg_in_rect(o, (r[0] - 4, r[1] - 4, r[2] + 4, r[3] + 4)) for o in all_edges if o is not e):
            continue
        best = (cx, cy, r)
        break
    if best is None:
        (xa, ya), (xb, yb) = pts[segs[0][3]], pts[segs[0][3] + 1]
        cx, cy = (xa + xb) / 2, (ya + yb) / 2
        best = (cx, cy, (cx - lw / 2, cy - lh / 2, cx + lw / 2, cy + lh / 2))
    taken.append(best[2])
    return best[0], best[1], lw, lh


# Code tags go beside the arrow that produces them, on the side of the longest free segment, centred on it.
def place_tags(e, all_edges, taken: list, rects: list):
    codes = e.get("codes")
    if not codes:
        return None
    bw, bh = tags_size(len(codes))
    pts = e["pts"]
    segs = []
    for k in range(len(pts) - 1):
        (xa, ya), (xb, yb) = pts[k], pts[k + 1]
        segs.append((abs(xa - xb) + abs(ya - yb), k))
    first = None
    for length, k in sorted(segs, reverse=True):
        (xa, ya), (xb, yb) = pts[k], pts[k + 1]
        cx, cy = (xa + xb) / 2, (ya + yb) / 2
        if abs(xa - xb) < 0.5:   # vertical line: beside it
            cands = [(cx + 20, cy - bh / 2), (cx - 20 - bw, cy - bh / 2)]
        else:
            cands = [(cx - bw / 2, cy - 20 - bh), (cx - bw / 2, cy + 20)]
        for x, y in cands:
            r = (x, y, x + bw, y + bh)
            first = first or r
            if any(_hit(r, q, 4) for q in rects) or any(_hit(r, q, 4) for q in taken):
                continue
            if any(_seg_in_rect(o, (r[0] - 6, r[1] - 6, r[2] + 6, r[3] + 6)) for o in all_edges):
                continue
            taken.append(r)
            return r
    if first:
        taken.append(first)
    return first


def _seg_in_rect(edge, r) -> bool:
    pts = edge["pts"]
    for k in range(len(pts) - 1):
        (xa, ya), (xb, yb) = pts[k], pts[k + 1]
        if min(xa, xb) < r[2] and max(xa, xb) > r[0] and min(ya, yb) < r[3] and max(ya, yb) > r[1]:
            return True
    return False


def _hit(a, b, m=0):
    return a[0] < b[2] + m and a[2] > b[0] - m and a[1] < b[3] + m and a[3] > b[1] - m


def _overlap(s1, s2) -> bool:
    ax1, ay1, ax2, ay2 = s1
    bx1, by1, bx2, by2 = s2
    if abs(ay1 - ay2) < 0.5 and abs(by1 - by2) < 0.5 and abs(ay1 - by1) < 0.5:
        return min(max(ax1, ax2), max(bx1, bx2)) - max(min(ax1, ax2), min(bx1, bx2)) > 1
    if abs(ax1 - ax2) < 0.5 and abs(bx1 - bx2) < 0.5 and abs(ax1 - bx1) < 0.5:
        return min(max(ay1, ay2), max(by1, by2)) - max(min(ay1, ay2), min(by1, by2)) > 1
    return False


def compute_group_rects(scene: Scene):
    for g in scene.groups:
        rs = []
        for m in g["members"]:
            i = scene.by_id[m]
            x1, y1, x2, y2 = i.rect
            rs.append((min(x1 - i.ext["left"], i.cx - i.hover), y1 - i.ext["up"], max(x2 + i.ext["right"], i.cx + i.hover), y2 + i.ext["down"]))
        pad = GROUP_PAD if g.get("frame", True) else 0
        r = (min(q[0] for q in rs) - pad, min(q[1] for q in rs) - pad,
             max(q[2] for q in rs) + pad, max(q[3] for q in rs) + pad)
        g["rect"] = r
        g["note_rect"] = None
        if g.get("note_block"):
            side, bw, bh, _ = g["note_block"]
            cx, cy = (r[0] + r[2]) / 2, (r[1] + r[3]) / 2
            if side == "down":
                g["note_rect"] = (cx - bw / 2, r[3] + NOTE_GAP, cx + bw / 2, r[3] + NOTE_GAP + bh)
            elif side == "up":
                top = r[1] - GROUP_TAB
                g["note_rect"] = (cx - bw / 2, top - NOTE_GAP - bh, cx + bw / 2, top - NOTE_GAP)
            elif side == "left":
                g["note_rect"] = (r[0] - NOTE_GAP - bw, cy - bh / 2, r[0] - NOTE_GAP, cy + bh / 2)
            else:
                g["note_rect"] = (r[2] + NOTE_GAP, cy - bh / 2, r[2] + NOTE_GAP + bw, cy + bh / 2)


# Layout, then routing; where two arrows had to share a line, widens that corridor and tries again.
def lay_out_and_route(scene: Scene):
    extra_gx: dict = {}
    extra_gy: dict = {}
    for _ in range(8):
        scene.layout_fn(extra_gx, extra_gy)
        compute_group_rects(scene)
        route_scene(scene)
        if not scene.grid or not scene.forced:
            return
        widened = False
        for axis, coord in scene.forced:
            gaps, keys, extra = ((scene.gaps_x, scene.gap_keys_x, extra_gx) if axis == "v"
                                 else (scene.gaps_y, scene.gap_keys_y, extra_gy))
            for (lo, hi), key in zip(gaps, keys):
                if lo - 1 <= coord <= hi + 1:
                    if extra.get(key, 0) < 8 * LANE:
                        extra[key] = extra.get(key, 0) + LANE
                        widened = True
                    break
        if not widened:
            return


def render_scene(scene: Scene, title_text: str) -> tuple[str, int, int]:
    cv = Canvas()
    insts = scene.insts
    lay_out_and_route(scene)
    rects = []
    for i in insts:
        x1, y1, x2, y2 = i.rect
        rects.append((x1, y1 - (GROUP_TAB if i.type == "pgroup" else 0), x2, y2))
        rects.extend(block_rect(i, blk) for blk in i.blocks)
    for g in scene.groups:
        if g.get("note_rect"):
            rects.append(g["note_rect"])
    taken: list = []
    label_pos = {id(e): place_label(scene, e, scene.edges, taken, rects) for e in scene.edges}
    tag_pos = {id(e): place_tags(e, scene.edges, taken, rects) for e in scene.edges}
    # bounding box
    xs1 = [min(i.rect[0] - i.ext["left"], i.cx - i.hover) for i in insts]
    ys1 = [i.rect[1] - i.ext["up"] for i in insts]
    xs2 = [max(i.rect[2] + i.ext["right"], i.cx + i.hover) for i in insts]
    ys2 = [i.rect[3] + i.ext["down"] for i in insts]
    for g in scene.groups:
        xs1.append(g["rect"][0]); ys1.append(g["rect"][1] - (GROUP_TAB if g.get("frame", True) else 0))
        xs2.append(g["rect"][2]); ys2.append(g["rect"][3])
        if g.get("note_rect"):
            xs1.append(g["note_rect"][0]); ys1.append(g["note_rect"][1])
            xs2.append(g["note_rect"][2]); ys2.append(g["note_rect"][3])
    for e in scene.edges:
        for x, y in e["pts"]:
            xs1.append(x - 30); xs2.append(x + 30); ys1.append(y - 30); ys2.append(y + 30)
        r = tag_pos[id(e)]
        if r:
            xs1.append(r[0]); ys1.append(r[1]); xs2.append(r[2]); ys2.append(r[3])
    margin = 80
    fx, fy = min(xs1) - margin, min(ys1) - margin
    fw, fh = max(xs2) + margin - fx, max(ys2) + margin - fy
    tab_w = max(520, tw(title_text, 26) + 60)
    cv.vertex(f"rounded=1;arcSize=1;html=1;fillColor={C_BG};strokeColor={C_FRAME};strokeWidth=2;", fx, fy, fw, fh)
    cv.vertex(f"rounded=1;arcSize=10;html=1;fillColor={C_TAB};strokeColor=#B5A8AA;fontSize=26;fontColor={C_TEXT};"
              "align=left;spacingLeft=16;whiteSpace=wrap;", fx, fy - 62, tab_w, 62, h(title_text))
    ids = {}
    for g in scene.groups:
        x1, y1, x2, y2 = g["rect"]
        if not g.get("frame", True):
            ids[g["id"]] = cv.vertex("rounded=0;html=1;fillColor=none;strokeColor=none;", x1, y1, x2 - x1, y2 - y1)
            continue
        ids[g["id"]] = cv.vertex(f"rounded=1;arcSize=2;html=1;fillColor={C_GROUP};strokeColor={C_GROUP_LINE};strokeWidth=2;",
                                 x1, y1, x2 - x1, y2 - y1)
        gw = max(200, tw(g["title"], 19, True) + 40)
        cv.vertex(f"rounded=1;arcSize=14;html=1;fillColor={C_GROUP_TAB};strokeColor={C_GROUP_LINE};strokeWidth=2;"
                  f"fontSize=19;fontStyle=1;fontColor={C_TEXT};align=left;spacingLeft=14;", x1, y1 - 36, gw, 36, h(g["title"]))
    for i in insts:
        b64 = None
        if i.image:
            with open(i.image, "rb") as fp:
                b64 = base64.b64encode(fp.read()).decode()
        ids[i.id] = draw_node(cv, i, b64)
    for e in scene.edges:
        a, b = scene.by_id[e["from"]], scene.by_id[e["to"]]
        cv.edge(edge_style(e["kind"], a, b, e["_p0"], e["_p1"]), ids[a.id], ids[b.id], e["pts"])
    for e in scene.edges:
        pos = label_pos[id(e)]
        if pos:
            cx, cy, lw, lh = pos
            fill = C_BG
            for g in scene.groups:
                if not g.get("frame", True):
                    continue
                gx1, gy1, gx2, gy2 = g["rect"]
                if gx1 < cx < gx2 and gy1 < cy < gy2:
                    fill = C_GROUP
            cv.vertex(text_style(17, False, "center", "middle", fill=fill), cx - lw / 2, cy - lh / 2, lw, lh, h(e["label"]))
        r = tag_pos[id(e)]
        if r:
            draw_tags(cv, e["codes"], r[0], r[1], EDGE_TAGS_PER_ROW)
    for i in insts:
        draw_attachments(cv, i, ids)
    for g in scene.groups:
        if g.get("note_rect"):
            draw_note(cv, ids[g["id"]], g["rect"], g["note_rect"], g["note_block"][3])
    return cv.xml(), int(fw), int(fh + 62)


# ============================================================================ scene builders
SIDE_KEY = {"above": "up", "below": "down", "left": "left", "right": "right"}


def build_flow_scene(flow: Flow, no_screens: bool) -> Scene:
    scene = Scene(flow.title, flow)
    scene.grid = True
    sw = flow.screen_width
    sh = int(round(sw * flow.ratio()))
    for nid, n in flow.nodes.items():
        inst = Inst(nid, n, nid)
        if not no_screens and n.get("type") in SCREEN_TYPES:
            inst.image = flow.image_path(n.get("image"))
        measure(inst, sw, sh)
        scene.add(inst)
    for gid, g in flow.groups.items():
        gd = {"id": gid, "title": g.get("title", gid), "members": list(g.get("nodes", [])),
              "parallel": bool(g.get("parallel")), "extra": {}, "rect": None,
              "compact": bool(g.get("compact")), "anchor": g.get("anchor"), "frame": g.get("frame", True) is not False, "beside": g.get("beside"),
              "gap_x": g.get("gap_x"), "gap_y": g.get("gap_y")}
        if g.get("note"):
            side = SIDE_KEY.get(g.get("note_at", "below"), "down")
            bw, bh = note_size(g["note"])
            gd["note_block"] = (side, bw, bh, g["note"])
            gd["extra"][side] = (bh if side in ("up", "down") else bw) + NOTE_GAP
        scene.groups.append(gd)
        scene.by_id[gid] = GBox(gid, gd, [scene.by_id[m] for m in gd["members"]])
    label_w = {}
    for ei, e in enumerate(flow.edges):
        if e.get("hidden"):
            continue
        ed = {"from": e["from"], "to": e["to"], "label": e.get("label", ""), "kind": flow.kind(ei),
              "exit": e.get("exit"), "entry": e.get("entry"), "via": e.get("via"),
              "exit_at": e.get("exit_at"), "entry_at": e.get("entry_at"),
              "codes": list(e.get("codes") or [])}
        scene.edges.append(ed)
        label_w[id(ed)] = tw(ed["label"], 17) if ed["label"] else 0
    plan_sides(scene)
    grow_for_ports(scene)
    scene.layout_fn = lambda gx, gy: layout_grid(scene, label_w, gx, gy)
    return scene


def build_path_scene(flow: Flow, pid: str, no_screens: bool) -> Scene:
    p = flow.paths[pid]
    scene = Scene(f"{pid}  {p.get('title', '')}".strip(), flow)
    sw = flow.screen_width
    sh = int(round(sw * flow.ratio()))
    steps = [s for s in p["steps"] if flow.ntype(s) != "merge"]
    chains = [flow.resolve(a, b) for a, b in zip(steps, steps[1:])]
    hops = [flow.chain_style(c) for c in chains]
    overrides = p.get("images") or {}
    code_over = p.get("codes") or {}
    for k, nid in enumerate(steps):
        if nid in flow.groups:
            g = flow.groups[nid]
            inst = Inst(f"{nid}#{k}", {"type": "pgroup", "title": g.get("title", nid)}, nid)
            inst.children = [Inst(f"{m}#{k}", flow.nodes[m], m) for m in g.get("nodes", [])]
        else:
            n = flow.nodes[nid]
            inst = Inst(f"{nid}#{k}", n, nid)
            over = overrides.get(nid)
            if isinstance(over, list):
                over = over[steps[:k].count(nid)]
            rel = over or n.get("image")
            if not no_screens and n.get("type") in SCREEN_TYPES:
                inst.image = flow.image_path(rel)
            if n.get("type") in SCREEN_TYPES:
                # a screen that explains codes shows them whenever the scenario reaches it
                inst.codes = list(code_over.get(nid, n.get("codes", [])))
            elif k >= len(hops) or hops[k][1] != "fail":
                inst.codes = []
            elif nid in code_over and n.get("codes"):
                inst.codes = list(code_over[nid])
        inst.question_at = "above"
        inst.codes_at = "below"
        inst.note, inst.note_at = "", "below"   # a step's own note stays in the full flow; the scenario brings its own
        if k == len(steps) - 1 and p.get("note"):
            inst.note = p["note"]
        measure(inst, sw, sh)
        scene.add(inst)
    label_w = {}
    for k, (label, kind) in enumerate(hops):
        # the codes the arrow produces; the scenario may name the ones it takes
        codes = flow.chain_codes(chains[k])
        if codes and steps[k] in code_over:
            codes = [c for c in code_over[steps[k]] if c in codes] or list(code_over[steps[k]])
        scene.edges.append({"from": scene.insts[k].id, "to": scene.insts[k + 1].id, "label": label, "kind": kind,
                            "exit": None, "entry": None, "via": None, "codes": codes})
        label_w[k] = tw(label, 17) if label else 0

    def layout(gx, gy):
        layout_rows(scene, label_w)
        # exits and entries: straight along a row, down and up when the line wraps
        for k, e in enumerate(scene.edges):
            a, b = scene.insts[k], scene.insts[k + 1]
            if abs(a.cy - b.cy) < 1:
                e["exit"], e["entry"] = "right", "left"
            else:
                e["exit"] = "bottom" if a.ext["down"] == 0 else "right"
                e["entry"] = "top" if b.ext["up"] == 0 else "left"
        plan_sides(scene)

    scene.layout_fn = layout
    scene.mapper = lambda c, r: (c, r)
    return scene


# ============================================================================ export
def find_drawio() -> str | None:
    for p in (os.environ.get("KINGS_DRAWIO"), DRAWIO_DEFAULT):
        if p and os.path.exists(p):
            return p
    return shutil.which("drawio") or shutil.which("draw.io")


# The desktop app sometimes fails once and works on the next call, so one failure is retried.
def export_png(drawio: str, png: str, w: int, hh: int) -> bool:
    exe = find_drawio()
    if not exe:
        return False
    scale = min(2.0, math.sqrt(MAX_PIXELS / max(1, w * hh)))
    scale = math.floor(scale * 100) / 100
    return _export_once(exe, drawio, png, scale) or _export_once(exe, drawio, png, scale)


def _export_once(exe: str, drawio: str, png: str, scale: float) -> bool:
    if os.path.exists(png):
        os.remove(png)
    cmd = [exe, "-x", "-f", "png", "-s", str(scale), "-b", "10", "-o", png, drawio]
    try:
        proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    except OSError as exc:
        print(f"PNG export failed: {exc}", file=sys.stderr)
        return False
    # The desktop app can keep running after it wrote the file: wait for the size to settle, then stop it.
    deadline = time.time() + 240
    last, stable = -1, 0
    while time.time() < deadline and proc.poll() is None:
        time.sleep(0.5)
        size = os.path.getsize(png) if os.path.exists(png) else -1
        stable = stable + 1 if size > 0 and size == last else 0
        last = size
        if stable >= 4:
            break
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
    ok = os.path.exists(png) and os.path.getsize(png) > 0
    if not ok:
        err = proc.stderr.read().strip()[:300] if proc.stderr else ""
        print(f"PNG export failed: {err}", file=sys.stderr)
    return ok


# Returns whether the PNG was exported; the .drawio file is written either way.
def write_scene(scene: Scene, title_text: str, out_dir: str, stem: str) -> bool:
    xml, w, hh = render_scene(scene, title_text)
    os.makedirs(out_dir, exist_ok=True)
    drawio = os.path.join(out_dir, f"{stem}.drawio")
    with open(drawio, "w", encoding="utf-8") as fh:
        fh.write(xml)
    png = os.path.join(out_dir, f"{stem}.png")
    if export_png(drawio, png, w, hh):
        print(f"wrote {drawio} and {png}")
        return True
    print(f"wrote {drawio} (no PNG: open it in draw.io to export it)")
    return False


# A missing PNG fails the command, so a script notices; the message says why when draw.io isn't installed.
def finish_export(exported: bool) -> int:
    if exported:
        return 0
    if find_drawio() is None:
        print("error: draw.io desktop app not found; install it or set KINGS_DRAWIO in config.env", file=sys.stderr)
    return 1


# ============================================================================ commands
def precheck(flow: Flow) -> bool:
    errors, _ = check_flow(flow)
    if errors:
        print(f"The flow has {len(errors)} error(s); run `kings user-flow check` for details:", file=sys.stderr)
        for e in errors[:10]:
            print(f"  - {e}", file=sys.stderr)
        return False
    return True


def cmd_draw(flow: Flow, out: str, no_screens: bool) -> int:
    if not precheck(flow):
        return 1
    scene = build_flow_scene(flow, no_screens)
    return finish_export(write_scene(scene, scene.title, out, "flow"))


def cmd_paths(flow: Flow, out: str, only: str | None, no_screens: bool) -> int:
    if not precheck(flow):
        return 1
    ids = list(flow.paths)
    if only:
        want = [s.strip() for s in only.split(",") if s.strip()]
        unknown = [w for w in want if w not in flow.paths]
        if unknown:
            print(f"unknown scenario(s): {', '.join(unknown)}", file=sys.stderr)
            return 1
        ids = want
    exported = True
    for pid in ids:
        scene = build_path_scene(flow, pid, no_screens)
        exported = write_scene(scene, scene.title, out, pid) and exported
    return finish_export(exported)


# Wrong usage prints the usage on stderr and exits 1 (argparse's default is 2).
class UsageParser(argparse.ArgumentParser):
    def error(self, message):
        print(f"error: {message}\n{USAGE}", file=sys.stderr)
        sys.exit(1)

    def print_help(self, file=None):
        print(USAGE, file=file or sys.stdout)


def main(argv=None) -> int:
    ap = UsageParser(prog="kings user-flow", usage=USAGE)
    sub = ap.add_subparsers(dest="cmd", required=True, parser_class=UsageParser)
    sub.add_parser("version")
    for name in ("draw", "paths", "check", "screens"):
        sp = sub.add_parser(name)
        sp.add_argument("flow")
        if name in ("draw", "paths"):
            sp.add_argument("--out", required=True)
            sp.add_argument("--no-screens", action="store_true")
        if name == "paths":
            sp.add_argument("--only")
    args = ap.parse_args(argv)
    if args.cmd == "version":
        print(FORMAT_VERSION)
        return 0
    try:
        flow = Flow.load(args.flow)
        if args.cmd == "check":
            return cmd_check(flow)
        if args.cmd == "screens":
            return cmd_screens(flow)
        if args.cmd == "draw":
            return cmd_draw(flow, args.out, args.no_screens)
        return cmd_paths(flow, args.out, args.only, args.no_screens)
    except FlowError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
