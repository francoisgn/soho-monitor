#!/usr/bin/env python3
"""Build the two README diagrams of SoHo Monitor as .excalidraw scenes, light and dark.

Usage: python3 docs/diagrams/gen.py [OUTDIR]   (default: this folder)
Writes functional (from your configuration to the cards) and architecture (what the app is made of). Layout as code:
fixed coordinates and seeds, a second run gives the same files. Then run render.py (see README.md).
claude-usage.excalidraw is not built here: it is edited by hand on excalidraw.com.
"""

import json
import os
import random
import sys

LIGHT = {"bg": "#ffffff", "ink": "#1e1e1e", "muted": "#6b737c", "claude": "#d97757", "stop": "#c92a2a"}
DARK = {"bg": "#0d1117", "ink": "#d0d7de", "muted": "#8b949e", "claude": "#d97757", "stop": "#ff8787"}
# light fill -> dark fill (same hue, low luminance)
FILLS = {
    "blue": ("#a5d8ff", "#1b3a57"),
    "green": ("#b2f2bb", "#1d4428"),
    "teal": ("#c3fae8", "#143f37"),
    "red": ("#ffc9c9", "#562525"),
    "violet": ("#d0bfff", "#35275c"),
    "yellow": ("#ffec99", "#4a3f12"),
    "claude": ("#f9d9cb", "#5c2f1f"),
    "gray": ("#e9ecef", "#262c33"),
    "none": ("transparent", "transparent"),
}
EXCALIFONT = 5
CHAR_W = 0.5  # average glyph width / font size, enough to size free text


class Scene:
    def __init__(self, dark):
        self.dark = dark
        self.pal = DARK if dark else LIGHT
        self.els = []
        self.n = 0
        self.rnd = random.Random(42)

    def _base(self, kind, x, y, w, h, **kw):
        self.n += 1
        el = {
            "id": f"{kind[:2]}{self.n}",
            "type": kind,
            "x": x,
            "y": y,
            "width": w,
            "height": h,
            "angle": 0,
            "strokeColor": self.pal["ink"],
            "backgroundColor": "transparent",
            "fillStyle": "solid",
            "strokeWidth": 2,
            "strokeStyle": "solid",
            "roughness": 1,
            "opacity": 100,
            "groupIds": [],
            "frameId": None,
            "roundness": None,
            "seed": self.rnd.randint(1, 2**31 - 1),
            "version": 1,
            "versionNonce": self.rnd.randint(1, 2**31 - 1),
            "isDeleted": False,
            "boundElements": [],
            "updated": 1,
            "link": None,
            "locked": False,
        }
        el.update(kw)
        self.els.append(el)
        return el

    def text(self, x, y, s, size=20, align="left", w=None, color=None, container=None, valign="top"):
        lines = s.split("\n")
        h = len(lines) * size * 1.25
        if w is None:
            w = max(len(line) for line in lines) * size * CHAR_W
        return self._base(
            "text",
            x,
            y,
            w,
            h,
            text=s,
            originalText=s,
            fontSize=size,
            fontFamily=EXCALIFONT,
            textAlign=align,
            verticalAlign=valign,
            containerId=container,
            lineHeight=1.25,
            autoResize=True,
            strokeColor=self.pal.get(color, color) or self.pal["ink"],
        )

    def note(self, x, y, s, size=18, color="muted"):
        return self.text(x, y, s, size=size, color=color)

    def box(self, x, y, w, h, label="", fill="gray", size=20, dashed=False, ellipse=False, stroke=None, width=2):
        el = self._base(
            "ellipse" if ellipse else "rectangle",
            x,
            y,
            w,
            h,
            backgroundColor=FILLS[fill][1 if self.dark else 0],
            strokeStyle="dashed" if dashed else "solid",
            strokeWidth=width,
            strokeColor=self.pal.get(stroke, stroke) or self.pal["ink"],
            roundness=None if ellipse else {"type": 3},
        )
        if label:
            th = (label.count("\n") + 1) * size * 1.25
            t = self.text(
                x + 6, y + (h - th) / 2, label, size=size, align="center", w=w - 12, container=el["id"], valign="middle"
            )
            el["boundElements"].append({"type": "text", "id": t["id"]})
        return el

    def frame(self, x, y, w, h, title, size=22, stroke="muted", width=2):
        el = self.box(x, y, w, h, fill="none", dashed=True, stroke=stroke, width=width)
        self.text(x + 14, y + 10, title, size=size, color=stroke)
        return el

    def arrow(self, pts, both=False, dashed=False, start=None, end=None, color=None):
        x0, y0 = pts[0]
        rel = [[px - x0, py - y0] for px, py in pts]
        xs = [p[0] for p in rel]
        ys = [p[1] for p in rel]
        el = self._base(
            "arrow",
            x0,
            y0,
            max(xs) - min(xs),
            max(ys) - min(ys),
            points=rel,
            lastCommittedPoint=None,
            startArrowhead="arrow" if both else None,
            endArrowhead="arrow",
            elbowed=False,
            strokeStyle="dashed" if dashed else "solid",
            strokeColor=self.pal.get(color, color) or self.pal["ink"],
            roundness={"type": 2} if len(pts) == 2 else None,
            startBinding=None,
            endBinding=None,
        )
        for key, tgt in (("startBinding", start), ("endBinding", end)):
            if tgt is not None:
                el[key] = {"elementId": tgt["id"], "focus": 0, "gap": 4}
                tgt["boundElements"].append({"type": "arrow", "id": el["id"]})
        return el

    def doc(self):
        return {
            "type": "excalidraw",
            "version": 2,
            "source": "https://excalidraw.com",
            "elements": self.els,
            "appState": {"viewBackgroundColor": self.pal["bg"], "gridSize": None},
            "files": {},
        }


def functional(dark):
    """Who does what: you describe, the app checks and measures, the panel shows."""
    s = Scene(dark)
    s.text(40, 20, "SoHo Monitor: how your figures reach your desktop", size=30)
    s.note(40, 66, "solid = the app, dashed = yours or outside it")

    you = s.box(40, 116, 230, 96, "You\nset it up once", fill="blue", ellipse=True)
    cfg = s.box(350, 116, 240, 96, "config.yaml\ncategories, accounts,\nNAS and UniFi hosts", fill="gray", dashed=True)
    s.arrow([(270, 164), (350, 164)], start=you, end=cfg)

    valid = s.box(350, 280, 240, 84, "Is the file valid?\nchecked every 2 s", fill="yellow")
    bad = s.box(680, 280, 230, 84, "The error is shown,\nthe last valid file stays", fill="red", size=18)
    s.arrow([(470, 212), (470, 280)], start=cfg, end=valid)
    s.arrow([(590, 322), (680, 322)], start=valid, end=bad, color="stop")
    s.text(622, 292, "no", size=18, color="stop")

    seen = s.box(350, 432, 240, 84, "Is the panel\non screen?", fill="yellow")
    rest = s.box(680, 432, 230, 84, "The app rests: only a\nrare disk scan", fill="gray", size=18)
    s.arrow([(470, 364), (470, 432)], start=valid, end=seen)
    s.text(482, 386, "yes", size=18)
    s.arrow([(590, 474), (680, 474)], start=seen, end=rest)
    s.text(622, 444, "no", size=18)

    sources = (
        ("Disk\nsize of each of\nyour categories", "teal", False),
        ("CPU and memory\nread from macOS\nonce a second", "teal", False),
        ("Claude plan usage\nvia Claude Code,\nno prompt sent", "claude", True),
        ("Synology NAS\ncertificate checked,\nKeychain password", "violet", True),
        ("UniFi network\ncertificate checked,\nKeychain API key", "violet", True),
    )
    boxes = []
    s.arrow([(470, 516), (470, 570), (137, 570), (137, 612)], start=seen)
    for i, (label, fill, outside) in enumerate(sources):
        x = 40 + i * 225
        boxes.append(s.box(x, 612, 195, 104, label, fill=fill, size=18, dashed=outside))
    for i in (1, 2, 3):
        s.arrow([(137 + i * 225, 570), (137 + i * 225, 612)], end=boxes[i])
    s.arrow([(470, 570), (1037, 570), (1037, 612)], end=boxes[4])
    s.text(482, 530, "yes: measure and ask", size=18)

    menu = s.box(40, 790, 195, 110, "Menu bar\nfree disk space,\npanel, rescan", fill="green", size=18)
    panel = s.box(
        265, 790, 870, 110, "Desktop panel\none glass card per source\na failed reading says why on its card", fill="green"
    )
    s.arrow([(110, 716), (110, 790)], start=boxes[0], end=menu)
    s.arrow([(190, 716), (300, 790)], start=boxes[0], end=panel)
    for i in (1, 2, 3, 4):
        s.arrow([(137 + i * 225, 716), (137 + i * 225, 790)], start=boxes[i], end=panel)

    look = s.box(350, 962, 240, 96, "You\nglance, hover, click", fill="blue", ellipse=True)
    s.arrow([(470, 900), (470, 962)], start=panel, end=look)
    s.arrow([(137, 900), (137, 1010), (350, 1010)], start=menu, end=look)
    return s.doc()


def architecture(dark):
    """Folders of the repository on the left, what each one talks to on the right."""
    s = Scene(dark)
    s.text(40, 20, "SoHo Monitor: what it is made of", size=30)
    s.note(40, 66, "solid = in this repository, dashed = outside it")

    s.box(40, 110, 570, 800, fill="none", stroke="muted")
    s.text(58, 122, "this repository", size=20, color="muted")

    app = s.box(330, 166, 260, 104, "Sources/SohoMonitor\nSwiftUI app: menu bar,\ndesktop panel, cards", fill="green", size=18)
    core = s.box(330, 340, 260, 396, fill="teal")
    s.text(336, 352, "Sources/\nSohoMonitorCore", size=20, align="center", w=248)
    s.text(336, 404, "tested library, no UI", size=16, align="center", w=248)
    folders = (
        ("Config/", "reads the YAML with Yams"),
        ("Disk/  System/", "scans and live samples"),
        ("Secrets/", "NAS password, UniFi key"),
        ("Synology/ UniFi/ Network/", "read-only clients"),
        ("Claude/", "one refresh per profile"),
    )
    rows = [444 + i * 58 for i in range(5)]
    for y, (name, what) in zip(rows, folders):
        s.text(346, y, name, size=18)
        s.text(346, y + 23, what, size=16)
    helper = s.box(330, 800, 260, 90, "Helpers/claude-usage\nNode script, Agent SDK", fill="claude", size=18)
    s.arrow([(460, 270), (460, 340)], start=app, end=core)
    s.text(472, 292, "imports", size=18)
    s.arrow([(460, 736), (460, 800)], start=core, end=helper)
    s.text(472, 754, "runs with node", size=18)

    bundle = s.box(84, 166, 190, 104, "scripts/\nbundle-app.sh\nsigned .app", fill="blue", size=18)
    tests = s.box(84, 486, 190, 104, "Tests/\nSwift Testing,\nrecorded answers", fill="blue", size=18)
    ci = s.box(84, 800, 190, 90, ".github/workflows\nlint, test, bundle", fill="yellow", size=18)
    s.arrow([(274, 218), (330, 218)], start=bundle, end=app)
    s.arrow([(274, 538), (330, 538)], start=tests, end=core)
    s.arrow([(179, 800), (179, 590)], start=ci, end=tests)
    s.arrow([(84, 845), (62, 845), (62, 218), (84, 218)], start=ci, end=bundle)

    outside = (
        (270, "Your files\nconfig.yaml, scan cache", "gray", True),
        (372, "macOS\ndu, diskutil, simctl,\nkernel counters", "gray", False),
        (474, "macOS Keychain", "violet", True),
        (576, "Synology NAS\nDSM Web API, HTTPS", "violet", False),
        (678, "UniFi console\nlocal API, HTTPS", "violet", False),
    )
    for (y, label, fill, both), row in zip(outside, (*rows[:4], rows[3])):
        t = s.box(690, y, 230, 86, label, fill=fill, size=18, dashed=True)
        s.arrow([(590, row + 20), (690, y + 43)], both=both, start=core, end=t)
    claude = s.box(690, 792, 230, 106, "Claude Code, installed\nasks claude.ai for\nthe plan usage", fill="claude", size=18, dashed=True)
    s.arrow([(590, 845), (690, 845)], start=helper, end=claude)

    bely = s.box(84, 966, 420, 70, "Belayline, another repository\nreusable workflows, agent rules", fill="gray", size=18, dashed=True)
    s.arrow([(179, 890), (179, 966)], start=ci, end=bely)
    s.text(192, 922, "calls", size=18)
    return s.doc()


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
    for name, fn in (("functional", functional), ("architecture", architecture)):
        for dark, suffix in ((False, ""), (True, "-dark")):
            with open(os.path.join(out, f"{name}{suffix}.excalidraw"), "w") as f:
                json.dump(fn(dark), f, indent=1)
                f.write("\n")


if __name__ == "__main__":
    main()
