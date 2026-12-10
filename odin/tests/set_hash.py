"""A parameter set's content hash, as MONICA's servers compute it
(monica/run/set_cache.odin): the sha256 of the set's canonical dump.

A request may then give the set as {"sha256": set_hash(the_set)} - see
how-to-use.md, "The servers: parameter sets by hash". The canonical dump is
jsonx's `dump`: object keys sorted, ", " between items, ": " after a key,
integers as they are, other numbers as "%.17g", strings with \\ \" \b \f \n \r
\t escaped and the other characters below 0x20 as \\u00xx, everything else as
it is (UTF-8).

    python set_hash.py FILE.json   # the hash of the JSON in FILE

For clients: zalfmas_common.model.monica_format2 (the same, with SetsByHash).
"""

import hashlib
import json
import math
import sys

_ESCAPES = {"\\": "\\\\", '"': '\\"', "\b": "\\b", "\f": "\\f", "\n": "\\n", "\r": "\\r", "\t": "\\t"}


def _string(s):
    out = ['"']
    for ch in s:
        if ch in _ESCAPES:
            out.append(_ESCAPES[ch])
        elif ord(ch) < 0x20:
            out.append("\\u%04x" % ord(ch))
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def canonical_dump(v):
    if v is None:
        return "null"
    if v is True:
        return "true"
    if v is False:
        return "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        return "%.17g" % v if math.isfinite(v) else "null"
    if isinstance(v, str):
        return _string(v)
    if isinstance(v, (list, tuple)):
        return "[" + ", ".join(canonical_dump(x) for x in v) + "]"
    if isinstance(v, dict):
        keys = sorted(v, key=lambda k: k.encode("utf-8"))
        return "{" + ", ".join(_string(k) + ": " + canonical_dump(v[k]) for k in keys) + "}"
    raise TypeError(f"not JSON: {v!r}")


def set_hash(v):
    return hashlib.sha256(canonical_dump(v).encode("utf-8")).hexdigest()


# where a request has parameter sets (a list of them: the soil profile)
_PARAMETERS = ("simulation", "crop_module", "environment", "soil_moisture", "soil_organic",
               "soil_temperature", "soil_transport")
_CROP_PARTS = ("species", "cultivar", "residue")


def _crop_slots(crop):
    if isinstance(crop, dict):
        for k in _CROP_PARTS:
            yield crop, k
        if isinstance(crop.get("perennial_phase"), dict):
            for k in ("species", "cultivar"):
                yield crop["perennial_phase"], k


def set_slots(doc):
    """(container, key) of each parameter set in a format 2 request: the
    parameters, the soil profile, the crops' parts (library and inline), the
    fertilizers (library and inline)."""
    for k in _PARAMETERS:
        yield doc.get("parameters", {}), k
    yield doc.get("site", {}), "soil_profile"
    lib = doc.get("library", {})
    for crop in lib.get("crops", {}).values():
        yield from _crop_slots(crop)
    for k in ("mineral_fertilizers", "organic_fertilizers"):
        for id_ in lib.get(k, {}):
            yield lib[k], id_
    rotations = [doc.get("rotation", [])] + [r.get("rotation", []) for r in doc.get("rotations", [])]
    for rot in rotations:
        for cm in rot:
            for ws in cm.get("worksteps", []):
                yield from _crop_slots(ws.get("crop"))
                if "fertilizer" in ws:
                    yield ws, "fertilizer"


def _is_full(v):
    return isinstance(v, list) or (isinstance(v, dict) and "include" not in v and "sha256" not in v)


def by_hash(doc, server_has):
    """The request with every set whose hash is in server_has as
    {"sha256": ...} (doc is changed). Returns {hash: set} of all the request's
    sets sent in full or by hash - after a reply without "unknown_hashes", the
    server has them all; with it, send the request again with those sets in
    full (resend)."""
    sets = {}
    for container, key in list(set_slots(doc)):
        v = container.get(key)
        if not _is_full(v):
            continue
        h = set_hash(v)
        sets[h] = v
        if h in server_has:
            container[key] = {"sha256": h}
    return sets


def resend(doc, sets, unknown):
    """The request again with the sets of the unknown hashes in full."""
    for container, key in list(set_slots(doc)):
        v = container.get(key)
        if isinstance(v, dict) and v.get("sha256") in unknown and "override" not in v:
            container[key] = sets[v["sha256"]]


if __name__ == "__main__":
    print(set_hash(json.load(open(sys.argv[1], encoding="utf-8"))))
