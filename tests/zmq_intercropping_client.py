"""Sends an intercropping simulation (a format 2 document with intercrops) to
monica-zmq-server and checks the reply: both crops' outputs as
{"1": ..., "2": ...} (as the C++ zmq server replied for intercropping), each
with results, no errors and the request's custom id,
the same results for the same request again, and a single output without
the intercrops.

Start the server as a REP socket, e.g.

    monica-zmq-server -s tcp://127.0.0.1:6666

make the document (monica-run resolves it; from examples/Hohenfinow2)

    monica-run --resolved ic.json sim-min-ic.json

and run (pyzmq, e.g. examples/Hohenfinow2/python's pixi environment)

    python zmq_intercropping_client.py tcp://127.0.0.1:6666 ic.json
"""

import json
import sys

import zmq

ADDRESS, DOC = sys.argv[1:3]

doc = json.load(open(DOC))
doc["custom_id"] = {"request": "ic"}

socket = zmq.Context().socket(zmq.REQ)
socket.connect(ADDRESS)

failures = []


def check(what, ok):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures.append(what)


def ask(request):
    socket.send_string(json.dumps(request))
    return json.loads(socket.recv_string())


r = ask(doc)
check("reply: {\"1\": ..., \"2\": ...}", sorted(r) == ["1", "2"])
for side in ("1", "2"):
    out = r.get(side, {})
    check(f"{side}: no errors", not out.get("errors"))
    check(f"{side}: custom_id back", out.get("customId") == {"request": "ic"})
    check(f"{side}: results", any(d.get("results") for d in out.get("data", [])))

# the same again: the same results (the two runs' threads don't change them)
r2 = ask(doc)
check("a second request: the same results", r2 == r)

# without intercrops: a single output, as before
single = {k: v for k, v in doc.items() if k != "intercrops"}
r_single = ask(single)
check("without intercrops: a single output", "data" in r_single and "1" not in r_single)
check("without intercrops: different results for crop 1",
      r_single.get("data") != r.get("1", {}).get("data"))

if failures:
    print(f"{len(failures)} failed")
    sys.exit(1)
print("all ok")
