"""The output shortcuts (src/monica/io/output-events.jsonc) on the test suites:
every simulation of tests/suites.toml converted to format 2, its output
replaced by the shortcuts, run; the water balance's rows must close.

    MONICA_PARAMETERS=... pixi run python tests/check_shortcuts.py [--monica build/monica-run]

storage(row) - storage(row before) = the inflows - the outflows of the row,
for the daily rows and for the yearly ones (the shortcut's own event), to
1e-6 mm. The other shortcuts must run and write rows. A simulation with an
evapotranspiration module is skipped (its terms aren't MONICA's).

Two cases more, for the terms the suites don't reach: Hohenfinow2 with a
groundwater table at 1.2 m (the groundwater's inflow; capillary rise is
0 with a table) and the intercropping example with shared water use (the
other crop's transpiration) - the first crop's output: the soil is its run's,
the second crop's run has a copy of it, without the fluxes.
"""
import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import tomllib
from pathlib import Path

TESTS = Path(__file__).resolve().parent
sys.path.insert(0, str(TESTS))
import run as suites  # noqa: E402  (tests/run.py: fetching the suites)

INFLOWS = ["water.irrigation", "water.surface_input", "water.capillary_rise_added",
           "water.minimum_moisture_added", "water.groundwater_inflow"]
OUTFLOWS = ["water.runoff", "water.evaporation", "water.evaporation_surface",
            "water.transpiration_soil", "water.shared_transpiration", "water.drainage"]
TOLERANCE = 1e-6


def jsonc(text: str):
    """JSON with // comments and trailing commas (what monica-run convert writes)"""
    out, i, in_str = [], 0, False
    while i < len(text):
        c = text[i]
        if in_str:
            out.append(c)
            if c == "\\":
                out.append(text[i + 1])
                i += 2
                continue
            in_str = c != '"'
        elif c == '"':
            in_str = True
            out.append(c)
        elif text.startswith("//", i):
            while i < len(text) and text[i] != "\n":
                i += 1
            continue
        else:
            out.append(c)
        i += 1
    return json.loads(re.sub(r",(\s*[}\]])", r"\1", "".join(out)))


def sections(path: Path) -> dict[str, list[list[str]]]:
    """the CSV's sections by name: their rows (header, units, data)"""
    out: dict[str, list[list[str]]] = {}
    name = None
    for line in path.read_text().splitlines():
        if line.startswith('"') and line.endswith('"'):
            name = line.strip('"')
            out[name] = []
        elif line.strip() and name is not None:
            out[name].append(line.split(","))
    return out


def balance_problems(rows: list[list[str]], what: str) -> list[str]:
    head, data = rows[0], rows[2:]
    col = {n: i for i, n in enumerate(head)}
    problems = []
    for before, row in zip(data, data[1:]):
        delta = float(row[col["water.storage"]]) - float(before[col["water.storage"]])
        net = sum(float(row[col[n]]) for n in INFLOWS) - sum(float(row[col[n]]) for n in OUTFLOWS)
        if abs(delta - net) > TOLERANCE:
            problems.append(f"{what} {row[0]}: storage {delta:+.9g}, in - out {net:+.9g}")
    return problems


def shortcut_output(file: str) -> dict:
    return {
        "file": file,
        "csv": {"precision": 17},
        "events": [
            "monica:water-balance",
            {"include": "monica:water-balance", "event": "daily", "name": "water-balance-daily"},
            "monica:weather", "monica:crop-daily", "monica:crop-summary",
        ],
    }


def run_and_check(monica: str, doc: dict, work: Path, env: dict, outputs: list[str]) -> tuple[str, list[str]]:
    doc_path = work / "doc.json"
    doc_path.write_text(json.dumps(doc, indent=1))
    r = subprocess.run([monica, str(doc_path)], cwd=work, capture_output=True, text=True, env=env)
    if r.returncode != 0:
        return "error", [f"run: {r.stderr.strip()[-500:]}"]
    problems = []
    if "ignoring output" in r.stderr:
        problems.append("a column was left out: " + r.stderr.split("ignoring output", 1)[1].splitlines()[0])
    for out in outputs:
        s = sections(work / out)
        for name in ["water-balance", "water-balance-daily", "weather", "crop-daily", "crop-summary"]:
            if name not in s:
                problems.append(f"{out}: no section {name}")
        for name in ["water-balance-daily", "water-balance"]:
            if name in s:
                problems += [f"{out}: {p}" for p in balance_problems(s[name], name)]
    return ("failed" if problems else "ok"), problems


def check(monica: str, sim: Path, work: Path, env: dict) -> tuple[str, list[str]]:
    work.mkdir(parents=True, exist_ok=True)
    doc_path = work / "doc.jsonc"
    r = subprocess.run([monica, "convert", str(sim), str(doc_path)], capture_output=True, text=True, env=env)
    if r.returncode != 0:
        return "error", [f"convert: {r.stderr.strip()}"]
    doc = jsonc(doc_path.read_text())
    if doc.get("parameters", {}).get("modules") or doc.get("modules"):
        return "skipped", ["an evapotranspiration/process module"]
    doc["output"] = shortcut_output("out.csv")
    doc.pop("intercrops", None)
    return run_and_check(monica, doc, work, env, ["out.csv"])


def example(name: str) -> dict:
    """a format 2 example of docs/format2, its climate files' paths absolute"""
    path = TESTS.parent / "docs" / "format2" / name
    doc = jsonc(path.read_text())
    files = doc["climate"]["files"]
    doc["climate"]["files"] = [str((path.parent / f).resolve()) for f in ([files] if isinstance(files, str) else files)]
    return doc


def check_groundwater(monica: str, work: Path, env: dict) -> tuple[str, list[str]]:
    work.mkdir(parents=True, exist_ok=True)
    doc = example("hohenfinow2.jsonc")
    doc["site"]["groundwater_information"] = {"depths": {"1991-01-01": 1.2, "1997-12-31": 1.2}}
    doc["output"] = shortcut_output("out.csv")
    status, problems = run_and_check(monica, doc, work, env, ["out.csv"])
    if status != "ok":
        return status, problems
    used = terms_used(work / "out.csv")
    if "water.groundwater_inflow" not in used:
        return "failed", [f"the groundwater terms stay 0 (used: {sorted(used)})"]
    return status, problems


def check_intercropping(monica: str, work: Path, env: dict) -> tuple[str, list[str]]:
    work.mkdir(parents=True, exist_ok=True)
    doc = example("intercropping.jsonc")
    ic = doc["parameters"]["crop_module"]["override"]["intercropping"]
    ic.update({"use_sequential_water_use": False, "use_two_way_sync": False, "use_shared_water_use": True})
    doc["output"] = shortcut_output("first.csv")
    doc["intercrops"][0]["output"] = shortcut_output("second.csv")
    status, problems = run_and_check(monica, doc, work, env, ["first.csv"])
    if status != "ok":
        return status, problems
    used = terms_used(work / "first.csv")
    if "water.shared_transpiration" not in used:
        return "failed", ["the other crop's transpiration stays 0"]
    return status, problems


def terms_used(csv: Path) -> set[str]:
    rows = sections(csv).get("water-balance-daily", [[]])
    return {n for row in rows[2:] for n, v in zip(rows[0], row) if n in INFLOWS + OUTFLOWS and float(v) != 0}


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--monica", default=str(TESTS.parent / "build" / "monica-run"))
    p.add_argument("--work", type=Path, default=TESTS.parent / "build" / "check-shortcuts")
    p.add_argument("--cache", type=Path, default=TESTS / ".suites")
    a = p.parse_args()
    monica = str(Path(a.monica).resolve())
    work = a.work.resolve()  # the runs' working directory is their own
    env = dict(os.environ)
    if "MONICA_PARAMETERS" not in env:
        sys.exit("error: MONICA_PARAMETERS isn't set")

    jobs = []
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        for suite in tomllib.loads((TESTS / "suites.toml").read_text())["suite"]:
            directory = suites.suite_dir(suite, {}, a.cache.resolve())
            manifest = tomllib.loads((directory / suites.MANIFEST).read_text())
            for sim in suites.sim_files(directory, manifest["sims"]):
                name = f"{suite['name']}/{sim.relative_to(directory).with_suffix('').as_posix()}"
                jobs.append((name, pool.submit(check, monica, sim, work / name, env)))
        jobs.append(("groundwater (Hohenfinow2, 1.2 m)", pool.submit(check_groundwater, monica, work / "groundwater", env)))
        jobs.append(("intercropping (shared water use)", pool.submit(check_intercropping, monica, work / "intercropping", env)))
        failed = 0
        for name, future in jobs:
            status, problems = future.result()
            print(f"  {status:7} {name}")
            for problem in problems[:5]:
                print(f"          {problem}")
            failed += status in ("failed", "error")
    print(f"==> {len(jobs)} simulations, {failed} failed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
