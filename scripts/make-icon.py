#!/usr/bin/env python3
"""Split docs/icon/contacty-icon.svg (drawn in VectorCraft) into the layers of Resources/AppIcon.icon."""
import json, pathlib, re

root = pathlib.Path(__file__).resolve().parent.parent
svg = (root / "docs/icon/contacty-icon.svg").read_text()
assets = root / "Resources/AppIcon.icon/Assets"
defs = re.search(r"<defs>.*?</defs>", svg, re.S).group()
shapes = {m[2]: m[1] for m in re.finditer(r'(<(?:rect|path|circle|ellipse) id="([\w-]+)"[^>]*/>)', svg)}
layers = {"person": ["head", "shoulders", "line"], "front": ["front"], "tabs": ["tab-1", "tab-2", "tab-3"], "back": ["back"]}

for old in assets.glob("*.svg"):
    old.unlink()
for name, parts in layers.items():
    art = "\n".join(re.sub(r' opacity="[^"]*"', "", shapes[p]) for p in parts)
    gradients = defs if "url(#" in art else ""
    (assets / f"{name}.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n{gradients}\n{art}\n</svg>\n')

def layer(name, **more): return {"image-name": f"{name}.svg", "name": name, **more}
def group(*layers, shadow, translucency, **more):
    return {"layers": list(layers), "shadow": {"kind": "neutral", "opacity": shadow},
            "translucency": {"enabled": translucency > 0, "value": translucency}, **more}

icon = {
    "fill": {"linear-gradient": ["srgb:0.20784,0.76471,0.65882,1.00000", "srgb:0.02353,0.32941,0.37255,1.00000"]},
    "groups": [
        group(layer("person", glass=False, **{"fill-specializations": [
            {"value": "automatic"}, {"appearance": "dark", "value": {"solid": "srgb:0.93000,1.00000,0.98000,1.00000"}}]}), shadow=0, translucency=0),
        group(layer("front"), shadow=0.5, translucency=0, specular=True),
        group(layer("tabs"), shadow=0.4, translucency=0.2),
        group(layer("back", opacity=0.55), shadow=0.3, translucency=0.5),
    ],
    "supported-platforms": {"squares": "shared"},
}
(root / "Resources/AppIcon.icon/icon.json").write_text(json.dumps(icon, indent=2) + "\n")
