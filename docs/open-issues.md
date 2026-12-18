# Open issues

Sections 1-4 wait for decisions by the scientists or the MONICA team;
sections 5-8 are development work; section 10 lists the open GitHub issues.

## 1. Model questions for Claas

- **Bare-soil evaporation by soil texture** (Amazirh et al. 2021, a
  texture-based Kr in the FAO dual Kc; doi:10.1016/j.agwat.2021.106827).
  It is implemented as three switches of the soil moisture parameters, all
  off by default (= MONICA 3): `use_dual_kc_without_crop`, `use_texture_kr`,
  `use_hermes_reducer_with_dual_kc` (on = MONICA 3). The runs and their
  analysis: `kc-evaporation-options.md`. Open:

  - **Is evaporation reduced twice?** With the dual Kc (`dual_kc_method` on
    and an emerged crop) soil evaporation is reduced in two steps
    (`src/monica/core/soil/soil_evapotranspiration.odin`):

    1. **FAO Kr** in `dual_kc_precomputation`: from the top layer's depletion
       `de = 1000 * (fc0 - θ0) * ze` (`ze = 0.1` m), `kr = (tew - de) /
       (tew - rew)` once `de > rew`; `ke = kr * (kc_max - kcb)`,
       `e_pot_dual_kc = et0 * ke`. So the potential soil evaporation is
       already reduced for a dry topsoil. This Kr is what Amazirh bases on
       texture.
    2. **The HERMES factors** in the per-layer loop:
       `evaporation[i] = e_reducer_1 * e_reducer_2 * e_reducer_3 * e_pot_dual_kc`.
       - `e_reducer_1` (`get_e_reducer_1`, HERMES branch) is a second dryness
         reduction, from the layer's relative evaporable water
         `(θ - 0.33 pwp) / (fc - 0.33 pwp)`: 1 to 0.9 above 0.33, steeply to
         0.275 down to 0.22, near 0 below.
       - `e_reducer_2` (`get_deprivation_factor`) spreads evaporation over
         the evaporation depth (the shares add up to 1); not a dryness
         factor.
       - `e_reducer_3`: 0.1 if a layer is drier than the one above.

    Kr and `e_reducer_1` both say "dry soil evaporates less". Example: a
    topsoil at relative water 0.25 gives `e_reducer_1 ≈ 0.45`; with Kr ≈ 0.4
    that day about 0.18 is left, instead of about 0.4 with either one alone.
    `use_hermes_reducer_with_dual_kc` off sets `e_reducer_1 = 1` with the
    dual Kc (Kr limits by dryness, HERMES only spreads over depth).
    Without `use_dual_kc_without_crop` the dual Kc is not used on bare soil
    and before emergence (only `Kc * e_reducer_1 * ...`), so a texture Kr -
    which Amazirh derived for bare soil - has no effect there.
    To decide: which combination is the default (keep both reductions as
    calibrated, Kr alone, or the HERMES curve alone), and the scope of the
    texture Kr (bare soil only, or also with a crop).
  - **Sand and clay missing:** the texture Kr falls back to the FAO Kr. Is
    that right?
  - Should `kc_factor_without_crop` (soil moisture) and
    `kc_factor_before_emergence` (site) be one parameter?
- **Transplant efficiency** (`crop_water_uptake.odin`, transplant shock):
  the total root effectivity, the denominator of each layer's share of the
  transpiration, is multiplied by the efficiency (< 1). That raises the
  planned water uptake by 1/eff instead of lowering it. The same in the C++
  (crop-module.cpp); not changed, results would change.
- **Found with 40 layers of 5 cm** (`docs/format2/README.md`, "Soil layers"):
  these depend on the layer thickness and may be wrong with layers other
  than 10 cm:
  - the diffusive N uptake is summed without the layer thickness;
  - the per-layer N uptake caps;
  - the dual Kc takes its 10 cm (`ze = 0.1`) from the moisture of the top
    layer only, which is 5 cm with 5 cm layers;
  - the units of the NH4 cap.

## 2. 5 cm vs 10 cm layers - a question for the scientists

Hohenfinow2 1991-1997 with 40 x 5 cm layers still differs from 20 x 10 cm:
rye +11 %, silage maize +18 %, potato +7 %, spring barley +5 %, soil
evaporation -4.5 %. A diagnosis (branch `experiment-5cm-diagnosis`,
`experiments/5cm-diagnosis/RESULTS.md` there) tried the suspected causes -
the per-layer evaporation, the root zone rounded to layers, the top layer
used for emergence - as switches that make 5 cm behave like 10 cm. They
don't remove the differences: the causes are resolution effects, amplified
by threshold rules:

- **Maize:** with 10 cm layers, evaporation and the young crop's roots draw
  on the same top layer; evaporation empties it below the wilting point and
  the maize has no transpiration for days (June 1993), about 20 % less leaf
  area all season. With 5 cm the top 5 cm dries first and limits
  evaporation itself (a dry crust), 5-10 cm keeps water for the roots -
  arguably the more physical result.
- **Rye:** before emergence the temperature sum only grows while the top
  layer's moisture is below field capacity (and above PWP + 20 % of the
  available water). In winter the topsoil stays near field capacity;
  0.005 m3 m-3 more water (5 cm) moves the emergence by weeks.
- **Root zone:** rounding it to 10 cm brings back rye's water stress, but
  not its yield.

Questions: which layer size fits measured data better (topsoil moisture,
emergence dates)? Should the threshold rules become gradual (the emergence
moisture window without the hard FC limit, a continuous `e_reducer_3`)?

## 3. Rates behind switches - decisions with the MONICA team

Three switches, all off by default (= MONICA 3's results): mineral N as
rates, soil water as rates and, for intercropping, shared water use. Each
turns a sequence of in-place changes into rates that the owner of the pool
applies under an explicit rule.

**Mineral N as rates** (`use_mineral_n_as_rates` in the soil organic
parameters; how it works: the header of `core/soil/soil_mineral_n.odin`).
Every N process computes its rate from the start-of-day state; the owner
limits them along urea -> NH4 -> NO2 -> NO3 and applies them. Off vs on
(`tests/deviation.py`, the hohenfinow2 and muencheberg_v140 suites, 55
simulations):

- yields: mean change per harvest within ±0.1 % for every crop, single
  harvests -3.8 % ... +3.6 %; above-ground biomass and LAI similar;
- mineral N (hohenfinow2, daily means): NH4 +1.0 %, NO2 +1.0 %, NO3 +0.1 %;
  NH3 volatilization +4 % in total; N2O +0.3 %, denitrification -0.5 %,
  leaching -0.2 %;
- SOC: 0.01-0.1 %. Against the V140 measurements
  (`tests/v140_soc_vs_measured.py`, 1006 samples) off and on are the same to
  the 4th digit: SOC can't tell the variants apart.

The limits rarely bind; most of the change comes from every process seeing
the start-of-day state instead of what the previous process left. To decide
before it can be switched on:

- **N data to validate against** (Nmin, N uptake, leaching) - the V140 suite
  has none.
- **The sharing rule**: committed claims (immobilization, crop uptake)
  first, the rest shared proportionally - or a fixed priority?
- **Same-day inflows** counted as available (pure explicit Euler would not).
- **Two C++ quirks**, kept on both paths (also questions on their own, in
  `src/monica/core/soil/soil_organic.odin`): after the
  immobilization-limited recalculation, `|n_balance|` is *added* to NH4 even
  when it is still negative; the ALFAM volatilization cap compares kg m-3
  with kg m-2.

**Soil water as rates** (`use_water_as_rates` in the soil moisture
parameters; `soil_water_apply`, `core/soil/soil_moisture.odin`). Snow, frost,
infiltration and percolation run as before; then the layers' evaporation,
the crop's transpiration (or an ET module's) and the capillary rise are
computed from that one state, and the owner limits and applies them:
transpiration is a committed claim, evaporation gets what is left above the
minimum moisture (0.01) - no water is added any more to keep it. With the
suites' deep groundwater the results are identical to off; with a shallow
one (Hohenfinow2, groundwater 1.2-1.6 m) transpiration -1 %, yield -1.5 %
over 7 years. All of that comes from the capillary rise: it now decides from
the state before the day's losses, where the soil is wetter, and so fills
less often (computed after the losses, as with the switch off, the results
are identical again); the limiting didn't act in either case. To decide:

- **The capillary rise**: from the same state as the losses (as now with the
  switch) or after them (as off)?
- **The evaporation reducer `e_reducer_3`** compares a layer with the
  moisture the layer above is left with after its demand - kept in both
  modes. Comparing with the layer above's start-of-day moisture would be the
  "pure" rate version: about -1.5 % actual ET, yields ±0.3 % on average in
  the suites.
- **The minimum moisture** (0.01 m3 m-3) as the limit, or the PWP?

**Intercropping: shared water use** (`use_shared_water_use`;
`docs/intercropping.md`). One water balance for both crops: both crops'
transpiration from the same morning moisture, cut by the same factor when
together they exceed the water there. The sequential water use (MONICA 3's)
evaporates and percolates the one soil twice a day - on `sim-min-ic` more
evapotranspiration than rain and almost no recharge; with shared water use
the yields are much higher (wheat +5 ... +130 %, soybean no longer failing).
To decide:

- shared instead of sequential as the default?
- the canopy side: interception and soil evaporation with the first crop
  only (now), or with both crops' canopy (a combined soil coverage and Kc)?
- the sharing rule: the same factor for both crops (now), or by root length
  density per layer?

## 4. For the scientists: possible model bugs, unit guesses

**Possible bugs found in the unit scan** (`docs/unit-proposals-structs.md`),
the same in the C++ MONICA 3; not changed, results would change:

- **VOC Guenther PAR factor:** `lemi.pho.par = mcd.rad * VOC_FPAR * VOC_W_IN_UMOL`
  (`src/monica/core/crop/hourly/crop_voc_guenther.odin`) multiplies by
  1/4.57 (`VOC_W_IN_UMOL`, `crop_voc_common.odin`), where its own comment and
  the JJV path multiply by 4.57 (`VOC_UMOL_IN_W`).
- **`sum_nh3_volatilized`** (`src/monica/core/soil/soil_organic.odin`) sums
  `nh3_volatilized`, the urea part only, not `total_nh3_volatilized` (urea +
  manure).
- **`total_root_length`** is `root_biomass * specific_root_length` daily
  (`crop_root_system.odin`, `root_system_step`) but
  `(root_biomass * 100000 * 100 / 7) / (0.015² π)` when the crop is made
  (`crop_module.odin`, with the C++'s todo) and at a transplant
  (`crop_root_system.odin`).
- **The unit of `gross_photosynthesis_reference_mol`:** "mol m-2 s-1" in
  `Crop_Photosynthesis` and `Crop_Et0_In` (`src/monica/core/crop/crop_et0.odin`),
  "umol m-2 s-1" in the ET module's input
  (`src/monica/modules/evapotranspiration/evapotranspiration.odin`), and its
  factor `22414 / (10 * 3600 * 24 * 44)` (`crop_photosynthesis.odin`) fits
  neither exactly.

**Found by the mass-balance checks** (`docs/mass-balances.md`), the same in
the C++; not changed, results would change:

- **Snow is a depth only:** the soil gets the precipitation as it falls,
  also as snow, while the snowpack stores it too and loses its water when it
  melts away (`soil_snow.odin`, `calc_potential_infiltration`).
- **NO3 leaves the bottom layer with the water flux at the leaching depth**,
  and `leaching_at_boundary` is at the leaching depth - with a leaching depth
  above the column's bottom (the microlysimeters: 0.2 m of 2 m) neither is
  the column's loss.
- **The decomposition creates C** (`soil_organic_mit`): the SMB fast pool's
  death is recycled with `part_smb_slow_to_som_fast` (about 12 kg C ha-1 per
  year with the general parameters); the N-limited branch zeroes SOM changes
  that SMB and the respiration still count; the clamps against negative
  pools use `+pool` instead of `-pool`; `crop-residues/wheat_aom.json`'s AOM
  fractions add up to 0.6.

**Crop parameter sets that don't fit together** (found by
`crop_parameters_check`, `src/monica/params/crop_parameters.odin`; the same
in monica-parameters `master` and `format2`). Using one is an error (the C++
read past the arrays' end). Which values are right is the scientists' call:

- **Cotton:** `crops/cotton.json` has 7 stages, `crops/cotton/mid.json`,
  `long.json` and `br-mid.json` have 6 (every per-stage value:
  `stage_temperature_sum`, `base_daylength`, `assimilate_partitioning_coeff`,
  ...); only `short.json` fits. Either the cultivars need a seventh stage or
  the species six. A hint: `projects/carbiocial/` has a 6-stage cotton
  species of its own (`cotton-br.json`) that fits its `cotton-mid-br.json`.
- **Leftovers that never worked:** `crops/alfalfa-clover-grass-ley-mix/.json`
  (`drought_stress_threshold` and `vernalization_requirement` with 1 value
  for 6 stages), `crops/sudan-grass/.json` (no stages),
  `crops/field-pea/26.json` (no values per stage), `crops/rye-grass/backup.json`
  (3 organs in `assimilate_partitioning_coeff` and `organ_senescence_rate`,
  the species has 4). Delete them?
- `EmpiricalExtinctionCoeffDiffuse` in 8 species on `master` is read by
  neither MONICA (`x-` on `format2`): a parameter that got lost, or a
  leftover?

**612 `unit_guess` tags** (`git grep -o 'unit_guess:"' -- src | wc -l`) mark
units we inferred, 197 of them in the parameter structs (`src/monica/params`).
The reasons: `docs/unit-proposals.md` (parameters) and
`docs/unit-proposals-structs.md` (the other structs; also the possible bugs
above); both were written when there were 626 tags. Confirming one means
correcting `unit` if needed and deleting `unit_guess` (`docs/CONVENTIONS.md`
§9a). Until then a value in format 2 must be given in the field's own unit.

## 5. Saving the state, intercropping

- **Saving/loading the state with intercropping:** not supported - both
  crops' runs would save to the same file.
- **A Cap'n Proto state (MONICA 3's state files): not planned.** A MONICA 3
  state file can't continue a MONICA 4 run: its schema
  (`monica_state.capnp`) has about 600 fields under the C++ names, MONICA 4's
  state about 1450 (the modules, every field added since the port), so it
  would need a name table and defaults for everything missing. A capnp form
  of MONICA 4's own state would only be a binary copy of the JSON that
  nobody else reads, and saving would need the Cap'n Proto library and
  schemas at runtime. Worth it only if someone has MONICA 3 state files to
  carry over; then a one-off converter (MONICA 3's capnp-JSON -> MONICA 4's
  JSON, via `docs/NAME_MAP.md`) is less work than a second format.
- **Intercropping with more than two crops:** format 2's `intercrops` is a
  list, but the light competition is between two crops; exactly one
  intercrop is allowed.
- **Shared water use loses the second crop's irrigation:** water the second
  crop's worksteps add is lost (its run's soil step is replaced by the first
  run's). Irrigate in the first crop's run.

## 6. Outputs, command lines

- **`monica-run reference`** doesn't list the output names yet (the
  readable names, MONICA 3's, the ICASA codes).
- **Output descriptions from the code:** the model's fields have no
  description tags, so neither `docs/components.md` nor the outputs get
  descriptions from them; the MCP server's `monica://docs/outputs` describes
  its own daily columns by hand.
- **Readable output names still missing:** `nitrogen.deposition`,
  `nitrogen.urea_hydrolysis`, a profile sum of the nitrification (it needs
  profile values from the mineral N step), and `crop.stage_name` (the stage
  as text: emergence, flowering, ...).
- **No N balance shortcut** (`monica:water-balance` exists): the soil's N
  balance has terms between the components (fertilizers, residues, harvest,
  incorporation) that the mass-balance check doesn't cover yet. A balance
  shortcut should have exactly the terms of its check, so that a test can
  close it from the CSV.
- **The servers' deprecated options** (MONICA 3's spellings, with a
  deprecation warning) are to be removed in MONICA 5. The FBP runner
  (mas-infrastructure) still starts `monica-capnp-fbp-component` with
  `--env_in_sr`, `--config_in_sr`, `--result_out_sr`; these are accepted
  without a warning until the runner uses `--env-in`, `--config-in`,
  `--result-out`.

## 7. Modules (Crop2ML)

See `docs/crop2ml-modules.md`.

- **The hand-written variant** (the "PhD student" case that proves R3 for a
  new implementation) isn't written.
- **No "integrated" ET mode with MONICA's own evaporation and transpiration**
  using a module's ET0 and potential ET (what
  Monica_AMEI_potential_Evapotranspiration and
  Monica_Reference_Evapotranspiration compute); they run as drivers only.
  The current design has no such mode.
- **Probably outdated: "MONICA's own ET behind a union"** like soil
  temperature's. Evapotranspiration has no union (an unset
  `Soil_Moisture.et_module` is MONICA's own), but Monica_Evapotranspiration -
  MONICA's own ET as a Crop2ML package, byte-identical when integrated - is
  a built-in module. Decide whether anything is still missing, else drop it.
- **Soil properties gathered once** for the soil temperature modules
  (`docs/crop2ml-modules.md` §1.2): a SetValue or the model changing them
  during a run isn't seen. Gather them daily where a real case needs it.
- **Upstream (Crop2ML packages, PyCrop2ML):** B9
  (BiomaSurfacePartonSoilSWATHourlyPartonC can't run), B10/B11 (MONICA ET's
  `radiation.pyx`, `stomata_resistance.pyx`: a result unassigned with the
  default input, 0.0 in Odin); PyCrop2ML's `Inputs` in `odin_reference.py`
  invents values for parameters a binding doesn't set.
- **Stics_soil_temperature:** below about 50 cm every layer has the same
  temperature, following the season without damping or lag (deep layers
  warmer than the surface in summer). The generated Python and the C++ AMEI
  build agree; to check against STICS.
- **Monica_SoilTemp's constant soil moisture** (0.25 m3 m-3, as MONICA's own
  soil temperature): the actual moisture would be a variant of its own.

## 8. Later / optional (low priority)

- **Performance** (`docs/performance.md`):
  - local slices in the hot per-layer loops (O7), a few percent at most;
    wanted, but first as a diff to judge whether the code gets harder to
    read;
  - the hourly FvCB path's maps allocated per day (O3; off by default);
  - the climate history is never trimmed (O5; 272 bytes per day);
  - getters writing straight into the output columns (O4);
  - the C++ findings B4, B7-B12 and the quirks A4-A7 only together with the
    C++ MONICA 3.
- **Code structure** (`docs/architecture.md`, `docs/process-slots.md`):
  - more process slots when an alternative asks for one;
  - offering the procedure slots (N processes, photosynthesis) through the
    plugin interface, like soil temperature and ET;
  - soil organic's decomposition (`soil_organic_mit`), `soil_organic_step`,
    soil transport and soil temperature still take their whole struct, not a
    declared `_In` like the crop components and the soil's N processes, so
    `tools/component_check.py` doesn't check their inputs.
- **A canopy model:** MONICA has none of its own. `core/crop/crop_canopy.odin`
  is one component with declared inputs (`Canopy_Kc_In`, `Canopy_Growth_In`)
  and its state (`Crop_Canopy`); a canopy model
  would implement that interface (its inputs from phenology, growth and
  weather; photosynthesis, water uptake and `Crop_To_Soil` read its output),
  which makes it a candidate for a slot (`docs/process-slots.md`).

## 9. Release, housekeeping

- **MONICA 3 lives on as `monica_cpp_legacy`** (C++, bug fixes only). It
  keeps its own release path: `tag_and_release.sh` and `on-tag.yml` of that
  branch (a tag runs the workflows of the tagged commit), Docker
  `zalfrpm/monica-cluster:3.7.x`. Publish its releases with `--latest=false`,
  so MONICA 4 stays "Latest". Nix for the C++:
  `git+https://github.com/zalf-rpm/monica?ref=monica_cpp_legacy&submodules=1`
  (without `ref` it is MONICA 4). A fix that concerns both: fix on one
  branch, port to the other.
- **The comparison with the C++** (`versions.json` `cpp_reference`, CI's
  `compare` job) stays as long as it is useful; when MONICA 4 changes results
  on purpose, the pinned commit stays and the differences go into
  `cpp_reference.ignore`, or the job is retired.
- **monica-parameters**: `format2` is MONICA 4's, `master` the C++'s. Maybe
  later rename them (`master` -> `cpp_legacy`, `format2` -> `main`): the C++
  submodule pins a commit, so that doesn't break it.
- **Other repositories that clone the default branch** of zalf-rpm/monica get
  MONICA 4 now: `zalf-rpm/build-pipeline` (`buildscripts/*.sh`, the
  Dockerfiles) still builds the C++ that way - point them to
  `-b monica_cpp_legacy` or retire them.
- **Old branches** (`amei`, `component-interfaces`, `simplify_copilot`, the
  experiments, ...): per branch decide - keep for reference, port, or delete.

Branches on GitHub kept for reference:
- `water-uptake-10cm-blocks` (the alternative to the current water uptake
  by layer thickness: uptake in 10 cm blocks)
- `experiment-static-soil-temperature` (fixed-size arrays, `docs/performance.md` O7)
- `experiment-5cm-diagnosis` (section 2)
- `soil-n-rates` (section 3, merged behind the switch)

## 10. Open GitHub issues (checked 2026-12-18)

All checked against MONICA 4 and the C++ (`monica_cpp_legacy`): each still
holds in both. Closed then as outdated or fixed: #9, #13, #15, #20, #29.

For the scientists (behaviour as described, the port keeps it):
- **#6 (2013) growth respiration before growth**
  (`crop_photosynthesis.odin`, the respiration block): the order is
  maintenance -> growth respiration -> growth. Since 2017 the growth
  respiration is a share of the day's assimilates, but with the temperature
  factor and coefficients up to 0.55 (wheat grain filling) growth gets
  nothing at a day temperature of about 38 °C (at 30 °C about 60 % are
  respired).
- **#22 (2020) AssimilateReallocation and BaseTemperature** are species
  parameters (`params/crop_parameters.odin`, the species files); the issue
  wants them per cultivar. A format 2 change (move them, or let a cultivar
  override the species value).
- **#25 (2020) N deposition goes into NO3, not NH4**
  (`soil_transport.odin`, `n_deposition`; the comment says ammonium).
  Changing it changes results.
- **#37 (2026) transplant efficiency**: applied to the gross assimilation,
  not to the assimilates like the other factors - the same growth, only the
  reported gross photosynthesis differs; the reference assimilation (stomata
  resistance, ET0) isn't reduced. Its water-uptake side is in section 1
  ("Transplant efficiency").
- **#38 (2026) after the final stage**: no transpiration (and no N uptake),
  but photosynthesis goes on with the transpiration deficit frozen at its
  last value; organs grow with the final stage's partitioning until its
  temperature sum is reached.
- **#39 (2026) C3 heat response**: CO2 method 3 is fixed (method 2 can't be
  chosen); C3 uses the Arrhenius response, `MaximumTemperatureForAssimilation`
  only with the Wang-Engel switch (default off). The minimum cutoff is floored
  at an assimilation rate of 0.1. A missing maximum is 0 °C and only wheat,
  rape, soybean, cotton and maize set it, so switching Wang-Engel on for other
  species stops photosynthesis. sudan-grass has `carboxylation_pathway` 0
  (C4 branch, maximum 0).
- **#40 (2026) dark growth respiration** uses the day ("photo") temperature,
  dark maintenance respiration the night temperature (marked c++-quirk in
  `crop_photosynthesis.odin`). Photo/Dark mean day/night; renaming suggested.

Code fixes (no scientific decision needed):
- **#10 (2017) SetValue `["Mois", [3]]`**: a one-element layer list sets
  only the from-layer, the to-layer stays unset, so nothing is set (and as an
  output the column stays empty) - silently. `3` and `[3, 3]` work. Fix:
  `[n]` as `[n, n]` (`io/build_output.odin`, the layer parsing).
- **#27 (2022) two climate files, the period in one**: with
  `"climate.csv": [hist, future]` and start/end dates in only one of them,
  the other one fails with "No data could be read from file!" and the run
  stops. Reproduced in MONICA 4. Only an error if no file gives data.
