# MONICA's tests

- `*.odin`: the unit tests, one Odin package - `pixi run test` (from the
  repository root; with `MONICA_PARAMETERS` set, also that the parameter
  structs' defaults are monica-parameters' `general/*.json`)
- `regressions/`: documents that once crashed monica-run -
  `pixi run python tests/regressions.py`
- `check_plugins.py`, `check_modules.sh`, `check_drivers.py`: the module
  plugins and the Crop2ML modules (CI runs them; see their headers)
- `check_state.py`, `check_intercropping.py`, `check_cli.py`,
  `check_output_names.py`, `check_shortcuts.py`: saving and loading the
  state, intercropping, the servers' command lines, the output names and
  shortcuts (CI runs them; see their headers)
- `diff_outputs.sh`, `diff_vs_cpp.sh`, `extra_scenarios.py`,
  `refactor_gate.sh`: before/after a change, and against a C++ MONICA build
  (the refactoring gate, below)
- `run.py`, `compare.py`, `deviation.py`, `validate.py`: the test suites,
  below

# Changes that must not change results (the refactoring gate)

A refactoring - moving code, splitting a procedure, renaming, new packages -
must not change a single output value. The rules:

- **Bit-identical.** The same floating-point operations in the same order. A
  step that can't stay identical is stopped and discussed, not "fixed" by
  accepting differences. A change that is meant to change results is a model
  change: behind a switch, off by default, and measured with
  `deviation.py`/`validate.py` (below), not diffed.
- **Outputs don't move.** Output paths (`crop.<field>`, `soil_column.layers.*`)
  and the output names (`src/monica/io/outputs*.jsonc`) keep working. Fields
  moved into a sub-struct are embedded with `using`, so their paths stay.
- **Small and reversible.** Introduce the new thing next to the old one,
  switch the users one by one, then remove the old thing.
- **Docs follow.** Update the affected sections of `docs/architecture.md`
  (and `docs/NAME_MAP.md`, `docs/CONVENTIONS.md` if names or rules change);
  regenerate `docs/components.md`.

## Before the first step

Save the baselines from the commit the change starts from (a C++ MONICA 3
checkout, branch `monica_cpp_legacy`, built in `../monica/build/`, is
optional; see `diff_vs_cpp.sh`):

    BASE=build/out-baseline pixi run bash tests/diff_outputs.sh --save
    mkdir -p ../build/reference-bin && cp build/monica-run ../build/reference-bin/
    pixi run python tests/extra_scenarios.py --save --reference ../build/reference-bin/monica-run

## After every step

    pixi run bash tests/refactor_gate.sh [--no-drivers]

`refactor_gate.sh` stops at the first failing build and otherwise reports
every check:

1. build and unit tests;
2. `diff_outputs.sh`: the fixtures (`sim-min`, `sim-min-events2`,
   `sim-min-setvalue`) byte-identical to `$BASE` (default
   `build/out-baseline`);
3. `diff_vs_cpp.sh`: `sim-min` identical to the C++ MONICA 3 (`CPP_RUN`,
   `CPP_REPO`; skipped without a C++ build). If only the daily section
   differs, it is compared with `compare_mois_digits.py`, because the C++
   writes `Mois` with 3 digits;
4. `extra_scenarios.py`: scenarios the fixtures don't cover, byte-identical
   to the reference binary (skipped if nothing was saved): automatic
   irrigation (workstep and model-level), the FAO-56 dual Kc, output events
   for every crop stage, N-min fertilizing, the hourly FvCB photosynthesis
   with O3 and VOC, STICS nitrification/denitrification/N2O, intercropping, a
   Transplant workstep, perennials with cuttings;
5. `tools/component_check.py check`: the components' declared inputs
   (`docs/CONVENTIONS.md` §9b), and `docs/components.md` up to date;
6. `compile_drivers.sh`: the test drivers and `monica-module` still compile
   (left out with `--no-drivers`).

The logs are in `build/refactor-gate/`.

## Where they apply, and before merging

- `check_modules.sh` (Linux/CI) for changes touching the module glue
  (`core/soil_temperature_impl.odin`, `core/soil_evapotranspiration_impl.odin`)
  or `src/monica/modules`; `modules_before_after.sh <reference bin dir>`
  compares the Crop2ML modules as drivers and integrated with the reference
  binary (about 30 minutes a run).
- `check_state.py` (saving and loading the model state), `check_plugins.py`,
  `check_intercropping.py`.
- The test suites: `pixi run suites ...` and `pixi run compare` against a run
  of the reference binary (below); CI compares every push with the C++
  MONICA 3, value by value.

# Test suites

Runs simulation suites with a MONICA build and compares the results of
different builds - Linux against Windows, MONICA 4 against the C++ MONICA 3,
a new version against an old one - and compares the simulations with
measurements. Plain Python (>= 3.11, standard library only); `pixi run`
provides one.

## Running

    pixi run suites --monica build/monica-run --engine linux --out results/linux
    pixi run compare results/linux results/windows
    pixi run deviation results/main results/fix   # how much, for intended changes

`run.py` runs every simulation of every suite in parallel, each in its own
directory `<out>/<suite>/<sim>/` (`out.csv`, any further output files,
`monica.log`), and writes `<out>/metadata.json`: engine label, platform,
MONICA version and commit, the commits of monica-parameters and of each suite,
return codes and run times. Useful options:

- `--params DIR`: another monica-parameters checkout (default: the submodule),
  e.g. to see what a parameter change does
- `--source DIR`: the MONICA checkout the tested build comes from, if not this
  one (recorded in `metadata.json`)
- `--only SUITE ...`: just these suites
- `--use SUITE=DIR`: a local directory instead of the suite's pinned source,
  e.g. to try out changes to a scenario repository before committing them
- `--monica` takes anything accepting `monica-run`'s arguments. For a Docker
  image: `MONICA_IMAGE=<image> pixi run suites --monica tests/docker-monica-run.sh ...`

`compare.py` compares all output files section by section ("daily", "crop",
...), values numerically with the suite's tolerances. It prints a Markdown
report (also to the GitHub job summary in CI) listing, per column, how many
values differ, the largest absolute and relative difference and where it first
occurs, and exits with 1 if anything differs. It also notes when the two runs
used different inputs (MONICA source, parameters, suite commits).
Columns are matched by name: if the two builds write different column sets,
that is listed, and the columns both write are still compared. `--ignore
SUITE/SIM ...` skips simulations a build is known not to support (listed in
the report), e.g. `hohenfinow2/sim-min-ic` for a build without intercropping.

`deviation.py` is for changes that are *meant* to change results - a bug fix,
a parameter change, a new model version: not whether, but by how much. A
row-by-row comparison of daily values mostly measures timing there (a crop
maturing a day earlier shows its whole biomass as the difference on that
day), so it compares quantities that don't depend on single days:

- sections without daily rows (`crop`, `yearly`, `monthly`, events) value by
  value - per harvest, year or event - grouped by crop where there is a `Crop`
  column: mean and mean absolute relative change, range, change of the total,
  and where the largest change occurs
- daily time series (a `Date` column with one row per day), per simulation:
  the change of a column's mean over the run (equivalent to its total) and of
  its end value (the meaningful one for cumulative columns and pools)

Values that are 0 in A are counted separately, layer columns (`Mois_1`,
`Mois_2`, ...) are pooled unless `--per-layer` is given, and each suite gets
its own tables, largest changes first (`--top N`, `--all` also lists
unchanged columns). It also takes `--ignore` and always exits with 0.

## Simulated vs measured

    pixi run validate results/linux --out validation
    pixi run validate results/linux --out validation --baseline old/validation.json

`validate.py` compares the simulations with measurements, for the suites
whose `monica-test.toml` has `[[observed]]` entries (muencheberg_v140: yields
and soil organic carbon; microlysimeter: N and water leaching). It writes to
`--out`:

- `report.md`: per measured quantity a table with n, measured and simulated
  mean, bias (mean of sim − obs), MAE, RMSE, nRMSE (RMSE / measured mean), R²,
  Willmott's index of agreement d and the Nash-Sutcliffe efficiency NSE - for
  all measurements and per group (crop, treatment, lysimeter, ...)
- `report.html`: the same plus the plots - per simulation the simulated time
  series as a line and the measurements as dots (with error bars where there
  is a standard deviation), and simulated vs measured per group with the 1:1
  line - and the statistics per simulation. Clicking a panel of a plot opens
  a large version of it (← → step through the panels, Esc closes)
- `validation.json`: the statistics. Given as `--baseline` to a later run, the
  tables also show the change of the RMSE, e.g. before and after a change.

It reads the measurements from the suites at the commits the results were
made with (`--use SUITE=DIR` for a local directory). The plots need
matplotlib, which is why the task runs in pixi's `validate` environment;
`--no-plots` works with plain Python. It always exits with 0 (unless something
can't be read): the statistics are information, not a test.

## In CI

`.github/workflows/odin.yml` builds MONICA with pixi (Linux, Windows), with
Nix and as the Docker image, and runs the suites with the pixi builds. The
`cpp-reference` job runs the C++ MONICA 3 at the commit `versions.json` pins
(`cpp_reference`) on its own copy of the suites, and `compare` checks that
MONICA 4 gives exactly its results (`cpp_reference.ignore`: simulations of
features MONICA 4 doesn't have). The results are kept as workflow artifacts.

The `validate` job runs `validate.py` on the Linux build's results. The run
page shows the statistics, with the change of the RMSE since the previous
main build (whose `validation-json` artifact it downloads), and links the
plots: the `report.html` artifact, a single HTML file. For main pushes and
tags it also publishes the run to
[zalf-rpm/monica_validation](https://github.com/zalf-rpm/monica_validation),
whose page https://zalf-rpm.github.io/monica_validation/ shows the statistics
over time (with the plots of releases and of the latest runs). That needs the
`VALIDATION_DEPLOY_KEY` secret: the private half of a deploy key with write
access to monica_validation; without it the step is skipped.

For tags, the `release-results` job attaches the results and the validation
report to the release as `monica-test-results_<tag>.tar.xz` (about 10 MB;
`results/` and `validation/`), so later versions can be compared with it
locally:

    gh release download <tag> -p 'monica-test-results_*' && tar -xJf monica-test-results_<tag>.tar.xz
    pixi run suites --monica build/monica-run --out mine
    pixi run deviation results mine
    pixi run validate mine --out validation-mine --baseline validation/validation.json

To compare any two versions (commits, tags, branches; 3.7.0 and later, the
C++ MONICA 3 as well as MONICA 4) without building them yourself: Actions →
"Compare two versions" → Run workflow (`.github/workflows/compare-versions.yml`).
It builds both with Nix, runs them with the same suites (those of the branch
you start it from), each with its own monica-parameters, and shows
`compare.py`, `deviation.py` and `validate.py` (B against A) on the run page.

## Adding a suite

1. Put a `monica-test.toml` into the scenario directory or repository:

   ```toml
   # simulations to run, globs relative to this file
   sims = ["sim_files/sim*.json"]

   [compare]
   # exact equality unless a column below says otherwise
   default = { atol = 0.0, rtol = 0.0 }
   # SOC_0_30_g_m2 = { rtol = 1e-9 }   # per-column exceptions, with a reason

   # optional: measurements to compare the simulations with (validate.py)
   [[observed]]
   name = "Yield"                 # title in the report, key for --baseline
   file = "yield_measured.csv"    # CSV with a header row
   sim-map = "sim-map.csv"        # "sim" column + columns matched to the row,
   # sim = "*/{site}/sim-min"     #   or a pattern: {column} from the row, glob
   key = "year"                   # matched against output.key, or instead
   # date = "date"                #   a date column (YYYY-MM-DD) for daily output
   value = "yield_dm_kg_ha"
   # sd = "sd"                    # error bars
   unit = "kg DM/ha"
   group = "crop"                 # statistics per crop
   label = "T{treatment} {plot_no}"  # plot title per simulation
   output = { section = "crop", column = "Yield", key = "harv-year" }
   ```

   `output` can also have `scale` (factor for the simulated values) and
   `accumulate`: `"since-first"` sums the daily values after the first
   measurement date up to each measurement (cumulative measurements),
   `"since-previous"` since the previous measurement (amounts per sampling
   period). The details are at the top of `validate.py`; the
   [microlysimeter](https://github.com/zalf-rpm/microlysimeter) and
   [muencheberg_v140](https://github.com/zalf-rpm/muencheberg_v140)
   manifests are examples.

   The simulations' `sim.json` must use relative paths and
   `${MONICA_PARAMETERS}` (no machine-specific paths). Each runs in its own
   output directory and gets its main output file via `monica-run -o`.

2. Add it to `suites.toml`: `path` for a directory in this repository, or
   `git` and `rev` (a full commit hash) for a scenario repository (and `dir`
   for a directory in it). Updating a
   scenario means bumping its `rev`, so every MONICA commit is tested against
   fixed scenarios.
