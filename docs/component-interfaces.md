# Declared component interfaces

How the crop module and the soil components were restructured into components with declared
inputs, and the rules and checks for such refactorings. `docs/architecture.md` (sections 5, 6,
8, 9, 12) explains *why*; this document says *what* each step did and how it was checked, and
holds the labels (A4, C2, D1, F6, the gate, ...) that comments in the code refer to. The
components as they are now: `docs/components.md` (generated); the coding rules for them:
`docs/CONVENTIONS.md` §9b.

Phases A-H restructured without changing a single result. Phase I is a deliberate model change
behind a switch.

---

## Rules for refactorings

- **Bit-identical.** Same floating-point operations in the same order. A step that can't stay
  identical is stopped and discussed, not "fixed" by accepting differences.
- **Outputs don't move.** Output paths (`crop.<field>`, the output names in
  `src/monica/io/outputs.jsonc`) keep working. `tr.dump` labels keep their C++ spelling.
- **Small and reversible.** Introduce the new thing next to the old, switch the readers one by
  one, then remove the old thing.
- **Docs follow.** Update the affected sections of `docs/architecture.md` (and `NAME_MAP.md` /
  `CONVENTIONS.md` if names or rules change).

### The gate (run from the repository root)

| # | Check | Command |
|---|---|---|
| 1 | builds, unit tests | `pixi run build && pixi run test` |
| 2 | same bytes as a baseline saved from the starting commit (the fixtures) | `bash tests/diff_outputs.sh` |
| 3 | same bytes as the C++ MONICA 3 (a C++ checkout built next to this one; the C++ prints `Mois` with 3 digits, compared with `tests/compare_mois_digits.py`) | `bash tests/diff_vs_cpp.sh` |
| 4 | Crop2ML modules unchanged (only for steps touching `soil_temperature_impl`, `soil_evapotranspiration_impl`, `monica/modules`) | `bash tests/check_modules.sh` (Linux / CI) |
| 5 | the C++ test suites, value by value | CI on push (`.github/workflows/odin.yml`) |
| 6 | scenarios the fixtures don't cover, byte-identical to a reference binary: automatic irrigation (workstep and model-level), FAO-56 dual Kc, output sections keyed to every crop event, N-min fertilizing, hourly FvCB with O3 and VOC, a Transplant workstep, perennials with cuttings | `tests/extra_scenarios.py` (`--save --reference <binary>` once, from the starting commit) |
| 7 | the Odin test drivers and `cmd/monica-module` still compile | `tests/compile_drivers.sh` |
| 8 | the Crop2ML modules as drivers and integrated, before/after | `tests/modules_before_after.sh <reference bin dir>` (~30 min per run) |
| 9 | the components' declared inputs; `docs/components.md` up to date (also in CI) | `pixi run check-components`, `tools/component_check.py doc -o docs/components.md --check` |

Per step: 1-3, 6, 7 and 9 in one go with `pixi run bash tests/refactor_gate.sh` (`BASE=` the
baseline directory, `CPP_RUN=` the C++ monica-run; the script's header says how to save the
baselines). 4 and 8 where they apply, 5 at the latest before merging.

---

## Phase 0: preparation

A baseline of the fixtures' outputs and of the extra scenarios from the starting commit, and
reference scans with `tools/field_deps.py` (`fields` of `Crop_Module`, `lag` of
`crop_module_step`: the full previous-day list for phase B; all `crop_module` reads in the soil
files: the reader list for phase A), so each step could be checked against what the code did
before.

## Phase A: crop -> soil exchange (architecture.md §9)

The soil components hold no `^Crop_Module`; this removed the dependency cycle crop <-> soil.

- **A1 `Crop_To_Soil`** (`core/shared/crop_to_soil.odin`), owned by `Monica_Model`, reset each day
  (bare soil = zero values). Filled at the **start of the general step**, not at the end of the
  crop step: worksteps run before the step, and on a harvest day the crop step is skipped while
  the soil components still read the harvested crop's last values (soil transport its N uptake,
  soil organic its NPP, soil moisture its rooting depth; soil moisture treats it as absent
  otherwise). `has_crop` and `being_cleared` carry that. The per-layer arrays are views of the
  crop's arrays (no copy, no allocation), valid for the day. The automatic irrigation trigger,
  checked in the crop step and by a workstep, has its own small `Irrigation_Crop_Window`.
- **A2 The readers** (soil transport, soil organic, soil column, soil temperature modules, soil
  moisture) get the struct as a by-value (read-only) parameter; inside soil moisture it is
  passed on to evapotranspiration, dual Kc and capillary rise. For each reader the bare-soil
  default was checked to be what the zero value gives.
- **A3** `Soil_Moisture`, `Soil_Organic`, `Soil_Transport` and `Soil_Column` have no
  `crop_module` field (`put_crop`/`remove_crop` are gone). The model's stress sums read the crop
  directly: the model owns it.
- **A4 Events and organic matter are returned, not called back.** `crop_module_step` returns
  `Crop_Events` (no allocation); the model adds the names to its current events. The organic
  matter (A4b) couldn't simply be applied after the step: the dead roots go to the soil *inside*
  the step, and `soil_organic_add_organic_matter` also adds the residue's NH4 and NO3 to the
  layers - which the crop's N uptake reads later the same day (68 of the 71 crop residue files in
  monica-parameters have non-zero `AOM_NH4Content`/`AOM_NO3Content`). So it was done in E1:
  the step hands the dead roots to soil organic between the root system and N uptake - same
  timing, but visible. Harvest and cutting return their roots and residues to the caller.
- **A5 The snow depth is a parameter.** `Snow_For_Crop` (snow depth, frost depth) is an input of
  the crop step, and frost kill calls a pure `temperature_under_snow` itself. With A4 and E1 the
  `add_organic_matter` callback and `g_current_model` are gone: the crop module doesn't reach
  into the model.

## Phase B: previous-day values (architecture.md §8)

- **B1 `Crop_Carry_Over`** (`core/crop/crop_carry_over.odin`): all values read before that day's
  writer runs, snapshot at the **start** of `crop_module_step` (management between steps stays
  visible). Scalars only: single elements of organ arrays are copied, not the arrays. 15 values:
  stage, water/N/frost stress, the daylength and vernalisation factors, rooting depth, the leaf
  growth/senescence increments, ET0, crop height, above/belowground biomass and the two N
  concentrations (more than the architecture.md sketch: the scan also found oxygen deficiency
  reading yesterday's stage, and crop N status yesterday's biomass and N concentrations).
- **B2 The readers get them as parameters**: development, oxygen deficiency, the intercropping
  height, the green area, photosynthesis, drought impact, crop N status, dry matter (and the
  dead-root transfer it calls). **The clamp keeps a write**: at the final developmental stage
  water uptake doesn't write `transpiration_deficit`, so the clamped value survives into the
  next day and the model's stress sum. So the clamp moved from `fc_drought_impact_on_fertility`
  into the step as a visible `cm.transpiration_deficit = water_stress`.
- **B3** The daylength/vernalisation ordering quirk is documented at its line, as a deliberate,
  C++-compatible choice.

What `field_deps.py lag` still reports, on purpose: each part's own counters and state (cutting
delay, transplant days, dormancy date, stem elongation flag, step count) and photosynthesis
reading growth's whole `organ_green_biomass` - an array, deliberately not copied (see the
struct's comment).

## Phase C: the crop's fields grouped (architecture.md §6 step 1)

- **C1** `reflectpath` resolves fields of `using`-embedded structs by their own name (offsets
  added at compile time, still one step), so `crop.leaf_area_index` resolves when the field lives
  in a sub-struct; the trace walker lists them flat. Unit test in `tests/reflectpath_test.odin`.
- **C2** `Crop_Module` is split into 16 sub-structs embedded with `using`: `Crop_Radiation`,
  `Crop_Phenology`, `Crop_Canopy`, `Crop_Photosynthesis`, `Crop_O3`, `Crop_Voc`, `Crop_Stress`,
  `Crop_N_Status`, `Crop_Growth`, `Crop_Root_System`, `Crop_Et0`, `Crop_Water_Uptake`,
  `Crop_N_Uptake`, `Crop_Carbon`, `Crop_Management`, `Crop_Intercropping` - named `Crop_*`
  rather than `*_State` so the names stay free for the components' own state structs. Compound
  literals (the defaults) work through `using` unchanged.
- **C3** The field ownership table: `docs/architecture.md`, "Field ownership after step 1",
  generated from `field_deps.py writers`: which sub-struct owns each field, and which procedures
  wrote fields of another sub-struct (the to-do list for D-F).

## Phase D: leaf components with declared inputs (architecture.md §12)

The pattern for each component (`CONVENTIONS.md` §9b):
- an `X_In` struct with tagged fields (`unit`, `src`, `lag`, `cat`);
- a `x_step(params, ^X_State, X_In[, other components' state by value])`;
- one wiring block in `crop_module_step`.

- **D1** `crop_radiation(Radiation_In) -> Crop_Radiation` (`core/shared/radiation.odin`), pure.
- **D2** `crop_daylength_factor`, `crop_vernalisation_factor` (`core/crop/crop_phenology.odin`),
  pure; the vernalisation-fix lookup is an input.
- **D3** `core/crop/crop_canopy.odin`: `canopy_kc_factor`, `canopy_kcb_factor` (the dual-Kc block),
  `canopy_growth` (size, green area, coverage). The intercropping exchange between size and
  green area is an empty stub, so the three could become one call. This is the slot a future
  canopy model plugs into (see the note at the end).
- **D4** `core/crop/crop_stress.odin`: oxygen, heat, frost, drought impact. Made visible: frost kill
  reads the snow depth twice (soil moisture's snow component and the soil column's
  `snow_depth_mm`); drought impact reads growth's storage organ.
- **D5** `core/crop/crop_n_status.odin`: `n_status_step`.
- **D6** The conventions: `CONVENTIONS.md` §9b (names, inputs as values, tags and their
  vocabulary, verbatim moves); `tests/component_inputs_test.odin` checks the tags.

## Phase E: the big procedures cut (architecture.md §4, §6 step 4)

- **E1** `core/crop/crop_root_system.odin`: `root_system_step` (rooting depth and zone, root density,
  diameter and length, the dead roots). The C++ `fcCropDryMatter` is three calls in the step:
  growth (`fc_crop_dry_matter`, returns the day's dead root biomass), the root system, and
  `fc_crop_n_demand_by_root_length` (the N demand capped by the root length the root system just
  computed). Then the dead roots go to soil organic (A4b).
- **E2** `core/crop/hourly/crop_o3.odin`, `core/crop/hourly/crop_voc.odin`. O3 stays an hourly step inside
  photosynthesis' FvCB loop (its damage lowers the next hour's vcmax - a real hourly coupling);
  VOC runs after the loop on the 24 stored hours and is output-only (a driver candidate). The
  extra scenario with hourly FvCB and O3 checks it (no fixture enables that path); its JJV VOC
  emissions are NaN, also before the split.
- **E3** `core/crop/crop_et0.odin`: `crop_et0` is a pure function returning ET0 and its terms (incl.
  the stomata resistance); the ET modules call it instead of copying the whole crop.
  `soil_evapotranspiration_impl` reads the crop for the modules' inputs (transpiration, carboxylation
  pathway, ...) via the model's current crop, read-only.

## Phase F: medium components, management, parameters

No step procedure takes `^Crop_Module`; `crop_module_step` fills inputs, calls the components
and does the documented hand-overs: the carry-over, the water-stress clamp, the ET0 choice
(climate file or `crop_et0`), the dead roots to soil organic, the perennial parameter swap.

- **F1** `core/crop/crop_phenology.odin`: `phenology_start_dormancy`, `phenology_development`,
  `phenology_reset_perennial`, `phenology_events`, `phenology_relative_development`, plus the
  factor functions. The perennial reset is split where it replaces the crop parameters:
  development returns that a new cycle starts, the step swaps the parameters and calls
  `phenology_reset_perennial` with the new ones.
- **F2** `core/crop/crop_growth.odin`: `growth_step` (returns the dead root biomass, the updated N
  content - N uptake's - and the end of a perennial's growth cycle - phenology's) and
  `growth_limit_n_demand`.
- **F3** `core/crop/crop_water_uptake.odin`, **F4** `core/crop/crop_n_uptake.odin`, **F5**
  `core/crop/crop_photosynthesis.odin` (it steps the O3 and VOC states), and `core/crop/crop_carbon.odin`.
- **F6 Management as commands applied by each owner.** `force_transplant_state` and
  `apply_cutting` (`core/crop/crop_management.odin`) dispatch to commands each owner applies
  (`phenology_set_stage`, `phenology_transplant`, `canopy_transplant`, `growth_cut`,
  `canopy_after_cut`, `management_cut`, `n_uptake_after_cut`, ...). Immutable parameters: the
  max assimilation rate a cutting reduces is photosynthesis state (the same multiplications in
  the same order) - the crop parameters are not written during a run. Visible difference: an
  output path or SetValue on `crop_params.cultivar_params.max_assimilation_rate` sees/sets the
  unchanged parameter. The perennial reset still clones the parameters instead of swapping a
  reference: with cuttings no longer writing parameters that only changes ownership and memory,
  with no visible effect, and would touch every `cm.crop_params` use and the output paths.

## Phase G: duplicates removed (architecture.md §6 step 6)

- **G1 One radiation and day-length function** (D1), used by the crop and by soil moisture's
  ET0. Not all formulas were identical - the effective day length differs (the crop clips to
  0.01 outside [-1, 1], soil moisture clamped the argument) - but soil moisture's ET0 uses only
  the extraterrestrial radiation; the rest were dead stores there (in the C++ too). The
  extraterrestrial radiation is bit-identical: the former code is kept in
  `tests/radiation_shared_test.odin` as the reference, checked for every day of the year at
  latitudes -66..66. A deliberate deviation from the C++: soil moisture's ET0 also gets the
  sunshine hours and uses `crop_radiation`'s global radiation (the measured one, or without one
  the estimate from the sunshine hours), as the crop's ET0 does; the C++ uses the measured one,
  also when it is 0. No difference in practice: MONICA's climate input already estimates a
  missing global radiation from the sunshine hours.
- **G2 One Penman-Monteith ET0**: `core/shared/et0.odin` has `fao56_et0(Et0_In, stomata_resistance)` and
  `et0_vapour_pressures`; `crop_et0` computes `crop_stomata_resistance` and calls it, soil
  moisture's procedure calls it with the FAO default (`STOMATA_RESISTANCE`, 100 s m-1) - as in
  the AMEI module `Monica_Evapotranspiration`. `Crop_Et0_In.carboxylation_pathway` was dropped:
  the C++ branches on it but computes the same in both branches.

## Phase H: tooling (architecture.md §12)

- **H1** `tools/component_check.py check` (`pixi run check-components`): input fields a
  component never reads, previous-day inputs that are neither the carry-over nor state not yet
  written that day, same-day inputs filled before their source runs, fields filled from another
  component than their `src`, and (since 2026-12-16, `plan-code-structure.md` D) fields filled
  from a field with another `unit` tag - instead of `distinct f64` unit types, which would need
  casts in every formula. Its first findings were fixed: `storage_organ` is a species
  constant, not growth state; the critical oxygen content at yesterday's stage and growth's
  in/out N content are previous-day values; `max_crop_n_demand` is per day (`kgN ha-1 d-1`).
- **H2/H3** `component_check.py graph` (components only, `--all` with weather, soil, site and
  parameters) and `doc` -> `docs/components.md` (`pixi run gen-components-doc`; `doc --check`
  tells whether it is up to date): the graph, each component's state with units, its inputs with
  unit, source and previous-day flag. The MCP server serves it as `monica://docs/components`.
  The fields have no description tags, so output descriptions don't come from the tags
  (`docs/open-issues.md`).

## Phase I: soil mineral N as rate/state (a model change, behind a switch)

Not bit-compatible: it is validated, not diffed.

- **The switch**: `Soil_Organic_Module_Parameters.use_mineral_n_as_rates` (in the soil organic
  parameters, MONICA 3 name `MineralNAsRates`; for comparison runs set in the document),
  off by default. Off is the C++'s in-place path, unchanged, so the gate passes and CI keeps its
  exact check, and one binary runs both variants for comparisons.
- **I1** Each N process (urea hydrolysis, `soil_organic_mit`, both volatilisations, both
  nitrification and both denitrification models) serves both paths: nil `^Mineral_N_Rates` = in
  place, as in the C++; non-nil = record its demand from the unchanged start-of-step state. The
  components of `soil_nitrogen.odin` compute their rates once and `soil_organic_n_processes`
  applies them or records them; one implementation of each process serves both paths. Deposition and crop uptake come from soil transport
  (`soil_transport_deposition_rate`, the crop's `n_uptake_from_layer`). `soil_organic_step` and
  `soil_transport_step` are split into halves both paths use.
- **I2** `core/soil/soil_mineral_n.odin`: `mineral_n_apply` limits along urea -> NH4 -> NO2 -> NO3.
  Available = start content + the same day's inflows; committed claims first (immobilization -
  its N is booked in the microbial biomass by the C deltas; crop uptake - the crop has already
  added it); the soil's own transformations and losses share the rest proportionally. Pools stay
  >= 0, the mass balance is asserted every day (< 1e-9 kg N m-3, rounding is ~1e-18). Leaching
  (transport) runs after, on the new state. Unit tests: `tests/soil_mineral_n_test.odin`.
  **Kept on purpose**, so the divergence is the rate/state change alone: the processes' own rules
  (immobilization split, NH3 caps, denitrification at most `transport_rate_coeff` * NO3),
  including two C++ quirks (`docs/open-issues.md`).
- **I3, how much it diverges** (`tests/deviation.py` on the hohenfinow2 and muencheberg_v140
  suites, off vs on; 55 simulations):
  - yields: mean change per harvest within ±0.1 % for every crop, single harvests
    -3.8 % ... +3.6 %; above-ground biomass and LAI similar
  - mineral N pools (hohenfinow2 daily means): NH4 +1.0 %, NO2 +1.0 %, NO3 +0.1 %; NH3
    volatilization +4 % in total (+10 % mean monthly); N2O +0.3 %, denitrification -0.5 %,
    leaching -0.2 % in total
  - SOC: changes of 0.01-0.1 %

  The limits rarely bind; most of the change comes from all processes seeing the start-of-day
  state instead of what the previous process left.
- **I3, against measurements**: `tests/v140_soc_vs_measured.py` compares the V140 suite's daily
  SOC (0-30 cm) with `soil_corg_measured.csv` (1006 samples). Off and on are the same to the 4th
  digit (bias +0.117 % SOC, RMSE 0.191, r 0.51) - SOC can't tell the variants apart. The suite
  has no N measurements (Nmin, N uptake, leaching), which is what would discriminate.

Whether to switch it on is a decision with the MONICA team: `docs/open-issues.md`.

---

## Later / optional

Listed in `docs/open-issues.md` and `plan-code-structure.md`. Done: the `Soil_To_Crop` read
view (`Crop_Module.soil`), the soil moisture split (`soil_evapotranspiration.odin`), mass-balance
checks per component, the unit check instead of distinct unit types. Open: the same split for
`soil_organic.odin`.

## Note: a canopy model

MONICA has no canopy model of its own. D3 turned the canopy-related procedures into one
component with a declared `Canopy_In` and `Canopy_State`. A new canopy model implements the same
interface:
- its inputs say which phenology, growth and weather values it needs;
- photosynthesis, water uptake and `Crop_To_Soil` read its output.

That makes it swappable against the existing procedures (architecture.md §6 step 7).
