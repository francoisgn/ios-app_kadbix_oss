#!/usr/bin/env python3
"""Build the README diagrams as .excalidraw files (light + dark).

Usage: python3 docs/diagrams/gen.py [OUTDIR]   (default: this folder)
Writes functional (what happens to a vault file) and architecture (what Kadbix
is made of), each as NAME.excalidraw and NAME-dark.excalidraw. Layout as code:
fixed coordinates, fixed seeds, so a second run gives the same files.
"""

import json
import pathlib
import random
import sys

LIGHT = {"bg": "#ffffff", "ink": "#1e1e1e", "muted": "#6b737c", "stop": "#c92a2a"}
DARK = {"bg": "#0d1117", "ink": "#d0d7de", "muted": "#8b949e", "stop": "#ff8787"}
# light fill -> dark fill (same hue, low luminance)
FILLS = {
    "blue": ("#a5d8ff", "#1b3a57"),
    "green": ("#b2f2bb", "#1d4428"),
    "teal": ("#c3fae8", "#143f37"),
    "red": ("#ffc9c9", "#562525"),
    "violet": ("#d0bfff", "#35275c"),
    "yellow": ("#ffec99", "#4a3f12"),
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

    def frame(self, x, y, w, h, title, size=22, stroke="muted", width=2, indent=14):
        el = self.box(x, y, w, h, fill="none", stroke=stroke, width=width)
        self.text(x + indent, y + 10, title, size=size, color=stroke)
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
    """The path of a vault file: opened, checked, used, saved back."""
    s = Scene(dark)
    s.text(40, 20, "Kadbix: how your vault reaches you, and goes back", size=30)
    s.note(40, 64, "solid: Kadbix, on your device · dashed: outside the app", size=20)

    left, w = 140, 400  # the main column
    right, rw = 640, 260  # what stops the path
    mid = left + w // 2

    def step(y, label, fill, h=84):
        return s.box(left, y, w, h, label, fill=fill)

    def stop(y, label, h=84):
        return s.box(right, y, rw, h, label, fill="red", stroke="stop")

    file = s.box(left, 110, w, 84, "Your .kdbx file\nin the Files app, where you keep it", fill="gray", dashed=True)
    vaults = step(244, "My Vaults\npick the file once, it stays listed", "blue")
    unlock = step(378, "Unlock\npassword, key file or biometrics", "blue")
    check = step(512, "Check\nright key? file intact?", "yellow")
    use = step(646, "Vault open, in memory\nbrowse, copy, generate, edit", "green")
    save = step(780, "Save\non tap, on leaving, on auto-lock", "blue")
    verify = step(914, "Check before writing\nnew bytes valid? file unchanged since?", "yellow")
    backup = step(1048, "Back up the previous version\nprivate folder, on this device", "teal")
    replace = step(1182, "Replace the file\nthen read it back: saved", "green")

    refused = stop(512, "Not opened\nKadbix says why")
    locked = s.box(right, 646, rw, 84, "Locked\nby you, or by itself", fill="violet")
    kept = stop(914, "Not saved\nyour file is untouched")

    chain = (file, vaults, unlock, check, use, save, verify, backup, replace)
    for a, b in zip(chain, chain[1:]):
        s.arrow([(mid, a["y"] + a["height"]), (mid, b["y"])], start=a, end=b)
    s.text(mid + 14, 608, "yes", size=18)
    s.text(mid + 14, 1010, "yes", size=18)
    s.arrow([(left + w, 554), (right, 554)], start=check, end=refused, color="stop")
    s.text(left + w + 36, 522, "no", size=18, color="stop")
    s.arrow([(left + w, 688), (right, 688)], start=use, end=locked)
    s.arrow([(left + w, 956), (right, 956)], start=verify, end=kept, color="stop")
    s.text(left + w + 36, 924, "no", size=18, color="stop")
    # The file goes back where it came from.
    s.arrow([(left, 1224), (70, 1224), (70, 152), (left, 152)], start=replace, end=file)
    s.text(40, 1290, "The same file, in the same place: no account, no server of ours.", size=20, color="muted")
    return s.doc()


def architecture(dark):
    """Folders of this repository, and what they use outside it."""
    s = Scene(dark)
    s.text(40, 20, "Kadbix: what it is made of", size=30)
    s.note(40, 64, "solid: in this repository · dashed: outside it", size=20)

    s.frame(40, 110, 600, 590, "App/  the iPhone and iPad app")
    views = s.box(60, 160, 560, 84, "Views/ · DesignSystem/\nSwiftUI screens", fill="blue")
    model = s.box(60, 294, 560, 84, "Model/ · Library/\nlist of vaults, open vault, edits, saves", fill="blue")
    guard = s.box(130, 428, 230, 110, "Security/ · Generator/\nbiometrics, auto-lock,\nclipboard, passwords", fill="violet", size=18)
    storage = s.box(390, 428, 230, 110, "Storage/\ncoordinated reads\nand writes", fill="teal")
    s.box(130, 590, 400, 84, "AutoFill/\nplaceholder: refuses every request", fill="gray")

    s.frame(40, 750, 600, 400, "Packages/KDBXKit/  the engine, no UI", indent=64)
    database = s.box(60, 804, 300, 110, "Database/\nread, edit and write\nthe KDBX format", fill="green")
    writer = s.box(390, 804, 230, 110, "Storage/\nverified save,\nbackups", fill="teal")
    crypto = s.box(60, 964, 560, 84, "Crypto/ · Keys/\nkey derivation, ciphers, key files", fill="yellow")
    s.note(60, 1068, "Written from the facts in docs/specs/:\nno code copied from another app.", size=20)

    ci = s.box(40, 1200, 600, 84, ".github/workflows/\ntests on Linux and macOS, security scans", fill="gray")

    s.arrow([(340, 244), (340, 294)], start=views, end=model)
    s.arrow([(245, 378), (245, 428)], start=model, end=guard)
    s.arrow([(505, 378), (505, 428)], start=model, end=storage)
    s.arrow([(84, 378), (84, 804)], start=model, end=database)
    s.arrow([(575, 538), (575, 804)], start=storage, end=writer)
    s.arrow([(390, 859), (360, 859)], start=writer, end=database)
    s.arrow([(210, 914), (210, 964)], start=database, end=crypto)

    files = s.box(720, 428, 240, 110, "Files app\nand the storage\nyou chose", fill="gray", dashed=True)
    s.arrow([(620, 483), (720, 483)], both=True, start=storage, end=files)
    backend = s.box(720, 951, 240, 110, "Apple crypto\non the device,\nswift-crypto on Linux", fill="gray", dashed=True)
    s.arrow([(620, 1006), (720, 1006)], start=crypto, end=backend)
    harness = s.box(720, 1187, 240, 110, "Belayline\nshared checks,\nanother repository", fill="gray", dashed=True)
    s.arrow([(640, 1242), (720, 1242)], start=ci, end=harness)
    return s.doc()


def main():
    out = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parent
    for name, fn in (("functional", functional), ("architecture", architecture)):
        for dark, suffix in ((False, ""), (True, "-dark")):
            text = json.dumps(fn(dark), indent=1) + "\n"
            (out / f"{name}{suffix}.excalidraw").write_text(text, encoding="utf-8")


if __name__ == "__main__":
    main()
