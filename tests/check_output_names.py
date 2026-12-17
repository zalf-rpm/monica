"""The readable output names (src/monica/io/outputs-named.jsonc,
docs/plan-output-names.md) give the values of MONICA 3's names: Hohenfinow2's
sim-min, once with the old names and once with the new ones (rounded as the
old one rounds), every day compared. The stresses are 1 - the old factor
(without a crop both are missing, written as 0).
The new names without an old one must give numbers.

    python tests/check_output_names.py --monica build/monica-run --work build/check-output-names

Needs MONICA_PARAMETERS. Exits with 1 on a difference.
"""
import argparse
import csv
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EX = ROOT / "examples" / "Hohenfinow2"
IO = ROOT / "src" / "monica" / "io"
ORGANS = {"IncRoot": "root", "IncLeaf": "leaf", "IncShoot": "shoot", "IncFruit": "fruit"}


def jsonc(path: Path) -> dict:
    text = "\n".join(l for l in path.read_text(encoding="utf-8").splitlines() if not l.lstrip().startswith("//"))
    return json.loads(text)


LAST_STDERR = [""]


def run(monica: str, work: Path, name: str, cols: list, quiet: bool = False) -> list[list[str]] | None:
    sim = json.loads((EX / "sim-min.json").read_text())
    for k in ("crop.json", "site.json", "climate.csv"):
        sim[k] = str(EX / sim[k])
    sim["output"]["events"] = ["daily", cols]
    path = work / f"{name}.sim.json"
    path.write_text(json.dumps(sim, indent=1))
    out = work / f"{name}.csv"
    out.unlink(missing_ok=True)
    r = subprocess.run([monica, "-o", str(out), str(path)], capture_output=True, text=True)
    if r.returncode != 0 or not out.is_file():
        print(f"FAIL {name}: exit {r.returncode}\n{r.stderr[-2000:]}")
        return None
    LAST_STDERR[0] = r.stderr
    if r.stderr.strip() and not quiet:
        print(f"     {name} stderr: {r.stderr.strip()[:1000]}")
    with open(out, newline="") as f:
        return [row for row in csv.reader(f) if row]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--monica", default=str(ROOT / "build" / "monica-run"))
    ap.add_argument("--work", default=str(ROOT / "build" / "check-output-names"))
    a = ap.parse_args()
    work = Path(a.work)
    work.mkdir(parents=True, exist_ok=True)

    old = jsonc(IO / "outputs.jsonc")
    new = jsonc(IO / "outputs-named.jsonc")

    pairs = []  # (new name, old name, old column, new column, flipped)
    alone = []  # new names without an old one
    for n, d in new.items():
        m = re.search(r"\(MONICA 3: ([^)]+)\)$", d.get("description", "")) or re.search(
            r"\(1 - ([^)]+)\)$", d.get("description", ""))
        olds = [m.group(1)] if m else []
        if n == "crop.organ_growth":
            olds = list(ORGANS)
        if not olds:
            alone.append(n)
            continue
        for o in olds:
            od = old[o]
            ocol, ncol = {"path": o, "name": o}, {"path": n, "name": n}
            path = od["path"]
            if o in ORGANS:
                ncol["organ"] = ORGANS[o]
            elif "organ" in o.lower() or path.startswith("derived.crop.organ"):
                ocol["organ"] = ncol["organ"] = "leaf"
            if od.get("missing") == "last":
                ocol["layers"] = ncol["layers"] = [1, 6]
            flipped = "(1 - " in d.get("description", "")
            if "round" in od and not flipped:
                ncol["round"] = od["round"]
            pairs.append((n, o, ocol, ncol, flipped))

    # the per-layer values: the ones MONICA warns about without layers
    layered = set()
    r = run(a.monica, work, "probe", [{"path": p[1], "name": p[1]} for p in pairs], quiet=True)
    for line in LAST_STDERR[0].splitlines():
        m = re.search(r'"name": "([^"]+)".*has a value per soil layer', line)
        if m:
            layered.add(m.group(1))
    for _, o, ocol, ncol, _ in pairs:
        if o in layered and "layers" not in ocol:
            ocol["layers"] = ncol["layers"] = [1, 3]

    ro = run(a.monica, work, "old", [p[2] for p in pairs])
    rn = run(a.monica, work, "new", [p[3] for p in pairs] + [{"path": n, "name": n} for n in alone])
    if ro is None or rn is None:
        return 1
    # the header's columns: one per value (layers give several)
    ho, hn = ro[1], rn[1]
    io_, in_ = 0, 0
    failed = 0
    days = len(ro) - 3
    for n, o, ocol, ncol, flipped in pairs:
        width = 1
        if "layers" in ocol:
            width = ocol["layers"][1] - ocol["layers"][0] + 1
        bad = 0
        first = None
        for k in range(width):
            for row_o, row_n in zip(ro[3:], rn[3:]):
                vo, vn = row_o[io_ + k], row_n[in_ + k]
                if flipped:
                    r = old[o].get("round", 6)
                    # no crop: both missing, written as 0
                    same = vo == vn == "0" or abs((1 - float(vn)) - float(vo)) <= 0.5 * 10 ** -r + 1e-9
                else:
                    same = vo == vn or (vo.replace(".", "", 1).lstrip("-").isdigit() and float(vo) == float(vn))
                if not same:
                    bad += 1
                    first = first or (row_o[0], vo, vn)
        io_ += width
        in_ += width
        if bad:
            failed += 1
            print(f"FAIL {n} != {o}: {bad} values differ, the first {first}")
    for n in alone:
        vals = [row[in_] for row in rn[3:]]
        try:
            [float(v) for v in vals]
            nonzero = sum(1 for v in vals if float(v) != 0)
            print(f"ok   {n}: {nonzero} of {len(vals)} days not 0")
        except ValueError:
            failed += 1
            print(f"FAIL {n}: not numbers ({vals[:3]})")
        in_ += 1
    print(f"{len(pairs)} pairs over {days} days, {len(alone)} new names: " + ("PASS" if not failed else f"FAIL: {failed}"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
