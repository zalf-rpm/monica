"""Sends Env messages to monica-zmq-server many times and reports the server's
resident memory, to see whether a request leaves memory behind
(docs/performance.md O3). With two envs they alternate; every env must always get
the same reply, and different envs different ones.

Start the server as a REP socket, e.g.

    monica-zmq-server -s tcp://127.0.0.1:6666

and run (pyzmq from examples/Hohenfinow2/python's pixi environment, Linux:
the server's memory is read from /proc)

    python zmq_load_client.py tcp://127.0.0.1:6666 <server-pid> <n> env.json [env2.json]

examples/Hohenfinow2/python/test_env.json is such an env.
"""

import hashlib
import json
import sys
import time

import zmq

ADDRESS, PID, N = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
ENVS = [open(p, "rb").read() for p in sys.argv[4:6]]
CHECKPOINTS = {1, 2, 10, 50, 100, 200, 400, 600, 800, 1000, 1500, N}


def rss_mb():
    with open(f"/proc/{PID}/status") as f:
        for line in f:
            if line.startswith("VmRSS"):
                return int(line.split()[1]) / 1024
    return float("nan")


socket = zmq.Context().socket(zmq.REQ)
socket.connect(ADDRESS)
replies = [set() for _ in ENVS]
t0 = time.time()
for i in range(1, N + 1):
    k = i % len(ENVS)
    socket.send(ENVS[k])
    replies[k].add(hashlib.md5(socket.recv()).hexdigest())
    if i in CHECKPOINTS:
        ms = (time.time() - t0) / i * 1000
        distinct = ",".join(str(len(r)) for r in replies)
        print(f"{i:5d} requests  RSS {rss_mb():7.1f} MB  {ms:6.1f} ms/req  distinct replies per env {distinct}", flush=True)
socket.send(json.dumps({"type": "finish"}).encode())
socket.recv()
ok = all(len(r) == 1 for r in replies) and len(set().union(*replies)) == len(ENVS)
print("OK" if ok else "FAILED - an env got different replies, or two envs the same one")
sys.exit(0 if ok else 1)
