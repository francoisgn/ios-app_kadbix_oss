#!/usr/bin/env python3
"""Writes the App Store set files (JSON) of Kadbix, one per device and language (LOT-054).

usage: layout.py <captures folder> <output folder>

<captures>/<device>/<lang>/<screen>.png is a native capture; <screen>.txt next to it is the accessibility tree that
XCUITest printed at the same moment. The close-ups are placed from the element frames of that tree, so a capture that is
taken again needs no hand-made coordinates. The set files are rendered by the owner's `appstore-visuals` tooling.
"""

import json
import re
import sys
from pathlib import Path

TEXT = {
    "en": {
        "tag": "Your keys. Your files.",
        "hero": "Your .kdbx vaults on iPhone and iPad.<br>Open source, no account.",
        "vaults": ("All your <b>vaults</b>", "Pinned on top, sorted your way."),
        "files": ("Your files stay<br><b>where they are</b>", ""),
        "unlock": ("Password<br><b>+ key file</b>", ""),
        "unlock_note": "Kadbix remembers where<br>the key file is, never its content.",
        "copied": ("Copied, cleared<br>in <b>1 minute</b>", ""),
        "gen": ("<b>137 bits.</b><br>Very strong.", ""),
        "phrase": ("Or a <b>phrase</b><br>to remember", ""),
        "claims_title": "Nothing to <b>hide</b>",
        "claims": [
            ("Open source", "Anyone can read the code."),
            ("No account", "No server: only your files."),
            ("No tracking", "No analytics, no ads."),
            ("Checked saves", "Each save is read back, with a backup."),
        ],
        "kicker": "KDBX password manager",
        "main": "Personal.kdbx",
        "password": "Password",
        "code": "One-Time Code",
        "keyfile": "Key File",
        "strength": "Very Strong",
    },
    "fr": {
        "tag": "Vos clés. Vos fichiers.",
        "hero": "Vos coffres .kdbx sur iPhone et iPad.<br>Code ouvert, sans compte.",
        "vaults": ("Tous vos <b>coffres</b>", "Épinglés en tête, triés à votre façon."),
        "files": ("Vos fichiers<br>restent <b>chez vous</b>", ""),
        "unlock": ("Mot de passe<br><b>+ fichier clé</b>", ""),
        "unlock_note": "Kadbix retient l’emplacement<br>du fichier clé, jamais son contenu.",
        "copied": ("Copié, effacé<br>en <b>1 minute</b>", ""),
        "gen": ("<b>137 bits.</b><br>Très fort.", ""),
        "phrase": ("Ou une <b>phrase</b><br>à retenir", ""),
        "claims_title": "Rien à <b>cacher</b>",
        "claims": [
            ("Code ouvert", "Chacun peut lire le code."),
            ("Aucun compte", "Pas de serveur : seulement vos fichiers."),
            ("Aucun pistage", "Ni statistiques, ni publicité."),
            ("Vérifié, sauvegardé", "Chaque enregistrement est relu, avec une copie de secours."),
        ],
        "kicker": "Gestionnaire de mots de passe KDBX",
        "main": "Personnel.kdbx",
        "password": "Mot de passe",
        "code": "Code à usage unique",
        "keyfile": "Fichier clé",
        "strength": "Très fort",
    },
}

# w, h: Apple's size. px: capture pixels per point. k: text scale. shot: x, y, width. radius: corners of the frame.
DEVICES = {
    "iphone": {"w": 1320, "h": 2868, "px": 3, "k": 1.0, "shot": (180, 730, 960), "radius": 142, "cap": 180},
    "ipad": {"w": 2064, "h": 2752, "px": 2, "k": 1.4, "shot": (102, 790, 1860), "radius": 34, "cap": 170},
    "duo": {"w": 2853, "h": 2007, "px": 3, "k": 1.0, "shot": (426, 500, 2000), "radius": 90, "cap": 130},
}
FONTS = [
    {"family": "Inter", "pkg": "inter", "weights": [400, 600, 800]},
    {"family": "JetBrains Mono", "pkg": "jetbrains-mono", "weights": [400]},
]


ZOOM = {"iphone": 1.28, "ipad": 1.07, "duo": 1.14}
# Where the keyboard of the unlock screen starts to fade, in canvas pixels.
FADE = {"iphone": 1800, "ipad": 2000, "duo": 1180}
CAPTURE_WIDTH = {"iphone": 1320, "ipad": 2064, "duo": 2852}
FRAME = r"\{\{(-?[\d.]+), (-?[\d.]+)\}, \{(-?[\d.]+), (-?[\d.]+)\}\}"


def frames_of(tree: Path, label: str) -> list[tuple[float, ...]]:
    """Frames (points) of the elements whose label or identifier starts with `label`."""
    found = []
    exact = rf"(label|identifier|placeholderValue): '{re.escape(label)}\W"
    for line in tree.read_text(encoding="utf-8").splitlines():
        if re.search(exact, line):
            hit = re.search(FRAME, line)
            if hit:
                found.append(tuple(float(v) for v in hit.groups()))
    if not found:
        sys.exit(f"{tree}: no element '{label}'")
    return found


class Layout:
    def __init__(self, captures: Path, device: str, lang: str) -> None:
        self.d, self.t, self.lang, self.device = DEVICES[device], TEXT[lang], lang, device
        self.prefix = "inner-" if device == "duo" else ""
        self.folder = captures / device / lang

    def tree(self, screen: str) -> Path:
        return self.folder / f"{self.prefix}{screen}.txt"

    def caption(self, title: str, sub: str) -> list[dict]:
        k, top = self.d["k"], self.d["cap"]
        size = round(128 * k)
        html = f'<h1 style="top:{top}px;font-size:{size}px;letter-spacing:{-4 * k:.0f}px">{title}</h1>'
        if sub:
            lines = title.count("<br>") + 1
            html += f'<h2 style="top:{top + round(size * 1.05 * lines + 40 * k)}px;font-size:{round(54 * k)}px">{sub}</h2>'
        return [{"type": "html", "html": html}]

    def shot(self, screen: str) -> dict:
        x, y, w = self.d["shot"]
        return {"type": "shot", "src": screen, "x": x, "y": y, "w": w}

    def loupe(self, screen: str, box: tuple[float, ...], zoom: float, shot: tuple[int, int, int] | None = None) -> dict:
        """Close-up of `box` (points) over the place it comes from, `zoom` times the size it has in the shot."""
        x, y, w = shot or self.d["shot"]
        px, scale = self.d["px"], (w - 32) / CAPTURE_WIDTH[self.device]
        bx, by, bw, bh = (v * px for v in box)
        width, height = round(bw * scale * zoom), round(bh * scale * zoom)
        left = x + 16 + (bx + bw / 2) * scale - width / 2
        top = y + 16 + (by + bh / 2) * scale - height / 2
        return {
            "type": "loupe", "src": screen, "x": round(left), "y": round(top), "w": width, "h": height,
            "cx": round(bx), "cy": round(by), "cw": round(bw),
        }

    def cells(self, screen: str) -> list[tuple[float, ...]]:
        pattern = re.compile(rf"\bCell, 0x\w+, {FRAME}")
        text = self.tree(screen).read_text(encoding="utf-8")
        return [tuple(float(v) for v in m.groups()) for m in pattern.finditer(text)]

    def cell_of(self, screen: str, label: str, last: str | None = None) -> tuple[float, ...]:
        """The list cell that holds the element `label`; with `last`, the cells from that one to the one of `last`."""
        element = max(frames_of(self.tree(screen), label), key=lambda f: f[2])
        holding = [
            c for c in self.cells(screen)
            if c[0] <= element[0] + 1 and element[0] + element[2] <= c[0] + c[2] + 1
            and c[1] <= element[1] + 1 and element[1] + element[3] <= c[1] + c[3] + 1
        ]
        if not holding:
            sys.exit(f"{self.tree(screen)}: no cell around '{label}'")
        cell = min(holding, key=lambda c: c[2] * c[3])
        if last is None:
            return cell
        end = self.cell_of(screen, last)
        return (cell[0], cell[1], cell[2], end[1] + end[3] - cell[1])

    def strength(self) -> tuple[float, ...]:
        """The strength meter, with room under its text: its cell ends right below."""
        x, y, w, h = self.cell_of("gen", self.t["strength"])
        return (x, y + 4, w, h + 8)

    def series(self) -> list[dict]:
        t, k = self.t, self.d["k"]
        zoom = ZOOM[self.device]
        copied = self.cell_of("copied", t["password"], t["code"])
        out = [{"items": self.hero()}]
        out.append({"items": self.caption(*t["vaults"]) + [self.shot("vaults")]})
        out.append({"items": self.caption(*t["files"]) + [self.shot("vaults"), self.loupe("vaults", self.cell_of("vaults", t["main"]), zoom)]})
        out.append({"items": self.unlock()})
        out.append({"items": self.caption(*t["copied"]) + [self.shot("copied"), self.loupe("copied", copied, zoom)]})
        out.append({"items": self.caption(*t["gen"]) + [self.shot("gen"), self.loupe("gen", self.strength(), zoom)]})
        out.append({"items": self.caption(*t["phrase"]) + [self.shot("phrase")]})
        out.append({"items": self.claims(k)})
        style = f"<style>.f .device{{border-radius:{self.d['radius']}px}}</style>"
        out[0]["items"].insert(0, {"type": "html", "html": style})
        return out

    def unlock(self) -> list[dict]:
        field, key = (self.cell_of("unlock", self.t[k]) for k in ("password", "keyfile"))
        zoom = ZOOM[self.device]
        return [
            *self.caption(*self.t["unlock"]), self.shot("unlock"), self.loupe("unlock", field, zoom),
            self.loupe("unlock", key, zoom), *self.fade(self.t["unlock_note"]),
        ]

    def fade(self, note: str) -> list[dict]:
        """The bottom of the shot melts into the background (the keyboard is not the subject); a note takes its place."""
        w, h, k = self.d["w"], self.d["h"], self.d["k"]
        start = FADE[self.device]
        return [
            {"type": "html", "x": 0, "y": start, "w": w, "h": h - start, "html": "",
             "style": "background:linear-gradient(180deg,rgba(11,12,15,0),#0B0C0F 18%);"},
            {"type": "html", "html": f'<div class="note" style="bottom:{round(190 * k)}px;font-size:{round(58 * k)}px">{note}</div>'},
        ]

    def hero(self) -> list[dict]:
        t = self.t
        if self.device == "duo":
            html = (f'<div class="lockup" style="font-size:330px"><img src="{{icon}}"><div><div class="n">Kadbix</div>'
                    f'<div class="t">{t["tag"]}</div><div class="s">{t["hero"]}</div></div></div>')
            return [{"type": "html", "x": 0, "y": 0, "w": 2853, "h": 2007, "style": "display:flex;align-items:center;justify-content:center;", "html": html}]
        scale = ' style="top:760px"' if self.device == "iphone" else ' style="zoom:1.32;top:400px"'
        return [{"type": "html", "html": f'<div class="hero"{scale}><img src="{{icon}}"><div class="n">Kadbix</div>'
                 f'<div class="t">{t["tag"]}</div><div class="s">{t["hero"]}</div></div>'}]

    def claims(self, k: float) -> list[dict]:
        t = self.t
        rows = "".join(f"<div><strong>{a}</strong><span>{b}</span></div>" for a, b in t["claims"])
        style = {
            "iphone": "",
            "ipad": ' style="zoom:1.18;top:440px;left:150px;right:150px"',
            "duo": ' style="top:470px;left:220px;right:220px;display:grid;grid-template-columns:1fr 1fr"',
        }[self.device]
        bottom = {"iphone": 190, "ipad": 150, "duo": 150}[self.device]
        return [*self.caption(t["claims_title"], ""), {"type": "html", "html": f'<div class="tags"{style}>{rows}</div>'
                f'<div class="sig" style="bottom:{bottom}px;font-size:{round(68 * k)}px"><img src="{{icon}}">Kadbix</div>'}]

    def assets(self) -> list[dict]:
        t = self.t
        gen = (2190, 330, 800)
        strength = self.loupe("gen", self.strength(), 1.3, gen)
        return [
            {
                "id": "header", "kind": "header", "class": "jaune", "w": 3840, "h": 1646, "safe": [1097, 493, 1646, 661],
                "items": [
                    {"type": "wall", "rows": 20, "cols": 16, "seed": 7},
                    {"type": "html", "html": '<img class="bigkey" src="{img:key-light}" style="left:-1050px;top:-477px;width:2600px">'},
                    {"type": "shot", "src": "vaults", "x": 2880, "y": 110, "w": 900},
                    {"type": "html", "x": 1097, "y": 493, "w": 1646, "h": 661, "safe": True, "style": "font-size:270px",
                     "html": f'<div class="lockup"><img src="{{img:key-dark}}"><div><div class="n">Kadbix</div><div class="t">{t["tag"]}</div></div></div>'},
                ],
            },
            {
                "id": "search", "kind": "search", "class": "jaune", "w": 3840, "h": 2560, "safe": [836, 765, 2168, 1030],
                "items": [
                    {"type": "wall", "rows": 30, "cols": 16, "seed": 11},
                    {"type": "html", "html": '<img class="bigkey" src="{img:key-light}" style="left:-1500px;top:-120px;width:2800px;opacity:.9">'},
                    {"type": "shot", "src": "vaults", "x": 3120, "y": 520, "w": 700},
                    {"type": "shot", "src": "gen", "x": gen[0], "y": gen[1], "w": gen[2]},
                    strength,
                    {"type": "html", "x": 836, "y": 765, "w": 1230, "h": 1030, "safe": True, "style": "justify-content:flex-start",
                     "html": f'<div class="stack"><div class="lockup" style="font-size:150px"><img src="{{img:key-dark}}"><div class="n">Kadbix</div></div>'
                     f'<div class="head" style="font-size:186px;margin-top:80px">{t["tag"].replace(". ", ".<br>", 1)}</div>'
                     f'<div class="kicker" style="font-size:66px;margin-top:64px">{t["kicker"]}</div></div>'},
                ],
            },
        ]

    def spec(self) -> dict:
        screens = ["vaults", "unlock", "copied", "gen", "phrase"]
        base = "docs/assets/icon"
        spec = {
            "_doc": f"Kadbix, App Store, {self.device}, {self.lang}. Written by design/appstore/layout.py: do not edit.",
            "theme": "nuit", "fonts": FONTS, "icon": f"{base}/kadbix.png",
            "images": {"key-dark": f"{base}/kadbix-dark.png", "key-light": f"{base}/kadbix.png"},
            "captures": {s: str((self.folder / f"{self.prefix}{s}.png").resolve()) for s in screens},
            "series": {"id": "screenshot", "w": self.d["w"], "h": self.d["h"], "frames": self.series()},
        }
        if self.device == "iphone":
            spec["assets"] = self.assets()
        return spec


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    captures, out = Path(sys.argv[1]), Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    for device in DEVICES:
        for lang in TEXT:
            if not Layout(captures, device, lang).tree("copied").is_file():
                print(f"warn {device}-{lang}: no complete captures, skipped")
            else:
                target = out / f"{device}-{lang}.json"
                target.write_text(json.dumps(Layout(captures, device, lang).spec(), ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
                print(f"ok {target}")


if __name__ == "__main__":
    main()
