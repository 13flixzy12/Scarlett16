"""Writes src/settings-defs.json from the engine's settings table (crates/larp-game/src/settings.rs):
every game setting the F10 menu offers, with its label, its text and the values it takes, so the
app never offers a value the engine does not read. Run it after the table changes:
    python launcher/tools/gen-settings.py
"""
import json
import re
from pathlib import Path

repo = Path(__file__).resolve().parents[2]
src = (repo / "crates/larp-game/src/settings.rs").read_text(encoding="utf-8")

consts = {}
for name, body in re.findall(r"const (\w+): &\[Choice\] = &\[(.*?)\];", src, re.S):
    consts[name] = re.findall(r'c\("([^"]+)"', body)


def choices(expr):
    expr = expr.strip()
    if expr.startswith("&["):
        return re.findall(r'c\("([^"]+)"', expr)
    return consts.get(expr, [])


defs = []
for m in re.finditer(r'Setting \{\s*key: "([^"]+)",\s*page: Page::(\w+),\s*label: "([^"]+)",\s*about: "((?:[^"\\]|\\.)*)",(.*?)\n    \},', src, re.S):
    key, page, label, about, rest = m.groups()
    ch = re.search(r"choices: (&\[.*?\]|\w+),", rest, re.S)
    when = re.search(r"when: When::(\w+)", rest)
    defs.append({"key": key, "page": page.lower(), "label": label, "about": about.replace('\\"', '"'),
                 "choices": choices(ch.group(1)) if ch else [], "when": when.group(1).lower() if when else ""})
# Their choices are a named list (QUALITY) or one written in place (&[c("0", 0.0), ...]).
for key, label, about, ch, when in re.findall(r'untested\("([^"]+)", "([^"]+)", "([^"]*)", 0x[0-9a-f]+, Kind::\w+, (&\[.*?\]|\w+), When::(\w+)\)', src):
    defs.append({"key": key, "page": "untested", "label": label, "about": about, "choices": choices(ch), "when": when.lower()})

out = repo / "launcher/src/settings-defs.json"
out.write_text(json.dumps(defs, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
print(f"{len(defs)} settings -> {out.relative_to(repo)}")
