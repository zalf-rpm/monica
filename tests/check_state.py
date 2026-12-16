"""A saved model state continues a run exactly (src/monica/run/state.odin,
docs/plan-serde.md): Hohenfinow2 straight through, to SAVE_DAY with
serialized_state.save.at_end, and from the day after with load.at_start - the
daily rows from that day on must be the straight run's, and the first part
must not change by saving.

    python tests/check_state.py --monica build/monica-run --work build/check-state

Two simulations: sim-min (MONICA's own) and sim-min-amei (soil temperature
and evapotranspiration modules: an integrated plugin module, drivers built in
and from the plugin build/plugins/amei, their outputs as columns). The daily
columns: the crop, the water and N fluxes, all 20 layers of moisture, N, NO3,
NH4, temperature and SOC, the organic pools. The crop rotation's
AutomaticIrrigation workstep is left out: its records (done) are the run's,
not the model's, as in the C++. tav/tamp are given: the modules would
otherwise calculate them from each run's climate period. Needs
MONICA_PARAMETERS. Exits with 1 on a difference.
"""
import argparse
import csv
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EX = ROOT / "examples" / "Hohenfinow2"
SAVE_DAY, START_DAY = "1994-09-10", "1994-09-11"  # after the harvest, before the sowing

COLS = ["Date", "Crop", "Stage", "AbBiom", "Yield", "LAI", "Act_ET", "Act_Ev", "Tra", "TraDef", "NDef",
        "RootingDepth", "NLeach", "Recharge", "RunOff", "SnowD", "FrostD", "Denit", "N2O", "NH3", "NetNmin",
        "Rh", "NEE", "Kc", "Surface", "SurfTemp", "GPP", "Irrig", "NFert", "CM-count",
        ["Mois", [1, 20]], ["N", [1, 20]], ["NO3", [1, 20]], ["NH4", [1, 20]], ["STemp", [1, 20]],
        ["SOC", [1, 20]], ["SMBf", [1, 6]], ["SOMf", [1, 6]], ["AOMf", [1, 6]], ["OrgBiom", "Leaf"],
        ["OrgBiom", "Fruit"], ["OrgBiom", "Root"]]


def run(monica: str, work: Path, sim_name: str, name: str, **opts) -> list[list[str]] | None:
    sim = json.loads((EX / sim_name).read_text())
    for k in ("crop.json", "site.json", "climate.csv"):
        sim[k] = str(EX / sim[k])
    crop = json.loads(Path(sim["crop.json"]).read_text())
    for cm in crop["cropRotation"]:
        cm["worksteps"] = [w for w in cm["worksteps"] if w.get("type") != "AutomaticIrrigation"]
    (work / "crop.json").write_text(json.dumps(crop))
    sim["crop.json"] = str(work / "crop.json")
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
    sim["output"]["events"] = ["daily", cols]
    co = sim.setdefault("climate.csv-options", {})
    co["tav"], co["tamp"] = 8.9, 18.5
    if "end" in opts:
        co["end-date"] = opts["end"]
    if "start" in opts:
        co["start-date"] = opts["start"]
    state = str(work / "state.json")
    sim["serializedMonicaState"] = {
        "load": {"atStart": bool(opts.get("load")), "fromJson": True, "path": state},
        "save": {"atEnd": bool(opts.get("save")), "toJson": True, "path": state,
                 "noOfPreviousDaysSerializedClimateData": 10},
    }
    path = work / f"{name}.sim.json"
    path.write_text(json.dumps(sim, indent=1))
    out = work / f"{name}.csv"
    out.unlink(missing_ok=True)
    r = subprocess.run([monica, "-o", str(out), str(path)], capture_output=True, text=True)
    errors = [l for l in r.stderr.splitlines() if "rror" in l]
    if r.returncode != 0 or errors or not out.is_file():
        print(f"  FAIL  {name}: exit {r.returncode}", *errors[:5], sep="\n        ")
        return None
    with open(out, newline="") as f:
        return list(csv.reader(f))


def days(rows: list[list[str]]) -> dict[str, list[str]]:
    return {r[0]: r for r in rows[3:] if r and r[0][:1].isdigit()}


def check(monica: str, work: Path, sim_name: str) -> bool:
    work.mkdir(parents=True, exist_ok=True)
    full = run(monica, work, sim_name, "full")
    first = run(monica, work, sim_name, "first", end=SAVE_DAY, save=True)
    second = run(monica, work, sim_name, "second", start=START_DAY, load=True)
    if full is None or first is None or second is None:
        return False
    header, f, a, b = full[1], days(full), days(first), days(second)
    ok = True
    bad_first = [d for d, r in a.items() if f.get(d) != r]
    if bad_first or len(a) == 0:
        print(f"  FAIL  saving changes the run: {len(bad_first)} days differ, the first {bad_first[:1]}")
        ok = False
    bad = [d for d, r in b.items() if f.get(d) != r]
    if bad or len(b) == 0 or min(b) != START_DAY:
        for d in bad[:3]:
            cols = [(header[i], f[d][i], b[d][i]) for i in range(len(header)) if f[d][i] != b[d][i]]
            print(f"  {d}: {cols[:6]}")
        print(f"  FAIL  restart: {len(bad)} of {len(b)} days differ")
        ok = False
    size = (work / "state.json").stat().st_size
    if ok:
        print(f"  ok    {len(header)} columns: {len(a)} days to {SAVE_DAY}, {len(b)} from {START_DAY} "
              f"as straight through (state {size // 1000} KB)")
    return ok


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--monica", default=str(ROOT / "build" / "monica-run"))
    ap.add_argument("--work", type=Path, default=ROOT / "build" / "check-state")
    a = ap.parse_args()
    status = 0
    for sim in ("sim-min.json", "sim-min-amei.json"):
        print(f"== {sim}")
        if not check(a.monica, a.work / sim.removesuffix(".json"), sim):
            status = 1
    print("== PASS" if status == 0 else "== FAIL")
    return status


if __name__ == "__main__":
    sys.exit(main())
