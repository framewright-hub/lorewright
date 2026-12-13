#!/usr/bin/env python3
"""Checks WCAG contrast of the Atlas Teal palette (Sources/Lorewright/Theme.swift) in light and dark mode.
Text pairs must reach 4.5:1. Exit 1 when one does not."""
import pathlib, re, sys
src = (pathlib.Path(__file__).resolve().parent.parent / "Sources/Lorewright/Theme.swift").read_text()
col = {}
for m in re.finditer(r'static let (\w+?)(?:NS)?\s*=\s*(?:Color\(nsColor:\s*)?(?:NSColor)?\.lw\(0x([0-9A-Fa-f]{6}),\s*0x([0-9A-Fa-f]{6})\)', src):
    col[m.group(1)] = (m.group(2), m.group(3))
def lum(h):
    c = [int(h[i:i+2], 16) / 255 for i in (0, 2, 4)]
    c = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
def ratio(a, b):
    la, lb = sorted((lum(a), lum(b)), reverse=True); return (la + 0.05) / (lb + 0.05)
fg = ["text", "text2", "text3", "accent", "danger", "draft"]
bg = ["card", "side", "canvas", "accentBg", "draftBg"]
pairs = [(f, b) for f in fg for b in bg if not (f == "draft" and b != "draftBg") and not (b == "draftBg" and f not in ("draft", "text"))]
pairs += [("onHero", "hero"), ("onLamp", "lamp"), ("onNav", "nav"), ("onNav", "navSel"), ("onNav2", "nav"), ("onNav2", "navSel"), ("onHero2", "hero")]
bad = 0
for mode, i in (("light", 0), ("dark", 1)):
    for f, b in pairs:
        if f not in col or b not in col: continue
        r = ratio(col[f][i], col[b][i])
        if r < 4.5: bad += 1
        print(f"{mode:5} {f:7} on {b:9} {r:5.2f}:1 {'ok' if r >= 4.5 else 'TOO LOW'}")
print(f"{bad} pair(s) below 4.5:1"); sys.exit(1 if bad else 0)
