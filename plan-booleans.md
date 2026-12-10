# Proposal: one naming rule for format 2's true/false keys (2026-12-10) - done

Left over from the renaming (`plan-names.md`). Format 2 has about 50 true/false
keys (`odin/format2/reference.md`), named in six styles:

| style | keys |
|---|---|
| `..._on` | `emergence_flooding_control_on`, `emergence_moisture_control_on`, `frost_kill_on`, `nitrogen_response_on`, `water_deficit_response_on` |
| `use_...` | `use_automatic_harvest_trigger`, `use_automatic_irrigation`, `use_n_min_fertilizing`, `use_secondary_yields`, `use_denit`, `use_n2o`, `use_nit` |
| `enable_...` | `enable_hourly_fvcb_photosynthesis`, `enable_pasw_root_penetration`, `enable_phenology_wang_engel_temperature_response`, `enable_photosynthesis_wang_engel_temperature_response`, `enable_t_response_leaf_expansion`, `enable_vernalization_factor_fix`, `enable_kaiteew_{clay,moisture,temperature}_on_decomposition` |
| `disable_...` | `disable_daily_root_biomass_to_soil` |
| `is_...` | `is_drip_irrigation`, `is_perennial_crop`, `is_winter_crop`, `is_cover_crop`, `is_intercropping` |
| bare | `adjust_root_depth_for_soil_properties`, `infiltration_by_depth`, `pond_evaporation_by_coverage`, `mineral_n_as_rates`, `dual_kc_without_crop`, `hermes_reducer_with_dual_kc`, `texture_kr`, `auto_ph_reduction`, `sequential_water_use`, `two_way_sync`, worksteps: `export`, `incorporation`, `opt_carbon_conservation`, `irrigate_when_crop`, `run_at_start_of_day`, `can_be_skipped`, `repeat`, state: `at_start`, `at_end`, `from_json`, `to_json`, output: `write_file`, `file_per_event`, `rows_as_objects`, `include_header_row`, `include_units_row`, `include_aggregation_rows` |

## The rule

The keys do three different jobs. Each job gets one form:

1. **A model switch** turns a process or a variant of MONICA on or off:
   `use_<process>`, `true` = the process is simulated. No `enable_`,
   `disable_` or `_on`. This is the most common style already, and it reads as
   a sentence: `"use_frost_kill": true`.
2. **A property** of a thing (a crop, an irrigation, a cultivation method):
   `is_<adjective or noun>`, as now.
3. **An option of an action or a file** (a workstep, the output, the state
   files): a verb or a short phrase without a prefix, as now: `export`,
   `repeat`, `write_file`, `include_header_row`.

Two more rules:

- **No negative names.** `true` always switches something on. One key turns
  around: `disable_daily_root_biomass_to_soil` becomes
  `use_daily_root_biomass_to_soil` with the default `true`. The old name stays
  readable, with its value inverted.
- **Old names stay readable** as aliases with a warning, like every renamed
  key (`OLD_NAMES`, the converter, `reference.md`'s "old names" column). The
  current format 2 names become old names, so no document breaks.

## The renames

| now | proposed |
|---|---|
| `emergence_flooding_control_on` | `use_emergence_flooding_control` |
| `emergence_moisture_control_on` | `use_emergence_moisture_control` |
| `frost_kill_on` | `use_frost_kill` |
| `nitrogen_response_on` | `use_nitrogen_response` |
| `water_deficit_response_on` | `use_water_deficit_response` |
| `enable_hourly_fvcb_photosynthesis` | `use_hourly_fvcb_photosynthesis` |
| `enable_pasw_root_penetration` | `use_pasw_root_penetration` |
| `enable_phenology_wang_engel_temperature_response` | `use_wang_engel_temperature_response_in_phenology` |
| `enable_photosynthesis_wang_engel_temperature_response` | `use_wang_engel_temperature_response_in_photosynthesis` |
| `enable_t_response_leaf_expansion` | `use_temperature_response_of_leaf_expansion` |
| `enable_vernalization_factor_fix` | `use_vernalization_factor_fix` |
| `enable_kaiteew_clay_on_decomposition` (and moisture, temperature) | `use_kaiteew_clay_on_decomposition` (and moisture, temperature) |
| `disable_daily_root_biomass_to_soil` (default false) | `use_daily_root_biomass_to_soil` (default true) |
| `adjust_root_depth_for_soil_properties` | `use_root_depth_adjusted_to_soil` |
| `infiltration_by_depth` | `use_infiltration_by_depth` |
| `pond_evaporation_by_coverage` | `use_pond_evaporation_by_coverage` |
| `mineral_n_as_rates` | `use_mineral_n_as_rates` |
| `dual_kc_without_crop` | `use_dual_kc_without_crop` |
| `hermes_reducer_with_dual_kc` | `use_hermes_reducer_with_dual_kc` |
| `texture_kr` | `use_texture_kr` |
| `is_intercropping` | `use_intercropping` (it turns intercropping on; nothing is "an intercropping") |
| `auto_ph_reduction` | `use_auto_ph_reduction` |
| `sequential_water_use` | `use_sequential_water_use` |
| `two_way_sync` | `use_two_way_sync` |
| `incorporation` (organic fertilization) | `incorporate` (a verb, like `export`) |
| `opt_carbon_conservation` (harvest) | `optimize_carbon_conservation` |

Unchanged: `use_automatic_harvest_trigger`, `use_automatic_irrigation`,
`use_n_min_fertilizing`, `use_secondary_yields`, `use_denit`, `use_n2o`,
`use_nit`, `is_drip_irrigation`, `is_perennial_crop`, `is_winter_crop`,
`is_cover_crop`, the lists `aboveground_organ` and `storage_organ`, and the
options of worksteps, the output and the state files (`export`, `repeat`,
`can_be_skipped`, `run_at_start_of_day`, `irrigate_when_crop`, `at_start`,
`at_end`, `from_json`, `to_json`, `write_file`, `file_per_event`,
`rows_as_objects`, `include_*_row`).

## Open choices

- **The `use_` prefix vs. a bare name** (`"frost_kill": true`) - decided
  2026-12-10: `use_`, and the names of the table above.
- **Group the model switches in a `switches` object** per section, instead of
  the prefix. That is a bigger structural change for little gain; not
  proposed.
- **The two Wang-Engel names** could stay closer to the old ones
  (`use_phenology_wang_engel_temperature_response`). The proposal puts the
  process first and the place last, so the two sort next to each other.

## The work

- In the code: the names table (`monica/names`), the struct fields, the merge
  procedures, plus the inversion for `disable_daily_root_biomass_to_soil`.
  The converter writes the new names.
- Regenerate `reference.md` and the schema. Update the examples, the `format2`
  branch of monica-parameters (`--convert-parameters`) and the docs.
- Check: the suite stays identical through old names, today's format 2 names
  and the new names.

## Done (2026-12-10)

Flat, with `use_` and the names of the table above (no `switches` object).

- Struct fields, merges and the names table renamed. Today's format 2 names
  are old names now: read with a warning, converted to the new ones.
- `use_daily_root_biomass_to_soil` defaults to `true`. Its two old names are
  inverted (`names.OLD_NAMES_INVERTED`), also when MONICA writes the C++
  names (`__disable_daily_root_biomass_to_soil__`).
- `reference.md` and the schema are regenerated; the reference marks those
  old names "(inverted)". The examples are updated.
- `tests/format2_test.odin` `test_boolean_renames` covers the old names and
  the inversion.
- The suite is identical, both direct and through the converter. The
  general files of monica-parameters have none of these keys, so the
  `format2` branch is unchanged.
