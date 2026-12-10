"""Sturdy refs in a request's JSON: the server (monica-zmq-server or
monica-capnp-server) reads the climate from a TimeSeries service and the soil
profile from a Profile service itself (run/sturdy_refs.odin,
capnp/sturdy_ref.odin) - C++: INCLUDE_SR_SUPPORT.

This hosts both services (capability_client.py's, float32-rounded data):
the TimeSeries behind a Restorer (capnp://host:port/climate - restore first),
the Profile as a bootstrap (capnp://host:port, no token). Three requests:

  baseline   climate and soil inline (an old env: climateCSV, SoilProfileParameters)
  old env    pathToClimateCSV and SoilProfileParameters as sturdy refs (as the C++ took them)
  format 2   climate.capnp and site.soil_profile as sturdy refs

All three must give byte-identical data.

  python sturdy_ref_services_client.py <zalfmas_capnp_schemas-dir> zmq tcp://host:port MONICA_RUN
  python sturdy_ref_services_client.py <zalfmas_capnp_schemas-dir> capnp <host:port or monicaSR> MONICA_RUN
  python sturdy_ref_services_client.py <zalfmas_capnp_schemas-dir> run - MONICA_RUN

MONICA_RUN: a monica-run, to make the format 2 request (--resolved); with
"run" it also runs them (as format 2 files) and the CSV outputs are compared.
"""

import asyncio
import copy
import json
import os
import subprocess
import sys
import tempfile

SCHEMA_ROOT, MODE, TARGET, MONICA_RUN = sys.argv[1:5]
sys.argv = [sys.argv[0], SCHEMA_ROOT, TARGET]  # what capability_client reads

import capnp  # noqa: E402

import capability_client as cc  # noqa: E402
from _target import open_monica  # noqa: E402

persistence = cc._schemas.persistence

HOST = "127.0.0.1"


class RestorerImpl(persistence.Restorer.Server):
    def __init__(self, caps):
        self.caps = caps
        self.tokens = []

    async def restore(self, localRef, sealedBy, _context, **kwargs):
        token = localRef.text
        self.tokens.append(token)
        _context.results.cap = self.caps[token]


async def serve(bootstrap):
    """-> (server, port): a TwoPartyServer with bootstrap on a free port"""

    async def new_connection(stream):
        await capnp.TwoPartyServer(stream, bootstrap=bootstrap).on_disconnect()

    server = await capnp.AsyncIoStream.create_server(new_connection, HOST, 0)
    return server, server.sockets[0].getsockname()[1]


def format2_of(env):
    """the old env as a format 2 request (monica-run --resolved)"""
    with tempfile.TemporaryDirectory() as d:
        src, dst = os.path.join(d, "env.json"), os.path.join(d, "f2.json")
        json.dump(env, open(src, "w"))
        subprocess.run([MONICA_RUN, "--resolved", dst, src], check=True, capture_output=True)
        return json.load(open(dst))


async def run_monica_run(request):
    """monica-run on the request (as format 2): {"errors", "data": the CSV}"""
    f2 = request if request.get("format") == "monica/2" else format2_of(request)
    with tempfile.TemporaryDirectory() as d:
        out = os.path.join(d, "out.csv")
        f2["output"]["file"] = out
        f2["output"]["write_file"] = True
        path = os.path.join(d, "f2.json")
        json.dump(f2, open(path, "w"))
        proc = await asyncio.create_subprocess_exec(
            MONICA_RUN, path, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE
        )
        stdout, stderr = await proc.communicate()
        if proc.returncode != 0 or not os.path.exists(out):
            return {"errors": [(stderr or stdout).decode(errors="replace").strip()], "data": None}
        return {"errors": [], "data": open(out).read()}


async def ask(monica, request):
    if MODE == "run":
        return await run_monica_run(request)
    if MODE == "zmq":
        import zmq
        import zmq.asyncio

        sock = zmq.asyncio.Context.instance().socket(zmq.REQ)
        sock.connect(TARGET)
        await sock.send_string(json.dumps(request))
        reply = json.loads(await sock.recv_string())
        sock.close()
        return reply
    return await cc.run_once(monica, request)


async def main():
    env, sim_json = cc.base_env()
    elements, rows = cc.read_climate()

    baseline = copy.deepcopy(env)
    baseline["climateCSV"] = cc.climate_csv_text(elements, rows)
    baseline["csvViaHeaderOptions"] = sim_json["climate.csv-options"]

    failures = []

    def check(what, ok):
        print(("ok   " if ok else "FAIL ") + what)
        if not ok:
            failures.append(what)

    async with capnp.kj_loop():
        ts, prof = cc.TimeSeriesImpl(elements, rows), cc.ProfileImpl()
        restorer = RestorerImpl({"climate": ts})
        rserver, rport = await serve(restorer)
        pserver, pport = await serve(prof)
        climate_sr = f"capnp://insecure@{HOST}:{rport}/climate"
        soil_sr = f"capnp://{HOST}:{pport}"

        old = copy.deepcopy(env)
        old["pathToClimateCSV"] = [climate_sr]
        old["csvViaHeaderOptions"] = sim_json["climate.csv-options"]
        old["params"]["siteParameters"]["SoilProfileParameters"] = soil_sr

        f2 = format2_of(baseline)
        f2["climate"].pop("text", None)
        f2["climate"].pop("files", None)
        f2["climate"]["capnp"] = climate_sr
        f2["site"]["soil_profile"] = soil_sr

        monica = None
        if MODE == "capnp":
            _, monica = await open_monica(TARGET, SCHEMA_ROOT)

        r_base = await ask(monica, baseline)
        check("baseline: no errors, data", not r_base.get("errors") and r_base.get("data"))
        r_old = await ask(monica, old)
        check(f"old env with sturdy refs: no errors ({r_old.get('errors')})", not r_old.get("errors"))
        check("old env with sturdy refs: the same data as inline", r_old.get("data") == r_base.get("data"))
        r_f2 = await ask(monica, f2)
        check(f"format 2 with sturdy refs: no errors ({r_f2.get('errors')})", not r_f2.get("errors"))
        check("format 2 with sturdy refs: the same data as inline", r_f2.get("data") == r_base.get("data"))
        check("the TimeSeries restored by token, twice", restorer.tokens == ["climate", "climate"])
        check("range/header/dataT called", sorted(set(ts.calls)) == ["dataT", "header", "range"])
        check("the Profile read twice", prof.calls == ["data", "data"])
        if r_f2.get("data") != r_base.get("data") and r_f2.get("data"):
            cc.diff(r_base, r_f2)

        rserver.close()
        pserver.close()
    sys.exit(1 if failures else 0)


asyncio.run(main())
