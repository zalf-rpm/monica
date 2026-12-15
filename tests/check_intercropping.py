"""Compares the intercropping simulation (hohenfinow2/sim-min-ic) of MONICA 4
with the C++ MONICA 3's, per season and with tolerances: MONICA 4's
intercropping is two runs in two threads that see each other's crop of the
same day, MONICA 3's was its sequential variant (one crop saw the other's of
yesterday), so the results are close, not identical (docs/intercropping.md).

    python3 tests/check_intercropping.py CPP_SIM_DIR ODIN_SIM_DIR

e.g. build/results-cpp/hohenfinow2/sim-min-ic build/results/hohenfinow2/sim-min-ic.
Both directories have out.csv (the first crop, winter wheat) and
sim-min-out2.csv (the second, soybean), daily rows with Date, Crop, AbBiom,
Yield, LAI. Per season (a crop's days in a row): the yield at the end and the
largest aboveground biomass. Plain Python (>= 3.11). Exits with 1 if a value is
off by more than its tolerance or a file is missing.
"""
import csv
import sys
from pathlib import Path

# (relative, absolute [kg ha-1]): a value passes if it is within either.
# Wheat, the taller crop, is within 3% of the C++. Soybean, sown into it, is
# more sensitive: a slightly different soil moisture shifts its emergence in a
# dry spring by days (1995: 4 days, +25% yield), so its tolerance is wider -
# still far below what it would be without the wheat (soybean alone: 3 to 30
# times the biomass, so a lost light competition fails).
TOLERANCES = {
    "out.csv": (0.05, 100.0),
    "sim-min-out2.csv": (0.30, 300.0),
}


def seasons(path: Path) -> list[dict]:
    with open(path, newline="") as f:
        rows = list(csv.reader(f))
    header = rows[1]  # rows[0]: the section's name, rows[2]: the units
    out, current = [], None
    for r in rows[3:]:
        if len(r) != len(header):
            continue
        row = dict(zip(header, r))
        crop = row["Crop"]
        if not crop:
            current = None
            continue
        if current is None or current["crop"] != crop:
            current = {"crop": crop, "start": row["Date"], "yield": 0.0, "max_biomass": 0.0}
            out.append(current)
        current["yield"] = float(row["Yield"])
        current["max_biomass"] = max(current["max_biomass"], float(row["AbBiom"]))
    return out


def main() -> int:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    cpp_dir, odin_dir = Path(sys.argv[1]), Path(sys.argv[2])
    failed = False
    print("| file | crop | season | value | C++ | MONICA 4 | change | ok |")
    print("|---|---|---|---|--:|--:|--:|---|")
    for name, (rel, absolute) in TOLERANCES.items():
        if not (cpp_dir / name).is_file() or not (odin_dir / name).is_file():
            print(f"missing: {name} in {cpp_dir} or {odin_dir}")
            failed = True
            continue
        a, b = seasons(cpp_dir / name), seasons(odin_dir / name)
        if [s["crop"] for s in a] != [s["crop"] for s in b] or [s["start"] for s in a] != [s["start"] for s in b]:
            print(f"{name}: different seasons: {[(s['crop'], s['start']) for s in a]} vs {[(s['crop'], s['start']) for s in b]}")
            failed = True
            continue
        for x, y in zip(a, b):
            for key in ("yield", "max_biomass"):
                diff = y[key] - x[key]
                ok = abs(diff) <= absolute or abs(diff) <= rel * abs(x[key])
                failed |= not ok
                change = f"{diff / x[key] * 100:+.1f}%" if x[key] else f"{diff:+.0f}"
                print(f"| {name} | {x['crop']} | {x['start'][:4]} | {key} | {x[key]:.0f} | {y[key]:.0f} | {change} | {'yes' if ok else '**no**'} |")
    print()
    print("**Intercropping: outside the tolerances**" if failed else "Intercropping: within the tolerances")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
