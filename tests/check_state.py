"""A saved state continues a run exactly (src/monica/run/state.odin,
docs/how-to-use.md): Hohenfinow2 straight through, to a save day with
serialized_state.save.at_end, and from the day after with load.at_start - the
rows from that day on must be the straight run's, and the first part must not
change by saving. The state holds the model and the run around it (the crop
rotation's position, the worksteps' records, the outputs in progress), so the
save day can be any day: between crops, mid-season, in an automatic sowing's
window, before an automatic harvest.

    python tests/check_state.py --monica build/monica-run --work build/check-state

Three simulations: sim-min (MONICA's own: AutomaticIrrigation,
NDemandFertilization, AutomaticHarvest, OrganicFertilization days after the
harvest), sim-min with an AutomaticSowing (temperature and soil temperature
windows) instead of the Sowing, and sim-min-amei (soil temperature and
evapotranspiration modules: an integrated plugin module, drivers built in and
from the plugin build/plugins/amei, their outputs as columns). The outputs:
daily (the crop, the water and N fluxes, all 20 layers of moisture, N, NO3,
NH4, temperature and SOC, the organic pools), monthly and yearly sums and the
crops (from sowing to harvest) - aggregations running across the save day.
tav/tamp are given: the modules would otherwise calculate them from each run's
climate period. Then the continued run with the whole climate (it skips to the
day after the state's), a crop rotation the state doesn't fit (an error) and
the same with load.model_only (only the model: the rotation starts anew). And
a format 2 document with two rotations of their own periods, saved around
the boundary between them. And snapshots: one run saving on dates, every year's end, every
harvest (save.at, gzip: ".json.gz") and with the SaveMonicaState workstep,
unchanged by it, and runs continued from the snapshots.
Needs MONICA_PARAMETERS. Exits with 1 on a difference.
"""
import argparse
import csv
import gzip
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EX = ROOT / "examples" / "Hohenfinow2"

# between crops, in an N demand window, mid-season, in the sowing window, the
# day before the harvest, at the end of a year
SAVE_DAYS = {
    "sim-min.json": ["1994-09-10", "1993-03-20", "1995-06-15", "1993-09-25", "1993-12-31"],
    "sim-min-autosow.json": ["1992-09-14", "1992-09-30", "1994-07-01"],
    "sim-min-amei.json": ["1995-06-15"],
}

COLS = ["Date", "Crop", "Stage", "AbBiom", "Yield", "LAI", "Act_ET", "Act_Ev", "Tra", "TraDef", "NDef",
        "RootingDepth", "NLeach", "Recharge", "RunOff", "SnowD", "FrostD", "Denit", "N2O", "NH3", "NetNmin",
        "Rh", "NEE", "Kc", "Surface", "SurfTemp", "GPP", "Irrig", "NFert", "CM-count",
        ["Mois", [1, 20]], ["N", [1, 20]], ["NO3", [1, 20]], ["NH4", [1, 20]], ["STemp", [1, 20]],
        ["SOC", [1, 20]], ["SMBf", [1, 6]], ["SOMf", [1, 6]], ["AOMf", [1, 6]], ["OrgBiom", "Leaf"],
        ["OrgBiom", "Fruit"], ["OrgBiom", "Root"]]
SUMS = [["Date", "LAST"], ["Precip", "SUM"], ["Irrig", "SUM"], ["NFert", "SUM"], ["Act_ET", "SUM"],
        ["Recharge", "SUM"], ["NLeach", "SUM"], ["Mois", [1, 3], "AVG"], ["AbBiom", "MAX"]]
CROP = [["Date", "LAST"], ["Crop", "LAST"], ["Yield", "LAST"], ["AbBiom", "MAX"], ["TraDef", "AVG"],
        ["NDef", "AVG"], ["Irrig", "SUM"], ["NFert", "SUM"], ["Date", "FIRST"]]

AUTOSOW = {"type": "AutomaticSowing", "crop": ["ref", "crops", "WW_dwd"],
           "earliest-date": "0000-09-10", "latest-date": "0000-10-20", "min-temp": 10,
           "days-in-temp-window": 5, "min-%-asw": 0, "max-%-asw": 100, "max-3d-precip-sum": 5,
           "max-curr-day-precip": 1, "temp-sum-above-base-temp": 0, "base-temp": 0,
           "avg-soil-temp": {"depth": 0.3, "days": 5, "min-temp": 11}}


def run(monica: str, work: Path, sim_name: str, name: str, **opts) -> dict[str, list[list[str]]] | None:
    sim = json.loads((EX / sim_name.replace("-autosow", "")).read_text())
    for k in ("crop.json", "site.json", "climate.csv"):
        sim[k] = str(EX / sim[k])
    crop = json.loads(Path(sim["crop.json"]).read_text())
    if "autosow" in sim_name:
        for cm in crop["cropRotation"]:
            cm["worksteps"] = [AUTOSOW if w.get("type") == "Sowing" else w for w in cm["worksteps"]]
    if opts.get("other_rotation"):
        crop["cropRotation"][0]["worksteps"].append({"type": "Tillage", "date": "0001-04-01"})
    if opts.get("ws_save"):  # MONICA 3's workstep, every year of the rotation
        crop["cropRotation"][0]["worksteps"].append(
            {"type": "SaveMonicaState", "date": "0001-04-15", "path": str(work / "ws-{date}.json"), "toJson": True})
    (work / f"{name}.crop.json").write_text(json.dumps(crop))
    sim["crop.json"] = str(work / f"{name}.crop.json")
    cols = list(COLS)
    mods = sim.get("Modules", {})
    if "Plugins" in mods:
        mods["Plugins"] = [str((EX / x).resolve()) for x in mods["Plugins"]]
    for n in mods.get("SoilTemperatureDrivers", []):
        cols.append({"path": f"modules.soil_temperature_drivers.{n}.output.layer_temperature",
                     "name": f"st-{n}", "layers": [1, 20], "round": 12})
    for n in mods.get("EvapotranspirationDrivers", []):
        for f in ("reference_evapotranspiration", "actual_evapotranspiration", "actual_transpiration"):
            cols.append({"path": f"modules.evapotranspiration_drivers.{n}.output.{f}",
                         "name": f"et-{n}-{f}", "round": 12})
    sim["output"]["events"] = ["daily", cols, "monthly", SUMS, "yearly", SUMS, "crop", CROP]
    co = sim.setdefault("climate.csv-options", {})
    co["tav"], co["tamp"] = 8.9, 18.5
    if "end" in opts:
        co["end-date"] = opts["end"]
    if "start" in opts:
        co["start-date"] = opts["start"]
    state = str(work / "state.json")
    save_path = opts.get("save_path", state)
    sim["serializedMonicaState"] = {
        "load": {"atStart": bool(opts.get("load")), "fromJson": True, "path": opts.get("load_path", state),
                 "modelOnly": bool(opts.get("model_only"))},
        "save": {"atEnd": bool(opts.get("save")), "toJson": True, "path": save_path, "at": opts.get("save_at", []),
                 "noOfPreviousDaysSerializedClimateData": 10},
    }
    path = work / f"{name}.sim.json"
    path.write_text(json.dumps(sim, indent=1))
    out = work / f"{name}.csv"
    out.unlink(missing_ok=True)
    r = subprocess.run([monica, "-o", str(out), str(path)], capture_output=True, text=True)
    errors = [l for l in r.stderr.splitlines() if "rror" in l]
    if opts.get("expect_error"):
        return {"errors": [[e] for e in errors]} if errors else None
    if r.returncode != 0 or errors or not out.is_file():
        print(f"  FAIL  {name}: exit {r.returncode}", *errors[:5], sep="\n        ")
        return None
    with open(out, newline="") as f:
        return sections(list(csv.reader(f)))


def sections(rows: list[list[str]]) -> dict[str, list[list[str]]]:
    """The output's events by name: their rows (the header rows first)."""
    out, name = {}, None
    for r in rows:
        if not r:
            name = None
        elif name is None:
            name = r[0]
            out[name] = []
        else:
            out[name].append(r)
    return out


def body(rows: list[list[str]], since: str = "") -> list[list[str]]:
    """The data rows (keyed by the first column, a date) from `since` on."""
    return [r for r in rows[2:] if r and r[0][:1].isdigit() and r[0] >= since]


def check_day(monica: str, work: Path, sim_name: str, full: dict, save_day: str) -> bool:
    first = run(monica, work, sim_name, "first", end=save_day, save=True)
    start_day = next_day(save_day)
    second = run(monica, work, sim_name, "second", start=start_day, load=True)
    if first is None or second is None:
        return False
    ok = True
    a, f = body(first["daily"]), body(full["daily"])
    if not a or a != f[:len(a)]:
        print(f"  FAIL  {save_day}: saving changes the run")
        ok = False
    for ev in full:
        b, f = body(second[ev]), body(full[ev], start_day)
        if ev == "daily" and (not b or b[0][0] != start_day):
            print(f"  FAIL  {save_day}: the continued run doesn't start on {start_day}")
            ok = False
        if b != f:
            header = full[ev][0]
            bad = [(x, y) for x, y in zip(b, f) if x != y] or [(b[len(f):] or [None])[0], (f[len(b):] or [None])[0]]
            x, y = bad[0]
            diff = [(header[i], y[i], x[i]) for i in range(len(header)) if x and y and x[i] != y[i]]
            print(f"  FAIL  {save_day}: {ev}: {len(b)} rows, straight through {len(f)}; "
                  f"the first difference {(x or y or ['?'])[0]}: {diff[:5] or (x, y)}")
            ok = False
    if ok:
        size = (work / "state.json").stat().st_size
        rows = ", ".join(f"{len(body(second[ev]))} {ev}" for ev in second)
        print(f"  ok    saved {save_day}, continued: {rows} as straight through (state {size // 1000} KB)")
    return ok


def next_day(day: str) -> str:
    import datetime
    return (datetime.date.fromisoformat(day) + datetime.timedelta(days=1)).isoformat()


# Snapshots: one run straight through saves on several days (save.at: dates, a
# pattern, an event; the path with {date}) and with MONICA 3's SaveMonicaState
# workstep - saving changes nothing, and each snapshot continues the run exactly.
SNAPSHOT_AT = ["1993-03-20", "1995-06-15", "xxxx-12-31", "Harvest"]


def check_snapshots(monica: str, work: Path, sim_name: str, full: dict) -> bool:
    ok = True
    snap = run(monica, work, sim_name, "snapshots", save_at=SNAPSHOT_AT, save_path=str(work / "snap-{date}.json.gz"),
               ws_save=True)
    if snap is None:
        return False
    if any(body(snap[ev]) != body(full[ev]) for ev in full):
        print("  FAIL  saving snapshots changes the run")
        ok = False
    harvests = [r[0] for r in body(full["crop"]) if r[0] < "1997-12-31"]
    expected = {f"snap-{d}.json.gz" for d in ["1993-03-20", "1995-06-15"] + harvests} | \
               {f"snap-{y}-12-31.json.gz" for y in range(1991, 1998)} | \
               {f"ws-{y}-04-15.json" for y in range(1992, 1998)}
    have = {p.name for p in work.glob("snap-*.json.gz")} | {p.name for p in work.glob("ws-*.json")}
    if expected - have:
        print(f"  FAIL  snapshots missing: {sorted(expected - have)[:5]}")
        ok = False
    # ".gz": gzip (src/support/deflate) that any gzip reads, and much smaller
    packed = (work / "snap-1995-06-15.json.gz").read_bytes()
    try:
        state = json.loads(gzip.decompress(packed))
        assert state["format"] == "monica-state/1" and state["date"] == "1995-06-15"
        print(f"  ok    snap-1995-06-15.json.gz: {len(packed) // 1000} KB, as JSON "
              f"{len(gzip.decompress(packed)) // 1000} KB (Python's gzip reads it)")
    except Exception as e:
        print(f"  FAIL  snap-1995-06-15.json.gz: not a gzip state: {e}")
        ok = False
    for file in ["snap-1995-06-15.json.gz", f"snap-{harvests[1]}.json.gz", "snap-1993-12-31.json.gz", "ws-1994-04-15.json"]:
        day = file.split("-", 1)[1].removesuffix(".gz").removesuffix(".json")
        cont = run(monica, work, sim_name, "from-snapshot", load=True, load_path=str(work / file), ws_save=True)
        if cont is None or any(body(cont[ev]) != body(full[ev], next_day(day)) for ev in full) \
                or body(cont["daily"])[0][0] != next_day(day):
            print(f"  FAIL  continued from {file}: not as straight through")
            ok = False
        else:
            print(f"  ok    continued from the snapshot {file}: as straight through from {next_day(day)}")
    if ok:
        print(f"  ok    {len(have)} snapshots in one run (save.at {SNAPSHOT_AT}, SaveMonicaState), the run unchanged")
    # several days into one file: an error
    if run(monica, work, sim_name, "overwrite", save_at=["xxxx-12-31"], expect_error=True) is None:
        print("  FAIL  save.at with several days and a path without {date}: no error")
        ok = False
    else:
        print("  ok    save.at with several days and a path without {date}: an error")
    return ok


def check(monica: str, work: Path, sim_name: str) -> bool:
    work.mkdir(parents=True, exist_ok=True)
    full = run(monica, work, sim_name, "full")
    if full is None:
        return False
    ok = all([check_day(monica, work, sim_name, full, day) for day in SAVE_DAYS[sim_name]])
    if sim_name != "sim-min.json":
        return ok
    ok = check_snapshots(monica, work, sim_name, full) and ok
    # the whole climate: the continued run skips to the day after the state's
    day = SAVE_DAYS[sim_name][0]
    run(monica, work, sim_name, "first", end=day, save=True)
    whole = run(monica, work, sim_name, "whole", load=True)
    if whole is None or body(whole["daily"]) != body(full["daily"], next_day(day)):
        print(f"  FAIL  continued with the whole climate: not as straight through from {next_day(day)}")
        ok = False
    else:
        print(f"  ok    continued with the whole climate: from {next_day(day)} as straight through")
    # another crop rotation than the state's: an error
    if run(monica, work, sim_name, "other", start=next_day(day), load=True, other_rotation=True,
           expect_error=True) is None:
        print("  FAIL  a state continued with another crop rotation: no error")
        ok = False
    else:
        print("  ok    a state continued with another crop rotation: an error")
    # only the model (a spin-up for other scenarios): another crop rotation starts from the run's start
    other = run(monica, work, sim_name, "model-only", start=next_day(day), load=True, other_rotation=True,
                model_only=True)
    if other is None or not body(other["daily"]) or body(other["daily"])[0][0] != next_day(day):
        print("  FAIL  only the model with another crop rotation")
        ok = False
    else:
        print(f"  ok    only the model with another crop rotation: runs from {next_day(day)}")
    return ok


# Format 2 with two rotations of their own periods: saves in the first, at its
# last day, the day before, the second's first day and in the second; the
# continued runs get the whole climate (skipped to the day after the state's).
F2 = ROOT / "examples" / "format2" / "projects" / "Hohenfinow2-format2-features"
ROTATION_SAVE_DAYS = ["1992-03-01", "1992-12-30", "1992-12-31", "1993-01-01", "1993-10-30"]


def rotations_doc(work: Path, end: str, save: bool = False, load: bool = False) -> dict:
    state = str(work / "state.json")
    return {
        "format": "monica/2",
        "climate": {"files": [str(F2 / "climate.csv")],
                    "csv": {"header_lines": 2, "separator": ";", "units_line": 2,
                            "columns": {"date": {"from": "DE-date", "pattern": "DD.MM.YYYY"}}}},
        "site": {"include": str(F2 / "site.jsonc")},
        "library": {"include": str(F2 / "library.jsonc")},
        "parameters": {"simulation": {"serialized_state": {"save": {"at_end": save, "path": state},
                                                           "load": {"at_start": load, "path": state}}}},
        "output": {"events": [
            {"event": "daily", "columns": ["date", "crop.name", "crop.yield", "crop.lai", ["soil.moisture", [1, 5]]]},
            {"event": "crop", "columns": [["date", "LAST"], "crop.name", ["date", "FIRST"], ["crop.yield", "LAST"]]}]},
        "run": {"start": "1991-01-01", "end": end},
        "rotations": [
            {"start": "1991-01-01", "end": "1992-12-31", "rotation": [{"worksteps": [
                {"date": "0000-09-23", "type": "Sowing", "crop": "WR"}, {"date": "0001-07-27", "type": "Harvest"}]}]},
            {"start": "1993-01-01", "end": "1995-12-31", "rotation": [{"worksteps": [
                {"date": "0000-09-25", "type": "Sowing", "crop": "WW"}, {"date": "0001-07-30", "type": "Harvest"}]}]}],
    }


def run_doc(monica: str, work: Path, name: str, doc: dict) -> dict[str, list[list[str]]] | None:
    path, out = work / f"{name}.jsonc", work / f"{name}.csv"
    path.write_text(json.dumps(doc, indent=1))
    out.unlink(missing_ok=True)
    r = subprocess.run([monica, "-o", str(out), str(path)], capture_output=True, text=True)
    errors = [l for l in r.stderr.splitlines() if "rror" in l]
    if r.returncode != 0 or errors or not out.is_file():
        print(f"  FAIL  {name}: exit {r.returncode}", *errors[:5], sep="\n        ")
        return None
    with open(out, newline="") as f:
        return sections(list(csv.reader(f)))


def check_rotations(monica: str, work: Path) -> bool:
    work.mkdir(parents=True, exist_ok=True)
    full = run_doc(monica, work, "full", rotations_doc(work, "1995-12-31"))
    if full is None:
        return False
    ok = True
    for day in ROTATION_SAVE_DAYS:
        start_day = next_day(day)
        first = run_doc(monica, work, "first", rotations_doc(work, day, save=True))
        second = run_doc(monica, work, "second", rotations_doc(work, "1995-12-31", load=True))
        if first is None or second is None:
            ok = False
            continue
        same = all(body(second[ev]) == body(full[ev], start_day) for ev in full)
        if not same or body(second["daily"])[0][0] != start_day:
            print(f"  FAIL  saved {day}: the continued run is not as straight through")
            ok = False
        else:
            print(f"  ok    saved {day}, continued with the whole climate: "
                  f"{len(body(second['daily']))} daily, {len(body(second['crop']))} crop as straight through")
    return ok


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--monica", default=str(ROOT / "build" / "monica-run"))
    ap.add_argument("--work", type=Path, default=ROOT / "build" / "check-state")
    a = ap.parse_args()
    work = a.work.resolve()
    status = 0
    for sim in SAVE_DAYS:
        print(f"== {sim}")
        if not check(a.monica, work / sim.removesuffix(".json"), sim):
            status = 1
    print("== format 2, two rotations")
    if not check_rotations(a.monica, work / "rotations"):
        status = 1
    print("== PASS" if status == 0 else "== FAIL")
    return status


if __name__ == "__main__":
    sys.exit(main())
