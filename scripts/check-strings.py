#!/usr/bin/env python3
"""Fails if a text in the app has no Arabic, or a translation is no longer used.
Usage: scripts/check-strings.py DERIVED_DATA (after a build)."""
import json, pathlib, sys

root = pathlib.Path(__file__).resolve().parent.parent
catalog = json.loads((root / "Resources/Localizable.xcstrings").read_text())["strings"]
used = set()
for file in pathlib.Path(sys.argv[1]).glob("**/Contacty.build/**/*.stringsdata"):
    for table in json.loads(file.read_text()).get("tables", {}).values():
        used |= {entry["key"] for entry in table}
# Formats such as "%@ · %@" have no words to translate.
used = {k for k in used if any(c.isalpha() for c in k.replace("%lld", "").replace("%@", ""))} | {", "}
missing = sorted(k for k in used if "ar" not in catalog.get(k, {}).get("localizations", {}))
unused = sorted(set(catalog) - used)
for k in missing: print("No Arabic:", repr(k))
for k in unused: print("Not used:", repr(k))
if not used - {", "}: sys.exit("No build found. Build first.")
if missing or unused: sys.exit(1)
print(f"✓ All {len(used)} texts are in English and Arabic.")
