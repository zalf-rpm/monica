#!/usr/bin/python
# -*- coding: UTF-8

# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/. */
#
# Copyright (C: Leibniz Centre for Agricultural Landscape Research (ZALF)

"""Collects the results of a monica-zmq-server (PULL socket) and writes each
output event of each reply as a CSV file.

    python run-consumer.py [server=localhost] [port=7777] [count=1] [out=out]

leaves after `count` replies (what run-producer.py sent).
"""

import csv
import json
import os
import sys

import zmq
from zalfmas_common.model import monica_io

HERE = os.path.dirname(os.path.abspath(__file__))


def file_part(custom_id):
    """A reply's customId as part of a file name: {"sowing_year": 1991} -> sowing_year-1991"""
    if isinstance(custom_id, dict):
        return "_".join(f"{k}-{v}" for k, v in custom_id.items()).replace(" ", "-")
    return str(custom_id)


def run_consumer(server=None, port=None, count=1, out=None):
    config = {
        "server": server or "localhost",
        "port": port or "7777",
        "count": str(count),
        "out": out or os.path.join(HERE, "out"),
        "shared_id": None,
    }
    if len(sys.argv) > 1 and __name__ == "__main__":
        for arg in sys.argv[1:]:
            k, v = arg.split("=", 1)
            if k in config:
                config[k] = v
    print("consumer config:", config, flush=True)
    os.makedirs(config["out"], exist_ok=True)

    context = zmq.Context()
    if config["shared_id"]:
        socket = context.socket(zmq.DEALER)  # pylint: disable=no-member
        socket.setsockopt(zmq.IDENTITY, config["shared_id"].encode())  # pylint: disable=no-member
    else:
        socket = context.socket(zmq.PULL)  # pylint: disable=no-member
    socket.connect(f"tcp://{config['server']}:{config['port']}")

    received = 0
    failed = 0
    while received < int(config["count"]):
        msg = socket.recv_json()
        received += 1
        name = file_part(msg.get("customId", received))
        print(f"c: received result {received} customId: {json.dumps(msg.get('customId'))}", flush=True)
        for w in msg.get("warnings", []):
            print("c:   warning:", w, flush=True)
        if msg.get("errors"):
            failed += 1
            print("c:   errors:", msg["errors"], flush=True)
            continue

        for section in msg.get("data", []):
            results = section.get("results", [])
            output_ids = section.get("outputIds", [])
            event = section.get("origSpec", "").replace('"', "")
            path = os.path.join(config["out"], f"{name}_{event}.csv")
            with open(path, "w", newline="", encoding="utf-8") as f:
                writer = csv.writer(f, delimiter=",")
                for row in monica_io.write_output_header_rows(
                    output_ids, include_header_row=True, include_units_row=True, include_time_agg=False
                ):
                    writer.writerow(row)
                for row in monica_io.write_output_obj(output_ids, results):
                    writer.writerow(row)
            print("c:   wrote", path, flush=True)

    print(f"c: done, {received} results ({failed} with errors)", flush=True)
    return failed


if __name__ == "__main__":
    sys.exit(1 if run_consumer() else 0)
