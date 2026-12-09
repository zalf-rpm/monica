"""Parameter sets by hash with monica-zmq-server: a request with every set
by hash to a server that has none of them gets them listed as
"unknown_hashes", the request again with those in full runs, and then the
request by hash gives the same results.

Start a fresh server as a REP socket, e.g.

    monica-zmq-server -s tcp://127.0.0.1:6666 [--set-cache-mb 0]

and run with a format 2 request (monica-run --resolved f2.json ENV makes one
from an env; pyzmq, e.g. installer/Hohenfinow2/python's pixi environment)

    python zmq_hashes_client.py tcp://127.0.0.1:6666 cache|no-cache f2.json

(no-cache: the server was started with --set-cache-mb 0 - every hash stays
unknown).
"""

import copy
import json
import os
import sys

import zmq

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from set_hash import by_hash, resend  # noqa: E402

ADDRESS, MODE, REQUEST = sys.argv[1:4]
doc = json.load(open(REQUEST))
doc["custom_id"] = "hashes"

socket = zmq.Context().socket(zmq.REQ)
socket.connect(ADDRESS)
failures = []


def ask(request):
    text = json.dumps(request)
    socket.send_string(text)
    return json.loads(socket.recv_string()), len(text)


def check(what, ok):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures.append(what)


# everything by hash: the server knows none of them
first = copy.deepcopy(doc)
sets = by_hash(first, server_has=set(by_hash(copy.deepcopy(doc), set())))
r, size_by_hash = ask(first)
check(f"{len(sets)} sets by hash: all unknown", sorted(r.get("unknown_hashes", [])) == sorted(sets))
check("unknown: an error, no results", bool(r.get("errors")) and not r.get("data"))
check("unknown: custom_id back", r.get("customId") == "hashes")

# again with those in full
resend(first, sets, set(r.get("unknown_hashes", [])))
r_full, size_full = ask(first)
check("in full: no errors, results", not r_full.get("errors") and len(r_full.get("data", [])) > 0)
check("in full: no unknown_hashes", "unknown_hashes" not in r_full)

# by hash again
second = copy.deepcopy(doc)
by_hash(second, server_has=set(sets))
r2, _ = ask(second)
if MODE == "cache":
    check("by hash: no errors", not r2.get("errors"))
    check("by hash: the same results as in full", r2.get("data") == r_full.get("data"))
else:
    check("no cache: all unknown again", sorted(r2.get("unknown_hashes", [])) == sorted(sets))

# an override on a set by hash
third = copy.deepcopy(doc)
by_hash(third, server_has=set(sets))
third["parameters"]["simulation"]["override"] = {"use_secondary_yields": True}
r3, _ = ask(third)
if MODE == "cache":
    check("by hash with an override: no errors", not r3.get("errors"))

print(f"request: {size_full} bytes in full, {size_by_hash} by hash")
sys.exit(1 if failures else 0)
