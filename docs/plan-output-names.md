# Plan: readable output names

A proposal: nothing here is implemented yet. `src/monica/io/outputs.jsonc`
has MONICA 3's ~190 output names (`AbBiom`, `Act_ET`, `Mois`, ...). They stay
as they are: changing one changes results for everyone who uses it. This plan
adds a **second set of names** next to them, readable and without the
duplicates, and checks what is missing. The new set can then be the base
of a shortcut list (named bundles of columns, see the end).

## What is wrong with the current names

**Style.** Every style at once: `AbBiom`, `Act_ET`, `actdenitrate`,
`CM-count`, `guenther-isoprene-emission`, `optCarbonExportedResidues`,
`SOC-X-Y`, `Tmax>=40`, `ETa/ETc`. German abbreviations (`BedGrad` =
Bedeckungsgrad, the soil coverage; `Groundw`). Names that are not words
(`RootWaUptak`, `GroPhot`, `Ass`).

**Misleading names.**

| Name | What it is |
|---|---|
| `Carb` | urea (from "Carbamid"), not carbon |
| `Evaporation` | the evaporation from the interception storage only, the same as `Evaporation_from_intercept` |
| `Evapotranspiration` | the crop's *remaining* ET after interception and transpiration, not the ET (`Act_ET` is) |
| `RootDep` | the number of rooted layers, not a depth (`RootingDepth` is the depth in m) |
| `N` | mineral N (NO3 + NH4) per layer |
| `Nmin` | net N mineralisation per layer; `NetNmin` is the profile's |
| `Count` | always 1: summed over the days, the number of days |
| `SOC-X-Y` | the SOC stock per layer, nothing about X or Y |
| `WaterContent` | water as a share of the available water capacity, not a water content |
| `CapillaryRise` | the capillary water of the day (mm) |
| `RootWaUptak` | the transpiration per layer |

**Duplicates** (same value, different rounding or a pool/sum choice):

| Group | Names |
|---|---|
| actual transpiration | `Act_Trans` (1 digit), `Tra` (2), `Transpiration` (1) |
| interception evaporation | `Evaporation`, `Evaporation_from_intercept` |
| potential ET | `Pot_ET` = `ET0` x `Kc` (fine, but `Kc` and `ET0` are both outputs too) |
| pH | `pH` (per layer), `SoilpH` (layer 1 only; a column with `"layers": [1,1]` does it) |
| AOM | `AOM_Fast`/`AOM_Slow` (pool 1 only), `AOMf`/`AOMs` (sum of the pools) |

**Wrong or doubtful units** (the column header says them):

| Name | Unit given | Correct |
|---|---|---|
| `pH` | kg kg-1 | none |
| `CritN`, `Target`, `AbBiomNc` | kgN ha-1 | kgN kgDM-1 (concentrations) |
| `YieldNc` | kgN ha-1 | kgN kgDM-1 (`derived` says so) |
| `GrainN` | kg ha-1 | kgN ha-1 |
| `AOM_Fast`, `AOM_Slow`, `NO3conv`, `NO3disp`, `rootNConcentration` | empty | kgC m-3, kgC m-3, ?, ?, kgN kgDM-1 |
| `WaterFlux` | mm/d | mm d-1 (the style used elsewhere) |
| `O3-*` | unitless | 1 / 0-1 |

Two notations for a 0..1 range: `0;1`, `0-1`, `unitless`, `fraction nFC`.
The new set uses `1` for a fraction and puts the range in the description.

## The new names: the scheme

- **`domain.quantity`**, lowercase snake_case: `crop.lai`,
  `water.evaporation`, `soil.no3`. The domain is one of `date`, `weather`,
  `crop`, `water`, `soil`, `nitrogen`, `carbon`, `management`.
- Whole words, except abbreviations people in the field know: `lai`, `et0`,
  `kc`, `nee`, `npp`, `gpp`, `soc`, `no3`, `nh4`, `n2o`, `lt50`, `ph`.
- **Fluxes are the day's amounts** (mm, kgN ha-1 per day): no `_rate`
  suffix unless the value is a rate per volume (`kgN m-3 d-1`).
- **Per-layer values have the same name as profile values** would have; the
  column object's `layers` says which layers. Where a profile sum and a
  per-layer value are different model values, the per-layer one gets
  `_layer`: `nitrogen.mineralisation` (profile) and
  `nitrogen.mineralisation_layer`.
- **No rounding.** The old names round (`round: 1` ...) because MONICA 3
  did. The new ones give the value; the column can round.
- **The unit is the path's unit**, which `component_check.py` and the unit
  tags already keep correct.
- Organ values: `crop.organ_biomass` with `"organ"` in the column, as today.

## The new names: the list

Each old name has one new name; the old one stays as it is. Where several
old names collapse into one new name, they are on one row. "new" in the
"old" column means a value that has no output name today.

### date

| New | Old | Path |
|---|---|---|
| `date` | `Date` | derived.date.iso |
| `date.year` | `Year` | derived.date.year |
| `date.month` | `Month` | derived.date.month |
| `date.day_of_year` | `DOY` | derived.date.day_of_year |
| `date.days_since_start` | `days-since-start` | derived.date.days_since_start |
| `days` | `Count` | derived.one |

### weather

| New | Old | Path |
|---|---|---|
| `weather.tmin`, `weather.tavg`, `weather.tmax` | `Tmin`, `Tavg`, `Tmax` | climate_data.#last.* |
| `weather.precipitation` | `Precip` | climate_data.#last.precip |
| `weather.radiation` | `Globrad` | climate_data.#last.globrad |
| `weather.relative_humidity` | `Relhumid` | climate_data.#last.relhumid |
| `weather.wind` | `Wind` | climate_data.#last.wind |
| `weather.sunshine_hours` | `Sunhours` | climate_data.#last.sunhours |
| `weather.co2` | `AtmCO2` | atmospheric_co2_concentration |
| `weather.o3` | `AtmO3` | atmospheric_o3_concentration |
| `weather.hot_day` | `Tmax>=40` | tmax >= 40 (a calc; maybe better left to the user) |

### crop: state and development

| New | Old | Path |
|---|---|---|
| `crop.name` | `Crop` | derived.crop.name |
| `crop.stage` | `Stage` | derived.crop.stage |
| `crop.relative_development` | `RelDev` | relative_total_development |
| `crop.temperature_sum` | `TempSum` | current_total_temperature_sum |
| `crop.vernalisation_factor` | `VernF` | vernalization_factor |
| `crop.day_length_factor` | `DaylF` | day_length_factor |
| `crop.lai` | `LAI` | leaf_area_index |
| `crop.height` | `Height` | crop_height |
| `crop.soil_cover` | `BedGrad` | soil_moisture.soil_coverage |
| `crop.light_interception`, `crop.light_interception_lower` | `LightInterception1`, `LightInterception2` | derived.crop.intercepted_radiation_1/2 |
| `crop.lt50` | `LT50` | lt50 |
| `crop.rooting_depth` | `RootingDepth` | rooting_depth |
| `crop.effective_rooting_depth` | `EffRootDep` | derived.crop.effective_rooting_depth |
| `crop.rooted_layers` | `RootDep` | rooting_layers |
| `crop.rooting_zone` | `rootingZone` | rooting_zone |
| `crop.root_density` | `rootDensity` | root_density (per layer) |
| `crop.stomatal_resistance` | `StomRes` | stomata_resistance |
| `management.cultivation_method` | `CM-count` | cultivation_method_count |

### crop: biomass and yield

| New | Old | Path |
|---|---|---|
| `crop.aboveground_biomass` | `AbBiom` | aboveground_biomass |
| `crop.organ_biomass` | `OrgBiom` | derived.crop.organ_biomass |
| `crop.organ_green_biomass` | `OrgGreenBiom` | derived.crop.organ_green_biomass |
| `crop.organ_growth` | `IncRoot`, `IncLeaf`, `IncShoot`, `IncFruit` | organ_growth_increment (with `"organ"`) |
| `crop.yield` | `Yield` | derived.crop.primary_yield |
| `crop.secondary_yield` | `SecondaryYield` | derived.crop.secondary_yield |
| `crop.protein` | `Protein` | derived.crop.raw_protein_concentration |
| `crop.cut_biomass_exported`, `crop.cut_biomass_exported_sum` | `exportedCutBiomass`, `sumExportedCutBiomass` | |
| `crop.cut_biomass_residue`, `crop.cut_biomass_residue_sum` | `residueCutBiomass`, `sumResidueCutBiomass` | |
| `crop.residues_carbon_exported`, `crop.residues_carbon_returned` | `optCarbonExportedResidues`, `optCarbonReturnedResidues` | |

### crop: carbon

| New | Old | Path |
|---|---|---|
| `crop.gross_photosynthesis` | `GroPhot` | gross_photosynthesis |
| `crop.net_photosynthesis` | `NetPhot` | net_photosynthesis |
| `crop.assimilates` | `Ass` | assimilates |
| `crop.maintenance_respiration` | `MaintR` | maintenance_respiration |
| `crop.growth_respiration` | `GrowthR` | growth_respiration |
| `carbon.gpp` | `GPP` | gross_primary_production |
| `carbon.npp`, `carbon.npp_organ` | `NPP`, `NPP-Organs` | |
| `carbon.autotrophic_respiration`, `..._organ` | `Ra`, `Ra-Organs` | |

### crop: stress

| New | Old | Path |
|---|---|---|
| `crop.water_stress` | `TraDef` | transpiration_deficit |
| `crop.water_stress_actual` | `ActTraDef` | actual_transpiration_deficit |
| `crop.water_stress_potential` | `PotTraDef` | potential_transpiration_deficit |
| `crop.n_stress` | `NDef` | crop_n_reduction |
| `crop.n_stress_index` | `Nstress` | derived.crop.n_stress |
| `crop.root_n_stress` | `RootNDef` | root_n_reduction |
| `crop.heat_stress` | `HeatRed` | crop_heat_reduction |
| `crop.frost_stress` | `FrostRed` | crop_frost_reduction |
| `crop.oxygen_stress` | `OxRed` | oxygen_deficit |
| `crop.days_under_anoxia` | `TimeUnderAnoxia` | time_under_anoxia |
| `crop.o3_uptake`, `crop.o3_damage_short`, `crop.o3_damage_long`, `crop.o3_stomatal_closure` | `O3-total-uptake`, `O3-short-damage`, `O3-long-damage`, `O3-WS-gs-reduction` | |
| `crop.isoprene_guenther`, `crop.monoterpene_guenther`, `crop.isoprene_jjv`, `crop.monoterpene_jjv` | `guenther-*`, `jjv-*` | |

The stresses are "1 = no stress"; the name says stress because that is what
people look for. An alternative is `crop.water_factor` etc.; see the
questions.

### crop: nitrogen

| New | Old | Path |
|---|---|---|
| `crop.n_uptake` | `ActNup` | total_n_uptake |
| `crop.n_uptake_sum` | `SumNUp` | sum_total_n_uptake |
| `crop.n_uptake_layer` | `ActNupLayer` | derived.crop.n_uptake_from_layer |
| `crop.n_demand` | `PotNup` | crop_n_demand |
| `crop.n_fixed` | `NFixed` | fixed_n |
| `crop.n_biomass` | `TotBiomN` | total_biomass_n_content |
| `crop.n_aboveground` | `AbBiomN` | derived.crop.aboveground_biomass_n |
| `crop.n_concentration_aboveground` | `AbBiomNc` | n_concentration_aboveground_biomass |
| `crop.n_concentration_critical` | `CritN` | critical_n_concentration |
| `crop.n_concentration_target` | `Target` | target_n_concentration |
| `crop.n_concentration_root` | `rootNConcentration` | n_concentration_root |
| `crop.n_yield`, `crop.n_concentration_yield` | `YieldN`, `YieldNc` | derived.crop.primary_yield_n(_concentration) |
| `crop.n_fruit` | `GrainN` | derived.crop.fruit_biomass_n |
| `crop.n_residues` | `Nresid` | derived.crop.residues_n |

### water

| New | Old | Path |
|---|---|---|
| `water.et0` | `ET0` | reference_evapotranspiration |
| `water.kc`, `water.kcb`, `water.ke` | `Kc`, `Kcb`, `Ke` | |
| `water.et_potential` | `Pot_ET` | et0 x kc |
| `water.et_actual` | `Act_ET` | actual_evapotranspiration |
| `water.et_ratio` | `ETa/ETc` | |
| `water.evaporation` | `Act_Ev` | actual_evaporation |
| `water.evaporation_surface` | `Evaporated_from_surface` | evaporated_from_surface |
| `water.evaporation_interception` | `Evaporation`, `Evaporation_from_intercept` | evaporated_from_intercept |
| `water.transpiration` | `Act_Trans`, `Tra`, `Transpiration` | actual_transpiration |
| `water.transpiration_layer` | `RootWaUptak` | crop transpiration per layer |
| `water.transpiration_reduction` | `TraRed` | transpiration_reduced |
| `water.et_remaining` | `Evapotranspiration` | remaining_evapotranspiration |
| `water.infiltration` | `Infilt` | infiltration |
| `water.runoff` | `RunOff` | surface_runoff |
| `water.surface_storage` | `Surface` | surface_water_storage |
| `water.percolation` | `PercolationRate` | percolation_rate (per layer) |
| `water.flux` | `WaterFlux` | water_flux (per layer) |
| `water.recharge` | `Recharge` | flux_at_lower_boundary |
| `water.capillary_rise` | `CapillaryRise` | capillary_water |
| `water.groundwater_depth` | `Groundw` | groundwater_depth |
| `water.irrigation` | `Irrig` | daily_sum_irrigation_water |
| `water.snow_depth` | `SnowD` | snow_depth |
| `water.frost_depth`, `water.thaw_depth` | `FrostD`, `ThawD` | |
| `water.net_radiation` | `net_radiation` | net_radiation |

### soil (per layer, state and properties)

| New | Old | Path |
|---|---|---|
| `soil.moisture` | `Mois` | moisture |
| `soil.available_water` | `PASW` | derived.soil.plant_available_water |
| `soil.available_water_share` | `WaterContent` | derived.soil.relative_available_water |
| `soil.available_water_capacity` | `AWC` | derived.soil.available_water_capacity |
| `soil.field_capacity`, `soil.wilting_point`, `soil.saturation` | `Fc`, `Pwp`, `Sat` | |
| `soil.sand`, `soil.clay`, `soil.silt`, `soil.stones` | `Sand`, `Clay`, `Silt`, `Stone` | |
| `soil.ph` | `pH`, `SoilpH` | ph |
| `soil.temperature` | `STemp` | temperature |
| `soil.surface_temperature` | `SurfTemp` | surface_temperature |
| `soil.no3`, `soil.nh4`, `soil.no2`, `soil.urea` | `NO3`, `NH4`, `NO2`, `Carb` | |
| `soil.mineral_n` | `N` | derived.soil.nmin |
| `soil.organic_n` | `OrgN` | derived.soil.organic_n |
| `soil.soc` | `SOC` | derived.soil.organic_carbon |
| `soil.soc_stock` | `SOC-X-Y` | derived.soil.organic_carbon_stock |
| `soil.organic_carbon_volume` | `Co` | derived.soil.organic_carbon_per_volume |
| `soil.aom_fast`, `soil.aom_slow` | `AOMf`, `AOMs` | derived sums |
| `soil.aom_fast_first`, `soil.aom_slow_first`, `soil.aom_cn_fast_first` | `AOM_Fast`, `AOM_Slow`, `CN_Ratio_AOM_Fast` | the first AOM pool (rarely meaningful: drop from the new set?) |
| `soil.aom_pools` | `noOfAOMPools` | |
| `soil.smb_fast`, `soil.smb_slow`, `soil.som_fast`, `soil.som_slow` | `SMBf`, `SMBs`, `SOMf`, `SOMs` | |
| `soil.carbon_balance` | `CBal` | derived.soil.c_balance |

### nitrogen (fluxes)

| New | Old | Path |
|---|---|---|
| `nitrogen.fertiliser_mineral`, `..._sum` | `NFert`, `SumNFert` | |
| `nitrogen.fertiliser_organic`, `..._sum` | `NOrgFert`, `SumNOrgFert` | |
| `nitrogen.mineralisation` | `NetNmin` | derived.soil.net_n_mineralization |
| `nitrogen.mineralisation_layer` | `Nmin` | derived.soil.net_n_mineralization_rate |
| `nitrogen.nitrification_rate`, `nitrogen.ammonia_oxidation_rate`, `nitrogen.denitrification_rate` | `actnitrate`, `actammoxrate`, `actdenitrate` | per layer |
| `nitrogen.denitrification` | `Denit` | |
| `nitrogen.n2o`, `nitrogen.n2o_nitrification`, `nitrogen.n2o_denitrification` | `N2O`, `N2Onit`, `N2Odenit` | |
| `nitrogen.volatilisation` | `NH3` | derived.soil.nh3_volatilization |
| `nitrogen.leaching` | `NLeach` | leaching_at_boundary |
| `nitrogen.no3_convection`, `nitrogen.no3_dispersion` | `NO3conv`, `NO3disp` | |

### carbon (soil and ecosystem)

| New | Old | Path |
|---|---|---|
| `carbon.heterotrophic_respiration` | `Rh` | derived.soil.decomposer_respiration |
| `carbon.smb_co2` | `SMB-CO2-ER` | derived.soil.smb_co2_evolution_rate |
| `carbon.nee`, `carbon.nep` | `NEE`, `NEP` | |
| `carbon.humus_balance` | `humusBalanceCarryOver` | |

## What is missing

Values the model has and people ask for, with no output name today:

| Proposed | Path | Why |
|---|---|---|
| `water.groundwater_inflow` | soil_moisture.groundwater_inflow | new with the balance work; the capillary/groundwater side of the balance |
| `water.drainage` | soil_moisture.water_flux_below | what leaves the profile without groundwater |
| `water.interception_storage` | crop interception_storage | the interception store |
| `water.snow_water_equivalent` | snow component | the snow store in mm, not depth |
| `water.storage` | moisture x thickness, summed | the profile's water in mm (today: `Mois` with a calc) |
| `water.shared_transpiration` | soil_moisture.shared_transpiration | intercropping with shared water use |
| `nitrogen.deposition` | | atmospheric N input, part of the N balance |
| `nitrogen.urea_hydrolysis` | | now a component of its own |
| `nitrogen.nitrification`, `nitrogen.denitrification_n2` | | profile sums (only the per-layer rates exist) |
| `soil.mineral_n_mass` | nmin x thickness | kgN ha-1 instead of kgN m-3, so a profile sum is in the units people report |
| `crop.harvest_index` | yield / aboveground biomass | asked for regularly; a calc today |
| `crop.stage_name` | | the stage as text (emergence, flowering, ...) |

The mass-balance terms (docs/mass-balances.md) are the obvious check: every
term of the water and N balances should have an output, so a user can
redo the balance from a CSV.

## How it would look in the code

- A second file `src/monica/io/outputs-named.jsonc` in the same format
  (`path`, `calc`, `layers`, `unit`, `description`; no `round`).
- Lookup: a name with a `.` (or one of the single-word new names) is looked
  up in the new set, everything else in the old one. They cannot clash: no
  old name has a dot.
- `monica-run reference` lists both, the new set first, with the old name
  next to each new one. The old names get a line "MONICA 3 name; the same
  value as `water.transpiration`".
- A test checks every new name resolves, and that new and old give the same
  value (before rounding) on Hohenfinow2.
- Format 1 documents keep the old names. `monica-run convert` could rewrite
  them to the new ones, but only where the rounding is not lost: an old
  name becomes `{"name": "water.transpiration", "round": 1}`. Optional.

## Shortcuts, later

With the new names, a shortcut is a named list of columns:

```jsonc
"water-balance": ["date", "weather.precipitation", "water.irrigation",
                  "water.et_actual", "water.runoff", "water.recharge",
                  "water.capillary_rise", {"name": "soil.moisture", "layers": "all"}],
"crop-summary":  ["crop.name", "crop.yield", "crop.aboveground_biomass",
                  "crop.n_uptake_sum", "crop.water_stress", "crop.n_stress"]
```

Good first shortcuts: `weather`, `water-balance`, `nitrogen-balance`,
`crop-daily`, `crop-at-harvest`, `soil-profile`. Each balance shortcut gets
exactly the terms its mass-balance check uses.

## Questions

1. Dots in names (`crop.lai`) or flat with underscores (`crop_lai`)? Dots
   read well and cannot clash with old names, but look like paths. The two
   lookups are separate, so dots are safe; it is a taste question.
2. British or American spelling (`fertiliser`, `volatilisation` vs
   `fertilizer`, `volatilization`)? The paths use American (`vernalization`,
   `mineralization`). Following the paths would be the consistent choice.
3. `crop.water_stress` (1 = no stress) or `crop.water_factor`? The first is
   what people search for; the second says what the number means.
4. The old names with wrong units: fix the unit strings in outputs.jsonc?
   The values do not change, only the CSV header. It breaks nothing that
   reads values, but tests/compare.py compares the unit rows too, so the
   C++ reference would need the same fix or an exception.
5. Drop `AOM_Fast`/`AOM_Slow`/`CN_Ratio_AOM_Fast` (the first AOM pool only)
   from the new set?
