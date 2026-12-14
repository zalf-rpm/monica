"""Checks format 2's JSON Schema (docs/format2/monica-format2.schema.json, written
by `monica-run --schema`, monica/run/format2_schema.odin): it is a valid
draft-07 schema, and the example documents in docs/format2/ and the release's
projects (examples/format2/projects: .jsonc and .json files with a
"format" key; the others are included sections or old formats) are valid
under it.

That the file is what the code writes is a unit test (format2_test.odin).

    pixi run check-format2-schema      (from the repository root; fetches jsonschema once)
"""
import glob
import json
import re
import sys

import jsonschema


def without_comments(text):
    """.jsonc -> JSON: comments and trailing commas out (not inside strings)"""
    out, i, n, in_str = [], 0, len(text), False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if c == "\\":
                out.append(text[i + 1])
                i += 2
                continue
            if c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
        elif text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
            continue
        elif text.startswith("/*", i):
            i = text.index("*/", i) + 2
            continue
        out.append(c)
        i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


def main():
    schema = json.load(open("docs/format2/monica-format2.schema.json", encoding="utf-8"))
    jsonschema.Draft7Validator.check_schema(schema)
    validator = jsonschema.Draft7Validator(schema)
    bad = checked = 0
    paths = sorted(glob.glob("docs/format2/*.jsonc"))
    for ext in ("jsonc", "json"):
        paths += sorted(glob.glob(f"examples/format2/projects/**/*.{ext}", recursive=True))
    for path in paths:
        doc = json.loads(without_comments(open(path, encoding="utf-8").read()))
        if not isinstance(doc, dict) or doc.get("format") != "monica/2":
            continue  # an included section
        checked += 1
        for e in validator.iter_errors(doc):
            # the deepest reason, not "is not valid under any of the given schemas"
            deepest = max([e, *e.context], key=lambda x: len(list(x.absolute_path)))
            print(f"{path}: {'/'.join(map(str, deepest.absolute_path))}: {deepest.message[:300]}")
            bad += 1
    if bad:
        sys.exit(1)
    print(f"ok: the schema is valid, {checked} example documents are valid under it")


main()
