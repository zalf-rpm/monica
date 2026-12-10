"""Sends the same simulation as an old env and as a format 2 document to
monica-zmq-server and checks the replies: the same results, each request's
custom id back, and what the server's --old-env policy says about the old env.

Start the server as a REP socket, e.g.

    monica-zmq-server -s tcp://127.0.0.1:6666 [--old-env accept|warn|reject]

make the format 2 document from the env (monica-run resolves it)

    monica-run --resolved f2.json installer/Hohenfinow2/python/test_env.json

and run (pyzmq, e.g. installer/Hohenfinow2/python's pixi environment)

    python zmq_formats_client.py tcp://127.0.0.1:6666 accept|warn|reject env.json f2.json
"""

import json
import sys

import zmq

ADDRESS, POLICY, OLD, NEW = sys.argv[1:5]

old = json.load(open(OLD))
new = json.load(open(NEW))
old["customId"] = {"request": "old"}
new["custom_id"] = {"request": "new"}

socket = zmq.Context().socket(zmq.REQ)
socket.connect(ADDRESS)


def ask(request):
    socket.send_string(json.dumps(request))
    return json.loads(socket.recv_string())


failures = []


def check(what, ok):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures.append(what)


r_new = ask(new)
check("format 2: no errors", not r_new.get("errors"))
check("format 2: custom_id back", r_new.get("customId") == {"request": "new"})
check("format 2: results", len(r_new.get("data", [])) > 0)

r_old = ask(old)
check("old env: customId back", r_old.get("customId") == {"request": "old"})
deprecated = [w for w in r_old.get("warnings", []) if "deprecated" in w]
if POLICY == "reject":
    check("old env refused", any("deprecated" in e for e in r_old.get("errors", [])))
    check("old env: no results", not r_old.get("data"))
else:
    check("old env: no errors", not r_old.get("errors"))
    check("old env: the same results as format 2", r_old.get("data") == r_new.get("data"))
    check(f"old env: deprecation warning only with warn ({POLICY})", bool(deprecated) == (POLICY == "warn"))

nodata = dict(new, custom_id={"nodata": True})
r = ask(nodata)
check("format 2: nodata returns without running", r.get("customId") == {"nodata": True} and not r.get("data"))

sys.exit(1 if failures else 0)
