#!/usr/bin/env python3
"""Collects the interface strings from the SwiftUI sources into Resources/Localizable.xcstrings (String Catalog).
English is the source language; the catalog is the starting point for later translations. Run after changing UI text."""
import json, pathlib, re, sys
root = pathlib.Path(__file__).resolve().parent.parent
calls = r'(?:Text|Button|Label|Toggle|TextField|Picker|Section|Menu|CommandMenu|navigationTitle|help|confirmationDialog|alert)'
pat = re.compile(calls + r'\(\s*"((?:[^"\\]|\\.)*)"')
keys = {}
for f in sorted((root / "Sources/Lorewright").glob("*.swift")):
    for m in pat.finditer(f.read_text()):
        k = m.group(1)
        if not k.strip() or "\\(" in k: continue       # interpolated strings get their own keys later
        k = k.replace('\\"', '"').replace("\\n", "\n")
        keys.setdefault(k, set()).add(f.name)
cat = {"sourceLanguage": "en", "version": "1.0",
       "strings": {k: {"comment": "Used in " + ", ".join(sorted(v)), "extractionState": "manual"} for k, v in sorted(keys.items())}}
out = root / "Resources/Localizable.xcstrings"
out.write_text(json.dumps(cat, indent=2, ensure_ascii=False) + "\n")
print(f"{len(keys)} strings -> {out.relative_to(root)}")
