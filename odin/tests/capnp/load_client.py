"""Sends the Hohenfinow2 fixture to monica-capnp-server many times and reports
the server's resident memory, to see whether a request leaves memory behind
(PERFORMANCE.md O3). Every reply must be the same.

  python load_client.py <zalfmas_capnp_schemas-dir> <host:port or monicaSR> <server-pid> <n> [env.json]

env.json: send this env instead of the fixture (e.g. the ZMQ test env
installer/Hohenfinow2/python/test_env.json, to compare the two servers).
"""

import asyncio
import hashlib
import json
import os
import sys
import time

import capnp
from zalfmas_common.model import monica_io

from _target import open_monica

SCHEMA_ROOT, TARGET, PID, N = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
ENV_PATH = sys.argv[5] if len(sys.argv) > 5 else None
CHECKPOINTS = {1, 2, 10, 50, 100, 200, 400, 600, 800, 1000, N}


FIXTURE = os.path.abspath(
    os.path.join(os.path.dirname(__file__), "..", "..", "..", "installer", "Hohenfinow2")
)


def build_env():
    # as run_client.py (which runs on import)
    def load(name):
        with open(os.path.join(FIXTURE, name)) as f:
            return json.load(f)

    sim_json = load("sim-min.json")
    env = monica_io.create_env_json_from_json_config(
        {"crop": load("crop-min.json"), "site": load("site-min.json"), "sim": sim_json, "climate": ""}
    )
    env["csvViaHeaderOptions"] = sim_json["climate.csv-options"]
    env["pathToClimateCSV"] = os.path.join(FIXTURE, "climate-min.csv")
    env["customId"] = "capnp-load"
    return env


def rss_mb():
    with open(f"/proc/{PID}/status") as f:
        for line in f:
            if line.startswith("VmRSS"):
                return int(line.split()[1]) / 1024
    return float("nan")


async def main():
    if ENV_PATH:
        with open(ENV_PATH) as f:
            env = f.read()
    else:
        env = json.dumps(build_env())
    replies = set()
    async with capnp.kj_loop():
        s, monica = await open_monica(TARGET, SCHEMA_ROOT)
        t0 = time.time()
        for i in range(1, N + 1):
            req = monica.run_request()
            rest = req.env.rest.as_struct(s.common.StructuredText)
            rest.value = env
            rest.type = "json"
            res = await req.send()
            value = res.result.as_struct(s.common.StructuredText).value
            replies.add(hashlib.md5(value.encode()).hexdigest())
            if i in CHECKPOINTS:
                ms = (time.time() - t0) / i * 1000
                print(f"{i:5d} requests  RSS {rss_mb():7.1f} MB  {ms:6.1f} ms/req  distinct replies {len(replies)}", flush=True)


asyncio.run(main())
