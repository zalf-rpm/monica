# Plan: core/ as packages, research code apart (done 2026-12-17)

Before MONICA 4 replaces MONICA 3 (from then on scientists read this code,
and a restructuring would confuse them more than help). Written 2026-12-17 on
main-next (1504df80). It takes `plan-code-structure.md` E.2 (packages) forward
and adds the research code.

## Why

- The compiler keeps the boundaries: in Odin a folder is a package, and
  packages can't import each other in a cycle. The crop can't reach into the
  soil, the soil not into the crop, except through what the model passes.
- Code that is rarely used, maybe never validated, stays available but
  apart. The daily MONICA reads without it: hourly FvCB photosynthesis with
  O3 and VOC, STICS nitrification/denitrification/N2O, intercropping.
  Each package's header says what it is and how far it is tested.

## The idea: process slots (not runtime wiring)

Not modular like Simplace (modules connected at runtime with transformation
steps between them): too slow, and every boundary would ask for
recalibration. Instead a few **process slots**:

- a process with a declared interface: an `_In` struct it reads (filled by
  plain field copies, as the crop and soil components already are), its own
  state struct, one procedure type;
- the implementation chosen at setup (a procedure value): one indirect call a
  day, no transformations;
- MONICA's calibrated process is always the default; an alternative is an
  explicit opt-in, a "research extension" in the docs;
- slots only where alternatives exist or research asks for one. Now: soil
  temperature and evapotranspiration (the swappable modules), nitrification /
  denitrification / N2O (MONICA or STICS), photosynthesis (daily or hourly
  FvCB). A slot with clean `_In`/state structs can later be offered through
  the plugin ABI like soil temperature and ET are.

This plan applies the pattern where code moves anyway; more slots when
someone wants an alternative.

## Layout

```
src/monica/core/            package core: the model (Monica_Model, the day's
                            order, mass balances, the module glue, the
                            crop <-> soil exchange filled here)
src/monica/core/shared/     Soil_Column/Soil_Layer, Crop_To_Soil,
                            Soil_To_Crop, et0 - what crop and soil share
src/monica/core/soil/       water balance, ET, snow, frost, temperature,
                            organic matter, N, transport
src/monica/core/soil/stics/ STICS nitrification, denitrification, N2O
src/monica/core/crop/       the crop components
src/monica/core/crop/hourly/  hourly FvCB photosynthesis with O3 and VOC
                            (Guenther, JJV), the hourly loop included
src/monica/core/intercropping/  the exchange between the two crops' runs
```

Imports only downwards: core -> crop, soil, intercropping, shared;
crop -> crop/hourly, shared; soil -> shared; soil/stics -> shared (its
procedures chosen by the model). The outputs' paths and the state files use
field names, so they don't change; nothing outside `run`, `io` and
`cmd/monica-module` imports `core`.

## Steps (each one: not a single result changes)

0. **Safety net.** A reference binary from 1504df80. `tests/extra_scenarios.py`
   gets STICS nitrification/denitrification/N2O and intercropping next to the
   hourly FvCB/O3/VOC scenario it has. These variants are not in the CI's
   suites; their results are compared with the C++ once (port fidelity, not
   scientific validity: recorded below).
1. **Dead code:** the procedures nothing calls (about 30 in `core/`, getters
   ported from the C++ and unused variants).
2. **`core/shared`** and the cycles broken (`plan-code-structure.md` E.2):
   the crop calls the soil only through the model (residues, N uptake);
   `soil_to_crop_of`/`crop_to_soil` filled at the model level; the module
   glue in the model package.
3. **`core/soil`, `core/crop`**; every `core.X` outside renamed.
4. **`core/crop/hourly`**: FvCB, O3, VOC and the hourly loop out of
   `photosynthesis_step`, which keeps one call.
5. **`core/soil/stics`**: the three STICS procedures and `soil_stics.odin`.
6. **`core/intercropping`**: link, endpoint, exchange; its hooks into the
   crop and the model stay there.
7. **Tools and docs:** `component_check.py`, `field_deps.py` and the scripts
   with paths; `docs/architecture.md`, `components.md`, the process slots in
   `docs/` (what a slot is, which exist, how to add an alternative).

The gate after every step: `tests/refactor_gate.sh` (build, unit tests, the
fixtures, sim-min vs the C++, the extra scenarios vs the reference binary,
component inputs, drivers), then the suites, `check_state.py`,
`check_plugins.py`, `check_intercropping.py`; CI compares with the C++.

## Results

- **Step 0 (2026-12-17).** Reference binary and outputs from 1504df80
  (`build/reference-bin`, `build/out-baseline`, `build/extra-scenarios/*/base`).
  `extra_scenarios.py` has 11 scenarios now (`stics_n`, `intercropping` new).
  Against the C++ (nix build of 72ca56d5, the parameters with both
  fertilizer folder spellings): `fvcb_o3_voc` (hourly FvCB, O3 damage, VOC
  Guenther and JJV) and `stics_n` (STICS nitrification, denitrification,
  N2O) identical in every value - the port is faithful; whether the
  processes are right is another question. Intercropping is close to the
  C++, not identical (known, `tests/check_intercropping.py`). The gate's
  scripts were fixed on the way: `diff_outputs.sh` and `diff_vs_cpp.sh`
  used MONICA 3's `-m` (one CSV per simulation now; a file per event via the
  document, named as the C++'s); `diff_vs_cpp.sh` runs the C++'s
  `sim-min.json` on both and ignores the C++'s CRLF; the gate's
  `components.md` path.
- **Step 1 (2026-12-17).** 32 procedures nothing called removed (309
  lines): crop getters ported from the C++ (temperature sums, anthesis and
  maturity days, `sunlit_and_shaded_lai`, `get_secondary_yield_n_content`,
  `set_perennial_crop_parameters`, the old `calculate_voc_emissions`), the
  FvCB variants (`J_Grote`, the shaded capacity, cubic roots A2/A3), the
  Grote 2014 VOC variant, the soil column, moisture and organic getters,
  the 9-argument STICS `N2O` overload, and constructors for C++ in-class
  defaults that nothing used. Kept: `fvcb_gm_bernacchi_f` (the TODO in
  the hourly FvCB names it as the alternative), the organ index constants
  (a complete set). Gate passed.
- **Step 2 (2026-12-17).** Still one package; the references that would
  cross the coming package boundaries replaced (a text scan of the
  identifiers per file, then none left):
  - the crop step's `soil_organic: ^Soil_Organic` (the dead roots, during
    the step, before the N uptake) -> `Dead_Roots_Sink` (a procedure and its
    data; the model's `monica_model_dead_roots_sink`);
  - the crop's `^Ic_Endpoint` -> `Crop_Ic_Hooks` (endpoint, `is_second_crop`,
    `day_start`, `exchange`; `ic_crop_hooks`);
  - soil moisture's `^Modules` -> `Et_Module_Hook` (the evapotranspiration
    slot; `evapotranspiration_with_modules` takes its data);
  - `crop_to_soil.odin` keeps the interface types (and `soil_to_crop_of`,
    `temperature_under_snow` from soil_frost, which both use); the fills
    reading the crop or soil moisture went to `crop_soil_exchange.odin` (the
    model's), the crop events to `crop_events.odin`;
  - `crop_radiation.odin` goes to shared as it is (the soil's ET0 uses it).

  `component_check.py` understands a cast to a hook's data. Gate, suites
  (67 files identical), `check_state.py`, `check_plugins.py` passed.
- **Step 3 (2026-12-17).** `core/crop` (22 files), `core/soil` (11),
  `core/shared` (`soil_column.odin`, `crop_to_soil.odin`, `et0.odin`,
  `radiation.odin` - was `crop_radiation.odin`); `core` keeps the model, the
  mass balances, the module glue, intercropping and `crop_soil_exchange.odin`.
  Names from another package with its prefix (`shared.Soil_Column`,
  `soil.Soil_Moisture`, `crop.Crop_Module`; a script, comments and strings
  untouched), `run`, `io`, `monica-module` and the tests import the packages
  they use. Odin doesn't allow two packages of one name: the soil parameters
  package (`src/monica/soil`, the C++'s `Soil` namespace: tables,
  pedotransfer, constants) is `src/monica/soil_params` now.
  `component_check.py` finds the files in the packages and reads prefixed
  types. Gate, suites (67 identical), `check_state.py`, `check_plugins.py`
  passed.
- **Step 4 (2026-12-17).** `core/crop/hourly` (package `hourly`): the hourly
  loop out of `photosynthesis_step` into `hourly_photosynthesis` with a
  declared `Hourly_Photosynthesis_In` (one call in the daily code), and the
  FvCB, O3 and VOC files with it. The daily code has its own constants for
  0 °C in K, R and 25 °C in K (it borrowed the VOC's). The package header
  says what it is and how far it is tested. `Crop_O3`/`Crop_Voc` stay
  embedded in `Crop_Module` (outputs unchanged). `component_check.py`: the
  hourly files are read, the hourly In is a sub-model's (like O3 impact),
  its lag tags count. Gate (the hourly scenario identical), suites,
  `check_state.py`, `check_plugins.py` passed.
- **Step 5 (2026-12-17).** `core/soil/stics` (package `stics`): the STICS
  formulas (`stics.odin`, was `soil_stics.odin`; `vnit`, `vdenit`, `n2o` as
  in the C++) and the three procedures for soil organic's slots
  (`stics_processes.odin`: `nitrification`, `denitrification`,
  `n2o_production`, were `*_stics` in `soil_nitrogen.odin`). `soil` doesn't
  know STICS any more: `make_soil_organic` sets MONICA's procedures, the
  model puts STICS' into the slots (`monica_model_choose_n_processes`).
  `component_check.py` reads the slot files (`SLOT_FILES`). Gate (the STICS
  scenario identical), suites, `check_state.py`, `check_plugins.py` passed.
- **Step 6 (2026-12-17).** `core/intercropping` (package `intercropping`).
  Its procedures took the model only for the endpoint and the soil column:
  `make_ic_endpoint` takes the crop module parameters and the soil column,
  `ic_day_start`/`ic_after_crop_step`/`ic_after_soil_step` the endpoint.
  It imports crop, soil and shared; the crop knows it only through
  `Crop_Ic_Hooks` (step 2). Imports now: crop -> hourly, shared; soil ->
  shared; stics -> soil, shared; intercropping -> crop, soil, shared; core
  -> all. Gate (the intercropping scenario identical), suites (incl.
  `sim-min-ic`), `check_state.py`, `check_plugins.py` passed.
- **Step 7 (2026-12-17).** Paths of the moved files updated in the docs,
  comments and scripts (from git's renames). `docs/architecture.md` §1: the
  packages of `core` as a diagram, with what crosses between them;
  `docs/process-slots.md` (new): what a slot is, the four there are (soil
  temperature, ET, the N processes, photosynthesis), how to add an
  alternative or a slot; `CONVENTIONS.md` §6: the layout, the import rules
  and research packages; the README links it; `plan-code-structure.md` E.2
  and `open-issues.md` say it is done. The docs site (monica-4): STICS and
  the hourly FvCB photosynthesis labelled "Research extension" (ported, not
  validated). `field_deps.py` takes paths as arguments: nothing to change.

**Done.** Not a single result changed in any step (the gate against the
reference binary and the C++, the suites).
