#!/usr/bin/python
# -*- coding: UTF-8

# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/. */
#
# Copyright (C: Leibniz Centre for Agricultural Landscape Research (ZALF)

"""Sends MONICA requests in format 2 to a monica-zmq-server (PUSH socket).

A request is a format 2 document, the same as a file for monica-run, with
everything the server can't read itself inline: here the climate CSV as
"text". Includes of parameter sets ({"include": "crops/wheat.json"}) are read
by the server, from its monica-parameters.

    python run-producer.py [server=localhost] [port=6666] [years=1991,1992,...]

sends one request per sowing year (default: one request, the whole climate
file); "custom_id" comes back in the reply as "customId".
"""

import copy
import json
import os
import sys

import zmq

HERE = os.path.dirname(os.path.abspath(__file__))


def run_producer(server=None, port=None, years=None):
    config = {
        "server": server or "localhost",
        "port": port or "6666",
        "request": os.path.join(HERE, "..", "request-min.json"),
        "climate": os.path.join(HERE, "..", "climate-min.csv"),
        "years": years or "",
        "shared_id": None,
    }
    # read commandline args only if script is invoked directly from commandline
    if len(sys.argv) > 1 and __name__ == "__main__":
        for arg in sys.argv[1:]:
            k, v = arg.split("=", 1)
            if k in config:
                config[k] = v
    print("producer config:", config, flush=True)

    with open(config["request"], encoding="utf-8") as f:
        request = json.load(f)
    with open(config["climate"], encoding="utf-8") as f:
        request["climate"]["text"] = f.read()

    context = zmq.Context()
    socket = context.socket(zmq.PUSH)  # pylint: disable=no-member
    socket.connect(f"tcp://{config['server']}:{config['port']}")

    years = [int(y) for y in config["years"].split(",") if y]
    requests = []
    if not years:
        requests.append(dict(request, custom_id={"run": "all years"}))
    for year in years:
        # one season: sown in autumn of `year`, harvested the next summer
        r = copy.deepcopy(request)
        r["run"] = {"start": f"{year}-01-01", "end": f"{year + 1}-09-30"}
        r["custom_id"] = {"sowing_year": year}
        requests.append(r)

    for r in requests:
        if config["shared_id"]:
            r["shared_id"] = config["shared_id"]
        socket.send_json(r)
        print("p: sent request", r["custom_id"], flush=True)

    print("p: done", flush=True)
    return len(requests)


if __name__ == "__main__":
    run_producer()
