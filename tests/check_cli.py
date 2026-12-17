"""The servers' command lines (docs/plan-server-cli.md): every old spelling
gives the same settings as its new one, the deprecated ones warn, the silent
aliases (the underscore names other programs pass) do not.

Runs each program with --print-config (a hidden option: print the parsed
settings and exit) and compares stdout.

    pixi run python tests/check_cli.py [--build build]
"""

import argparse
import os
import subprocess
import sys

# (program, old args, new args, the old one warns)
CASES = [
    # the Docker image's worker (docker/supervisord.conf), with the old control socket
    ("monica-zmq-server", "-i tcp://h:1 -o tcp://h:2 -c tcp://localhost:8899", "--pull tcp://h:1 --push tcp://h:2", True),
    ("monica-zmq-server", "-i tcp://h:1 -o tcp://h:2", "--pull tcp://h:1 --push tcp://h:2", False),
    ("monica-zmq-server", "--input-address a --output-address b", "--input a --output b", False),
    ("monica-zmq-server", "-bi -i tcp://*:1 -bo -o tcp://*:2", "--pull bind:tcp://*:1 --push bind:tcp://*:2", True),
    ("monica-zmq-server", "-ci -i a -co -o b", "--pull connect:a --push connect:b", True),
    ("monica-zmq-server", "-or tcp://x:3", "--push tcp://x:3 --router-out", True),
    ("monica-zmq-server", "-o", "--push", False),
    ("monica-zmq-server", "-p", "--proxy", False),
    ("monica-zmq-server", "--proxy-address a,b", "--proxy a,b", False),
    ("monica-zmq-server", "-s tcp://*:9", "--serve tcp://*:9", False),
    ("monica-zmq-server", "--serve-address tcp://*:9", "--serve=tcp://*:9", False),
    ("monica-zmq-server", "-d", "--log debug", True),
    ("monica-zmq-server", "", "--serve tcp://*:6666", False),
    # the Docker image's proxies
    ("monica-zmq-proxy", "-pps -f 1 -b 2", "--sockets pull-push --frontend 1 --backend 2", True),
    ("monica-zmq-proxy", "-p -f 7788 -b 7777", "--sockets pull-push -f 7788 -b 7777", True),
    ("monica-zmq-proxy", "--frontend-port 1 --backend-port 2", "--frontend 1 --backend 2", False),
    ("monica-zmq-proxy", "-prs", "--sockets pull-router", True),
    ("monica-zmq-proxy", "-fst pull -bst router", "--sockets pull-router", True),
    ("monica-zmq-proxy", "-c 8888 -d", "", True),
    ("monica-zmq-proxy", "", "--sockets router-dealer", False),
    ("monica-capnp-server", "-h 0.0.0.0 -p 7000 --srt tok", "--host 0.0.0.0 --port 7000 --token tok", True),
    ("monica-capnp-server", "--output_srs --srt tok -n N", "--print-sturdy-ref -t tok --name N", False),
    ("monica-capnp-server", "--registrar_sr x --reg_name y", "", True),
    ("monica-capnp-server", "-d", "--log debug", True),
    # the FBP runner's names
    (
        "monica-capnp-fbp-component",
        "--env_in_sr a --config_in_sr b --result_out_sr c",
        "--env-in a --config-in b --result-out c",
        False,
    ),
    ("monica-capnp-fbp-component", "--output_json_default_config", "-O", False),
    ("monica-capnp-fbp-component", "-l debug", "--log debug", True),
    ("monica-capnp-fbp-component", "--log_level info -n x", "--log info", True),
    ("monica-capnp-fbp-component", "-l debug capnp://reader", "capnp://reader --log=debug", True),
]

# (program, args, a part of the error)
ERRORS = [
    ("monica-zmq-server", "--pull a", "--pull needs --push"),
    ("monica-zmq-server", "--serve a --proxy", "one mode"),
    ("monica-zmq-server", "--push bind:a,connect:b", "all bind: or all connect:"),
    ("monica-zmq-server", "--bogus", "unrecognized option '--bogus'"),
    ("monica-zmq-proxy", "-f x", "takes a port number"),
    ("monica-zmq-proxy", "--sockets pull", "--sockets takes"),
    ("monica-capnp-server", "--port", "--port needs a value"),
    ("monica-capnp-fbp-component", "a b", "one port infos reader"),
]


def run(build, program, args):
    exe = os.path.join(build, program + (".exe" if os.name == "nt" else ""))
    cmd = [exe] + args.split() + ["--print-config"]
    return subprocess.run(cmd, capture_output=True, text=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", default="build")
    a = ap.parse_args()

    failed = 0
    for program, old, new, warns in CASES:
        o, n = run(a.build, program, old), run(a.build, program, new)
        problems = []
        if o.returncode != 0 or n.returncode != 0:
            problems.append(f"exit {o.returncode}/{n.returncode}: {o.stderr.strip()} | {n.stderr.strip()}")
        elif o.stdout != n.stdout:
            problems.append(f"settings differ:\n{o.stdout}--- vs ---\n{n.stdout}")
        if ("deprecated" in o.stderr) != warns:
            problems.append(f"expected {'a' if warns else 'no'} deprecation warning, stderr: {o.stderr.strip()!r}")
        if "deprecated" in n.stderr:
            problems.append(f"the new spelling warns: {n.stderr.strip()!r}")
        print(f"{'FAIL' if problems else 'ok  '} {program} {old!r} = {new!r}")
        for p in problems:
            print("     " + p.replace("\n", "\n     "))
        failed += bool(problems)

    for program, args, part in ERRORS:
        r = run(a.build, program, args)
        ok = r.returncode != 0 and part in r.stderr
        print(f"{'ok  ' if ok else 'FAIL'} {program} {args!r} is an error ({part})")
        if not ok:
            print(f"     exit {r.returncode}, stderr: {r.stderr.strip()!r}")
        failed += not ok

    print("PASS" if not failed else f"FAIL: {failed}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
