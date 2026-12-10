"""The runs of kc-evaporation-options.md (repo root): the FAO-56 dual Kc's
switches (use_dual_kc_without_crop, use_texture_kr, use_hermes_reducer_with_dual_kc) on
Hohenfinow2, 1991-1997, three topsoil textures, ten scenarios - writes the
documents, runs monica-run on them and prints the tables (Markdown).

The documents are format2/hohenfinow2.jsonc with other output events, all
horizons' KA5 class changed, the evapotranspiration method and the soil
moisture switches set. D0bug (the dual Kc with the KA5 REW bug) needs a
monica-run from before the fix (before 67f60aac); without --bug-exe it is left
out.

    cd odin
    MONICA_PARAMETERS=/path/to/monica-parameters \\
      pixi run python tools/kc_evaporation_options.py --out /tmp/kc-runs
    # only the tables again, from earlier runs:
    pixi run python tools/kc_evaporation_options.py --out /tmp/kc-runs --no-run
"""
import argparse
import csv
import io
import os
import re
import subprocess
import sys

ODIN = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = os.path.dirname(ODIN)
EXAMPLE = os.path.join(ODIN, "format2", "hohenfinow2.jsonc")

SOILS = {"Sl2": "sandy loam", "Ut3": "silt", "Lt3": "clay loam"}

# name: (evapotranspiration method, soil moisture switches)
SCENARIOS = {
    "S0": ("Penman-Monteith", {}),
    "D0bug": ("FAO-56-Dual", {}),
    "D1": ("FAO-56-Dual", {}),
    "D2": ("FAO-56-Dual", {"use_hermes_reducer_with_dual_kc": False}),
    "D3": ("FAO-56-Dual", {"use_texture_kr": True}),
    "D4": ("FAO-56-Dual", {"use_texture_kr": True, "use_hermes_reducer_with_dual_kc": False}),
    "B1": ("FAO-56-Dual", {"use_dual_kc_without_crop": True}),
    "B2": ("FAO-56-Dual", {"use_dual_kc_without_crop": True, "use_hermes_reducer_with_dual_kc": False}),
    "B3": ("FAO-56-Dual", {"use_dual_kc_without_crop": True, "use_texture_kr": True}),
    "B4": ("FAO-56-Dual", {"use_dual_kc_without_crop": True, "use_texture_kr": True,
                           "use_hermes_reducer_with_dual_kc": False}),
}

EVENTS = """      {"event": "daily", "columns": ["Date", "Crop", "Stage", "Precip", "Act_Ev", "Tra", "Act_ET", "Recharge",
        ["Mois", {"depth": [0, 0.1]}], ["Mois", {"depth": [0, 0.3]}], {"path": "soil_moisture.ke", "name": "Ke"}]},
      {"event": "crop", "columns": ["Crop", ["Date|harvest", "LAST"], ["Yield", "LAST"], ["Act_Ev", "SUM"], ["Tra", "SUM"]]}
"""


def json_value(v):
    return "true" if v is True else "false" if v is False else str(v)


def document(soil, method, switches, out_file):
    """the example as a scenario's document (text substitutions, so its
    comments and layout stay)"""
    lines = open(EXAMPLE, encoding="utf-8").read().split("\n")
    start = next(i for i, l in enumerate(lines) if '"events": [' in l)
    end = next(i for i in range(start + 1, len(lines)) if lines[i] == "    ]")
    text = "\n".join(lines[: start + 1]) + "\n" + EVENTS + "\n".join(lines[end:])
    climate = os.path.join(REPO, "installer", "Hohenfinow2", "climate.csv")
    text = text.replace('"../../installer/Hohenfinow2/climate.csv"', f'"{climate}"')
    text = text.replace('"ka5_texture_class": "Sl2"', f'"ka5_texture_class": "{soil}"')
    text = text.replace('"file": "./sim-out.csv"', f'"file": "./{out_file}"')
    text = re.sub(r'^    "simulation": \{',
                  f'    "simulation": {{"evapotranspiration_method": "{method}",', text, count=1, flags=re.M)
    override = ", ".join(f'"{k}": {json_value(v)}' for k, v in switches.items())
    text = text.replace('"soil_moisture": {"include": "general/soil-moisture.json"}',
                        f'"soil_moisture": {{"include": "general/soil-moisture.json", "override": {{{override}}}}}')
    return text


def read(path):
    """the daily rows and the crop rows of a run's output"""
    daily_text, crop_text = open(path, encoding="utf-8").read().split('"crop"')
    daily = list(csv.reader(io.StringIO(daily_text.replace('"daily"\n', ""))))[2:]
    crop = list(csv.reader(io.StringIO(crop_text.strip("\n"))))[2:]
    return [r for r in daily if len(r) > 8], [r for r in crop if len(r) > 2]


def table(out, soil, scenarios):
    print(f"\n### {soil} ({SOILS[soil]})\n")
    print("| scenario | E total | E bare | E crop | T | ET | recharge | θ 0-10 cm | yields |")
    print("|---|---|---|---|---|---|---|---|---|")
    for s in scenarios:
        daily, crop = read(os.path.join(out, f"{soil}_{s}.csv"))
        e = sum(float(r[4]) for r in daily)
        e_bare = sum(float(r[4]) for r in daily if r[1] == "")
        t = sum(float(r[5]) for r in daily)
        et = sum(float(r[6]) for r in daily)
        recharge = sum(float(r[7]) for r in daily)
        theta = sum(float(r[8]) for r in daily) / len(daily)
        yields = ", ".join(f"{float(c[2]):.0f}" for c in crop)
        print(f"| {s} | {e:.0f} | {e_bare:.0f} | {e - e_bare:.0f} | {t:.0f} | {et:.0f} "
              f"| {recharge:.0f} | {theta:.3f} | {yields} |")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--out", required=True, help="directory for the documents and outputs")
    ap.add_argument("--exe", default=os.path.join(ODIN, "build", "monica-run"))
    ap.add_argument("--bug-exe", help="a monica-run with the KA5 REW bug, for D0bug")
    ap.add_argument("--no-run", action="store_true", help="only the tables, from earlier runs")
    args = ap.parse_args()

    scenarios = [s for s in SCENARIOS if s != "D0bug" or args.bug_exe]
    os.makedirs(args.out, exist_ok=True)
    if not args.no_run:
        if "MONICA_PARAMETERS" not in os.environ:
            sys.exit("set MONICA_PARAMETERS (the monica-parameters directory)")
        for soil in SOILS:
            for s in scenarios:
                method, switches = SCENARIOS[s]
                name = f"{soil}_{s}"
                doc = os.path.join(args.out, name + ".jsonc")
                with open(doc, "w", encoding="utf-8") as f:
                    f.write(document(soil, method, switches, name + ".csv"))
                exe = args.bug_exe if s == "D0bug" else args.exe
                r = subprocess.run([exe, name + ".jsonc"], cwd=args.out, capture_output=True, text=True)
                if r.returncode != 0:
                    sys.exit(f"{name}: monica-run failed:\n{r.stdout}{r.stderr}")
                print(f"ran {name}", file=sys.stderr)
    for soil in SOILS:
        table(args.out, soil, scenarios)


if __name__ == "__main__":
    main()
