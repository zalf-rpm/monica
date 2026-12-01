#!/usr/bin/env python3
"""The checks of the modules in MONICA (plan-crop2ml-modules.md, phases 3, 4).

    python tests/check_drivers.py --monica-run build/monica-run \\
        --monica-module build/monica-module --work build/check-drivers

1. Drivers change nothing: the diff_outputs.sh fixtures (sim-min, -events2,
   -setvalue) and sim, sim+ give byte-identical output with both soil
   temperature modules configured as drivers. Nor does Monica_SoilTemp
   integrated, MONICA's own algorithm on the same inputs. Every other module
   integrated runs all of them without NaN or inf.
2. On sim-min with 17-digit CSV output, through the modules' output paths:
   - the Monica_SoilTemp driver gives exactly MONICA's own soil temperature
     (same algorithm, same inputs);
   - a raw state path (module.Dssat_St.s.srftemp) gives the output's value;
   - both drivers give exactly what monica-module gives standalone on the
     inputs the drivers got: from-sim's per-run values plus the daily values
     reported through the drivers' input paths.
3. Integrated, every module together with itself as a driver (both get the
   same inputs every day): the soil column's temperatures - what the rest of
   MONICA reads - are exactly the driver's.
4. The same for the evapotranspiration modules: drivers change nothing,
   Monica_Evapotranspiration integrated changes nothing either (MONICA's own
   ET, extracted into Crop2ML units - identical since C++ master 445fa61c and
   EvapoTranspirationModels b65ec8c), and MONICA's soil moisture outputs are
   exactly the module's.
5. Monica_AMEI_potential_Evapotranspiration: refused integrated; as a driver
   MONICA's ET0 and potential ET; standalone the driver's outputs.
   Monica_Reference_Evapotranspiration the same, with only the ET0.
   Monica_Reference_Evapotranspiration_plus too, which calculates the net
   radiation and the vapour pressures itself: also they are MONICA's.

Needs MONICA_PARAMETERS. Standard library only.
"""
import argparse
import csv
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ODIN = Path(__file__).resolve().parent.parent
H2 = ODIN.parent / "installer" / "Hohenfinow2"
FIXTURES = ["sim-min", "sim-min-events2", "sim-min-setvalue", "sim", "sim+"]
MODULES = ["Monica_SoilTemp", "DSSAT_ST_standalone", "DSSAT_EPICST_standalone", "ApsimCampbell",
           "BiomaSurfacePartonSoilSWATC", "BiomaSurfaceSWATSoilSWATC", "Simplace_Soil_Temperature",
           "SQ_Soil_Temperature", "Stics_soil_temperature"]
DRIVERS = "modules.soil_temperature_drivers"
ET_MODULES = ["Monica_Evapotranspiration", "Monica_AMEI_potential_Evapotranspiration",
              "Monica_Reference_Evapotranspiration", "Monica_Reference_Evapotranspiration_plus"]
ET_INTEGRATED = ["Monica_Evapotranspiration"]  # the others only compute some of the outputs
POT_ET = "Monica_AMEI_potential_Evapotranspiration"
# its inputs (monica/modules/evapotranspiration's Daily)
POT_ET_INPUTS = ["tavg", "wind", "wind_speed_height", "kc_factor", "developmental_stage",
                 "crop_remaining_evapotranspiration", "vapor_pressure", "saturated_vapor_pressure",
                 "stomata_resistance", "net_radiation"]
POT_ET_OUTPUTS = ["reference_evapotranspiration", "potential_evapotranspiration", "saturation_vapor_pressure_deficit"]
REF_ET = "Monica_Reference_Evapotranspiration"
REF_ET_INPUTS = ["tavg", "wind", "wind_speed_height", "vapor_pressure", "saturated_vapor_pressure",
                 "stomata_resistance", "net_radiation"]
REF_ET_OUTPUTS = ["reference_evapotranspiration", "saturation_vapor_pressure_deficit"]
REF_ET_PLUS = "Monica_Reference_Evapotranspiration_plus"
REF_ET_PLUS_INPUTS = ["julian_day", "tmin", "tavg", "tmax", "globrad", "relative_humidity", "wind",
                      "wind_speed_height", "stomata_resistance"]
REF_ET_PLUS_OUTPUTS = ["reference_evapotranspiration", "saturation_vapor_pressure_deficit", "net_radiation"]
# its parameters (monica/modules/evapotranspiration's Input): monica-module's
# input file key -> Input field, taken from what the driver got
REF_ET_PLUS_PARAMS = {"Latitude": "latitude", "HeightNN": "height_nn", "ReferenceAlbedo": "reference_albedo",
                      "LatentHeatOfVaporization": "latent_heat_of_vaporization"}
# MONICA's intermediates it calculates itself (Daily, what the other drivers get)
REF_ET_PLUS_MONICA = ["net_radiation", "vapor_pressure", "saturated_vapor_pressure"]
ET_DRIVERS = "modules.evapotranspiration_drivers"
ET_SCALARS = ["reference_evapotranspiration", "net_radiation", "evaporated_from_surface", "actual_evaporation",
              "actual_transpiration", "actual_evapotranspiration"]
ET_LAYERS = ["evaporation", "transpiration", "evapotranspiration"]

# monica/modules/soil_temperature's Daily, julian_day first
DAILY_INPUTS = ["julian_day", "tmin", "tavg", "tmax", "globrad", "precip", "irrigation", "wind",
                "air_pressure", "day_length", "et0", "kc_factor", "actual_evaporation", "soil_coverage",
                "snow_depth", "snow_water_equivalent", "temperature_under_snow", "above_ground_biomass",
                "crop_height", "lai"]

failures = []


def check(ok, what):
    print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        failures.append(what)


def run(cmd, cwd):
    r = subprocess.run([str(c) for c in cmd], cwd=cwd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"{' '.join(map(str, cmd))} failed:\n{r.stdout}{r.stderr}")
    return r.stdout


def run_variant(monica_run, work, variant, modules):
    """The fixtures with `modules` as sim.json's "Modules" (None: none), in a
    copy of Hohenfinow2; output files plus stdout, by name."""
    d = work / variant
    shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(H2, d)
    before = set(p.name for p in d.iterdir())
    for sim in FIXTURES:
        if modules is not None:
            j = json.loads((d / f"{sim}.json").read_text())
            j["Modules"] = modules
            (d / f"{sim}.json").write_text(json.dumps(j, indent=1))
        (d / f"{sim}.stdout").write_text(run([monica_run, f"{sim}.json"], d))
    return {p.name: p.read_bytes() for p in d.iterdir() if p.name not in before}


def changes_nothing(monica_run, work):
    print("== drivers, and Monica_SoilTemp integrated, change nothing")
    plain = run_variant(monica_run, work, "plain", None)
    for variant, modules in (("drivers", {"SoilTemperatureDrivers": MODULES}),
                             ("integrated", {"SoilTemperature": {"impl": "Monica_SoilTemp"}})):
        outs = run_variant(monica_run, work, variant, modules)
        same = outs.keys() == plain.keys() and all(outs[k] == plain[k] for k in plain)
        check(same, f"{variant}: {len(plain)} outputs of {', '.join(FIXTURES)} byte-identical")
    print("== other modules integrated run everything")
    for m in MODULES[1:]:
        outs = run_variant(monica_run, work, f"integrated-{m}", {"SoilTemperature": {"impl": m}})
        bad = [k for k, v in outs.items() if re.search(rb"\b(-?nan|-?inf)\b", v, re.I)]
        check(outs.keys() == plain.keys() and not bad,
              f"{m} integrated: {', '.join(FIXTURES)} run, no NaN/inf" + (f" (in {bad})" if bad else ""))


def driver_sim(work, name="drivers", modules=None, drivers=MODULES):
    """sim-min with drivers and the columns the checks compare."""
    j = json.loads((H2 / "sim-min.json").read_text())
    for key in ("crop.json", "site.json", "climate.csv"):
        j[key] = str(H2 / j[key])
    j["Modules"] = {"SoilTemperatureDrivers": drivers, **(modules or {})}
    out = j["output"]
    out["file-name"] = f"{name}.csv"
    out["path-to-output"] = "./"
    out["csv-options"] = {**out.get("csv-options", {}), "precision": 17, "include-units-row": False}
    layers = [1, 20]
    cols = ["Date",
            {"path": "soil_column.layers.soil_temperature", "name": "STemp", "layers": layers},
            {"path": "soil_column.soil_surface_temperature", "name": "SurfTemp"}]
    for m in drivers:
        cols += [{"path": f"{DRIVERS}.{m}.output.layer_temperature", "name": f"{m}.T", "layers": layers},
                 {"path": f"{DRIVERS}.{m}.output.soil_surface_temperature", "name": f"{m}.Surf"},
                 {"path": f"{DRIVERS}.{m}.input.soil_moisture", "name": f"{m}.SM", "layers": layers}]
        cols += [{"path": f"{DRIVERS}.{m}.input.daily.{n}", "name": f"{m}.{n}"} for n in DAILY_INPUTS]
    if "DSSAT_ST_standalone" in drivers:
        cols.append({"path": f"{DRIVERS}.DSSAT_ST_standalone.module.Dssat_St.s.srftemp", "name": "DSSAT.raw"})
        cols += [{"path": f"{DRIVERS}.DSSAT_ST_standalone.input.{n}", "name": f"input.{n}"}
                 for n in ("tav", "tamp")]
    out["events"] = ["daily", cols]
    (work / f"{name}.json").write_text(json.dumps(j, indent=1))


def read_section(path):
    rows = list(csv.reader(open(path, newline="")))
    header = rows[1]  # rows[0] is the section's name
    return [dict(zip(header, r)) for r in rows[2:] if r and r[0] and not r[0].startswith("[")]


def columns(row, name, n):
    return [row[f"{name}_{i}"] for i in range(1, n + 1)]


def drivers_against_monica_and_standalone(monica_run, monica_module, work):
    print("== drivers")
    driver_sim(work)
    run([monica_run, "drivers.json"], work)
    days = read_section(work / "drivers.csv")
    n = 20
    same = all(columns(r, "Monica_SoilTemp.T", n) == columns(r, "STemp", n)
               and r["Monica_SoilTemp.Surf"] == r["SurfTemp"] for r in days)
    check(same, f"Monica_SoilTemp driver == MONICA's own soil temperature, {len(days)} days")
    check(all(r["DSSAT.raw"] == r["DSSAT_ST_standalone.Surf"] for r in days),
          "raw state path module.Dssat_St.s.srftemp == output.soil_surface_temperature")

    # standalone on what the drivers got
    run([monica_module, "from-sim", H2 / "sim-min.json", "standalone.json"], work)
    inp = json.loads((work / "standalone.json").read_text())
    check(float(days[0]["input.tav"]) == inp["TAV"] and float(days[0]["input.tamp"]) == inp["TAMP"],
          "drivers' TAV/TAMP == from-sim's")
    for m in MODULES:
        p = f"{m}."
        with open(work / f"standalone-{m}.csv", "w", newline="") as f:
            f.write(",".join(["date"] + DAILY_INPUTS[1:] + [f"soil_moisture_{i}" for i in range(1, n + 1)]) + "\n")
            for r in days:
                f.write(",".join([r["Date"]] + [r[p + c] for c in DAILY_INPUTS[1:]]
                                 + columns(r, p + "SM", n)) + "\n")
        inp["Daily"] = f"standalone-{m}.csv"
        (work / f"standalone-{m}.json").write_text(json.dumps(inp, indent=1))
        run([monica_module, "run", "SoilTemperature", m, f"standalone-{m}.json", f"out-{m}.csv"], work)
        out = list(csv.reader(open(work / f"out-{m}.csv", newline="")))[1:]
        same = len(out) == len(days) and all(
            o[0] == r["Date"] and o[1] == r[p + "Surf"] and o[2:] == columns(r, p + "T", n)
            for o, r in zip(out, days))
        check(same, f"{m} driver == monica-module standalone on the drivers' inputs")


def integrated(monica_run, work):
    print("== integrated")
    n = 20
    for m in MODULES:
        name = f"integrated-{m}-driver"
        driver_sim(work, name, {"SoilTemperature": {"impl": m}}, [m])
        run([monica_run, f"{name}.json"], work)
        days = read_section(work / f"{name}.csv")
        same = len(days) > 0 and all(columns(r, f"{m}.T", n) == columns(r, "STemp", n)
                                     and r[f"{m}.Surf"] == r["SurfTemp"] for r in days)
        check(same, f"{m} integrated: soil column == its driver's output, {len(days)} days")


def evapotranspiration(monica_run, work):
    print("== evapotranspiration modules")
    plain = {k: v for k, v in run_variant(monica_run, work, "plain", None).items()}
    outs = run_variant(monica_run, work, "et-drivers", {"EvapotranspirationDrivers": ET_MODULES})
    same = outs.keys() == plain.keys() and all(outs[k] == plain[k] for k in plain)
    check(same, f"drivers: {len(plain)} outputs of {', '.join(FIXTURES)} byte-identical")
    for m in ET_INTEGRATED:
        outs = run_variant(monica_run, work, f"et-integrated-{m}", {"Evapotranspiration": {"impl": m}})
        same = outs.keys() == plain.keys() and all(outs[k] == plain[k] for k in plain)
        check(same, f"{m} integrated: {len(plain)} outputs of {', '.join(FIXTURES)} byte-identical")

        name = f"et-integrated-{m}-driver"
        j = json.loads((H2 / "sim-min.json").read_text())
        for key in ("crop.json", "site.json", "climate.csv"):
            j[key] = str(H2 / j[key])
        j["Modules"] = {"Evapotranspiration": {"impl": m}, "EvapotranspirationDrivers": [m]}
        out = j["output"]
        out["file-name"] = f"{name}.csv"
        out["path-to-output"] = "./"
        out["csv-options"] = {**out.get("csv-options", {}), "precision": 17, "include-units-row": False}
        cols = ["Date"]
        for v in ET_SCALARS:
            cols += [{"path": f"soil_moisture.{v}", "name": v},
                     {"path": f"{ET_DRIVERS}.{m}.output.{v}", "name": f"m.{v}"}]
        for v in ET_LAYERS:
            cols += [{"path": f"soil_moisture.{v}", "name": v, "layers": [1, 20]},
                     {"path": f"{ET_DRIVERS}.{m}.output.{v}", "name": f"m.{v}", "layers": [1, 20]}]
        out["events"] = ["daily", cols]
        (work / f"{name}.json").write_text(json.dumps(j, indent=1))
        run([monica_run, f"{name}.json"], work)
        days = read_section(work / f"{name}.csv")
        same = len(days) > 0 and all(
            all(r[v] == r[f"m.{v}"] for v in ET_SCALARS)
            and all(columns(r, v, 20) == columns(r, f"m.{v}", 20) for v in ET_LAYERS) for r in days)
        check(same, f"{m} integrated: MONICA's evaporation/transpiration/ET0 == the module's, {len(days)} days")


def et0_driver(monica_run, monica_module, work, module, inputs, outputs, tag, params=None, monica=()):
    """Monica_AMEI_potential_Evapotranspiration (and, without the potential
    ET, Monica_Reference_Evapotranspiration): refused integrated; as a
    driver, MONICA's ET0, and MONICA's potential ET before evaporation from
    surface water (soil_moisture.odin `evapotranspiration`: the crop's
    remaining ET with a crop, ET0 * Kc without, at most 6.5 mm) - the full
    module reports it after that; standalone on the inputs the driver got, the
    driver's outputs. tests/check_modules.sh compares that standalone run with
    the generated Python.

    params: the standalone input file's parameters (key -> Input field, the
    driver's values; default: HeightNN from the site). monica: MONICA's
    intermediates (Daily) the module calculates itself; then its net
    radiation and saturation deficit must be MONICA's too."""
    print(f"== {module}")
    j = json.loads((H2 / "sim-min.json").read_text())
    for key in ("crop.json", "site.json", "climate.csv"):
        j[key] = str(H2 / j[key])
    j["Modules"] = {"Evapotranspiration": {"impl": module}}
    (work / f"{tag}-integrated.json").write_text(json.dumps(j, indent=1))
    r = subprocess.run([str(monica_run), f"{tag}-integrated.json"], cwd=work, capture_output=True, text=True)
    check(r.returncode != 0 and "can only run as a driver" in r.stdout + r.stderr, "refused integrated")

    name = f"{tag}-driver"
    j["Modules"] = {"EvapotranspirationDrivers": [module]}
    out = j["output"]
    out["file-name"] = f"{name}.csv"
    out["path-to-output"] = "./"
    out["csv-options"] = {**out.get("csv-options", {}), "precision": 17, "include-units-row": False}
    m = f"{ET_DRIVERS}.{module}"
    cols = ["Date", {"path": "soil_moisture.reference_evapotranspiration", "name": "ET0"}]
    cols += [{"path": f"{m}.output.{v}", "name": v} for v in outputs]
    cols += [{"path": f"{m}.input.daily.{v}", "name": f"in.{v}"} for v in inputs]
    cols += [{"path": f"{m}.input.{v}", "name": f"param.{v}"} for v in (params or {}).values()]
    cols += [{"path": f"{m}.input.daily.{v}", "name": f"monica.{v}"} for v in monica]
    out["events"] = ["daily", cols]
    (work / f"{name}.json").write_text(json.dumps(j, indent=1))
    run([monica_run, f"{name}.json"], work)
    days = read_section(work / f"{name}.csv")
    def same_as_monica(what, ours, monicas):
        same = [ours(r) == monicas(r) for r in days]
        msg = f"driver {what} == MONICA's, {len(days)} days"
        if not all(same):
            rel = max(abs(ours(r) - monicas(r)) / max(abs(monicas(r)), 1e-300) for r in days)
            msg += f" ({same.count(False)} differ, largest relative difference {rel:.3g})"
        check(len(days) > 0 and all(same), msg)
    same_as_monica("ET0", lambda r: float(r["reference_evapotranspiration"]), lambda r: float(r["ET0"]))
    if "net_radiation" in monica:
        same_as_monica("net radiation", lambda r: float(r["net_radiation"]), lambda r: float(r["monica.net_radiation"]))
        same_as_monica("saturation deficit", lambda r: float(r["saturation_vapor_pressure_deficit"]),
                       lambda r: float(r["monica.saturated_vapor_pressure"]) - float(r["monica.vapor_pressure"]))

    def potential(r):
        p = (float(r["in.crop_remaining_evapotranspiration"]) if int(r["in.developmental_stage"]) > 0
             else float(r["ET0"]) * float(r["in.kc_factor"]))
        return 6.5 if p > 6.5 else p
    if "potential_evapotranspiration" in outputs:
        check(all(float(r["potential_evapotranspiration"]) == potential(r) for r in days),
              f"driver potential ET == MONICA's before evaporation from surface water, {len(days)} days")

    with open(work / f"{tag}-standalone.csv", "w", newline="") as f:
        f.write(",".join(["date"] + inputs) + "\n")
        for r in days:
            f.write(",".join([r["Date"]] + [r[f"in.{v}"] for v in inputs]) + "\n")
    if params:
        standalone = {k: float(days[0][f"param.{v}"]) for k, v in params.items()}
    else:
        site = json.loads((H2 / j["site.json"]).read_text())
        height = site["SiteParameters"]["HeightNN"]
        standalone = {"HeightNN": height[0] if isinstance(height, list) else height}
    standalone["Daily"] = f"{tag}-standalone.csv"
    (work / f"{tag}-standalone.json").write_text(json.dumps(standalone))
    run([monica_module, "run", "Evapotranspiration", module, f"{tag}-standalone.json", f"{tag}-standalone-out.csv"],
        work)
    sa = list(csv.DictReader(open(work / f"{tag}-standalone-out.csv", newline="")))
    check(len(sa) == len(days) and all(o["date"] == r["Date"] and all(o[v] == r[v] for v in outputs)
                                       for o, r in zip(sa, days)),
          "monica-module standalone on the driver's inputs == the driver")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--monica-run", required=True, type=Path)
    ap.add_argument("--monica-module", required=True, type=Path)
    ap.add_argument("--work", required=True, type=Path)
    ns = ap.parse_args()
    if "MONICA_PARAMETERS" not in os.environ:
        sys.exit("MONICA_PARAMETERS is not set")
    work = ns.work.resolve()
    work.mkdir(parents=True, exist_ok=True)
    changes_nothing(ns.monica_run.resolve(), work)
    drivers_against_monica_and_standalone(ns.monica_run.resolve(), ns.monica_module.resolve(), work)
    integrated(ns.monica_run.resolve(), work)
    evapotranspiration(ns.monica_run.resolve(), work)
    et0_driver(ns.monica_run.resolve(), ns.monica_module.resolve(), work, POT_ET, POT_ET_INPUTS, POT_ET_OUTPUTS,
               "pot-et")
    et0_driver(ns.monica_run.resolve(), ns.monica_module.resolve(), work, REF_ET, REF_ET_INPUTS, REF_ET_OUTPUTS,
               "ref-et")
    et0_driver(ns.monica_run.resolve(), ns.monica_module.resolve(), work, REF_ET_PLUS, REF_ET_PLUS_INPUTS,
               REF_ET_PLUS_OUTPUTS, "ref-et-plus", REF_ET_PLUS_PARAMS, REF_ET_PLUS_MONICA)
    print("== FAIL" if failures else "== PASS")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
