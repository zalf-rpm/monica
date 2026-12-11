# Plan: names, before anybody uses them (2026-12-04)

An audit of every name that is, or becomes, an interface: the model state reachable by path
(output specs, `SetValue`), the format 2 keys and structure, workstep types, the module and
plugin interfaces, units. **Decided** (2026-12-04, see "Decisions" at the end), **done**
2026-12-07 (see "Done" at the end): everything below as proposed, with the changes listed
there, renamed in one go: the compiler finds the uses of a field, the
alias table (`g_alias_table`, via `NAME_MAP.md` + `tools/gen_output_aliases.py`) gets the
new paths, the old *output ids* (`Clay`, `Mois`, `pH`, ...) stay, format 2 keeps reading the
old names (with a warning), the suite must stay byte-identical.

**Kept on purpose:** values (workstep types, output ids, event names, climate elements,
`"Wessolek2009"`), the server reply (`customId`, `outputIds` - servers step), what
`*_to_json` writes (the C++ keys, for the reference tests), the generated `odin/amei/`, the
Crop2ML module names, scientific symbols (`kc`, `ko`, `ef_iso`, `ke`, `lambda`), the
`aom_`/`som_`/`smb_` prefixes (they are the parameters' names too), `crop_` on the crop
module's flattened fields (`using` needs it), `coeff`.

Column **R** = my recommendation.

## 0. Bugs found by the audit

| what | status |
|---|---|
| `crop.intercropping`'s keys (`k_s`, `k_t`, `PHredux`, ...) were looked for under `intercropping_k_s` since 3c0dd383 - silently ignored (`installer/Hohenfinow2/crop-min-ic.json`) | **fixed** (uncommitted): own kind `Intercropping`, new names `k_s`, `k_t`, `ph_redux`, `dvs_ph_redux`, `auto_ph_redux`, ... ; test |
| a Harvest's per-organ `{"Leaf": {"export": 80}}` lost `export` since 3c0dd383 (default 100 % used) | **fixed** (uncommitted): kind `Harvest_Organ`, organ keys `leaf`, `shoot`, ... ; test |
| `auto_irrigation_params.threshold` has `unit:"%"` but is compared with a fraction (`fract_paw`, soil_column.odin:618) | tag -> `"0-1"` (matters for unit checking) |
| yield component `yield_percentage` holds a fraction (`unit:"0-1"`) | rename, see 2 |
| `site.groundwater_information` passes through unchecked, its keys camelCase (`groundwaterInformationAvailable`, `groundwaterInfo`) | own kind; R: `{"depths": {"date": depth}}` (available = present) |

## 1. Model state (paths `soil_column.layers.…`, `current_crop_module.…`, …)

Rule (CONVENTIONS.md §2 gets it): the same quantity has the same name in parameters and
state; no unit in names (units are tags); no prefix that repeats the struct; American
spelling; no obscure abbreviations.

### Soil_Layer (`core/soil_column.odin:60`) - paths `soil_column.layers.X`

| current | proposed | note |
|---|---|---|
| `soil_sand_content`, `soil_clay_content`, `soil_ph`, `soil_stone_content` | `sand`, `clay`, `ph`, `stone_content` | = the parameters; aliases Sand, Clay, pH, SoilpH |
| `soil_cn_ratio`, `soil_raw_density`, `soil_bulk_density`, `soil_organic_carbon`, `soil_organic_matter` | `cn_ratio`, `raw_density`, `bulk_density`, `organic_carbon`, `organic_matter` | the resolving procs `soil_bulk_density(sl)` keep their names |
| `saturation` | `pore_volume` | = parameter; alias Sat |
| `soil_texture` | `ka5_texture_class` | |
| `soil_nh4`, `soil_no3`, `soil_no2`, `soil_carbamid` | `nh4`, `no3`, `no2`, `urea` (Q1) | aliases NH4, NO3, NO2, Carb; SetValue examples (`sim-min-setvalue.json`) |
| `soil_ammonium`, `soil_nitrate`, `soil_moisture_percent_fc` | **delete** | dead copies of the parameters (only a ref test reads them) |
| `soil_moisture_m3` | `moisture` | alias Mois; examples |
| `layer_thickness_m` | `thickness` | = the soil profile's `thickness` |
| `soil_temperature` | `temperature` | alias STemp; examples, how-to-use |
| `soil_water_flux`, `soil_frozen` | `water_flux`, `frozen` | |

### Other soil state

| struct | current | proposed |
|---|---|---|
| Soil_Column | `soil_surface_temperature` | `surface_temperature` (alias) |
| Soil_Column | `max_mineralisation_depth_m`, `snow_depth_mm` | `max_mineralization_depth`, `snow_depth` |
| Soil_Column | `groundwater_table_layer_idx` | `groundwater_table_layer` (= Soil_Moisture's) |
| Delayed_N_Min_Application_Params | `fp` | `fertilizer` |
| Aom_Properties | `aom_*_dec_rate_*`, `aom_*_dec_coeff` | `aom_*_decomposition_rate_*`, `..._decomposition_coeff` (with the parameters' `aom_*_dec_coeff_standard`) |
| Soil_Moisture | `field_capacity_below_m3_m3`, `soil_moisture_below_m3_m3`, `pore_volume_below_m3_m3`, `layer_thickness_m`, `net_precipitation_mm` | `field_capacity_below`, `moisture_below`, `pore_volume_below`, `layer_thickness`, `net_precipitation` |
| Soil_Moisture | `soil_coverage_percent` | `soil_coverage` (it's 0-1; alias BedGrad) |
| Soil_Moisture | `surface_run_off`, `sum_surface_run_off` | `surface_runoff`, `sum_surface_runoff` (alias) |
| Soil_Moisture | `irrig_fw_event`, `irrig_is_drip_event` | `irrigation_wetted_fraction`, `irrigation_is_drip` |
| Soil_Moisture | `soil_moisture_crit` | **delete** (dead) |
| Snow/Frost/crop | `*_redux` (`lambda_redux`, `hydraulic_conductivity_redux`, `crop_n_redux`, `crop_heat_redux`, `crop_frost_redux`, `root_n_redux`, `transpiration_redux`) | `*_reduction` (Q3; aliases) |
| Soil_Organic | `act_ammonia_oxidation_rate`, `act_nitrification_rate`, `act_denitrification_rate` | `actual_*` |
| Soil_Organic | `soil_organic_c`, `inert_soil_organic_c` (+ `_high_cn`) | `organic_carbon_per_volume`, `inert_organic_carbon_per_volume` (Q5; kgC per m³ soil = organic carbon × bulk density) |
| Soil_Organic | `n2o_produced_nit`, `n2o_produced_denit` | `n2o_produced_nitrification`, `n2o_produced_denitrification` (aliases) |
| Soil_Organic, Mineral_N_Rates | `*mineralisation*`, `*immobilisation*`, `*volatilisation*`, `nh3_volatilised` | `-ization`, `volatilized` (Q2) |
| Soil_Transport | `soil_no3_aq` | `no3_aqueous` |
| Soil_Temperature | `soil_surface_temperature`, `soil_temperature`, `soil_column_ground_layer`, `soil_column_bottom_layer`, `no_of_temp_layers` | `surface_temperature`, `layer_temperature`, `ground_layer`, `bottom_layer`, `number_of_temperature_layers` |
| Monica_Model | `sum_fertiliser`, `daily_sum_fertiliser`, `sum_org_fertiliser`, `daily_sum_org_fertiliser` | `sum_mineral_fertilizer`, ..., `sum_organic_fertilizer`, ... |
| Monica_Model | `groundwater_depth_m`, `accu_*_stress` | `groundwater_depth`, `accumulated_*_stress` |

### Crop module

| struct | current | proposed |
|---|---|---|
| Crop_Radiation | `astronomic_day_lenght` | `astronomic_day_length` (typo) |
| Crop_Radiation, Crop_Phenology | `photoperiodic_daylength`, `daylength_factor`, `effective_day_length` | `day_length` everywhere (alias) |
| Crop_Radiation | `phot_act_radiation_mean` | `mean_par` |
| Crop_Phenology | `vernalisation_factor`, `vernalisation_days` | `vernalization_*` (Q2; alias VernF) |
| Crop_Stress | `lt50_m` | `lt50_min` (the running minimum, °C - not metres) |
| Crop_Root_System (+ Crop_To_Soil, carry-over) | `rooting_depth` (layers), `rooting_depth_m` | `rooting_layers`, `rooting_depth` (Q4; alias RootDep -> `rooting_layers`) |
| Crop_Photosynthesis | `growth_respiration_as`, `maintenance_respiration_as` | `growth_respiration`, `maintenance_respiration` (aliases) |
| Crop_Water_Uptake | `accumulated_et_a` | `accumulated_actual_evapotranspiration` |
| Crop_Module | `no_of_dev_stages` | `number_of_developmental_stages` |
| Crop_Intercropping | `intercropping_other_lait` | **keep** (t = the taller crop's LAI, not a typo; comment it) |
| Crop_O3 | `o3_w_stomatal_closure` | `o3_water_stress_stomatal_closure` (alias) |
| Crop_Management | `cutting_delay_days` | `cutting_delay` (with the parameter) |

Left as they are: `k_tkc`, `k_tko`, `v`, `b` (symbols of the C++ equations - unclear what
better names would be), the VOC ring buffers, `capillary_water70`.

## 2. Format 2 keys (`monica/names/names.odin`)

Old names stay readable everywhere (format 2: with a warning).

| kind | current | proposed | note |
|---|---|---|---|
| Soil_Organic | `enable_kaiteew_{temp,moist,clay}_on_decompostion` | `enable_kaiteew_{temperature,moisture,clay}_on_decomposition` | typo |
| Cultivar, Soil_Organic, ... | `vernalisation_requirement`, `enable_vernalisation_factor_fix`, `immobilisation_rate_coeff_*`, `max_mineralisation_depth` | `-ization` | Q2 |
| Simulation | `auto_irrigation_params`, `n_min_user_params` | `automatic_irrigation_parameters`, `n_min_parameters` | `params` vs `parameters`, `auto` vs `automatic` |
| Simulation | `use_n_min_mineral_fertilizing_method`, `julian_day_automatic_fertilizing`, `n_min_fertilizer_partition` | `use_n_min_fertilizing`, `n_min_fertilizing_doy`, `n_min_fertilizer` | one prefix; `_doy` as elsewhere |
| Simulation | `serialized_monica_state` | `serialized_state` | |
| Simulation | `start_pv_index` | **drop** from format 2 | read, never used |
| Auto_Irrigation | `percent_nfc`, `threshold` | `fill_to_nfc`, `trigger_below_nfc` (fractions of nFC) | the pair; unit not in the name |
| Cultivar / crop object | cultivar `winter_crop`, `perennial` (bools) vs the crop's `is_winter_crop`, `is_perennial_crop`, `perennial` (an object) | cultivar `is_winter_crop`, `is_perennial_crop`; the crop's object `perennial_phase` | one name, one meaning |
| Cultivar | `lt50_cultivar` | `lt50` | |
| Cultivar | `organ_ids_for_primary_yield` / `secondary_yield` / `cutting` | `primary_yield_components`, `secondary_yield_components`, `cutting_components` | they are objects, not ids |
| Yield_Component | `yield_percentage`, `yield_dry_matter` | `share` (0-1), `dry_matter_content` | it's a fraction |
| Mineral/Organic fertilizer, Crop_Residue | `carbamid`, `aom_carbamid_content` | `urea`, `aom_urea_content` | Q1 |
| Organic fertilizer | `corg_content` | `organic_carbon_content` | |
| Species, Cultivar | `species_name`, `cultivar_name` | keep, or `name` (as the fertilizers) | Q9 |
| Harvest, OrganicFertilization / MineralFertilization, Irrigation | `incorporate_into_layer_no` / `at_layer` | `layer` everywhere | same concept |
| Harvest / Cutting | `exported` / `export` | `export` in both | |
| AutomaticSowing/-Harvest | `min_temp_threshold`, `days_in_temp_window`, `temp_sum_above_base_temp`, `base_temp`, `avg_soil_temp{depth, days, tavg}` | `min_temperature`, `days_in_temperature_window`, `temperature_sum_above_base`, `base_temperature`, `avg_soil_temperature{depth, days, min_temperature}` | `temp` vs `temperature` |
| AutomaticSowing/-Harvest | `max_3day_precip_sum`, `max_current_day_precip_sum`, `min_percent_asw`, `max_percent_asw` | `max_precip_3_days`, `max_precip_current_day`, `min_asw`, `max_asw` | |
| Sowing | `sowing_date`, `harvest_date` | **drop** from format 2 | never used (the workstep has `date`) |
| Crop_Module, NMin | `cutting_delay_days`, `delay_in_days` | `cutting_delay`, `delay` | unit `d` in the tag |
| Soil_Moisture / Site / plugin input | `kc_factor`, `bare_soil_kc_factor`, `kc_factor_bare_soil` | check whether they are one quantity (C++: two parameters) - then one name | |
| Soil_Transport | `n_deposition` | **drop** from format 2 (only the site's is used) | |
| Crop_Module, Species | `stage_mobil_from_storage_coeff`, `adjust_root_depth_for_soil_props`, `max_n_uptake_param`, `root_distribution_param`, `min/opt/max_temp_dev_we` | `stage_mobilization_from_storage_coeff`, `..._for_soil_properties`, `..._parameter`, `..._temperature_wang_engel` | |
| Soil_Organic | `q_ten_factor`, `temp_dec_optimal`, `moisture_dec_optimal`, `spec_anaerob_denitrification` | `q10_factor`, `temperature_decomposition_optimal`, `moisture_decomposition_optimal`, `specific_anaerobic_denitrification` | |
| Soil_Temperature | `quartz_raw_density`, `density_air/water/humus` | `quartz_density`, `air_density`, `water_density`, `humus_density` | |
| Environment | `atmospheric_co2s`, `atmospheric_o3s` | `atmospheric_co2_by_year`, `atmospheric_o3_by_year` | |
| Site (+ ET plugin input) | `height_nn` | `elevation` | NN is German |
| Csv_Options | `no_of_header_lines`, `line_no_of_header_line`, `line_no_of_units_line`, `line_no_of_data_start/end`, `header` | `header_lines`, `header_line`, `units_line`, `data_start_line`, `data_end_line`, `column_names` | |
| Csv_Options | `tav`, `tamp` | `climate.annual_average_temperature`, `climate.annual_temperature_amplitude` | statistics, not reading options |
| SetValue | `var` | `output_id` | |
| STICS | `ph_min_nit` ... next to `tnitmin`, `hminn` | STICS's own names, all (`phminnit`) | consistent within the kind |

## 3. Format 2 structure

| where | current | proposed |
|---|---|---|
| Mineral/NDemand/OrganicFertilization | `partition` / `parameters` | `fertilizer` (Irrigation keeps `parameters`) |
| `parameters.crop` (the crop module's parameters) vs a crop | `crop` | `crop_module` (Q6) |
| output | `obj_outputs` | `rows_as_objects` |
| output | `use_legacy_output_fns` | drop from format 2 (a debugging switch; `x-` or env var) |
| workstep types | `MineralFertiliserApplication`, `OrganicFertiliserApplication`, `Seed`, `TillageApplication`, `IrrigationApplication` | old names: the converter writes `MineralFertilization`, ..., format 2 warns; one `workstep_kind` instead of three copies |
| examples | `[40, "kg N"]`, `[30000, "kg"]` | `"kgN ha-1"`, `"kgFM ha-1"` (what the tags say) |

## 4. Modules and plugins

| where | current | proposed |
|---|---|---|
| plugin ABI `process` | `"SoilTemperature"`, `"Evapotranspiration"` | `"soil_temperature"`, `"evapotranspiration"` (ABI_VERSION 3, plugins rebuilt) |
| messages | `Modules.SoilTemperatureDrivers`, ... | `modules.soil_temperature_drivers`, ... |
| `modules.*` | `{"impl", "mode"}` | `module` (or `implementation`); `mode` (only `"integrated"`) dropped until there is a second mode |
| module inputs (soil temperature, ET) | `saturation`, `stones`, `julian_day`, `et0`, `above_ground_biomass`, `height_nn` | `pore_volume`, `stone_content`, `doy`, `reference_evapotranspiration`, `aboveground_biomass`, `elevation` |

## 5. Units (tags)

| issue | proposed |
|---|---|
| `kgN ha-1` (state, as the C++ outputs) vs `kg N ha-1` (parameters) | one style in the tags: glued (`kgN ha-1`, `kgDM ha-1`) - the outputs' units stay as they are |
| slash style in ~17 tags (`kg/m3`, `J/(kg*K)`, `1/day`, STICS `mg N/kg soil/day`) | `kg m-3`, `J kg-1 K-1`, `d-1`, `mg kg-1 d-1` |
| `% [0-100]`, `deg` vs `°`, `µmol` vs `umol`, `umol m-2Ground d-1`, `Heq-NRW ha-1` vs `Heq ha-1` | `%`, `°`, `umol`, `umol m-2 d-1`, one Heq |
| `kg dm-3` (dm = decimetre) next to DM (dry matter) | `kg L-1` - the unit parser stays case-sensitive |
| `odin/amei` (generated): `degC`, `oC`, `Â°C`, `kg/m**3`, ... | normalized where a module path is compiled, not in the generated code; typos reported upstream (Crop2ML) |

## Questions

1. **N species:** `nh4`/`no3`/`no2` (as the fertilizers, `Mineral_N_Rates`, `aom_nh4_content`) - also for the soil profile's initial values (now `ammonium`/`nitrate`)? And `carbamid` -> `urea`? **R:** yes, `nh4`/`no3`/`no2`/`urea` everywhere.
2. **`-isation` -> `-ization`** everywhere (vernalization, mineralization, immobilization, volatilized)? **R:** yes (as `fertilizer`).
3. **`_redux` -> `_reduction`?** **R:** yes.
4. **`rooting_depth`** = metres, the layer count `rooting_layers` (the alias RootDep follows, its output unchanged)? **R:** yes.
5. **Soil_Organic's carbon** per volume: `organic_carbon_density`? **R:** yes. **Decided:** `organic_carbon_per_volume` ("density" reads as kg C m-2 of a profile).
6. **`parameters.crop` -> `parameters.crop_module`?** **R:** yes.
7. **Booleans** (`*_on`, `use_*`, `enable_*`, `is_*` all occur): unify? **R:** no, little gain.
8. **Unit in names** (`percent`, `fraction`, `_days`): drop where the tag says it, keep where it is the meaning (`moisture_percent_fc` = % of FC)? **R:** yes.
9. **`species_name` / `cultivar_name` or `name`?** **R:** `name` (as the fertilizers; it's inside `species`).
10. **`maximum_evaporation_impact_depth`** is a layer count (C++: dm at 10 cm layers): a real depth in m? **R:** in the 40 × 5 cm step (step 5), not now.
11. **Plugin ABI 3 now?** **R:** yes - there are no external plugins yet.
12. **Events** (`Sowing`, `emergence`, `cereal-stem-elongation`, `Stage-1`, `run-started`): three styles, values shared with the C++. **R:** keep, document the list.
13. **monica-parameters' directories** `mineral-fertilisers/`, `organic-fertilisers/`: with its conversion (later). **Done (2026-12-11):** `mineral-fertilizers/`, `organic-fertilizers/` in the format2 branch; an include of either name finds the file (the old one with a warning), `--convert` writes the new name.

## Decisions (2026-12-04)

Answers 1-4, 6, 8, 11 as **R**; further:

- **1.** `nh4`/`no3`/`no2`/`urea` everywhere (Carbamid = carbamide = urea), also the soil
  profile's initial values - provided the format 1 -> 2 conversion renames them (it does:
  converter, reader warning for the old keys, and the merges read the new names; a unit test
  checks each old -> new mapping through converter + resolver).
- **5.** `organic_carbon_per_volume`, `inert_organic_carbon_per_volume`.
- **7.** Booleans are **not** unified (maybe later).
- **9.** `name` (the containing struct gives the context).
- **10.** as R: the real depth comes with the 40 × 5 cm step.
- **12., 13.** as R.
- `intercropping_other_lait` is kept (t = taller crop).
- Dead fields confirmed (C++ only copies them, for its Cap'n Proto state; Odin has no state
  serialization): `Soil_Layer.soil_ammonium`, `soil_nitrate`, `soil_moisture_percent_fc`,
  `Soil_Moisture.soil_moisture_crit` - deleted. `Soil_Transport_Module_Parameters.n_deposition`
  is read but unused (C++ and Odin take `site.n_deposition`) - dropped from format 2.
- `partition`/`parameters` -> `fertilizer` in the three fertilization worksteps: the converter
  writes it, the reader accepts the old keys with a warning naming `fertilizer`.

## Done (2026-12-07)

Renamed in one go, as above and decided; the suite byte-identical (plain and through the
converter), the zmq reply the same but for five `outputIds` paths (the state's new names),
the plugin and module checks pass (plugins rebuilt for ABI 3). New tests: every renamed key
from today's names through the converter, the resolver and the merges, and format 2's
earlier names (read with a warning).

Differences from the tables:

- `fill_to_nfc` is a fraction, like `trigger_below_nfc` (one rule: a plain number is a
  fraction, `[80, "%"]` is percent). The old names in percent (`set_to_%nFC`, `percent_nfc`,
  `trigger_if_nFC_below_%`) are converted to `[value, "%"]` (names.OLD_NAMES_IN_PERCENT).
- Every share is a fraction now (the old names in percent are converted to `[value, "%"]`):
  the soil layer's `SoilMoisturePercentFC` -> `initial_moisture_of_fc`, `SoilOrganicCarbon`
  -> `organic_carbon` (the C++ always read it as percent), a Harvest organ's `export` ->
  `export_share`, AutomaticSowing/-Harvest `min-%-asw`/`max-%-asw` -> `min_asw`/`max_asw`,
  STICS `cmin_pdenit`/`cmax_pdenit` -> `organic_carbon_min_pdenit`/`organic_carbon_max_pdenit`
  (compared with the organic carbon as a fraction now). The suite stays byte-identical.
- Found with step 4 (plan-format2.md): the Cutting's `cut-max-assimilation-rate` (always
  percent) -> `max_assimilation_rate_after_cut` (a fraction), its per-organ `export`
  (`{"leaf": 80}`, whole percent) -> `export_shares` (fractions); `export` is only
  true/false.
- Kc: two parameters, in the C++ too, with different values. Named for when they are used:
  the soil moisture's `KcFactor` (0.75 in monica-parameters; the Kc on days without a crop)
  is `kc_factor_without_crop`, the site's `Bare_soil_KC_factor` (0.4; the crop's Kc while
  sown but not emerged, stage 0) is `kc_factor_before_emergence`. Whether they should be one
  parameter is open (to ask Claas). The soil temperature modules' input (= the first one)
  is `bare_soil_kc_factor` (the module's view: Kc of bare soil).
- `MONICA_LEGACY_OUTPUT_FNS` and the hand-written output procedures: to be removed at the
  latest with MONICA 4.0 (Odin the main version).
- Cultivar `min/opt/max_temp_dev_we` -> `min/opt/max_development_temperature_wang_engel`.
- `output.use_legacy_output_fns` -> the environment variable `MONICA_LEGACY_OUTPUT_FNS=1`.
- Also renamed: the soil organic `som_*_dec_coeff_standard` (as the AOM's), the soil
  temperature modules' output `soil_surface_temperature` -> `surface_temperature`,
  `Soil_Column.top_dressing_partition` -> `top_dressing_fertilizer`, the `_In` structs'
  copies of renamed state (`snow_depth`, `surface_temperature`, `groundwater_table_layer`).
- Not renamed: locals and procedure parameters, `support/climate`'s
  `Csv_Via_Header_Options` fields (`line_no_of_*`; its JSON keys are renamed), what
  `*_to_json` writes (the C++'s keys).

Found on the way:

- **Bug** (since 3c0dd383): an automatic irrigation's `threshold` was always divided by 100
  (0.4 -> 0.004) - both of its old names had become one key, and the second read was the
  percent one. Now `trigger_if_nFC_below_%` (percent) is renamed to `[value, "%"]`
  (`names.old_value`), the merge reads `trigger_below_nfc` once.
- **Race**: `build_output_table` and `legacy_aliases` built their global tables on first use
  without a lock - two server workers (or two tests) could build them at once. Now under a
  mutex.

