# Open issues (temporary, updated 2026-12-17)

A list to check back on. Points 1-4 wait for the scientists or the MONICA team; points 5-9
are ours.

## 1. Waiting for Claas (model questions)

- **Bare-soil evaporation by soil texture** (Amazirh et al. 2021, texture-based Kr
  in the FAO dual Kc; doi:10.1016/j.agwat.2021.106827, cited in
  `kc-evaporation-options.md`). Five questions went to him
  on 2026-12-07:

  **Status 2026-12-08:** implemented as switches (Odin, defaults = today):
  `use_dual_kc_without_crop`, `use_texture_kr`, `use_hermes_reducer_with_dual_kc`; the KA5
  REW bug fixed (Odin and the C++ MONICA 3); sand/clay missing: the FAO Kr. Runs
  and analysis: `kc-evaporation-options.md`.

  - Would evaporation be reduced twice, together with the HERMES factor?
    (`src/monica/core/soil/soil_evapotranspiration.odin`: Kr in `dual_kc_precomputation`,
    and `get_e_reducer_1` in the per-layer evaporation loop)

    Only with the dual Kc (`dual_kc_method` on and a crop emerged, `:1119`) is
    soil evaporation reduced in two steps:

    1. **FAO Kr** in `dual_kc_precomputation` (`:906-968`): the top layer's
       depletion `de = 1000 * (fc0 - θ0) * ze` (`ze = 0.1` m), with TEW/REW
       `kr = (tew - de) / (tew - rew)` once `de > rew` (`:936-945`);
       `ke = kr * (kc_max - kcb)`, `e_pot_dual_kc = et0 * ke` (`:962-968`).
       The potential soil evaporation is already reduced for a dry topsoil.
       This Kr is what Amazirh bases on texture.
    2. **The HERMES factors** in the per-layer loop (`:1136-1174`):
       `e_reducer = e_reducer_1 * e_reducer_2 * e_reducer_3` (`:1169`),
       `evaporation[i] = e_reducer * e_pot_dual_kc` (`:1174`).
       - `e_reducer_1` (`get_e_reducer_1`, `:1310`, HERMES branch `:1363`) is
         the second dryness reduction, from the layer's relative evaporable
         water `(θ - 0.33 pwp) / (fc - 0.33 pwp)`: 1 to 0.9 above 0.33, steeply
         to 0.275 down to 0.22, near 0 below.
       - `e_reducer_2` (`get_deprivation_factor`) spreads evaporation over the
         evaporation depth (the shares add up to 1) - not a dryness factor.
       - `e_reducer_3`: 0.1 if a layer is drier than the one above.

    Kr and `e_reducer_1` both say "dry soil evaporates less". Example: topsoil
    at relative water 0.25 gives `e_reducer_1 ≈ 0.45`; with Kr ≈ 0.4 that day,
    about 0.18 is left instead of about 0.4 with either one alone. A texture Kr
    would still be multiplied by the HERMES curve.

    On bare soil (`:1208`) and before emergence the dual Kc isn't used at all:
    only `Kc * e_reducer_1 * ...` - so Amazirh's Kr (about bare soil!) would
    have no effect there today.

    Possible decisions: (1) with the dual Kc, `e_reducer_1 = 1` (Kr limits by
    dryness, HERMES only spreads over depth); (2) keep `e_reducer_1`, drop Kr
    (texture into the HERMES curve); (3) keep both on purpose (calibrated).
    And: the texture Kr on bare soil too.
  - Its scope (bare soil only, or also the dual Kc with a crop?).
  - The default.
  - The KA5 REW case bug (the texture cases never match; REW always comes
    from the FC0 formula).
  - What to do when sand and clay are missing.
  - Also: should `kc_factor_without_crop` (soil moisture) and
    `kc_factor_before_emergence` (site) be one parameter?
- **Transplant efficiency:** dividing the total root effectivity by an
  efficiency below 1 raises the planned water uptake by 1/eff (also in the C++,
  crop-module.cpp; not changed).
- **From the 40 x 5 cm check** (`docs/format2/README.md`, "Soil layers"):
  - The diffusive N uptake is summed without the layer thickness.
  - The per-layer N uptake caps.
  - The dual Kc takes its 10 cm from the top layer only (`ze = 0.1`, but the
    moisture of layer 0, which is 5 cm at 5 cm layers).
  - The units of the NH4 cap.

## 2. 5 cm vs 10 cm layers - a question for the scientists

Hohenfinow2 1991-1997 at 40 x 5 cm still differs from 20 x 10 cm: rye +11 %,
silage maize +18 %, potato +7 %, spring barley +5 %, soil evaporation -4.5 %.
The diagnosis (2026-12-09, branch `experiment-5cm-diagnosis`,
`experiments/5cm-diagnosis/RESULTS.md` there) tried the two suspected causes - the
per-layer evaporation, the root zone rounded to layers - and the emergence's
top layer as switches that make 5 cm behave like 10 cm: they don't remove the
differences, the causes are resolution effects amplified by threshold rules:

- **Maize:** with 10 cm layers evaporation and the young crop's roots draw on
  the same top layer; evaporation empties it below the wilting point and the
  maize has no transpiration for days (June 1993), ~20 % less leaf area all
  season. With 5 cm the top 5 cm dries first and limits evaporation itself (a
  dry crust), 5-10 cm keeps water for the roots - arguably the more physical
  result.
- **Rye:** before emergence the temperature sum only grows while the top layer's
  moisture is below field capacity (and above PWP + 20 % of the available
  water). In winter the topsoil hovers at field capacity; 0.005 m3 m-3 more
  water (5 cm) moves the emergence by weeks.
- **Root zone:** rounding it to 10 cm brings back rye's water stress but not its
  yield.

Questions: which layer size fits measured data better (topsoil moisture,
emergence dates)? Should the threshold rules become gradual (the emergence
moisture window without the hard FC limit, a continuous `e_reducer_3`)?

## 3. Rates behind switches - decisions with the MONICA team

Three switches, all off by default (= MONICA 3's results): mineral N as
rates, soil water as rates and, for intercropping, shared water use. Each
turns a sequence of in-place changes into rates applied by the owner of the
pool, under an explicit rule.

**Mineral N as rates.**

The soil's mineral N processes as rates applied by the owner of the pools
(`docs/component-interfaces.md`, phase I) are merged behind a switch, off by
default: `use_mineral_n_as_rates` in the soil organic parameters. Yields change by ±0.1 % on average,
N pools and fluxes by up to a few percent; SOC can't tell the variants apart.
To decide before it can be switched on:

- **N data to validate against** (Nmin, N uptake, leaching) - the V140 suite
  has none.
- **The sharing rule**: committed claims (immobilization, crop uptake) first,
  the rest shared proportionally - or a fixed priority?
- **Same-day inflows** counted as available (pure explicit Euler would not).
- **Two C++ quirks**, kept on both paths (also questions on their own, in
  `src/monica/core/soil/soil_organic.odin`): after the immobilization-limited
  recalculation, `|n_balance|` is *added* to NH4 even when it is still
  negative; the ALFAM volatilization cap compares kg m-3 with kg m-2.

**Soil water as rates** (`use_water_as_rates` in the soil moisture
parameters, off by default; `soil_water_apply`, `core/soil/soil_moisture.odin`).
Snow, frost, infiltration and percolation run as before; then the layers'
evaporation, the crop's transpiration (or an ET module's) and the capillary
rise are computed from that one state, and the owner limits and applies them:
transpiration is a committed claim, the evaporation gets what is left above
the minimum moisture (0.01) - no water is added any more to keep it. With the
suites' deep groundwater the results are identical to off; with a shallow
one (Hohenfinow2, groundwater 1.2-1.6 m) transpiration -1 %, yield -1.5 % over
7 years. All of that is the capillary rise: it now decides from the state
before the day's losses, where the soil is wetter, and so fills less often
(computed after the losses, as off, it is identical again); the limiting
didn't act in either. To decide:

- **The capillary rise**: from the same state as the losses (the switch now)
  or after them (as off)?
- **The evaporation reducer `e_reducer_3`** compares a layer with the moisture
  the layer above is left with after its demand - kept in both modes.
  Comparing with the layer above's start-of-day moisture would be the "pure"
  rate version: about -1.5 % actual ET, yields ±0.3 % on average in the
  suites.
- **The minimum moisture** (0.01 m3 m-3) as the limit, or the PWP?

**Intercropping: shared water use** (`use_shared_water_use`, off by default;
`docs/intercropping.md`). One water balance for both crops: both
crops' transpiration from the same morning moisture, cut by the same
factor when together they exceed the water there. It shows that the
sequential water use (MONICA 3's) evaporates and percolates the one soil
twice a day - on `sim-min-ic` more evapotranspiration than rain and almost no
recharge; with shared water use the yields are much higher (wheat +5 ...
+130 %, soybean no longer failing). To decide:

- shared instead of sequential as the default?
- the canopy side: interception and soil evaporation with the first crop
  only (now), or with both crops' canopy (a combined soil coverage and Kc)?
- the sharing rule: the same factor for both crops (now), or by root length
  density per layer?

## 4. For the scientists: possible model bugs, unit guesses

**Possible bugs found in the unit scan** (`docs/unit-proposals-structs.md`),
the same in the C++ MONICA 3; not changed, results would change:

- **VOC Guenther PAR factor:** `lemi.pho.par = mcd.rad * VOC_FPAR * VOC_W_IN_UMOL`
  (`src/monica/core/crop/hourly/crop_voc_guenther.odin:83`) multiplies by 1/4.57
  (`VOC_W_IN_UMOL`, `crop_voc_common.odin:16`), where its own comment and the JJV
  path multiply by 4.57 (`VOC_UMOL_IN_W`).
- **`LightInterception2`** (`src/monica/io/outputs.jsonc`, via
  `derived.crop.intercepted_radiation_2`) reads
  `Crop_Photosynthesis.fraction_of_intercepted_radiation2`
  (`src/monica/core/crop/crop_photosynthesis.odin:34`), which nothing sets: always 0.
- **`sum_nh3_volatilized`** (`src/monica/core/soil/soil_organic.odin:1785`) sums
  `nh3_volatilized`, the urea part only, not `total_nh3_volatilized` (urea +
  manure, `:1755`).
- **`total_root_length`** is `root_biomass * specific_root_length` daily
  (`src/monica/core/crop/crop_root_system.odin:167`) but
  `(root_biomass * 100000 * 100 / 7) / (0.015² π)` when the crop is made
  (`crop_module.odin:334`, with the C++'s todo) and at a transplant
  (`crop_root_system.odin:298`).
- **The unit of `gross_photosynthesis_reference_mol`:** "mol m-2 s-1" in
  `Crop_Photosynthesis` and `Crop_Et0_In` (`src/monica/core/crop/crop_et0.odin:26`),
  "umol m-2 s-1" in the ET module's input
  (`src/monica/modules/evapotranspiration/evapotranspiration.odin:73`), and its
  `22414 / (10 * 3600 * 24 * 44)` factor (`crop_photosynthesis.odin:614`) fits
  neither exactly.

**Found by the mass-balance checks** (`docs/mass-balances.md`), the same in
the C++; not changed, results would change:

- **Snow is a depth only:** the soil gets the precipitation as it falls, also
  as snow, while the snowpack stores it too and loses its water when it
  melts away (`soil_snow.odin`, `calc_potential_infiltration`).
- **NO3 leaves the bottom layer with the water flux at the leaching depth**,
  and `leaching_at_boundary` is at the leaching depth - with a leaching depth
  above the column's bottom (the microlysimeters: 0.2 m of 2 m) neither is
  the column's loss.
- **The decomposition creates C** (`soil_organic_mit`): the SMB fast pool's
  death is recycled with `part_smb_slow_to_som_fast` (about 12 kg C ha-1 per
  year with the general parameters); the N-limited branch zeroes SOM changes
  that SMB and the respiration still count; the clamps against negative pools
  use `+pool` instead of `-pool`; `crop-residues/wheat_aom.json`'s AOM
  fractions add up to 0.6.

**Crop parameter sets that don't fit together** (found 2026-12-17 by
`crop_parameters_check`, `src/monica/params/crop_parameters.odin`; the same in
monica-parameters `master` and `format2`). Using one is an error now; before,
the run crashed (index out of range) when the crop reached a stage the
cultivar has no values for (the C++ read past the arrays' end). Not changed -
which values are right is the scientists' call:

- **Cotton:** `crops/cotton.json` has 7 stages, `crops/cotton/mid.json`,
  `long.json` and `br-mid.json` have 6 (every per stage value:
  `stage_temperature_sum`, `base_daylength`, `assimilate_partitioning_coeff`,
  ...); only `short.json` fits. Either the cultivars need a seventh stage or
  the species six. A hint: `projects/carbiocial/` has a 6-stage cotton species
  of its own (`cotton-br.json`) that fits its `cotton-mid-br.json`.
- **Leftovers that never worked:** `crops/alfalfa-clover-grass-ley-mix/.json`
  (`drought_stress_threshold` and `vernalization_requirement` with 1 value
  for 6 stages), `crops/sudan-grass/.json` (no stages), `crops/field-pea/26.json`
  (no values per stage), `crops/rye-grass/backup.json` (3 organs in
  `assimilate_partitioning_coeff` and `organ_senescence_rate`, the species
  has 4). Delete them?
- `EmpiricalExtinctionCoeffDiffuse` in 8 species on `master` is read by
  neither MONICA (`x-` on `format2`): a parameter that got lost, or a leftover?

**611 `unit_guess` tags** (`git grep -o 'unit_guess:"' -- src | wc -l`) mark
units we inferred, 197 of them in the parameter structs (`src/monica/params`).
The reasons: `docs/unit-proposals.md` (parameters) and
`docs/unit-proposals-structs.md` (the other structs; also the possible bugs
above). Both were written for 626 tags (203 + 423); a few are gone since.
Confirming one means correcting `unit` if needed and deleting `unit_guess`
(`docs/CONVENTIONS.md` §9a). Until then a value in format 2 must be given in
the field's own unit.

## 5. Ours: before MONICA 4.0.0

- **Saving/loading the model state: the rest.** JSON is done (see "Done
  since"), with the run around the model (2026-12-17: the crop rotation's
  position, the worksteps' records, the outputs in progress), so a state
  saved on any day continues exactly; saves during a run (2026-12-17:
  `save.at` days, the `SaveMonicaState` workstep as `SaveState`). Open:
  intercropping
  (both crops' runs would save to the same file); Cap'n Proto (binary, or
  the C++'s state files) - not planned, see `docs/plan-serde.md` "Status".
- **Intercropping: done (2026-12-15).** Two runs in
  two threads, linked at the exchange points (`docs/intercropping.md`); format
  2's `intercrops`; shared water use behind a switch (section 3). `hohenfinow2/sim-min-ic` is close to the C++, not identical:
  out of the exact comparison (`cpp_reference.ignore`), compared with tolerances
  instead (`tests/check_intercropping.py`). The servers reply
  with both crops' outputs, `{"1": ..., "2": ...}` (as MONICA 3's zmq server).
  Open: more than two crops (the light competition is between two); with
  shared water use, water the second crop's worksteps add (irrigation) is
  lost - irrigate in the first crop's run.

## 6. Ours: format 2 and monica-run

- **Named outputs: done (2026-12-11).** An output name is a definition (a
  column object: `path`, `calc`, `unit`, `round`, `layers`, `agg`,
  `missing`, ...). The built-in ones are `src/monica/io/outputs.jsonc`; a
  document adds or redefines names in `library.outputs` (an object, a file,
  or a list of them). What a path can't reach is a derived value
  (`src/monica/io/derived.odin`, `derived.*`); no output has code of its
  own. `calc` has a conditional step (`["?", then, else]`), a missing value
  stays missing and is written as `"missing"` says (0, a number, NaN, null,
  "last"); organs by name in paths. Byte-identical over the suites' 66
  simulations. One deviation from MONICA 3: an organic output's layer range
  past the organic layers has as many values as columns (MONICA 3 wrote
  fewer, the row's later columns shifted). Open:
  - The C++'s inconsistent names stay as they are; the readable names are
    a second built-in set (2026-12-17, `docs/plan-output-names.md`), and the
    ICASA codes an optional one (`"include": "monica:icasa"`,
    `docs/output-names-icasa.md`). Open: shortcuts (named column lists),
    `monica-run reference` listing the names.
  - Output descriptions from tags: the fields have no description tags
    (`docs/component-interfaces.md` H3); the MCP server's
    `monica://docs/outputs` describes its own daily columns.
- **monica-run's command line: cleaned up (2026-12-15).** `monica-run [-o FILE]
  DOCUMENT` and the commands `resolve`, `convert`, `convert-parameters`,
  `schema`, `reference` (`docs/how-to-use.md`); MONICA 3's options are an error
  naming the replacement, `run.debug` and `MONICA_MINERAL_N_AS_RATES` are gone.
  The servers followed (2026-12-17, `docs/plan-server-cli.md`): one parser
  (`src/support/tools/cli.odin`), `--pull`/`--push`/`--serve`/`--proxy`
  with `bind:`/`connect:` addresses, `--sockets` for the proxy; the C++
  options still work with a deprecation warning (`--help-deprecated`).
- **Logging: core:log (2026-12-15).** MONICA's warnings (an output written as 0,
  a renamed parameter directory, climate data that can't be appended, the soil
  moisture's "water balance wrong!") go through `core:log`
  (`src/support/tools/logging.odin`): on stderr, and in the servers also into
  the reply's `warnings` (each once per request). `--log debug` (monica-run,
  the servers; `-d` in the servers, `-l` in the FBP component) adds what a run
  does: the files included, the climate, the run's dates, each applied
  workstep. The C++ debug() traces are not ported.

## 7. Ours: modules (Crop2ML)

See `docs/crop2ml-modules.md`.

- **The hand-written variant** (the "PhD student" case that proves R3 for a
  new implementation) isn't written.
- **No "integrated" ET mode with MONICA's own evaporation and transpiration**
  using a module's ET0 and potential ET (what
  Monica_AMEI_potential_Evapotranspiration and
  Monica_Reference_Evapotranspiration compute); they run as drivers only. The
  current design has no such mode.
- **Probably outdated: "MONICA's own ET behind a union"** like soil
  temperature's. Evapotranspiration has no union (an unset
  `Soil_Moisture.et_module` is MONICA's own), but Monica_Evapotranspiration -
  MONICA's own ET as a Crop2ML package, byte-identical when integrated - is a
  built-in module now. Decide whether anything is still missing, else drop it.
- **Soil properties gathered once** for the soil temperature modules
  (`docs/crop2ml-modules.md` §1.2): a SetValue or the model changing them
  during a run isn't seen. Gather daily where a real case needs it.
- **Upstream (Crop2ML packages, PyCrop2ML):** B9 (BiomaSurfacePartonSoilSWATHourlyPartonC
  can't run), B10/B11 (MONICA ET's `radiation.pyx`, `stomata_resistance.pyx`:
  a result unassigned with the default input, 0.0 in Odin); PyCrop2ML's
  `Inputs` in `odin_reference.py` invents values for parameters a binding
  doesn't set.
- **Stics_soil_temperature:** below about 50 cm every layer has the same
  temperature, following the season without damping or lag (deep layers
  warmer than the surface in summer). The generated Python and the C++ AMEI
  build agree; to check against STICS.
- **Monica_SoilTemp's constant soil moisture** (0.25 m3 m-3, as MONICA's own
  soil temperature): the actual moisture would be a variant of its own.

## 8. Ours: later / optional (low priority)

- **Performance** (`docs/performance.md`):
  - local slices in the hot per-layer loops (O7), a few percent at most;
    wanted, but first as a diff to judge whether the code gets harder to read;
  - the hourly FvCB path's maps allocated per day (O3; off by default);
  - the climate history is never trimmed (O5; 272 bytes per day);
  - getters writing straight into the output columns (O4);
  - the C++ findings B4, B7-B12 and the quirks A4-A7 only together with the
    C++ MONICA 3.
- **Code structure** (`plan-code-structure.md`, E): done 2026-12-17
  (`plan-packages.md`): `core/crop`, `core/soil`, `core/shared` and the model
  on top, the research code in packages of its own (`core/crop/hourly`,
  `core/soil/stics`, `core/intercropping`), the process slots described in
  `docs/process-slots.md`. Left: more slots when an alternative asks for one;
  offering the procedure slots (N processes, photosynthesis) through the
  plugin interface like soil temperature and ET.

## 9. Ours: release, housekeeping

- **Odin becomes the default branch** (`plan-main-switch.md` at the
  repository root, until the switch): `main-next` becomes `main`, the C++
  `master` becomes `monica_cpp_legacy`. `.github/workflows/release.yml` can
  only be started by hand once it is on the default branch. When the Odin
  MONICA replaces the C++ one, it gets the tag trigger and `on-tag.yml` loses
  its Windows job.
- **monica-parameters `format2`**: reconverted 2026-12-10 so that values keep
  their units (`[0.002, "d-1"]`, documentation) and the descriptions (a third
  element) are dropped. The suite gives identical results.

Branches on GitHub kept for reference:
- `water-uptake-10cm-blocks` (option 1)
- `experiment-static-soil-temperature` (fixed-size arrays, `docs/performance.md` O7)
- `experiment-5cm-diagnosis` (point 2)
- `soil-n-rates` (point 3, merged behind the switch)

## Done since 2026-12-08 (for reference)

- **The model state as JSON** (2026-12-16, `docs/plan-serde.md` "Status"):
  `serialized_state.save.at_end` writes the whole model to a JSON file,
  `load.at_start` starts a run from it (`src/monica/run/state.odin`,
  `src/support/serde`), the modules' state included (plugins: ABI 4,
  `state_save`/`state_load`). A run to a day and a second one from the next
  day give exactly the straight run's daily values (Hohenfinow2, with and
  without modules, 240 columns).

- **Code structure** (2026-12-16, `plan-code-structure.md` A-D): `Soil_To_Crop`
  as the crop's read view of the soil; soil moisture split into the water
  balance and evapotranspiration (`Soil_Moisture_In`); soil organic's N
  processes (urea, volatilisation, nitrification, denitrification, N2O) as
  components with `_In` structs in `soil_nitrogen.odin`, organic matter
  additions in `soil_organic_matter.odin`; `Soil_Layer`'s fields grouped by
  owner; `crop_`/`soil_` file prefixes; mass-balance checks per component in
  CI (`docs/mass-balances.md`, now also with a groundwater table within
  10 m); the `unit` check of `component_check.py` instead of `distinct f64`.

- **Servers:** they read format 2 natively, with content hashes,
  `zalfmas_common`'s `monica_format2`, and climate and soil from Cap'n Proto
  sturdy refs (2026-12-09).
- **Linux release:** standalone binaries on Linux (glibc 2.28+, libzmq linked
  in), release packages for Linux and Windows (`tools/package.py`,
  `release.yml`), and format 2 examples in `examples/format2/`.
- **monica-parameters:** branch `format2`.
- **Defaults:** the structs' defaults are `monica-parameters/general/*.json`,
  checked by a test against the pinned parameters. A left-out set reads
  nothing.
- **Soil tables:** the three are built into the binary; a file in
  `${MONICA_PARAMETERS}/soil/` overrides.
- **Housekeeping:** the Amazirh paper is cited by DOI (not open access, not in the repo); the C++ repo's run
  leftovers are deleted.
- **Booleans:** one naming rule, flat with `use_` (`docs/CONVENTIONS.md`); the old
  names are still read.
