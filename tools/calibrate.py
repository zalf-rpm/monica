#!/usr/bin/env python3
"""Calibrate cultivar parameters against a test suite's measurements.

    pixi run -e calibrate calibrate -- muencheberg_v140
    pixi run -e calibrate calibrate -- muencheberg_v140 --crops "winter wheat" --steps phenology growth

The steps are in calibration/<suite>/calibration.toml (see the one of
muencheberg_v140): per crop, the steps run in order, each one starting from the
cultivar the previous step left. A step names its free parameters in a CSV like
the AMEI calibrations' (name, position in array, low, high, optguess, derived
params) and its target:

  maturity  the crop is ripe shortly before it is harvested: harvest date minus
            the simulated maturity date within window-days counts as right; a
            crop not ripe at harvest counts as the days its remaining
            temperature sum needs (degree-days-per-day)
  yield     the [[observed]] measurements of monica-test.toml (`observed`),
            treatment-year means over the plots of `treatments`

Only the calibration years go into the objective (`calibration-years`:
"alternate", every other harvest year of the crop with measurements; or odd,
even, all); the others are kept for the evaluation. SCE-UA (spotpy)
minimises the RMSE of the residuals plus a pull towards the starting values
(`regularization`, in the target's unit per parameter range), with each seed of
--seeds; the best run is adopted. The simulations run with a copy of
monica-parameters in which only the calibrated cultivar file differs (symlinks),
so neither the suite nor the parameters are changed.

Writes to calibration/<suite>/out/<crop>/: per step best.csv (default and
calibrated values, both seeds) and cultivar.json, the final
<cultivar>_<region>.json, and report.md (yield and maturity statistics for the
calibration and the evaluation years, per treatment, before and after each
step).
"""
from __future__ import annotations

import argparse
import concurrent.futures as cf
import copy
import csv
import json
import math
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import tomllib
from dataclasses import dataclass, field
from datetime import date
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
TESTS = ROOT / "tests"
sys.path.insert(0, str(TESTS))
import compare  # noqa: E402  (read_sections)
import run  # noqa: E402  (suite checkouts, manifests)
import validate  # noqa: E402  (measurements -> simulations)

RELDEV = {"path": "current_crop_module.relative_total_development", "name": "RelDev4", "round": 5}
EVENTS = ["maturity", ["CM-count", "Date"],
          "Harvest", ["CM-count", "Date", "Crop", "Year", "Yield", "Stage", RELDEV]]


# --- parameters (the AMEI calibrations' CSV) ---------------------------------

@dataclass
class Row:
    name: str
    position: tuple[int, ...] | None
    low: float | None
    high: float | None
    optguess: float | None
    derived: str | None

    @property
    def key(self) -> str:
        return self.name if self.position is None else f"{self.name}_{'_'.join(map(str, self.position))}"


def read_rows(path: Path) -> list[Row]:
    def num(v: str | None) -> float | None:
        return float(v) if v and v.strip() else None
    rows = []
    with path.open(newline="") as f:
        for r in csv.DictReader(f):
            pos = (r.get("position in array") or "").strip()
            rows.append(Row(r["name"].strip(), tuple(int(i) for i in pos.split("_")) if pos else None,
                            num(r.get("low")), num(r.get("high")), num(r.get("optguess")),
                            (r.get("derived params") or "").strip() or None))
    return rows


def values_of(cultivar: dict, name: str) -> list:
    v = cultivar[name]
    if isinstance(v, list) and len(v) == 2 and isinstance(v[0], list) and isinstance(v[1], str):
        return v[0]
    return v


def scalar(v: Any) -> Any:
    return v[0] if isinstance(v, list) and len(v) == 2 and isinstance(v[1], str) else v


def get_value(cultivar: dict, row: Row) -> float:
    if row.position is None:
        return scalar(cultivar[row.name])
    a = values_of(cultivar, row.name)
    for i in row.position:
        a = a[i]
    return a


def set_value(cultivar: dict, row: Row, value: float) -> None:
    if row.position is None:
        v = cultivar[row.name]
        if isinstance(v, list) and len(v) == 2 and isinstance(v[1], str):
            v[0] = value
        else:
            cultivar[row.name] = value
        return
    a = values_of(cultivar, row.name)
    for i in row.position[:-1]:
        a = a[i]
    a[row.position[-1]] = value


def apply(cultivar: dict, rows: list[Row], x: dict[str, float]) -> dict:
    """The cultivar with the free values x and the derived ones (computed from
    the starting cultivar, `cultivar` in the expressions)."""
    c = copy.deepcopy(cultivar)
    ns: dict[str, Any] = {"cultivar": cultivar, "math": math, "min": min, "max": max, **x}
    for r in rows:
        if r.derived is not None:
            value = eval(r.derived, {"__builtins__": {}}, ns)  # noqa: S307 - our own CSV
            ns[r.key] = value
        elif r.key in x:
            value = x[r.key]
        else:
            continue
        if r.name in cultivar:
            set_value(c, r, round(value, 6))
    return c


# --- the suite ---------------------------------------------------------------

@dataclass
class Harvest:
    sim: str
    year: str
    crop: str
    date: date
    yield_: float
    stage: float
    reldev: float
    maturity: date | None


@dataclass
class Measurement:
    sim: str
    treatment: str
    year: str
    value: float


@dataclass
class Suite:
    name: str
    directory: Path
    sims: dict[str, Path]  # name (as in the measurements' sim-map) -> sim.json
    treatment_of: dict[str, str]
    observed: dict[str, list[Measurement]] = field(default_factory=dict)  # crop -> yields


def load_suite(name: str, cfg: dict, suite_dir: Path | None) -> Suite:
    defs = {s["name"]: s for s in tomllib.loads((TESTS / "suites.toml").read_text())["suite"]}
    directory = suite_dir or run.suite_dir(defs[name], {}, TESTS / ".suites")
    manifest = tomllib.loads((directory / "monica-test.toml").read_text())
    sims = {str(p.relative_to(directory).with_suffix("")): p
            for p in run.sim_files(directory, manifest["sims"])}
    spec = next(o for o in manifest.get("observed", []) if o["name"] == cfg["observed"])
    resolve = validate.sim_resolver(spec, directory, list(sims))
    tcol, ccol = cfg.get("treatment-column", "treatment"), spec["group"]
    suite = Suite(name, directory, sims, {})
    for row in validate.read_csv(directory / spec["file"]):
        v = validate.to_float(row.get(spec["value"]))
        sim = resolve(row)
        if v is None or sim not in sims:
            continue
        t = row[tcol].strip()
        suite.treatment_of[sim] = t
        suite.observed.setdefault(row[ccol].strip(), []).append(Measurement(sim, t, row[spec["key"]].strip(), v))
    return suite


def iso(s: str) -> date:
    return date.fromisoformat(s.strip())


class Runner:
    """Runs a suite's simulations with a cultivar file replaced."""

    def __init__(self, suite: Suite, params: Path, monica: Path, jobs: int, work: Path):
        self.suite, self.params, self.monica, self.jobs, self.work = suite, params, monica, jobs, work
        self.sim_json: dict[str, Path] = {}
        for name, path in suite.sims.items():
            s = json.loads(path.read_text())
            for k in ("crop.json", "site.json", "climate.csv"):
                if isinstance(s.get(k), str) and s[k]:
                    s[k] = str((path.parent / s[k]).resolve())
            s["include-file-base-path"] = str(work / "params")
            out = s.setdefault("output", {})
            out["events"] = EVENTS
            out.setdefault("csv-options", {})["include-aggregation-rows"] = False
            out["csv-options"]["csv-separator"] = ";"
            p = work / "sims" / (name.replace("/", "__") + ".json")
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(json.dumps(s))
            self.sim_json[name] = p

    def overlay(self, rel: str, cultivar: dict) -> None:
        """work/params: monica-parameters with rel replaced by cultivar."""
        root = self.work / "params"
        if root.exists():
            shutil.rmtree(root)
        parts = Path(rel).parts
        src, dst = self.params, root
        for depth, part in enumerate(parts):
            dst.mkdir(parents=True)
            for entry in os.listdir(src):
                if entry != part:
                    (dst / entry).symlink_to(src / entry)
            if depth == len(parts) - 1:
                (dst / part).write_text(json.dumps(cultivar, indent=2, ensure_ascii=False))
            src, dst = src / part, dst / part

    def run(self, rel: str, cultivar: dict, sims: list[str]) -> dict[str, list[Harvest]]:
        self.overlay(rel, cultivar)
        env = {**os.environ, "MONICA_PARAMETERS": str(self.work / "params")}

        def one(name: str) -> tuple[str, list[Harvest]]:
            out = self.work / "out" / (name.replace("/", "__") + ".csv")
            out.parent.mkdir(parents=True, exist_ok=True)
            rc = subprocess.call([str(self.monica), "-o", str(out), str(self.sim_json[name])],
                                 env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if rc != 0:
                return name, []
            secs = compare.read_sections(out)
            mat: dict[str, date] = {}
            if "maturity" in secs:
                s = secs["maturity"]
                cols = s.split(s.header)
                for line in s.rows:
                    c = dict(zip(cols, s.split(line)))
                    mat[c["CM-count"]] = iso(c["Date"])
            hs = []
            s = secs["Harvest"]
            cols = s.split(s.header)
            for line in s.rows:
                c = dict(zip(cols, s.split(line)))
                m = mat.get(c["CM-count"])
                hs.append(Harvest(name, c["Year"], c["Crop"], iso(c["Date"]), float(c["Yield"] or "nan"),
                                  float(c["Stage"] or "nan"), float(c["RelDev4"] or "nan"),
                                  m if m and m <= iso(c["Date"]) else None))
            return name, hs

        with cf.ThreadPoolExecutor(self.jobs) as ex:
            return dict(ex.map(one, sims))


# --- targets -----------------------------------------------------------------

def split_years(suite: "Suite", crop_name: str, how: str) -> tuple[set[str], set[str]]:
    """(calibration, evaluation) harvest years of a crop. "alternate": every
    other year with measurements, in order (a fixed rotation can put a crop
    into even years only, so odd/even could leave nothing); "odd"/"even": by
    the year; "all": all years in both."""
    years = sorted({m.year for m in suite.observed.get(crop_name, [])})
    if how == "alternate":
        cal = set(years[::2])
    elif how in ("odd", "even"):
        cal = {y for y in years if (int(y) % 2 == 1) == (how == "odd")}
    elif how == "all":
        return set(years), set(years)
    else:
        raise ValueError(f"calibration-years: {how!r} (alternate, odd, even or all)")
    return cal, set(years) - cal


@dataclass
class Crop:
    name: str
    cultivar_file: str
    output_crop: str


def maturity_residuals(cfg: dict, crop: Crop, cultivar: dict, runs: dict[str, list[Harvest]],
                       years: set[str] | None) -> list[float]:
    lo, hi = cfg.get("window-days", [0, 14])
    per_day = cfg.get("degree-days-per-day", 9.0)
    total = sum(values_of(cultivar, "stage_temperature_sum"))
    res = []
    for hs in runs.values():
        for h in hs:
            if h.crop != crop.output_crop or (years is not None and h.year not in years):
                continue
            if h.maturity is not None:
                d = (h.date - h.maturity).days
            else:  # not ripe: the days its remaining temperature sum would need
                d = -(1.0 - min(h.reldev, 1.0)) * total / per_day if math.isfinite(h.reldev) else -60.0
            res.append(d - lo if d < lo else d - hi if d > hi else 0.0)
    return res


def yield_pairs(suite: Suite, crop: Crop, runs: dict[str, list[Harvest]], years: set[str] | None,
                treatments: list[str] | None, scale: float) -> list[tuple[str, str, float, float]]:
    """(treatment, year, observed, simulated) treatment-year means over the plots."""
    sim_y = {(h.sim, h.year): h.yield_ for hs in runs.values() for h in hs if h.crop == crop.output_crop}
    cells: dict[tuple[str, str], tuple[list[float], list[float]]] = {}
    for m in suite.observed.get(crop.name, []):
        if (treatments and m.treatment not in treatments) or (years is not None and m.year not in years):
            continue
        s = sim_y.get((m.sim, m.year))
        if s is None or not math.isfinite(s):
            continue
        o_l, s_l = cells.setdefault((m.treatment, m.year), ([], []))
        o_l.append(m.value * scale)
        s_l.append(s * scale)
    return [(t, y, statistics.mean(o), statistics.mean(s)) for (t, y), (o, s) in sorted(cells.items())]


def yield_residuals(suite: Suite, crop: Crop, runs, years: set[str] | None, treatments, scale: float) -> list[float]:
    return [s - o for _, _, o, s in yield_pairs(suite, crop, runs, years, treatments, scale)]


# --- calibration -------------------------------------------------------------

def rmse(v: list[float]) -> float:
    return math.sqrt(sum(x * x for x in v) / len(v)) if v else float("nan")


class Step:
    def __init__(self, cfg: dict, top: dict, suite: Suite, crop: Crop, runner: Runner, base: Path):
        self.cfg, self.top, self.suite, self.crop, self.runner = cfg, top, suite, crop, runner
        self.rows = read_rows(base / cfg["params"])
        self.free = [r for r in self.rows if r.derived is None and r.low is not None]
        # years = "all": every harvest (a step without measurements, e.g.
        # maturity against the harvest dates, can't leak into the evaluation)
        how = cfg.get("years", top.get("calibration-years", "alternate"))
        self.years: set[str] | None = None if how == "all" else split_years(suite, crop.name, how)[0]
        self.treatments = cfg.get("treatments")
        sims = [s for s, t in suite.treatment_of.items() if not self.treatments or t in self.treatments]
        self.sims = sorted(sims)
        self.evaluations = 0

    def residuals(self, start: dict, x: dict[str, float]) -> list[float]:
        self.evaluations += 1
        c = apply(start, self.rows, x)
        runs = self.runner.run(self.crop.cultivar_file, c, self.sims)
        if self.cfg["target"] == "maturity":
            res = maturity_residuals(self.cfg, self.crop, c, runs, self.years)
        else:
            res = yield_residuals(self.suite, self.crop, runs, self.years, self.treatments,
                                  self.top.get("yield-scale", 0.001))
        reg = self.cfg.get("regularization", self.top.get("regularization", 0.0))
        if reg and res:
            n = math.sqrt(len(res))
            for r in self.free:
                g = r.optguess if r.optguess is not None else get_value(start, r)
                res.append(reg * n * (x[r.key] - g) / (r.high - r.low))
        return res

    def calibrate(self, start: dict, seeds: list[int], reps: int, out: Path) -> tuple[dict, list[dict]]:
        import spotpy  # only here: the rest works without it

        step = self
        guesses = {r.key: (r.optguess if r.optguess is not None else get_value(start, r)) for r in self.free}
        n = len(self.residuals(start, guesses))

        class Setup:
            def __init__(self):
                self.best: tuple[float, dict[str, float]] = (math.inf, {})
                self.count = 0
                self.params = [spotpy.parameter.Uniform(name=r.key, low=r.low, high=r.high,
                                                        optguess=guesses[r.key]) for r in step.free]

            def parameters(self):
                return spotpy.parameter.generate(self.params)

            def simulation(self, vector):
                x = {r.key: float(a) for r, a in zip(step.free, vector)}
                v = (step.residuals(start, x) + [1e3] * n)[:n]
                # the best evaluation, tracked here: spotpy's csv database
                # doesn't keep every repetition
                obj = rmse(v)
                if obj < self.best[0]:
                    self.best = (obj, x)
                self.count += 1
                return v

            def evaluation(self):
                return [0.0] * n

            def objectivefunction(self, simulation, evaluation, params=None):
                return spotpy.objectivefunctions.rmse(evaluation, simulation)

        runs = []
        for seed in seeds:
            db = out / f"spotpy_seed{seed}"
            setup = Setup()
            sampler = spotpy.algorithms.sceua(setup, dbname=str(db), dbformat="csv",
                                              random_state=seed, save_sim=False)
            sampler.sample(reps, ngs=max(2, len(self.free)), kstop=5, peps=0.01, pcento=0.005)
            obj, x = setup.best
            runs.append({"seed": seed, "x": x, "objective": obj, "evaluations": setup.count})
        best_run = min(runs, key=lambda r: r["objective"])
        return apply(start, self.rows, best_run["x"]), runs


# --- report ------------------------------------------------------------------

def evaluate(top: dict, suite: Suite, crop: Crop, runner: Runner, cultivar: dict) -> dict:
    runs = runner.run(crop.cultivar_file, cultivar, sorted(suite.treatment_of))
    scale = top.get("yield-scale", 0.001)
    cal, other = split_years(suite, crop.name, top.get("calibration-years", "alternate"))
    r: dict[str, Any] = {"years": {"calibration": sorted(cal), "evaluation": sorted(other)}}
    for label, years in (("calibration", cal), ("evaluation", other)):
        pairs = yield_pairs(suite, crop, runs, years, None, scale)
        by_t: dict[str, list] = {}
        for t, _, o, s in pairs:
            by_t.setdefault(t, []).append((o, s))
        r[label] = {t: {"n": len(v), "obs": statistics.mean(o for o, _ in v),
                        "sim": statistics.mean(s for _, s in v),
                        "rmse": rmse([s - o for o, s in v])}
                    for t, v in sorted(by_t.items(), key=lambda kv: validate.natural(kv[0]))}
        allp = [(o, s) for _, _, o, s in pairs]
        r[label]["all"] = {"n": len(allp), "obs": statistics.mean(o for o, _ in allp),
                           "sim": statistics.mean(s for _, s in allp), "rmse": rmse([s - o for o, s in allp])}
    hs = [h for v in runs.values() for h in v if h.crop == crop.output_crop]
    days = [(h.date - h.maturity).days for h in hs if h.maturity]
    r["maturity"] = {"harvests": len(hs), "not ripe": sum(h.maturity is None for h in hs),
                     "days harvest - maturity": statistics.median(days) if days else float("nan")}
    return r


def fmt(v: float, d: int = 2) -> str:
    return "" if v is None or (isinstance(v, float) and not math.isfinite(v)) else f"{v:.{d}f}"


def report(crop: Crop, stages: list[tuple[str, dict]],
           steps: list[tuple[str, list[Row], list[dict], dict, dict, bool]], unit: str) -> str:
    lines = [f"# {crop.name}: calibration ({crop.cultivar_file})", "",
             "Adopted steps: " + (", ".join(n for n, *_, ok in steps if ok) or "none")
             + ". A step is adopted only if the evaluation years' RMSE doesn't get worse.", ""]
    yrs = stages[0][1]["years"]
    lines += ["## Yield, treatment-year means [" + unit + "]", "",
              "RMSE (bias = sim - obs) on the calibration years and on the evaluation years (not used).",
              f"Calibration years: {', '.join(yrs['calibration'])}; evaluation years: {', '.join(yrs['evaluation'])}.", ""]
    treatments = [t for t in stages[0][1]["calibration"] if t != "all"] + ["all"]
    for label in ("calibration", "evaluation"):
        lines += [f"**{label} years**", "", "| | " + " | ".join(f"T{t}" if t != "all" else "all" for t in treatments) + " |",
                  "|---|" + "---|" * len(treatments)]
        for name, ev in stages:
            cells = []
            for t in treatments:
                c = ev[label].get(t)
                cells.append(f"{fmt(c['rmse'])} ({c['sim'] - c['obs']:+.2f})" if c else "")
            lines.append(f"| {name} | " + " | ".join(cells) + " |")
        obs = stages[0][1][label]["all"]["obs"]
        lines += ["", f"(observed mean {obs:.2f}, n = {stages[0][1][label]['all']['n']})", ""]
    lines += ["## Maturity at harvest", "", "| | harvests | not ripe at harvest | median days harvest - maturity |",
              "|---|---|---|---|"]
    for name, ev in stages:
        m = ev["maturity"]
        lines.append(f"| {name} | {m['harvests']} | {m['not ripe']} | {fmt(m['days harvest - maturity'], 0)} |")
    lines.append("")
    for name, rows, seed_runs, before, after, ok in steps:
        lines += [f"## Step {name}" + ("" if ok else " - rejected (the evaluation years got worse)"), "",
                  "| parameter | before | after | low | high |", "|---|---|---|---|---|"]
        for r in rows:
            if r.name not in before:
                continue
            lines.append(f"| {r.key} | {fmt(get_value(before, r), 6)} | {fmt(get_value(after, r), 6)} | "
                         f"{'' if r.low is None else r.low:} | {'' if r.high is None else r.high} |")
        best_x = min(seed_runs, key=lambda r: r["objective"])["x"]
        at_bound = [f"{r.key} = {best_x[r.key]:.4g} (bounds {r.low:g}..{r.high:g})" for r in rows
                    if r.key in best_x and r.low is not None and r.high is not None
                    and min(best_x[r.key] - r.low, r.high - best_x[r.key]) <= 0.01 * (r.high - r.low)]
        if at_bound:
            lines += ["", "**At a bound** (the data wants more - the parameter may be compensating for "
                      "something else): " + "; ".join(at_bound)]
        lines += ["", "Seeds: " + "; ".join(
            f"seed {s['seed']}: objective {s['objective']:.3f} after {s['evaluations']} evaluations, "
            + ", ".join(f"{k} {v:.4g}" for k, v in s["x"].items()) for s in seed_runs), ""]
    return "\n".join(lines)


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("suite", help="calibration/<suite>/calibration.toml")
    p.add_argument("--crops", nargs="*", help="only these crops (default: all of the file)")
    p.add_argument("--steps", nargs="*", help="only these steps (each starts from the cultivar "
                   "the previous step wrote to the output directory, else from the default)")
    p.add_argument("--suite-dir", type=Path, help="the suite's files (default: the pinned checkout)")
    p.add_argument("--params", type=Path, default=Path(os.environ.get("MONICA_PARAMETERS", ROOT / "monica-parameters")))
    p.add_argument("--monica-run", type=Path, default=ROOT / "build" / ("monica-run.exe" if os.name == "nt" else "monica-run"))
    p.add_argument("--seeds", type=int, nargs="*", default=[1, 7])
    p.add_argument("--reps", type=int, default=1500, help="maximum evaluations per seed (SCE-UA)")
    p.add_argument("--jobs", type=int, default=os.cpu_count())
    p.add_argument("--out", type=Path, help="default: calibration/<suite>/out")
    a = p.parse_args()

    base = ROOT / "calibration" / a.suite
    top = tomllib.loads((base / "calibration.toml").read_text())
    out_root = a.out or base / "out"
    suite = load_suite(top["suite"], top, a.suite_dir)
    region = top["region"]
    unit = top.get("yield-unit", "t DM/ha")
    crops = [Crop(n, c["cultivar"], c["output-crop"]) for n, c in top["crops"].items()
             if not a.crops or n in a.crops]
    with tempfile.TemporaryDirectory(prefix="calibrate-") as tmp:
        runner = Runner(suite, a.params.resolve(), a.monica_run.resolve(), a.jobs, Path(tmp))
        for crop in crops:
            out = out_root / crop.name.replace(" ", "-")
            out.mkdir(parents=True, exist_ok=True)
            default = json.loads((a.params / crop.cultivar_file).read_text())
            cultivar = default
            stages = [("default", evaluate(top, suite, crop, runner, default))]
            done = []
            adopted: list[str] = []
            accepted_ev: float | None = None
            for scfg in top["steps"]:
                name = scfg["name"]
                sdir = out / name
                if a.steps and name not in a.steps:
                    if (sdir / "cultivar.json").exists() and not (sdir / "REJECTED").exists():
                        cultivar = json.loads((sdir / "cultivar.json").read_text())
                        adopted.append(name)
                    continue
                sdir.mkdir(exist_ok=True)
                (sdir / "REJECTED").unlink(missing_ok=True)
                step = Step(scfg, top, suite, crop, runner, base)
                print(f"==> {crop.name}: {name} ({len(step.free)} parameters, {len(step.sims)} simulations)", flush=True)
                after, seed_runs = step.calibrate(cultivar, a.seeds, a.reps, sdir)
                (sdir / "cultivar.json").write_text(json.dumps(after, indent=2, ensure_ascii=False) + "\n")
                with (sdir / "best.csv").open("w", newline="") as f:
                    w = csv.writer(f)
                    w.writerow(["name", "position in array", "before", "after", "low", "high", "derived params"])
                    for r in step.rows:
                        if r.name in cultivar:
                            w.writerow([r.name, "_".join(map(str, r.position or ())), get_value(cultivar, r),
                                        get_value(after, r), r.low, r.high, r.derived or ""])
                (sdir / "seeds.json").write_text(json.dumps(seed_runs, indent=2) + "\n")
                ev = evaluate(top, suite, crop, runner, after)
                # adopted only if the evaluation years don't get worse (the
                # calibration years always do better: that says nothing)
                prev = stages[-1][1]["evaluation"]["all"]["rmse"] if accepted_ev is None else accepted_ev
                tol = top.get("max-evaluation-worsening", 0.0)
                ok = ev["evaluation"]["all"]["rmse"] <= prev * (1.0 + tol)
                done.append((name, step.rows, seed_runs, cultivar, after, ok))
                stages.append((f"after {name}" + ("" if ok else " (rejected)"), ev))
                if ok:
                    cultivar = after
                    accepted_ev = ev["evaluation"]["all"]["rmse"]
                    adopted.append(name)
                else:
                    (sdir / "REJECTED").write_text(
                        f"evaluation years RMSE {ev['evaluation']['all']['rmse']:.3f} > {prev:.3f}\n")
                print(f"    {step.evaluations} evaluations; " + "; ".join(
                    f"seed {s['seed']}: {s['objective']:.3f}" for s in seed_runs)
                    + ("" if ok else f"; rejected: evaluation years worse ({ev['evaluation']['all']['rmse']:.3f} > {prev:.3f})"),
                    flush=True)
            final = dict(cultivar)
            final["name"] = f"{default.get('name', Path(crop.cultivar_file).stem)} ({region})"
            final["description"] = (f"calibrated for {region} ({top['suite']}, steps "
                                    f"{', '.join(adopted) or 'none adopted'}; tools/calibrate.py)")
            regional = Path(crop.cultivar_file).with_name(f"{Path(crop.cultivar_file).stem}_{region}.json")
            (out / regional.name).write_text(json.dumps(final, indent=2, ensure_ascii=False) + "\n")
            (out / "report.md").write_text(report(crop, stages, done, unit) + "\n")
            (out / "evaluation.json").write_text(json.dumps(stages, indent=2, default=str) + "\n")
            print((out / "report.md").read_text(), flush=True)
            print(f"wrote {out}/ ({regional} for monica-parameters)", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
