# MONICA format 2: reference

Written by `monica-run reference FILE` from the names and fields MONICA reads - don't edit it.
How documents are built: `docs/how-to-use.md`; the design: `docs/format2/README.md`.

Values:

- a number is in the unit shown; `[value, "unit"]` is converted into it if the unit fits, an error if it doesn't
- unit *(guess)*: the unit isn't documented in the code; only that unit is taken, not converted
- shares are fractions (0.8); `[80, "%"]` is percent
- a parameter set may also be `{"include": "file", "override": {...}}` (relative to `include_base_path`), in a server's requests `{"sha256": "..."}` (also a soil profile; `docs/how-to-use.md`, "Parameter sets by hash")
- old names are read with a warning; `monica-run convert` writes the new ones

## Document

| key | |
|---|---|
| `format` | `"monica/2"` - required |
| `include_base_path` | where parameter set includes are read from (default `${MONICA_PARAMETERS}/`) |
| `run` | `start`, `end` (dates) |
| `climate` | `files` (one or a list) with `csv` (its options and `columns`), or `data` / `text`; `capnp`: Cap'n Proto sturdy refs to TimeSeries services, merged with the files' data (the servers read them); `annual_average_temperature`, `annual_temperature_amplitude` [°C] |
| `site` | [Site](#site), with `soil_profile` and `groundwater_information` |
| `parameters` | the model's parameter sets: `simulation`, `crop_module`, `environment`, `soil_moisture`, `soil_organic`, `soil_temperature`, `soil_transport`; one left out is MONICA's defaults, the same as `general/crop.json`, `general/environment.json`, ... |
| `library` | `crops`, `mineral_fertilizers`, `organic_fertilizers` by id - what the worksteps name; `outputs`: output names (name -> definition as a column object, a file `{"include": "my-outputs.jsonc"}`, a built-in set or a list of them; always on: the readable names, `src/monica/io/outputs-named.jsonc`; `{"include": "monica:monica3"}`: MONICA 3's names, `outputs.jsonc`; `{"include": "monica:icasa"}`: the ICASA codes) |
| `rotation` | a list of [Cultivation Method](#cultivation-method)s |
| `rotations` | a list of `{start, end, rotation}` |
| `modules` | [Modules](#modules): which module computes what |
| `output` | `file`, `write_file`, `file_per_event`, `rows_as_objects`, `csv` (its options), `events` |
| `intercrops` | crops grown together with the one of `rotation`/`rotations` (intercropping, `docs/intercropping.md`): a list of `{rotation` or `rotations, output}`, each crop its own run and output (the servers reply with both, `{"1": ..., "2": ...}`); today one intercrop |
| `custom_id` | servers: any value, returned in the reply (`customId`); `{"nodata": true}` returns at once without running |
| `shared_id` | servers (ZeroMQ): a text sent ahead of the reply (a router's frame) |

Every section but `format` and `include_base_path` may be `{"include": "file.jsonc"}` (relative to the document).

## Site

In: `site`

| name | value | unit | old names |
|---|---|---|---|
| `drainage_coeff` | number | 1 *(guess)* | `DrainageCoeff` |
| `elevation` | number | m | `HeightNN`, `height_nn` |
| `groundwater_depth` | number | m | `GroundwaterDepth` |
| `impenetrable_layer_depth` | number | m | `ImpenetrableLayerDepth` |
| `kc_factor_before_emergence` | number | 1 | `Bare_soil_KC_factor`, `bare_soil_kc_factor` |
| `latitude` | number | ° | `Latitude` |
| `layer_thickness` | number | m | `LayerThickness` |
| `max_effective_rooting_depth` | number | m | `MaxEffectiveRootingDepth` |
| `n_deposition` | number | kgN ha-1 y-1 | `NDeposition` |
| `number_of_layers` | whole number | 1 | `NumberOfLayers` |
| `pwp_fc_sat_function` | text |  | `pwpFcSatFunction` |
| `slope` | number | m m-1 | `Slope` |
| `soil_cn_ratio` | number | 1 | `Soil_CN_Ratio` |
| `soil_profile` | list of [Soil Layer](#soil-layer) |  | `SoilProfileParameters` |
| `soil_specific_humus_balance_correction` | number | Heq ha-1 *(guess)* | `SoilSpecificHumusBalanceCorrection` |

## Soil Layer

In: [Site](#site) `soil_profile`

| name | value | unit | old names |
|---|---|---|---|
| `bulk_density` | number | kg m-3 | `SoilBulkDensity` |
| `clay` | number | kg kg-1 | `Clay` |
| `cn_ratio` | number | 1 | `CN` |
| `field_capacity` | number | m3 m-3 | `FieldCapacity` |
| `initial_moisture_of_fc` | number | 1 | `SoilMoisturePercentFC`, `moisture_percent_fc` |
| `ka5_texture_class` | text |  | `KA5TextureClass` |
| `lambda` | number | 1 *(guess)* | `Lambda` |
| `nh4` | number | kgN m-3 | `SoilAmmonium`, `ammonium` |
| `no3` | number | kgN m-3 | `SoilNitrate`, `nitrate` |
| `organic_carbon` | number | kg kg-1 | `SoilOrganicCarbon` |
| `organic_matter` | number | kg kg-1 | `SoilOrganicMatter` |
| `permanent_wilting_point` | number | m3 m-3 | `PermanentWiltingPoint` |
| `ph` | number | 1 | `pH` |
| `pore_volume` | number | m3 m-3 | `PoreVolume` |
| `raw_density` | number | kg m-3 | `SoilRawDensity` |
| `sand` | number | kg kg-1 | `Sand` |
| `stone_content` | number | m3 m-3 | `Sceleton` |
| `thickness` | number | m | `Thickness` |

## Simulation

In: `parameters.simulation`

| name | value | unit | old names |
|---|---|---|---|
| `automatic_irrigation_parameters` | [Auto Irrigation](#auto-irrigation) |  | `AutoIrrigationParams`, `auto_irrigation_params` |
| `evapotranspiration_method` | text: `"FAO-56-Dual"` (the dual Kc method) or `"Penman-Monteith"` (default) |  | `evapotranspiration-method` |
| `n_min_fertilizer` | [Mineral Fertilizer](#mineral-fertilizer) |  | `NMinFertiliserPartition`, `n_min_fertilizer_partition` |
| `n_min_fertilizing_doy` | whole number |  | `JulianDayAutomaticFertilising`, `julian_day_automatic_fertilizing` |
| `n_min_parameters` | [NMin Application](#nmin-application) |  | `NMinUserParams`, `n_min_user_params` |
| `serialized_state` | [Serialized State](#serialized-state) |  | `serializedMonicaState`, `serialized_monica_state` |
| `use_automatic_harvest_trigger` | true/false |  | `UseAutomaticHarvestTrigger` |
| `use_automatic_irrigation` | true/false |  | `UseAutomaticIrrigation` |
| `use_emergence_flooding_control` | true/false |  | `EmergenceFloodingControlOn`, `emergence_flooding_control_on` |
| `use_emergence_moisture_control` | true/false |  | `EmergenceMoistureControlOn`, `emergence_moisture_control_on` |
| `use_frost_kill` | true/false |  | `FrostKillOn`, `frost_kill_on` |
| `use_n_min_fertilizing` | true/false |  | `UseNMinMineralFertilisingMethod`, `use_n_min_mineral_fertilizing_method` |
| `use_nitrogen_response` | true/false |  | `NitrogenResponseOn`, `nitrogen_response_on` |
| `use_secondary_yields` | true/false |  | `UseSecondaryYields` |
| `use_water_deficit_response` | true/false |  | `WaterDeficitResponseOn`, `water_deficit_response_on` |

## Auto Irrigation

In: [Simulation](#simulation) `automatic_irrigation_parameters`; [Automatic Irrigation](#automatic-irrigation) `parameters`

| name | value | unit | old names |
|---|---|---|---|
| `amount` | number | mm |  |
| `critical_moisture_depth` | number | m | `calc_nFC_until_depth_m` |
| `end_date` | date |  | `endDate`, `stopDate` |
| `fill_to_nfc` | number | 0-1 | `set_to_%nFC`, `percent_nfc` |
| `irrigation_parameters` | [Irrigation](#irrigation) |  | `irrigationParameters` |
| `min_days_between_irrigation_events` | whole number | d | `minDaysBetweenIrrigationEvents` |
| `start_date` | date |  | `startDate` |
| `trigger_below_nfc` | number | 0-1 | `threshold`, `trigger_if_nFC_below_%` |

## Irrigation

In: [Auto Irrigation](#auto-irrigation) `irrigation_parameters`; [Irrigation Workstep](#irrigation-workstep) `parameters`

| name | value | unit | old names |
|---|---|---|---|
| `fw` | number | 0-1 |  |
| `is_drip_irrigation` | true/false |  | `isDripIrrigation` |
| `nitrate_concentration` | number | mg L-1 | `nitrateConcentration` |
| `sulfate_concentration` | number | mg L-1 | `sulfateConcentration` |

## NMin Application

In: [Simulation](#simulation) `n_min_parameters`

| name | value | unit | old names |
|---|---|---|---|
| `delay` | whole number | d | `delayInDays`, `delay_in_days` |
| `max` | number | kgN ha-1 |  |
| `min` | number | kgN ha-1 |  |

## Mineral Fertilizer

In: `library.mineral_fertilizers.ID`; [Simulation](#simulation) `n_min_fertilizer`; [Mineral Fertilization](#mineral-fertilization) `fertilizer`; [N Demand Fertilization](#n-demand-fertilization) `fertilizer`

| name | value | unit | old names |
|---|---|---|---|
| `id` | text |  |  |
| `name` | text |  |  |
| `nh4` | number | 0-1 | `NH4` |
| `no3` | number | 0-1 | `NO3` |
| `urea` | number | 0-1 | `Carbamid`, `carbamid` |

## Organic Fertilizer

In: `library.organic_fertilizers.ID`; [Organic Fertilization](#organic-fertilization) `fertilizer`

| name | value | unit | old names |
|---|---|---|---|
| `aom_dry_matter_content` | number | kgDM kgFM-1 | `AOM_DryMatterContent` |
| `aom_fast_decomposition_coeff_standard` | number | d-1 | `AOM_FastDecCoeffStandard`, `aom_fast_dec_coeff_standard` |
| `aom_nh4_content` | number | kgN kgDM-1 | `AOM_NH4Content` |
| `aom_no3_content` | number | kgN kgDM-1 | `AOM_NO3Content` |
| `aom_slow_decomposition_coeff_standard` | number | d-1 | `AOM_SlowDecCoeffStandard`, `aom_slow_dec_coeff_standard` |
| `aom_urea_content` | number | kgN kgDM-1 | `AOM_CarbamidContent`, `aom_carbamid_content` |
| `cn_ratio_aom_fast` | number | 1 | `CN_Ratio_AOM_Fast` |
| `cn_ratio_aom_slow` | number | 1 | `CN_Ratio_AOM_Slow` |
| `id` | text |  |  |
| `n_concentration` | number | kgN kgDM-1 | `NConcentration` |
| `name` | text |  |  |
| `organic_carbon_content` | number | kgC kgDM-1 | `CorgContent`, `corg_content` |
| `part_aom_slow_to_smb_fast` | number | kg kg-1 | `PartAOM_Slow_to_SMB_Fast` |
| `part_aom_slow_to_smb_slow` | number | kg kg-1 | `PartAOM_Slow_to_SMB_Slow` |
| `part_aom_to_aom_fast` | number | kg kg-1 | `PartAOM_to_AOM_Fast` |
| `part_aom_to_aom_slow` | number | kg kg-1 | `PartAOM_to_AOM_Slow` |

## Crop Residue

In: `library.crops.ID.residue`, a sowing's `crop`

| name | value | unit | old names |
|---|---|---|---|
| `aom_dry_matter_content` | number | kgDM kgFM-1 | `AOM_DryMatterContent` |
| `aom_fast_decomposition_coeff_standard` | number | d-1 | `AOM_FastDecCoeffStandard`, `aom_fast_dec_coeff_standard` |
| `aom_nh4_content` | number | kgN kgDM-1 | `AOM_NH4Content` |
| `aom_no3_content` | number | kgN kgDM-1 | `AOM_NO3Content` |
| `aom_slow_decomposition_coeff_standard` | number | d-1 | `AOM_SlowDecCoeffStandard`, `aom_slow_dec_coeff_standard` |
| `aom_urea_content` | number | kgN kgDM-1 | `AOM_CarbamidContent`, `aom_carbamid_content` |
| `cn_ratio_aom_fast` | number | 1 | `CN_Ratio_AOM_Fast` |
| `cn_ratio_aom_slow` | number | 1 | `CN_Ratio_AOM_Slow` |
| `n_concentration` | number | kgN kgDM-1 | `NConcentration` |
| `organic_carbon_content` | number | kgC kgDM-1 | `CorgContent`, `corg_content` |
| `part_aom_slow_to_smb_fast` | number | kg kg-1 | `PartAOM_Slow_to_SMB_Fast` |
| `part_aom_slow_to_smb_slow` | number | kg kg-1 | `PartAOM_Slow_to_SMB_Slow` |
| `part_aom_to_aom_fast` | number | kg kg-1 | `PartAOM_to_AOM_Fast` |
| `part_aom_to_aom_slow` | number | kg kg-1 | `PartAOM_to_AOM_Slow` |
| `residue_type` | text |  | `residueType` |
| `species` | text |  |  |

## Species

In: `library.crops.ID.species`, a sowing's `crop`

| name | value | unit | old names |
|---|---|---|---|
| `aboveground_organ` | list of true/false |  | `AbovegroundOrgan` |
| `aekc` | number | J mol-1 | `AEKC` |
| `aeko` | number | J mol-1 | `AEKO` |
| `aevc` | number | J mol-1 | `AEVC` |
| `assimilate_reallocation` | number | 0-1 *(guess)* | `AssimilateReallocation` |
| `base_temperature` | list of numbers | °C | `BaseTemperature` |
| `carboxylation_pathway` | whole number |  | `CarboxylationPathway` |
| `critical_oxygen_content` | list of numbers | m3 m-3 *(guess)* | `CriticalOxygenContent` |
| `cutting_delay` | whole number | d | `CuttingDelayDays`, `cutting_delay_days` |
| `default_radiation_use_efficiency` | number | kgCO2 ha-1 h-1 J-1 m2 s *(guess)* | `DefaultRadiationUseEfficiency` |
| `development_acceleration_by_nitrogen_stress` | whole number |  | `DevelopmentAccelerationByNitrogenStress` |
| `dormancy_end_doy` | whole number |  | `DormancyEndDoy` |
| `dormancy_start_doy` | whole number |  | `DormancyStartDoy` |
| `drought_impact_on_fertility_factor` | number | 1 *(guess)* | `DroughtImpactOnFertilityFactor` |
| `ef_iso` | number | ug gDW-1 h-1 | `EF_ISO` |
| `ef_mono` | number | ug gDW-1 h-1 | `EF_MONO` |
| `ef_monos` | number | ug gDW-1 h-1 | `EF_MONOS` |
| `field_condition_modifier` | number | 1 | `FieldConditionModifier` |
| `initial_kc_factor` | number | 1 | `InitialKcFactor` |
| `initial_organ_biomass` | list of numbers | kgDM ha-1 | `InitialOrganBiomass` |
| `initial_rooting_depth` | number | m | `InitialRootingDepth` |
| `kc25` | number | umol mol-1 | `KC25` |
| `ko25` | number | mmol mol-1 | `KO25` |
| `limiting_temperature_heat_stress` | number | °C | `LimitingTemperatureHeatStress` |
| `luxury_n_coeff` | number | 1 *(guess)* | `LuxuryNCoeff` |
| `max_crop_diameter` | number | m | `MaxCropDiameter` |
| `max_n_uptake_parameter` | number | kgN m-1 d-1 *(guess)* | `MaxNUptakeParam`, `max_n_uptake_param` |
| `maximum_temperature_for_assimilation` | number | °C | `MaximumTemperatureForAssimilation` |
| `minimum_n_concentration` | number | kgN kgDM-1 *(guess)* | `MinimumNConcentration` |
| `minimum_temperature_for_assimilation` | number | °C | `MinimumTemperatureForAssimilation` |
| `minimum_temperature_root_growth` | number | °C | `MinimumTemperatureRootGrowth` |
| `n_concentration_aboveground_biomass` | number | kgN kgDM-1 | `NConcentrationAbovegroundBiomass` |
| `n_concentration_b0` | number | 1 *(guess)* | `NConcentrationB0` |
| `n_concentration_pn` | number | 1 *(guess)* | `NConcentrationPN` |
| `n_concentration_root` | number | kgN kgDM-1 | `NConcentrationRoot` |
| `name` | text |  | `SpeciesName`, `species_name` |
| `optimum_temperature_for_assimilation` | number | °C | `OptimumTemperatureForAssimilation` |
| `organ_growth_respiration` | list of numbers | kgCH2O kgDM-1 *(guess)* | `OrganGrowthRespiration` |
| `organ_maintenance_respiration` | list of numbers | kgCH2O kgDM-1 d-1 *(guess)* | `OrganMaintenanceRespiration` |
| `part_biological_n_fixation` | number | 0-1 | `PartBiologicalNFixation` |
| `plant_density` | whole number | plants m-2 | `PlantDensity` |
| `root_distribution_parameter` | number | 1 *(guess)* | `RootDistributionParam`, `root_distribution_param` |
| `root_form_factor` | number | m-1 | `RootFormFactor` |
| `root_growth_lag` | number | °C d *(guess)* | `RootGrowthLag` |
| `root_penetration_rate` | number | m °C-1 d-1 *(guess)* | `RootPenetrationRate` |
| `sampling_depth` | number | m | `SamplingDepth` |
| `specific_root_length` | number | m g-1 *(guess)* | `SpecificRootLength` |
| `stage_after_cut` | whole number |  | `StageAfterCut` |
| `stage_at_max_diameter` | number |  | `StageAtMaxDiameter` |
| `stage_at_max_height` | number |  | `StageAtMaxHeight` |
| `stage_max_root_n_concentration` | list of numbers | kgN kgDM-1 *(guess)* | `StageMaxRootNConcentration` |
| `stage_mobilization_from_storage_coeff` | list of numbers | 0-1 *(guess)* | `StageMobilFromStorageCoeff`, `stage_mobil_from_storage_coeff` |
| `storage_organ` | list of true/false |  | `StorageOrgan` |
| `target_n30` | number | kgN ha-1 | `TargetN30` |
| `target_n_sampling_depth` | number | kgN ha-1 | `TargetNSamplingDepth` |
| `transition_stage_leaf_exp` | whole number |  | `TransitionStageLeafExp` |
| `vcmax25` | number | umol m-2 s-1 | `VCMAX25` |

## Cultivar

In: `library.crops.ID.cultivar`, a sowing's `crop`

| name | value | unit | old names |
|---|---|---|---|
| `assimilate_partitioning_coeff` | list of numbers | 0-1 | `AssimilatePartitioningCoeff` |
| `base_daylength` | list of numbers | h | `BaseDaylength` |
| `begin_sensitive_phase_heat_stress` | number | °C d | `BeginSensitivePhaseHeatStress` |
| `critical_temperature_heat_stress` | number | °C | `CriticalTemperatureHeatStress` |
| `crop_height_p1` | number | 1 *(guess)* | `CropHeightP1` |
| `crop_height_p2` | number | 1 *(guess)* | `CropHeightP2` |
| `crop_specific_max_rooting_depth` | number | m | `CropSpecificMaxRootingDepth` |
| `cutting_components` | list of [Yield Component](#yield-component) |  | `OrganIdsForCutting`, `organ_ids_for_cutting` |
| `daylength_requirement` | list of numbers | h | `DaylengthRequirement` |
| `description` | text |  | `Description` |
| `drought_stress_threshold` | list of numbers | 0-1 | `DroughtStressThreshold` |
| `early_ref_leaf_exp` | number | °C *(guess)* | `EarlyRefLeafExp` |
| `end_sensitive_phase_heat_stress` | number | °C d | `EndSensitivePhaseHeatStress` |
| `frost_dehardening` | number | 1 *(guess)* | `FrostDehardening` |
| `frost_hardening` | number | 1 *(guess)* | `FrostHardening` |
| `heat_sum_irrigation_end` | number | °C d | `HeatSumIrrigationEnd` |
| `heat_sum_irrigation_start` | number | °C d | `HeatSumIrrigationStart` |
| `is_perennial_crop` | true/false |  | `Perennial`, `perennial` |
| `is_winter_crop` | true/false |  | `WinterCrop`, `winter_crop` |
| `latest_harvest_doy` | whole number |  | `LatestHarvestDoy` |
| `light_extinction_coefficient` | number | 1 | `LightExtinctionCoefficient` |
| `low_temperature_exposure` | number | 1 *(guess)* | `LowTemperatureExposure` |
| `lt50` | number | °C | `LT50cultivar`, `lt50_cultivar` |
| `max_assimilation_rate` | number | kgCO2 ha-1 h-1 | `MaxAssimilationRate` |
| `max_crop_height` | number | m | `MaxCropHeight` |
| `max_development_temperature_wang_engel` | number | °C | `MaxTempDev_WE`, `max_temp_dev_we` |
| `min_development_temperature_wang_engel` | number | °C | `MinTempDev_WE`, `min_temp_dev_we` |
| `name` | text |  | `CultivarName`, `cultivar_name` |
| `opt_development_temperature_wang_engel` | number | °C | `OptTempDev_WE`, `opt_temp_dev_we` |
| `optimum_temperature` | list of numbers | °C | `OptimumTemperature` |
| `organ_senescence_rate` | list of numbers | d-1 *(guess)* | `OrganSenescenceRate` |
| `primary_yield_components` | list of [Yield Component](#yield-component) |  | `OrganIdsForPrimaryYield`, `organ_ids_for_primary_yield` |
| `ref_leaf_exp` | number | °C *(guess)* | `RefLeafExp` |
| `residue_n_ratio` | number | 1 *(guess)* | `ResidueNRatio` |
| `respiratory_stress` | number | 1 *(guess)* | `RespiratoryStress` |
| `secondary_yield_components` | list of [Yield Component](#yield-component) |  | `OrganIdsForSecondaryYield`, `organ_ids_for_secondary_yield` |
| `specific_leaf_area` | list of numbers | ha kg-1 | `SpecificLeafArea` |
| `stage_kc_factor` | list of numbers | 1 | `StageKcFactor` |
| `stage_temperature_sum` | list of numbers | °C d | `StageTemperatureSum` |
| `vernalization_requirement` | list of numbers | d | `VernalisationRequirement`, `vernalisation_requirement` |

## Yield Component

In: [Cultivar](#cultivar) `primary_yield_components`; [Cultivar](#cultivar) `secondary_yield_components`; [Cultivar](#cultivar) `cutting_components`

| name | value | unit | old names |
|---|---|---|---|
| `dry_matter_content` | number | kgDM kgFM-1 | `yieldDryMatter`, `yield_dry_matter` |
| `organ_id` | whole number |  | `organId` |
| `share` | number | 0-1 | `yieldPercentage`, `yield_percentage` |

## Crop Module

In: `parameters.crop_module`

| name | value | unit | old names |
|---|---|---|---|
| `canopy_reflection_coefficient` | number | 0-1 | `CanopyReflectionCoefficient` |
| `growth_respiration_parameter1` | number | 1 *(guess)* | `GrowthRespirationParameter1` |
| `growth_respiration_parameter2` | number | °C *(guess)* | `GrowthRespirationParameter2` |
| `growth_respiration_reduction` | number | 0-1 *(guess)* | `GrowthRespirationRedux`, `growth_respiration_redux` |
| `intercropping` | [Intercropping](#intercropping) |  |  |
| `latent_heat_of_vaporization` | number | MJ kg-1 | `LatentHeatOfVaporization` |
| `maintenance_respiration_parameter1` | number | 1 *(guess)* | `MaintenanceRespirationParameter1` |
| `maintenance_respiration_parameter2` | number | 1 *(guess)* | `MaintenanceRespirationParameter2` |
| `max_crop_n_demand` | number | kgN ha-1 d-1 *(guess)* | `MaxCropNDemand` |
| `minimum_available_n` | number | kg m-2 | `MinimumAvailableN` |
| `minimum_n_concentration_root` | number | kgN kgDM-1 | `MinimumNConcentrationRoot` |
| `reference_albedo` | number | 0-1 | `ReferenceAlbedo` |
| `reference_leaf_area_index` | number | m2 m-2 | `ReferenceLeafAreaIndex` |
| `reference_max_assimilation_rate` | number | kgCO2 ha-1 h-1 | `ReferenceMaxAssimilationRate` |
| `saturation_beta` | number | kPa | `SaturationBeta` |
| `stomata_conductance_alpha` | number | 1 *(guess)* | `StomataConductanceAlpha` |
| `time_under_anoxia_threshold` | list of numbers | d | `TimeUnderAnoxiaThreshold` |
| `tortuosity` | number | 1 *(guess)* | `Tortuosity` |
| `use_daily_root_biomass_to_soil` | true/false |  | `__disable_daily_root_biomass_to_soil__` (inverted), `disable_daily_root_biomass_to_soil` (inverted) |
| `use_hourly_fvcb_photosynthesis` | true/false |  | `__enable_hourly_FvCB_photosynthesis__`, `enable_hourly_fvcb_photosynthesis` |
| `use_pasw_root_penetration` | true/false |  | `__enable_PASW_root_penetration__`, `enable_pasw_root_penetration` |
| `use_root_depth_adjusted_to_soil` | true/false |  | `AdjustRootDepthForSoilProps`, `adjust_root_depth_for_soil_props`, `adjust_root_depth_for_soil_properties` |
| `use_temperature_response_of_leaf_expansion` | true/false |  | `__enable_T_response_leaf_expansion__`, `enable_t_response_leaf_expansion` |
| `use_vernalization_factor_fix` | true/false |  | `__enable_vernalisation_factor_fix__`, `enable_vernalisation_factor_fix`, `enable_vernalization_factor_fix` |
| `use_wang_engel_temperature_response_in_phenology` | true/false |  | `__enable_Phenology_WangEngelTemperatureResponse__`, `enable_phenology_wang_engel_temperature_response` |
| `use_wang_engel_temperature_response_in_photosynthesis` | true/false |  | `__enable_Photosynthesis_WangEngelTemperatureResponse__`, `enable_photosynthesis_wang_engel_temperature_response` |

## Environment

In: `parameters.environment`

| name | value | unit | old names |
|---|---|---|---|
| `albedo` | number | 0-1 | `Albedo` |
| `atmospheric_co2` | number | ppm | `AtmosphericCO2` |
| `atmospheric_co2_by_year` | `{"year": ppm, ...}` | ppm | `AtmosphericCO2s`, `atmospheric_co2s` |
| `atmospheric_o3` | number | ppb | `AtmosphericO3` |
| `atmospheric_o3_by_year` | `{"year": ppb, ...}` | ppb | `AtmosphericO3s`, `atmospheric_o3s` |
| `leaching_depth` | number | m | `LeachingDepth` |
| `max_groundwater_depth` | number | m | `MaxGroundwaterDepth` |
| `min_groundwater_depth` | number | m | `MinGroundwaterDepth` |
| `min_groundwater_depth_month` | whole number |  | `MinGroundwaterDepthMonth` |
| `rcp` | the RCP: `85`, `8.5`, `"rcp85"` (19, 26, 34, 45, 60, 70, 85) |  |  |
| `time_step` | number | d | `timeStep` |
| `wind_speed_height` | number | m | `WindSpeedHeight` |

## Soil Moisture

In: `parameters.soil_moisture`

| name | value | unit | old names |
|---|---|---|---|
| `correction_rain` | number | 1 | `CorrectionRain` |
| `correction_snow` | number | 1 | `CorrectionSnow` |
| `evaporation_zeta` | number | 1 *(guess)* | `EvaporationZeta` |
| `groundwater_discharge` | number | mm d-1 | `GroundwaterDischarge` |
| `hydraulic_conductivity_reduction` | number | 0-1 | `HydraulicConductivityRedux`, `hydraulic_conductivity_redux` |
| `infiltration_depth` | number | m | `InfiltrationDepth` |
| `kc_factor_without_crop` | number | 1 | `KcFactor`, `kc_factor` |
| `max_percolation_rate` | number | mm d-1 | `MaxPercolationRate` |
| `max_potential_evapotranspiration` | number | mm d-1 | `MaxPotentialEvapotranspiration` |
| `maximum_evaporation_impact_depth` | number | dm | `MaximumEvaporationImpactDepth` |
| `moisture_init_value` | number | 0-1 *(guess)* | `MoistureInitValue` |
| `new_snow_density_min` | number | kg L-1 *(guess)* | `NewSnowDensityMin` |
| `refreeze_parameter1` | number | 1 *(guess)* | `RefreezeParameter1` |
| `refreeze_parameter2` | number | 1 *(guess)* | `RefreezeParameter2` |
| `refreeze_temperature` | number | °C | `RefreezeTemperature` |
| `saturated_hydraulic_conductivity` | number | mm d-1 *(guess)* | `SaturatedHydraulicConductivity` |
| `snow_accumulation_threshold_temperature` | number | °C | `SnowAccumulationTresholdTemperature` |
| `snow_max_additional_density` | number | kg L-1 *(guess)* | `SnowMaxAdditionalDensity` |
| `snow_melt_temperature` | number | °C | `SnowMeltTemperature` |
| `snow_packing` | number | 1 *(guess)* | `SnowPacking` |
| `snow_retention_capacity_max` | number | 0-1 *(guess)* | `SnowRetentionCapacityMax` |
| `snow_retention_capacity_min` | number | 0-1 *(guess)* | `SnowRetentionCapacityMin` |
| `surface_roughness` | number | m *(guess)* | `SurfaceRoughness` |
| `temperature_limit_for_liquid_water` | number | °C | `TemperatureLimitForLiquidWater` |
| `use_dual_kc_without_crop` | true/false |  | `dual_kc_without_crop` |
| `use_hermes_reducer_with_dual_kc` | true/false |  | `hermes_reducer_with_dual_kc` |
| `use_infiltration_by_depth` | true/false |  | `InfiltrationByDepth`, `infiltration_by_depth` |
| `use_pond_evaporation_by_coverage` | true/false |  | `PondEvaporationByCoverage`, `pond_evaporation_by_coverage` |
| `use_texture_kr` | true/false |  | `texture_kr` |
| `use_water_as_rates` | true/false |  |  |
| `xsa_critical_soil_moisture` | number | 1 *(guess)* | `XSACriticalSoilMoisture` |

## Soil Temperature

In: `parameters.soil_temperature`

| name | value | unit | old names |
|---|---|---|---|
| `air_density` | number | kg m-3 | `DensityAir`, `density_air` |
| `base_temperature` | number | °C | `BaseTemperature` |
| `humus_density` | number | kg m-3 | `DensityHumus`, `density_humus` |
| `initial_surface_temperature` | number | °C | `InitialSurfaceTemperature` |
| `n_tau` | number | 1 *(guess)* | `NTau` |
| `quartz_density` | number | kg m-3 | `QuartzRawDensity`, `quartz_raw_density` |
| `soil_albedo` | number | 0-1 | `SoilAlbedo` |
| `soil_moisture` | number | m3 m-3 | `SoilMoisture` |
| `specific_heat_capacity_air` | number | J kg-1 K-1 | `SpecificHeatCapacityAir` |
| `specific_heat_capacity_humus` | number | J kg-1 K-1 | `SpecificHeatCapacityHumus` |
| `specific_heat_capacity_quartz` | number | J kg-1 K-1 | `SpecificHeatCapacityQuartz` |
| `specific_heat_capacity_water` | number | J kg-1 K-1 | `SpecificHeatCapacityWater` |
| `water_density` | number | kg m-3 | `DensityWater`, `density_water` |

## Soil Transport

In: `parameters.soil_transport`

| name | value | unit | old names |
|---|---|---|---|
| `ad` | number | 1 *(guess)* | `AD` |
| `diffusion_coefficient_standard` | number | m2 d-1 *(guess)* | `DiffusionCoefficientStandard` |
| `dispersion_length` | number | m *(guess)* | `DispersionLength` |

## Soil Organic

In: `parameters.soil_organic`

| name | value | unit | old names |
|---|---|---|---|
| `activation_energy` | number | J mol-1 | `ActivationEnergy` |
| `ammonia_oxidation_rate_coeff_standard` | number | d-1 | `AmmoniaOxidationRateCoeffStandard` |
| `aom_fast_max_c_to_n` | number | 1 | `AOM_FastMaxC_to_N` |
| `aom_fast_utilization_efficiency` | number | 0-1 | `AOM_FastUtilizationEfficiency` |
| `aom_slow_utilization_efficiency` | number | 0-1 | `AOM_SlowUtilizationEfficiency` |
| `atmospheric_resistance` | number | s m-1 | `AtmosphericResistance` |
| `cn_ratio_smb` | number | 1 | `CN_Ratio_SMB` |
| `denit1` | number | 1 *(guess)* | `Denit1` |
| `denit2` | number | 1 *(guess)* | `Denit2` |
| `denit3` | number | 1 *(guess)* | `Denit3` |
| `hydrolysis_km` | number | mol L-1 *(guess)* | `HydrolysisKM` |
| `hydrolysis_p1` | number | 1 *(guess)* | `HydrolysisP1` |
| `hydrolysis_p2` | number | 1 *(guess)* | `HydrolysisP2` |
| `immobilization_rate_coeff_nh4` | number | d-1 | `ImmobilisationRateCoeffNH4`, `immobilisation_rate_coeff_nh4` |
| `immobilization_rate_coeff_no3` | number | d-1 | `ImmobilisationRateCoeffNO3`, `immobilisation_rate_coeff_no3` |
| `inhibitor_nh3` | number | kgN m-3 | `Inhibitor_NH3` |
| `limit_clay_effect` | number | kg kg-1 | `LimitClayEffect` |
| `max_mineralization_depth` | number | m | `MaxMineralisationDepth`, `max_mineralisation_depth` |
| `moisture_decomposition_optimal` | number | 0-1 | `MoistureDecOptimal`, `moisture_dec_optimal` |
| `n2o_production_rate` | number | d-1 | `N2OProductionRate` |
| `nitrite_oxidation_rate_coeff_standard` | number | d-1 | `NitriteOxidationRateCoeffStandard` |
| `part_smb_fast_to_som_fast` | number | kg kg-1 | `PartSMB_Fast_to_SOM_Fast` |
| `part_smb_slow_to_som_fast` | number | kg kg-1 | `PartSMB_Slow_to_SOM_Fast` |
| `part_som_fast_to_som_slow` | number | kg kg-1 | `PartSOM_Fast_to_SOM_Slow` |
| `part_som_to_smb_fast` | number | kg kg-1 | `PartSOM_to_SMB_Fast` |
| `part_som_to_smb_slow` | number | kg kg-1 | `PartSOM_to_SMB_Slow` |
| `q10_factor` | number | 1 | `QTenFactor`, `q_ten_factor` |
| `smb_fast_death_rate_standard` | number | d-1 | `SMB_FastDeathRateStandard` |
| `smb_fast_maint_rate_standard` | number | d-1 | `SMB_FastMaintRateStandard` |
| `smb_slow_death_rate_standard` | number | d-1 | `SMB_SlowDeathRateStandard` |
| `smb_slow_maint_rate_standard` | number | d-1 | `SMB_SlowMaintRateStandard` |
| `smb_utilization_efficiency` | number | 0-1 | `SMB_UtilizationEfficiency` |
| `som_fast_decomposition_coeff_standard` | number | d-1 | `SOM_FastDecCoeffStandard`, `som_fast_dec_coeff_standard` |
| `som_fast_utilization_efficiency` | number | 0-1 | `SOM_FastUtilizationEfficiency` |
| `som_slow_decomposition_coeff_standard` | number | d-1 | `SOM_SlowDecCoeffStandard`, `som_slow_dec_coeff_standard` |
| `som_slow_utilization_efficiency` | number | 0-1 | `SOM_SlowUtilizationEfficiency` |
| `specific_anaerobic_denitrification` | number | gN gC-1 | `SpecAnaerobDenitrification`, `spec_anaerob_denitrification` |
| `stics` | [Stics](#stics) |  |  |
| `temperature_decomposition_optimal` | number | °C | `TempDecOptimal`, `temp_dec_optimal` |
| `transport_rate_coeff` | number | d-1 | `TransportRateCoeff` |
| `use_kaiteew_clay_on_decomposition` | true/false |  | `__enable_kaiteew_ClayOnDecompostion__`, `enable_kaiteew_clay_on_decompostion`, `enable_kaiteew_clay_on_decomposition` |
| `use_kaiteew_moisture_on_decomposition` | true/false |  | `__enable_kaiteew_MoistOnDecompostion__`, `enable_kaiteew_moist_on_decompostion`, `enable_kaiteew_moisture_on_decomposition` |
| `use_kaiteew_temperature_on_decomposition` | true/false |  | `__enable_kaiteew_TempOnDecompostion__`, `enable_kaiteew_temp_on_decompostion`, `enable_kaiteew_temperature_on_decomposition` |
| `use_mineral_n_as_rates` | true/false |  | `MineralNAsRates`, `mineral_n_as_rates` |

## Stics

In: [Soil Organic](#soil-organic) `stics`

| name | value | unit | old names |
|---|---|---|---|
| `code_hourly_wfps_denit` | whole number |  |  |
| `code_hourly_wfps_nit` | whole number |  |  |
| `code_pdenit` | whole number |  |  |
| `code_ratiodenit` | whole number |  |  |
| `code_rationit` | whole number |  |  |
| `code_tnit` | whole number |  |  |
| `code_vnit` | whole number |  |  |
| `fnx` | number | d-1 |  |
| `hminn` | number | 0-1 *(guess)* |  |
| `hoptn` | number | 0-1 *(guess)* |  |
| `k_desat` | number | d-1 |  |
| `kamm` | number | mgN L-1 | `Kamm` |
| `kd` | number | mgN L-1 | `Kd` |
| `max_pdenit` | number | mgN kg-1 d-1 |  |
| `min_pdenit` | number | mgN kg-1 d-1 |  |
| `nh4_min` | number | mgN kg-1 |  |
| `organic_carbon_max_pdenit` | number | kgC kg-1 | `cmax_pdenit` |
| `organic_carbon_min_pdenit` | number | kgC kg-1 | `cmin_pdenit` |
| `phmaxden` | number | 1 | `pHmaxden`, `ph_max_den` |
| `phmaxnit` | number | 1 | `pHmaxnit`, `ph_max_nit` |
| `phminden` | number | 1 | `pHminden`, `ph_min_den` |
| `phminnit` | number | 1 | `pHminnit`, `ph_min_nit` |
| `profdenit` | number | cm |  |
| `ratiodenit` | number | 0-1 |  |
| `rationit` | number | 0-1 |  |
| `scale_tdenitopt` | number | °C |  |
| `scale_tnitopt` | number | °C |  |
| `tdenitopt_gauss` | number | °C |  |
| `tnitmax` | number | °C |  |
| `tnitmin` | number | °C |  |
| `tnitop2` | number | °C |  |
| `tnitopt` | number | °C |  |
| `tnitopt_gauss` | number | °C |  |
| `use_denit` | true/false |  |  |
| `use_n2o` | true/false |  |  |
| `use_nit` | true/false |  |  |
| `vnitmax` | number | mgN kg-1 d-1 |  |
| `vpotdenit` | number | kgN ha-1 d-1 |  |
| `wfpsc` | number | 0-1 |  |

## Module Config

In: [Modules](#modules) `soil_temperature`; [Modules](#modules) `evapotranspiration`

| name | value | unit | old names |
|---|---|---|---|
| `module` | text |  | `impl` |

## Cultivation Method

In: `rotation`, `rotations[].rotation`

| name | value | unit | old names |
|---|---|---|---|
| `can_be_skipped` | true/false |  | `can-be-skipped` |
| `custom_id` | whole number |  | `customId` |
| `is_cover_crop` | true/false |  | `is-cover-crop` |
| `name` | text |  |  |
| `repeat` | true/false |  |  |

## Workstep

In: every workstep (a [Cultivation Method](#cultivation-method)'s `worksteps`)

| name | value | unit | old names |
|---|---|---|---|
| `after` | text |  |  |
| `at` | text: an event (`after` it, `days` 1) |  |  |
| `date` | date |  |  |
| `days` | whole number | d |  |
| `run_at_start_of_day` | true/false |  | `runAtStartOfDay` |

## Sowing

In: a workstep `"type": "Sowing"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `initial_kcb` | number | 1 | `initialKcb` |
| `plant_density` | whole number | plants m-2 | `PlantDensity` |

## Transplant

In: a workstep `"type": "Transplant"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `initial_kcb` | number | 1 | `initialKcb` |
| `initial_lai` | number | m2 m-2 | `initialLAI` |
| `initial_leaf_biomass` | number | kgDM ha-1 *(guess)* | `initialLeafBiomass` |
| `initial_root_biomass` | number | kgDM ha-1 *(guess)* | `initialRootBiomass` |
| `initial_shoot_biomass` | number | kgDM ha-1 *(guess)* | `initialShootBiomass` |
| `initial_stage` | whole number |  | `initialStage` |
| `initial_temperature_sum` | number | °C d | `initialTemperatureSum` |
| `plant_density` | whole number | plants m-2 | `PlantDensity` |
| `post_transplant_delay` | whole number | d | `postTransplantDelay` |

## Automatic Sowing

In: a workstep `"type": "AutomaticSowing"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `avg_soil_temperature` | [Avg Soil Temp](#avg-soil-temp) |  | `avg-soil-temp`, `avg_soil_temp` |
| `base_temperature` | number | °C | `base-temp`, `base_temp` |
| `days_in_temperature_window` | whole number | d | `days-in-temp-window`, `days_in_temp_window` |
| `earliest_date` | date |  | `earliest-date` |
| `initial_kcb` | number | 1 | `initialKcb` |
| `latest_date` | date |  | `latest-date` |
| `max_asw` | number | 0-1 | `max-%-asw`, `max_percent_asw` |
| `max_precip_3_days` | number | mm | `max-3d-precip`, `max_3day_precip_sum` |
| `max_precip_current_day` | number | mm | `max-curr-day-precip`, `max_current_day_precip_sum` |
| `min_asw` | number | 0-1 | `min-%-asw`, `min_percent_asw` |
| `min_temperature` | number | °C | `min-temp`, `min_temp_threshold` |
| `plant_density` | whole number | plants m-2 | `PlantDensity` |
| `temperature_sum_above_base` | number | °C d | `temp-sum-above-base-temp`, `temp_sum_above_base_temp` |

## Harvest

In: a workstep `"type": "Harvest"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `crop_impact_on_humus_balance` | number | Heq ha-1 *(guess)* | `crop-impact-on-humus-balance` |
| `crop_usage` | text: `"green-manure"` or `"biomass-production"` (default) |  | `crop-usage` |
| `export` | true/false |  | `exported` |
| `fruit` | [Harvest Organ](#harvest-organ) |  | `Fruit` |
| `layer` | whole number | layer# *(guess)* | `incorporateIntoLayerNo`, `incorporate_into_layer_no` |
| `leaf` | [Harvest Organ](#harvest-organ) |  | `Leaf` |
| `max_residue_recover_fraction` | number | 0-1 | `max-residue-recover-fraction` |
| `optimize_carbon_conservation` | true/false |  | `opt-carbon-conservation`, `opt_carbon_conservation` |
| `organic_fertilizer_heq` | number | Heq tDM-1 *(guess)* | `organic-fertilizer-heq` |
| `residue_heq` | number | Heq tDM-1 *(guess)* | `residue-heq` |
| `shoot` | [Harvest Organ](#harvest-organ) |  | `Shoot` |
| `struct` | [Harvest Organ](#harvest-organ) |  | `Struct` |
| `sugar` | [Harvest Organ](#harvest-organ) |  | `Sugar` |

## Automatic Harvest

In: a workstep `"type": "AutomaticHarvest"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `crop_impact_on_humus_balance` | number | Heq ha-1 *(guess)* | `crop-impact-on-humus-balance` |
| `crop_usage` | text: `"green-manure"` or `"biomass-production"` (default) |  | `crop-usage` |
| `export` | true/false |  | `exported` |
| `fruit` | [Harvest Organ](#harvest-organ) |  | `Fruit` |
| `harvest_time` | text |  | `harvest-time` |
| `latest_date` | date |  | `latest-date` |
| `layer` | whole number | layer# *(guess)* | `incorporateIntoLayerNo`, `incorporate_into_layer_no` |
| `leaf` | [Harvest Organ](#harvest-organ) |  | `Leaf` |
| `max_asw` | number | 0-1 | `max-%-asw`, `max_percent_asw` |
| `max_precip_3_days` | number | mm | `max-3d-precip-sum`, `max_3day_precip_sum` |
| `max_precip_current_day` | number | mm | `max-curr-day-precip`, `max_current_day_precip_sum` |
| `max_residue_recover_fraction` | number | 0-1 | `max-residue-recover-fraction` |
| `min_asw` | number | 0-1 | `min-%-asw`, `min_percent_asw` |
| `optimize_carbon_conservation` | true/false |  | `opt-carbon-conservation`, `opt_carbon_conservation` |
| `organic_fertilizer_heq` | number | Heq tDM-1 *(guess)* | `organic-fertilizer-heq` |
| `residue_heq` | number | Heq tDM-1 *(guess)* | `residue-heq` |
| `shoot` | [Harvest Organ](#harvest-organ) |  | `Shoot` |
| `struct` | [Harvest Organ](#harvest-organ) |  | `Struct` |
| `sugar` | [Harvest Organ](#harvest-organ) |  | `Sugar` |

## Cutting

In: a workstep `"type": "Cutting"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `export` | true/false |  |  |
| `export_shares` | `{"organ": fraction, ...}` |  |  |
| `max_assimilation_rate_after_cut` | number | 0-1 | `cut-max-assimilation-rate`, `cut_max_assimilation_rate_fraction` |
| `organs` | `{"organ": [value, "unit", "cut"/"left"], ...}`: unit `%`, `kg ha-1`, `m2 m-2` (leaf) |  |  |

## Mineral Fertilization

In: a workstep `"type": "MineralFertilization"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `amount` | number | kgN ha-1 |  |
| `depth` | number | m |  |
| `fertilizer` | [Mineral Fertilizer](#mineral-fertilizer) |  | `partition` |
| `layer` | whole number | layer# *(guess)* | `atLayer`, `at_layer` |

## N Demand Fertilization

In: a workstep `"type": "NDemandFertilization"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `depth` | number | m |  |
| `fertilizer` | [Mineral Fertilizer](#mineral-fertilizer) |  | `partition` |
| `n_demand` | number | kgN ha-1 | `N-demand` |
| `stage` | whole number |  |  |

## Organic Fertilization

In: a workstep `"type": "OrganicFertilization"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `amount` | number | kgFM ha-1 |  |
| `fertilizer` | [Organic Fertilizer](#organic-fertilizer) |  | `parameters` |
| `incorporate` | true/false |  | `incorporation` |
| `layer` | whole number | layer# *(guess)* | `incorporateIntoLayerNo`, `incorporate_into_layer_no` |

## Tillage

In: a workstep `"type": "Tillage"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `depth` | number | m |  |

## Irrigation Workstep

In: a workstep `"type": "Irrigation"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `amount` | number | mm |  |
| `depth` | number | m |  |
| `layer` | whole number | layer# *(guess)* | `atLayer`, `at_layer` |
| `parameters` | [Irrigation](#irrigation) |  |  |

## Automatic Irrigation

In: a workstep `"type": "AutomaticIrrigation"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `end_stage` | whole number |  | `endStage` |
| `irrigate_when_crop` | true/false |  | `irrigateWhenCrop`, `irrigateCrop` |
| `parameters` | [Auto Irrigation](#auto-irrigation) |  |  |
| `start_stage` | whole number |  | `startStage` |

## Set Value

In: a workstep `"type": "SetValue"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `output_id` | an output id (as in `output.events`) |  | `var` |
| `value` | a value; a list (per layer); an output id (its value); `["=", a, op, b]` |  |  |

## Save State

In: a workstep `"type": "SaveState"`

With the keys of every [Workstep](#workstep).

| name | value | unit | old names |
|---|---|---|---|
| `no_of_previous_days_serialized_climate_data` | whole number | d | `noOfPreviousDaysSerializedClimateData` |
| `path` | text: the file; `{date}` is replaced by the day; ending in `.gz`: gzip |  |  |
| `to_json` | true/false |  | `toJson` |

## Csv Options

In: `climate.csv`, `output.csv`

| name | value | unit | old names |
|---|---|---|---|
| `column_names` | list of texts |  | `header` |
| `data_end_line` | whole number |  | `line-no-of-data-end`, `line_no_of_data_end` |
| `data_start_line` | whole number |  | `line-no-of-data-start`, `line_no_of_data_start` |
| `decimal_separator` | text: `"."` or `","` |  | `decimal-separator` |
| `header_line` | whole number |  | `line-no-of-header-line`, `line_no_of_header_line` |
| `header_lines` | whole number |  | `no-of-climate-file-header-lines`, `no_of_header_lines` |
| `missing_values` | list of texts and numbers: such a field is no value |  | `missing-values` |
| `separator` | text |  | `csv-separator` |
| `units_line` | whole number |  | `line-no-of-units-line`, `line_no_of_units_line` |

## Serialized State

In: [Simulation](#simulation) `serialized_state`

| name | value | unit | old names |
|---|---|---|---|
| `load` | [Serialized Load](#serialized-load) |  |  |
| `save` | [Serialized Save](#serialized-save) |  |  |

## Serialized Load

In: [Serialized State](#serialized-state) `load`

| name | value | unit | old names |
|---|---|---|---|
| `at_start` | true/false |  | `atStart` |
| `from_json` | true/false |  | `fromJson` |
| `model_only` | true/false |  | `modelOnly` |
| `path` | text |  |  |

## Serialized Save

In: [Serialized State](#serialized-state) `save`

| name | value | unit | old names |
|---|---|---|---|
| `at` | list of texts: dates (`"1995-06-15"`), patterns (`"xxxx-12-31"`), events (`"Harvest"`) - saved at the end of each such day |  |  |
| `at_end` | true/false |  | `atEnd` |
| `no_of_previous_days_serialized_climate_data` | whole number | d | `noOfPreviousDaysSerializedClimateData` |
| `path` | text |  |  |
| `to_json` | true/false |  | `toJson` |

## Avg Soil Temp

In: [Automatic Sowing](#automatic-sowing) `avg_soil_temperature`

| name | value | unit | old names |
|---|---|---|---|
| `days` | whole number | d |  |
| `depth` | number | m |  |
| `min_temperature` | number | °C | `Tavg`, `tavg` |

## Modules

In: `modules`

| name | value | unit | old names |
|---|---|---|---|
| `evapotranspiration` | [Module Config](#module-config) |  | `Evapotranspiration` |
| `evapotranspiration_drivers` | list of texts |  | `EvapotranspirationDrivers` |
| `plugins` | list of texts |  | `Plugins` |
| `soil_temperature` | [Module Config](#module-config) |  | `SoilTemperature` |
| `soil_temperature_drivers` | list of texts |  | `SoilTemperatureDrivers` |

## Intercropping

In: [Crop Module](#crop-module) `intercropping`

| name | value | unit | old names |
|---|---|---|---|
| `dvs_ph_reduction` | number |  | `DVS_PHr`, `dvs_ph_redux` |
| `k_s` | number | 1 *(guess)* |  |
| `k_t` | number | 1 *(guess)* |  |
| `ph_reduction` | number | 0-1 *(guess)* | `PHredux`, `ph_redux` |
| `reader_sr` | text |  |  |
| `use_auto_ph_reduction` | true/false |  | `auto_PHredux`, `auto_ph_redux`, `auto_ph_reduction` |
| `use_intercropping` | true/false |  | `is_intercropping` |
| `use_sequential_water_use` | true/false |  | `sequential_water_use` |
| `use_shared_water_use` | true/false |  |  |
| `use_two_way_sync` | true/false |  | `two_way_sync` |
| `writer_sr` | text |  |  |

## Harvest Organ

In: [Harvest](#harvest) `leaf`; [Harvest](#harvest) `shoot`; [Harvest](#harvest) `fruit`; [Harvest](#harvest) `struct`; [Harvest](#harvest) `sugar`; [Automatic Harvest](#automatic-harvest) `leaf`; [Automatic Harvest](#automatic-harvest) `shoot`; [Automatic Harvest](#automatic-harvest) `fruit`; [Automatic Harvest](#automatic-harvest) `struct`; [Automatic Harvest](#automatic-harvest) `sugar`

| name | value | unit | old names |
|---|---|---|---|
| `export_share` | number | 0-1 | `export`, `export_percentage` |

## Derived values (output paths)

Values computed by MONICA's code, for outputs: a path `derived.<name>` (in a column object, a definition of `library.outputs`, a `calc`). Without a crop the crop's values aren't there (written as the column's `missing` says, 0 by default). Not rounded.

| path | value | unit | |
|---|---|---|---|
| `derived.date.iso` | text |  | the date, YYYY-MM-DD |
| `derived.date.year` | number |  | the year |
| `derived.date.month` | number |  | the month (1-12) |
| `derived.date.day_of_year` | number |  | the day of the year (1-366) |
| `derived.date.days_since_start` | number | d | days since the simulation's start |
| `derived.one` | number |  | 1 - summed over the days ("agg": "SUM"): their number |
| `derived.crop.name` | text |  | the crop's name: species/cultivar |
| `derived.crop.stage` | number | 1-6/7 | the developmental stage, from 1 (SetValue sets it) |
| `derived.crop.primary_yield` | number | kgDM ha-1 | the primary yield (the yield organs' biomass x the yield share) |
| `derived.crop.secondary_yield` | number | kgDM ha-1 | the secondary yield |
| `derived.crop.primary_yield_n` | number | kgN ha-1 | N in the primary yield |
| `derived.crop.primary_yield_n_concentration` | number | kgN kgDM-1 | N concentration of the primary yield |
| `derived.crop.aboveground_biomass_n` | number | kgN ha-1 | N in the aboveground biomass |
| `derived.crop.fruit_biomass_n` | number | kgN ha-1 | N in the fruit (grain) |
| `derived.crop.residues_n` | number | kgN ha-1 | N in the crop residues |
| `derived.crop.effective_rooting_depth` | number | m | the effective rooting depth |
| `derived.crop.intercepted_radiation_1` | number | 0-1 | share of the radiation intercepted by a single crop, or the top layer of a taller one |
| `derived.crop.intercepted_radiation_2` | number | 0-1 | share of the radiation intercepted by the lower layer of a taller crop |
| `derived.crop.raw_protein_concentration` | number | kg kg-1 | raw protein concentration of the primary yield |
| `derived.crop.autotrophic_respiration` | number | kgC ha-1 | autotrophic respiration |
| `derived.crop.n_stress` | number | 0-1 | N stress index: the aboveground biomass' N concentration / the critical one, at most 1 (both rounded to 5 digits first, as in MONICA 3) |
| `derived.water.storage` | number | mm | water in the profile and on its surface (the water balance's storage) |
| `derived.water.drainage` | number | mm | water leaving the profile at its bottom (the day's; with a groundwater table 0: the exchange is in soil_moisture.groundwater_inflow) |
| `derived.soil.denitrification` | number | kgN ha-1 | denitrification (the day's) |
| `derived.soil.net_n_mineralization` | number | kgN ha-1 | net N mineralization (the day's) |
| `derived.soil.nh3_volatilization` | number | kgN ha-1 | NH3 volatilization (the day's) |
| `derived.soil.decomposer_respiration` | number | kgC ha-1 | heterotrophic (decomposer) respiration (the day's) |
| `derived.crop.organ_biomass` | number per organ (`"organ": "leaf"`) | kgDM ha-1 | an organ's biomass |
| `derived.crop.organ_green_biomass` | number per organ (`"organ": "leaf"`) | kgDM ha-1 | an organ's green (living) biomass |
| `derived.crop.organ_npp` | number per organ (`"organ": "leaf"`) | kgC ha-1 | an organ's share of the net primary production (by its share of the biomass) |
| `derived.crop.organ_respiration` | number per organ (`"organ": "leaf"`) | kgC ha-1 | an organ's share of the autotrophic respiration (by its share of the biomass) |
| `derived.soil.organic_carbon` | number per soil layer | kgC kg-1 | soil organic carbon content |
| `derived.soil.organic_carbon_stock` | number per soil layer | gC m-2 | soil organic carbon stock: content x bulk density x thickness |
| `derived.soil.nmin` | number per soil layer | kgN m-3 | mineral N (NO3 + NH4) |
| `derived.soil.nmin_mass` | number per soil layer | kgN ha-1 | mineral N (NO3 + NH4) in the layer: per volume x thickness |
| `derived.soil.water_storage` | number per soil layer | mm | water in the layer: moisture x thickness |
| `derived.soil.silt` | number per soil layer | kg kg-1 | silt content (1 - sand - clay) |
| `derived.soil.available_water_capacity` | number per soil layer | m3 m-3 | available water capacity: field capacity - permanent wilting point |
| `derived.soil.plant_available_water` | number per soil layer | m3 m-3 | plant-available water: moisture - permanent wilting point |
| `derived.soil.relative_available_water` | number per soil layer | 0-1 | water content as a share of the available water capacity |
| `derived.soil.aom_fast` | number per soil layer | kgC m-3 | added organic matter, fast pool (sum over the AOM pools); organic layers only |
| `derived.soil.aom_slow` | number per soil layer | kgC m-3 | added organic matter, slow pool (sum over the AOM pools); organic layers only |
| `derived.soil.smb_fast` | number per soil layer | kgC m-3 | soil microbial biomass, fast pool; organic layers only |
| `derived.soil.smb_slow` | number per soil layer | kgC m-3 | soil microbial biomass, slow pool; organic layers only |
| `derived.soil.som_fast` | number per soil layer | kgC m-3 | soil organic matter, fast pool; organic layers only |
| `derived.soil.som_slow` | number per soil layer | kgC m-3 | soil organic matter, slow pool; organic layers only |
| `derived.soil.c_balance` | number per soil layer | kgC m-3 | the carbon balance; organic layers only |
| `derived.soil.organic_carbon_per_volume` | number per soil layer | kgC m-3 | organic carbon per volume / bulk density (MONICA 3's Co); organic layers only |
| `derived.soil.organic_n` | number per soil layer | kgN m-3 | organic N (microbial biomass and organic matter); organic layers only |
| `derived.soil.net_n_mineralization_rate` | number per soil layer | kgN ha-1 | net N mineralization in the layer (the day's); organic layers only |
| `derived.soil.smb_co2_evolution_rate` | number per soil layer | kgC m-3 d-1 | CO2 evolution of the soil microbial biomass; organic layers only |
| `derived.soil.ammonia_oxidation_rate` | number per soil layer | kgN m-3 d-1 | actual ammonia oxidation rate; organic layers only |
| `derived.soil.nitrification_rate` | number per soil layer | kgN m-3 d-1 | actual nitrification rate; organic layers only |
| `derived.soil.denitrification_rate` | number per soil layer | kgN m-3 d-1 | actual denitrification rate; organic layers only |
| `derived.crop.n_uptake_from_layer` | number per soil layer | kgN ha-1 | the crop's N uptake from the layer |

## Output shortcuts (output.events)

A whole output event by name: `"monica:<name>"` in `output.events`, or `{"include": "monica:<name>", "event": ..., "file": ..., "name": ...}` to replace its event, file or section name. The section (with `file_per_event` the file) is named after the shortcut. The columns are output names (`library.outputs`); a file of one's own holding an event is included the same way, `{"include": "my-event.jsonc"}`.

### `monica:weather`

the day's weather

Event: `"daily"`. Columns:

- `"date"`
- `"weather.tmin"`
- `"weather.tavg"`
- `"weather.tmax"`
- `"weather.precipitation"`
- `"weather.radiation"`
- `"weather.wind"`
- `"weather.relative_humidity"`
- `"weather.co2"`

### `monica:crop-daily`

the crop's state each day

Event: `"daily"`. Columns:

- `"date"`
- `"crop.name"`
- `"crop.stage"`
- `"crop.lai"`
- `"crop.aboveground_biomass"`
- `"crop.yield"`
- `"crop.rooting_depth"`
- `"crop.n_aboveground"`
- `"crop.water_stress"`
- `"crop.n_stress"`

### `monica:crop-summary`

one row per crop, from sowing to harvest

Event: `"crop"`. Columns:

- `"crop.name"`
- `["date|sowing", "FIRST"]`
- `["date|harvest", "LAST"]`
- `["crop.yield", "LAST"]`
- `["crop.aboveground_biomass", "MAX"]`
- `["crop.lai", "MAX"]`
- `["crop.n_uptake_sum", "LAST"]`
- `["water.transpiration", "SUM"]`
- `["water.et_actual", "SUM"]`
- `["crop.water_stress", "AVG"]`
- `["crop.n_stress", "AVG"]`

### `monica:water-balance`

the soil's water balance [mm], MONICA's own balance check: water.storage (this row) - water.storage (the row before) = water.irrigation + water.surface_input + water.capillary_rise_added + water.minimum_moisture_added + water.groundwater_inflow - water.runoff - water.evaporation - water.evaporation_surface - water.transpiration_soil - water.shared_transpiration - water.drainage, each flux summed over the row's days. Not with an evapotranspiration module; with intercropping and shared water use in the first crop's output (the soil is its run's).

Event: `"yearly"`. Columns:

- `["date", "LAST"]`
- `["water.storage", "LAST"]`
- `["water.irrigation", "SUM"]`
- `["water.surface_input", "SUM"]`
- `["water.capillary_rise_added", "SUM"]`
- `["water.minimum_moisture_added", "SUM"]`
- `["water.groundwater_inflow", "SUM"]`
- `["water.runoff", "SUM"]`
- `["water.evaporation", "SUM"]`
- `["water.evaporation_surface", "SUM"]`
- `["water.transpiration_soil", "SUM"]`
- `["water.shared_transpiration", "SUM"]`
- `["water.drainage", "SUM"]`
