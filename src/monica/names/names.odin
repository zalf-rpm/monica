// Format 2's names: per kind of object the keys as {new name, old name,
// kind of a nested object}. The merge procedures read the new names; the old
// ones are what today's files and requests have (to_new renames them). A new
// name given twice is two old names for one field (the first is the one the
// converter writes).
//
// Generated once from the merges (while they read the old names), maintained
// by hand since; tools/check_format2_names.py (run by `pixi run test`) checks
// that every key a merge reads is here. docs/format2/README.md, "Names".
package names

Names_Kind :: enum u8 {
	None,
	Site,
	Soil_Layer,
	Simulation,
	Auto_Irrigation,
	Irrigation,
	NMin_Application,
	Mineral_Fertilizer,
	Organic_Fertilizer,
	Crop_Residue,
	Species,
	Cultivar,
	Yield_Component,
	Crop_Module,
	Environment,
	Soil_Moisture,
	Soil_Temperature,
	Soil_Transport,
	Soil_Organic,
	Stics,
	Module_Config,
	Cultivation_Method,
	Workstep,
	Sowing,
	Transplant,
	Automatic_Sowing,
	Harvest,
	Automatic_Harvest,
	Cutting,
	Mineral_Fertilization,
	N_Demand_Fertilization,
	Organic_Fertilization,
	Tillage,
	Irrigation_Workstep,
	Automatic_Irrigation,
	Set_Value,
	Save_State,
	Csv_Options,
	Serialized_State,
	Serialized_Load,
	Serialized_Save,
	Avg_Soil_Temp,
	Modules,
	Intercropping,
	Harvest_Organ,
}

Name :: struct {
	new, old: string,
	sub:      Names_Kind,
}

@(rodata)
NAMES_SITE := [?]Name{
	{"latitude", "Latitude", .None},
	{"slope", "Slope", .None},
	{"elevation", "HeightNN", .None},
	{"elevation", "height_nn", .None},
	{"groundwater_depth", "GroundwaterDepth", .None},
	{"soil_cn_ratio", "Soil_CN_Ratio", .None},
	{"drainage_coeff", "DrainageCoeff", .None},
	{"n_deposition", "NDeposition", .None},
	{"max_effective_rooting_depth", "MaxEffectiveRootingDepth", .None},
	{"impenetrable_layer_depth", "ImpenetrableLayerDepth", .None},
	{"soil_specific_humus_balance_correction", "SoilSpecificHumusBalanceCorrection", .None},
	{"kc_factor_before_emergence", "Bare_soil_KC_factor", .None},
	{"kc_factor_before_emergence", "bare_soil_kc_factor", .None},
	{"pwp_fc_sat_function", "pwpFcSatFunction", .None},
	{"soil_profile", "SoilProfileParameters", .Soil_Layer},
	{"layer_thickness", "LayerThickness", .None},
	{"number_of_layers", "NumberOfLayers", .None},
}

@(rodata)
NAMES_SOIL_LAYER := [?]Name{
	{"sand", "Sand", .None},
	{"clay", "Clay", .None},
	{"ph", "pH", .None},
	{"stone_content", "Sceleton", .None},
	{"lambda", "Lambda", .None},
	{"field_capacity", "FieldCapacity", .None},
	{"pore_volume", "PoreVolume", .None},
	{"permanent_wilting_point", "PermanentWiltingPoint", .None},
	{"ka5_texture_class", "KA5TextureClass", .None},
	{"nh4", "SoilAmmonium", .None},
	{"nh4", "ammonium", .None},
	{"no3", "SoilNitrate", .None},
	{"no3", "nitrate", .None},
	{"cn_ratio", "CN", .None},
	{"initial_moisture_of_fc", "SoilMoisturePercentFC", .None},
	{"initial_moisture_of_fc", "moisture_percent_fc", .None},
	{"raw_density", "SoilRawDensity", .None},
	{"bulk_density", "SoilBulkDensity", .None},
	{"organic_carbon", "SoilOrganicCarbon", .None},
	{"organic_matter", "SoilOrganicMatter", .None},
	{"thickness", "Thickness", .None},
}

@(rodata)
NAMES_SIMULATION := [?]Name{
	{"use_nitrogen_response", "NitrogenResponseOn", .None},
	{"use_nitrogen_response", "nitrogen_response_on", .None},
	{"use_water_deficit_response", "WaterDeficitResponseOn", .None},
	{"use_water_deficit_response", "water_deficit_response_on", .None},
	{"use_emergence_flooding_control", "EmergenceFloodingControlOn", .None},
	{"use_emergence_flooding_control", "emergence_flooding_control_on", .None},
	{"use_emergence_moisture_control", "EmergenceMoistureControlOn", .None},
	{"use_emergence_moisture_control", "emergence_moisture_control_on", .None},
	{"use_frost_kill", "FrostKillOn", .None},
	{"use_frost_kill", "frost_kill_on", .None},
	{"use_automatic_irrigation", "UseAutomaticIrrigation", .None},
	{"use_n_min_fertilizing", "UseNMinMineralFertilisingMethod", .None},
	{"use_n_min_fertilizing", "use_n_min_mineral_fertilizing_method", .None},
	{"n_min_fertilizing_doy", "JulianDayAutomaticFertilising", .None},
	{"n_min_fertilizing_doy", "julian_day_automatic_fertilizing", .None},
	{"use_secondary_yields", "UseSecondaryYields", .None},
	{"use_automatic_harvest_trigger", "UseAutomaticHarvestTrigger", .None},
	{"automatic_irrigation_parameters", "AutoIrrigationParams", .Auto_Irrigation},
	{"automatic_irrigation_parameters", "auto_irrigation_params", .Auto_Irrigation},
	{"n_min_fertilizer", "NMinFertiliserPartition", .Mineral_Fertilizer},
	{"n_min_fertilizer", "n_min_fertilizer_partition", .Mineral_Fertilizer},
	{"n_min_parameters", "NMinUserParams", .NMin_Application},
	{"n_min_parameters", "n_min_user_params", .NMin_Application},
	{"serialized_state", "serializedMonicaState", .Serialized_State},
	{"serialized_state", "serialized_monica_state", .Serialized_State},
	{"evapotranspiration_method", "evapotranspiration-method", .None},
}

@(rodata)
NAMES_AUTO_IRRIGATION := [?]Name{
	{"start_date", "startDate", .None},
	{"end_date", "endDate", .None},
	{"end_date", "stopDate", .None},
	{"amount", "amount", .None},
	{"fill_to_nfc", "set_to_%nFC", .None},
	{"fill_to_nfc", "percent_nfc", .None},
	{"trigger_below_nfc", "threshold", .None},
	{"trigger_below_nfc", "trigger_if_nFC_below_%", .None},
	{"critical_moisture_depth", "calc_nFC_until_depth_m", .None},
	{"min_days_between_irrigation_events", "minDaysBetweenIrrigationEvents", .None},
	{"irrigation_parameters", "irrigationParameters", .Irrigation},
}

@(rodata)
NAMES_IRRIGATION := [?]Name{
	{"nitrate_concentration", "nitrateConcentration", .None},
	{"sulfate_concentration", "sulfateConcentration", .None},
	{"is_drip_irrigation", "isDripIrrigation", .None},
	{"fw", "fw", .None},
}

@(rodata)
NAMES_NMIN_APPLICATION := [?]Name{
	{"min", "min", .None},
	{"max", "max", .None},
	{"delay", "delayInDays", .None},
	{"delay", "delay_in_days", .None},
}

@(rodata)
NAMES_MINERAL_FERTILIZER := [?]Name{
	{"id", "id", .None},
	{"name", "name", .None},
	{"urea", "Carbamid", .None},
	{"urea", "carbamid", .None},
	{"nh4", "NH4", .None},
	{"no3", "NO3", .None},
}

@(rodata)
NAMES_ORGANIC_FERTILIZER := [?]Name{
	{"id", "id", .None},
	{"name", "name", .None},
	{"aom_dry_matter_content", "AOM_DryMatterContent", .None},
	{"aom_nh4_content", "AOM_NH4Content", .None},
	{"aom_no3_content", "AOM_NO3Content", .None},
	{"aom_urea_content", "AOM_CarbamidContent", .None},
	{"aom_urea_content", "aom_carbamid_content", .None},
	{"aom_slow_decomposition_coeff_standard", "AOM_SlowDecCoeffStandard", .None},
	{"aom_slow_decomposition_coeff_standard", "aom_slow_dec_coeff_standard", .None},
	{"aom_fast_decomposition_coeff_standard", "AOM_FastDecCoeffStandard", .None},
	{"aom_fast_decomposition_coeff_standard", "aom_fast_dec_coeff_standard", .None},
	{"part_aom_to_aom_slow", "PartAOM_to_AOM_Slow", .None},
	{"part_aom_to_aom_fast", "PartAOM_to_AOM_Fast", .None},
	{"cn_ratio_aom_slow", "CN_Ratio_AOM_Slow", .None},
	{"cn_ratio_aom_fast", "CN_Ratio_AOM_Fast", .None},
	{"part_aom_slow_to_smb_slow", "PartAOM_Slow_to_SMB_Slow", .None},
	{"part_aom_slow_to_smb_fast", "PartAOM_Slow_to_SMB_Fast", .None},
	{"n_concentration", "NConcentration", .None},
	{"organic_carbon_content", "CorgContent", .None},
	{"organic_carbon_content", "corg_content", .None},
}

@(rodata)
NAMES_CROP_RESIDUE := [?]Name{
	{"species", "species", .None},
	{"residue_type", "residueType", .None},
	{"aom_dry_matter_content", "AOM_DryMatterContent", .None},
	{"aom_nh4_content", "AOM_NH4Content", .None},
	{"aom_no3_content", "AOM_NO3Content", .None},
	{"aom_urea_content", "AOM_CarbamidContent", .None},
	{"aom_urea_content", "aom_carbamid_content", .None},
	{"aom_slow_decomposition_coeff_standard", "AOM_SlowDecCoeffStandard", .None},
	{"aom_slow_decomposition_coeff_standard", "aom_slow_dec_coeff_standard", .None},
	{"aom_fast_decomposition_coeff_standard", "AOM_FastDecCoeffStandard", .None},
	{"aom_fast_decomposition_coeff_standard", "aom_fast_dec_coeff_standard", .None},
	{"part_aom_to_aom_slow", "PartAOM_to_AOM_Slow", .None},
	{"part_aom_to_aom_fast", "PartAOM_to_AOM_Fast", .None},
	{"cn_ratio_aom_slow", "CN_Ratio_AOM_Slow", .None},
	{"cn_ratio_aom_fast", "CN_Ratio_AOM_Fast", .None},
	{"part_aom_slow_to_smb_slow", "PartAOM_Slow_to_SMB_Slow", .None},
	{"part_aom_slow_to_smb_fast", "PartAOM_Slow_to_SMB_Fast", .None},
	{"n_concentration", "NConcentration", .None},
	{"organic_carbon_content", "CorgContent", .None},
	{"organic_carbon_content", "corg_content", .None},
}

@(rodata)
NAMES_SPECIES := [?]Name{
	{"name", "SpeciesName", .None},
	{"name", "species_name", .None},
	{"carboxylation_pathway", "CarboxylationPathway", .None},
	{"default_radiation_use_efficiency", "DefaultRadiationUseEfficiency", .None},
	{"part_biological_n_fixation", "PartBiologicalNFixation", .None},
	{"initial_kc_factor", "InitialKcFactor", .None},
	{"luxury_n_coeff", "LuxuryNCoeff", .None},
	{"max_crop_diameter", "MaxCropDiameter", .None},
	{"stage_at_max_height", "StageAtMaxHeight", .None},
	{"stage_at_max_diameter", "StageAtMaxDiameter", .None},
	{"minimum_n_concentration", "MinimumNConcentration", .None},
	{"minimum_temperature_for_assimilation", "MinimumTemperatureForAssimilation", .None},
	{"optimum_temperature_for_assimilation", "OptimumTemperatureForAssimilation", .None},
	{"maximum_temperature_for_assimilation", "MaximumTemperatureForAssimilation", .None},
	{"n_concentration_aboveground_biomass", "NConcentrationAbovegroundBiomass", .None},
	{"n_concentration_b0", "NConcentrationB0", .None},
	{"n_concentration_pn", "NConcentrationPN", .None},
	{"n_concentration_root", "NConcentrationRoot", .None},
	{"development_acceleration_by_nitrogen_stress", "DevelopmentAccelerationByNitrogenStress", .None},
	{"field_condition_modifier", "FieldConditionModifier", .None},
	{"assimilate_reallocation", "AssimilateReallocation", .None},
	{"base_temperature", "BaseTemperature", .None},
	{"organ_maintenance_respiration", "OrganMaintenanceRespiration", .None},
	{"organ_growth_respiration", "OrganGrowthRespiration", .None},
	{"stage_max_root_n_concentration", "StageMaxRootNConcentration", .None},
	{"initial_organ_biomass", "InitialOrganBiomass", .None},
	{"critical_oxygen_content", "CriticalOxygenContent", .None},
	{"stage_mobilization_from_storage_coeff", "StageMobilFromStorageCoeff", .None},
	{"stage_mobilization_from_storage_coeff", "stage_mobil_from_storage_coeff", .None},
	{"aboveground_organ", "AbovegroundOrgan", .None},
	{"storage_organ", "StorageOrgan", .None},
	{"sampling_depth", "SamplingDepth", .None},
	{"target_n_sampling_depth", "TargetNSamplingDepth", .None},
	{"target_n30", "TargetN30", .None},
	{"max_n_uptake_parameter", "MaxNUptakeParam", .None},
	{"max_n_uptake_parameter", "max_n_uptake_param", .None},
	{"root_distribution_parameter", "RootDistributionParam", .None},
	{"root_distribution_parameter", "root_distribution_param", .None},
	{"plant_density", "PlantDensity", .None},
	{"root_growth_lag", "RootGrowthLag", .None},
	{"minimum_temperature_root_growth", "MinimumTemperatureRootGrowth", .None},
	{"initial_rooting_depth", "InitialRootingDepth", .None},
	{"root_penetration_rate", "RootPenetrationRate", .None},
	{"root_form_factor", "RootFormFactor", .None},
	{"specific_root_length", "SpecificRootLength", .None},
	{"stage_after_cut", "StageAfterCut", .None},
	{"limiting_temperature_heat_stress", "LimitingTemperatureHeatStress", .None},
	{"cutting_delay", "CuttingDelayDays", .None},
	{"cutting_delay", "cutting_delay_days", .None},
	{"drought_impact_on_fertility_factor", "DroughtImpactOnFertilityFactor", .None},
	{"ef_mono", "EF_MONO", .None},
	{"ef_monos", "EF_MONOS", .None},
	{"ef_iso", "EF_ISO", .None},
	{"vcmax25", "VCMAX25", .None},
	{"aekc", "AEKC", .None},
	{"aevc", "AEVC", .None},
	{"aeko", "AEKO", .None},
	{"kc25", "KC25", .None},
	{"ko25", "KO25", .None},
	{"transition_stage_leaf_exp", "TransitionStageLeafExp", .None},
	{"dormancy_start_doy", "DormancyStartDoy", .None},
	{"dormancy_end_doy", "DormancyEndDoy", .None},
}

@(rodata)
NAMES_CULTIVAR := [?]Name{
	{"name", "CultivarName", .None},
	{"name", "cultivar_name", .None},
	{"description", "Description", .None},
	{"is_perennial_crop", "Perennial", .None},
	{"is_perennial_crop", "perennial", .None},
	{"max_assimilation_rate", "MaxAssimilationRate", .None},
	{"light_extinction_coefficient", "LightExtinctionCoefficient", .None},
	{"max_crop_height", "MaxCropHeight", .None},
	{"residue_n_ratio", "ResidueNRatio", .None},
	{"lt50", "LT50cultivar", .None},
	{"lt50", "lt50_cultivar", .None},
	{"crop_height_p1", "CropHeightP1", .None},
	{"crop_height_p2", "CropHeightP2", .None},
	{"crop_specific_max_rooting_depth", "CropSpecificMaxRootingDepth", .None},
	{"base_daylength", "BaseDaylength", .None},
	{"optimum_temperature", "OptimumTemperature", .None},
	{"daylength_requirement", "DaylengthRequirement", .None},
	{"drought_stress_threshold", "DroughtStressThreshold", .None},
	{"specific_leaf_area", "SpecificLeafArea", .None},
	{"stage_kc_factor", "StageKcFactor", .None},
	{"stage_temperature_sum", "StageTemperatureSum", .None},
	{"vernalization_requirement", "VernalisationRequirement", .None},
	{"vernalization_requirement", "vernalisation_requirement", .None},
	{"heat_sum_irrigation_start", "HeatSumIrrigationStart", .None},
	{"heat_sum_irrigation_end", "HeatSumIrrigationEnd", .None},
	{"critical_temperature_heat_stress", "CriticalTemperatureHeatStress", .None},
	{"begin_sensitive_phase_heat_stress", "BeginSensitivePhaseHeatStress", .None},
	{"end_sensitive_phase_heat_stress", "EndSensitivePhaseHeatStress", .None},
	{"frost_hardening", "FrostHardening", .None},
	{"frost_dehardening", "FrostDehardening", .None},
	{"low_temperature_exposure", "LowTemperatureExposure", .None},
	{"respiratory_stress", "RespiratoryStress", .None},
	{"latest_harvest_doy", "LatestHarvestDoy", .None},
	{"is_winter_crop", "WinterCrop", .None},
	{"is_winter_crop", "winter_crop", .None},
	{"early_ref_leaf_exp", "EarlyRefLeafExp", .None},
	{"ref_leaf_exp", "RefLeafExp", .None},
	{"min_development_temperature_wang_engel", "MinTempDev_WE", .None},
	{"min_development_temperature_wang_engel", "min_temp_dev_we", .None},
	{"opt_development_temperature_wang_engel", "OptTempDev_WE", .None},
	{"opt_development_temperature_wang_engel", "opt_temp_dev_we", .None},
	{"max_development_temperature_wang_engel", "MaxTempDev_WE", .None},
	{"max_development_temperature_wang_engel", "max_temp_dev_we", .None},
	{"assimilate_partitioning_coeff", "AssimilatePartitioningCoeff", .None},
	{"organ_senescence_rate", "OrganSenescenceRate", .None},
	{"primary_yield_components", "OrganIdsForPrimaryYield", .Yield_Component},
	{"primary_yield_components", "organ_ids_for_primary_yield", .Yield_Component},
	{"secondary_yield_components", "OrganIdsForSecondaryYield", .Yield_Component},
	{"secondary_yield_components", "organ_ids_for_secondary_yield", .Yield_Component},
	{"cutting_components", "OrganIdsForCutting", .Yield_Component},
	{"cutting_components", "organ_ids_for_cutting", .Yield_Component},
}

@(rodata)
NAMES_YIELD_COMPONENT := [?]Name{
	{"organ_id", "organId", .None},
	{"share", "yieldPercentage", .None},
	{"share", "yield_percentage", .None},
	{"dry_matter_content", "yieldDryMatter", .None},
	{"dry_matter_content", "yield_dry_matter", .None},
}

@(rodata)
NAMES_CROP_MODULE := [?]Name{
	{"canopy_reflection_coefficient", "CanopyReflectionCoefficient", .None},
	{"reference_max_assimilation_rate", "ReferenceMaxAssimilationRate", .None},
	{"reference_leaf_area_index", "ReferenceLeafAreaIndex", .None},
	{"maintenance_respiration_parameter1", "MaintenanceRespirationParameter1", .None},
	{"maintenance_respiration_parameter2", "MaintenanceRespirationParameter2", .None},
	{"minimum_n_concentration_root", "MinimumNConcentrationRoot", .None},
	{"minimum_available_n", "MinimumAvailableN", .None},
	{"reference_albedo", "ReferenceAlbedo", .None},
	{"latent_heat_of_vaporization", "LatentHeatOfVaporization", .None},
	{"stomata_conductance_alpha", "StomataConductanceAlpha", .None},
	{"saturation_beta", "SaturationBeta", .None},
	{"growth_respiration_reduction", "GrowthRespirationRedux", .None},
	{"growth_respiration_reduction", "growth_respiration_redux", .None},
	{"max_crop_n_demand", "MaxCropNDemand", .None},
	{"growth_respiration_parameter1", "GrowthRespirationParameter1", .None},
	{"growth_respiration_parameter2", "GrowthRespirationParameter2", .None},
	{"tortuosity", "Tortuosity", .None},
	{"use_root_depth_adjusted_to_soil", "AdjustRootDepthForSoilProps", .None},
	{"use_root_depth_adjusted_to_soil", "adjust_root_depth_for_soil_props", .None},
	{"use_root_depth_adjusted_to_soil", "adjust_root_depth_for_soil_properties", .None},
	{"use_wang_engel_temperature_response_in_photosynthesis", "__enable_Photosynthesis_WangEngelTemperatureResponse__", .None},
	{"use_wang_engel_temperature_response_in_photosynthesis", "enable_photosynthesis_wang_engel_temperature_response", .None},
	{"use_wang_engel_temperature_response_in_phenology", "__enable_Phenology_WangEngelTemperatureResponse__", .None},
	{"use_wang_engel_temperature_response_in_phenology", "enable_phenology_wang_engel_temperature_response", .None},
	{"use_hourly_fvcb_photosynthesis", "__enable_hourly_FvCB_photosynthesis__", .None},
	{"use_hourly_fvcb_photosynthesis", "enable_hourly_fvcb_photosynthesis", .None},
	{"use_temperature_response_of_leaf_expansion", "__enable_T_response_leaf_expansion__", .None},
	{"use_temperature_response_of_leaf_expansion", "enable_t_response_leaf_expansion", .None},
	{"use_daily_root_biomass_to_soil", "__disable_daily_root_biomass_to_soil__", .None},
	{"use_daily_root_biomass_to_soil", "disable_daily_root_biomass_to_soil", .None},
	{"use_vernalization_factor_fix", "__enable_vernalisation_factor_fix__", .None},
	{"use_vernalization_factor_fix", "enable_vernalisation_factor_fix", .None},
	{"use_vernalization_factor_fix", "enable_vernalization_factor_fix", .None},
	{"use_pasw_root_penetration", "__enable_PASW_root_penetration__", .None},
	{"use_pasw_root_penetration", "enable_pasw_root_penetration", .None},
	{"time_under_anoxia_threshold", "TimeUnderAnoxiaThreshold", .None},
	{"intercropping", "intercropping", .Intercropping},
}

@(rodata)
NAMES_INTERCROPPING := [?]Name{
	{"use_intercropping", "is_intercropping", .None},
	{"use_sequential_water_use", "sequential_water_use", .None},
	{"use_two_way_sync", "two_way_sync", .None},
	{"use_shared_water_use", "use_shared_water_use", .None},
	{"k_s", "k_s", .None},
	{"k_t", "k_t", .None},
	{"ph_reduction", "PHredux", .None},
	{"ph_reduction", "ph_redux", .None},
	{"dvs_ph_reduction", "DVS_PHr", .None},
	{"dvs_ph_reduction", "dvs_ph_redux", .None},
	{"use_auto_ph_reduction", "auto_PHredux", .None},
	{"use_auto_ph_reduction", "auto_ph_redux", .None},
	{"use_auto_ph_reduction", "auto_ph_reduction", .None},
	{"reader_sr", "reader_sr", .None},
	{"writer_sr", "writer_sr", .None},
}

@(rodata)
NAMES_ENVIRONMENT := [?]Name{
	{"albedo", "Albedo", .None},
	{"atmospheric_co2", "AtmosphericCO2", .None},
	{"atmospheric_o3", "AtmosphericO3", .None},
	{"wind_speed_height", "WindSpeedHeight", .None},
	{"leaching_depth", "LeachingDepth", .None},
	{"time_step", "timeStep", .None},
	{"max_groundwater_depth", "MaxGroundwaterDepth", .None},
	{"min_groundwater_depth", "MinGroundwaterDepth", .None},
	{"min_groundwater_depth_month", "MinGroundwaterDepthMonth", .None},
	{"rcp", "rcp", .None},
	{"atmospheric_co2_by_year", "AtmosphericCO2s", .None},
	{"atmospheric_co2_by_year", "atmospheric_co2s", .None},
	{"atmospheric_o3_by_year", "AtmosphericO3s", .None},
	{"atmospheric_o3_by_year", "atmospheric_o3s", .None},
}

@(rodata)
NAMES_SOIL_MOISTURE := [?]Name{
	{"saturated_hydraulic_conductivity", "SaturatedHydraulicConductivity", .None},
	{"surface_roughness", "SurfaceRoughness", .None},
	{"groundwater_discharge", "GroundwaterDischarge", .None},
	{"hydraulic_conductivity_reduction", "HydraulicConductivityRedux", .None},
	{"hydraulic_conductivity_reduction", "hydraulic_conductivity_redux", .None},
	{"snow_accumulation_threshold_temperature", "SnowAccumulationTresholdTemperature", .None},
	{"kc_factor_without_crop", "KcFactor", .None},
	{"kc_factor_without_crop", "kc_factor", .None},
	{"temperature_limit_for_liquid_water", "TemperatureLimitForLiquidWater", .None},
	{"correction_snow", "CorrectionSnow", .None},
	{"correction_rain", "CorrectionRain", .None},
	{"snow_max_additional_density", "SnowMaxAdditionalDensity", .None},
	{"new_snow_density_min", "NewSnowDensityMin", .None},
	{"snow_retention_capacity_min", "SnowRetentionCapacityMin", .None},
	{"refreeze_parameter1", "RefreezeParameter1", .None},
	{"refreeze_parameter2", "RefreezeParameter2", .None},
	{"refreeze_temperature", "RefreezeTemperature", .None},
	{"snow_melt_temperature", "SnowMeltTemperature", .None},
	{"snow_packing", "SnowPacking", .None},
	{"snow_retention_capacity_max", "SnowRetentionCapacityMax", .None},
	{"evaporation_zeta", "EvaporationZeta", .None},
	{"xsa_critical_soil_moisture", "XSACriticalSoilMoisture", .None},
	{"maximum_evaporation_impact_depth", "MaximumEvaporationImpactDepth", .None},
	{"max_percolation_rate", "MaxPercolationRate", .None},
	{"moisture_init_value", "MoistureInitValue", .None},
	{"max_potential_evapotranspiration", "MaxPotentialEvapotranspiration", .None},
	{"use_pond_evaporation_by_coverage", "PondEvaporationByCoverage", .None},
	{"use_pond_evaporation_by_coverage", "pond_evaporation_by_coverage", .None},
	{"use_infiltration_by_depth", "InfiltrationByDepth", .None},
	{"use_infiltration_by_depth", "infiltration_by_depth", .None},
	{"use_water_as_rates", "use_water_as_rates", .None},
	{"infiltration_depth", "InfiltrationDepth", .None},
	{"use_dual_kc_without_crop", "dual_kc_without_crop", .None},
	{"use_texture_kr", "texture_kr", .None},
	{"use_hermes_reducer_with_dual_kc", "hermes_reducer_with_dual_kc", .None},
}

@(rodata)
NAMES_SOIL_TEMPERATURE := [?]Name{
	{"n_tau", "NTau", .None},
	{"initial_surface_temperature", "InitialSurfaceTemperature", .None},
	{"base_temperature", "BaseTemperature", .None},
	{"quartz_density", "QuartzRawDensity", .None},
	{"quartz_density", "quartz_raw_density", .None},
	{"air_density", "DensityAir", .None},
	{"air_density", "density_air", .None},
	{"water_density", "DensityWater", .None},
	{"water_density", "density_water", .None},
	{"humus_density", "DensityHumus", .None},
	{"humus_density", "density_humus", .None},
	{"specific_heat_capacity_air", "SpecificHeatCapacityAir", .None},
	{"specific_heat_capacity_quartz", "SpecificHeatCapacityQuartz", .None},
	{"specific_heat_capacity_water", "SpecificHeatCapacityWater", .None},
	{"specific_heat_capacity_humus", "SpecificHeatCapacityHumus", .None},
	{"soil_albedo", "SoilAlbedo", .None},
	{"soil_moisture", "SoilMoisture", .None},
}

@(rodata)
NAMES_SOIL_TRANSPORT := [?]Name{
	{"dispersion_length", "DispersionLength", .None},
	{"ad", "AD", .None},
	{"diffusion_coefficient_standard", "DiffusionCoefficientStandard", .None},
}

@(rodata)
NAMES_SOIL_ORGANIC := [?]Name{
	{"som_slow_decomposition_coeff_standard", "SOM_SlowDecCoeffStandard", .None},
	{"som_slow_decomposition_coeff_standard", "som_slow_dec_coeff_standard", .None},
	{"som_fast_decomposition_coeff_standard", "SOM_FastDecCoeffStandard", .None},
	{"som_fast_decomposition_coeff_standard", "som_fast_dec_coeff_standard", .None},
	{"smb_slow_maint_rate_standard", "SMB_SlowMaintRateStandard", .None},
	{"smb_fast_maint_rate_standard", "SMB_FastMaintRateStandard", .None},
	{"smb_slow_death_rate_standard", "SMB_SlowDeathRateStandard", .None},
	{"smb_fast_death_rate_standard", "SMB_FastDeathRateStandard", .None},
	{"smb_utilization_efficiency", "SMB_UtilizationEfficiency", .None},
	{"som_slow_utilization_efficiency", "SOM_SlowUtilizationEfficiency", .None},
	{"som_fast_utilization_efficiency", "SOM_FastUtilizationEfficiency", .None},
	{"aom_slow_utilization_efficiency", "AOM_SlowUtilizationEfficiency", .None},
	{"aom_fast_utilization_efficiency", "AOM_FastUtilizationEfficiency", .None},
	{"aom_fast_max_c_to_n", "AOM_FastMaxC_to_N", .None},
	{"part_som_fast_to_som_slow", "PartSOM_Fast_to_SOM_Slow", .None},
	{"part_smb_slow_to_som_fast", "PartSMB_Slow_to_SOM_Fast", .None},
	{"part_smb_fast_to_som_fast", "PartSMB_Fast_to_SOM_Fast", .None},
	{"part_som_to_smb_slow", "PartSOM_to_SMB_Slow", .None},
	{"part_som_to_smb_fast", "PartSOM_to_SMB_Fast", .None},
	{"cn_ratio_smb", "CN_Ratio_SMB", .None},
	{"limit_clay_effect", "LimitClayEffect", .None},
	{"q10_factor", "QTenFactor", .None},
	{"q10_factor", "q_ten_factor", .None},
	{"temperature_decomposition_optimal", "TempDecOptimal", .None},
	{"temperature_decomposition_optimal", "temp_dec_optimal", .None},
	{"moisture_decomposition_optimal", "MoistureDecOptimal", .None},
	{"moisture_decomposition_optimal", "moisture_dec_optimal", .None},
	{"ammonia_oxidation_rate_coeff_standard", "AmmoniaOxidationRateCoeffStandard", .None},
	{"nitrite_oxidation_rate_coeff_standard", "NitriteOxidationRateCoeffStandard", .None},
	{"transport_rate_coeff", "TransportRateCoeff", .None},
	{"specific_anaerobic_denitrification", "SpecAnaerobDenitrification", .None},
	{"specific_anaerobic_denitrification", "spec_anaerob_denitrification", .None},
	{"immobilization_rate_coeff_no3", "ImmobilisationRateCoeffNO3", .None},
	{"immobilization_rate_coeff_no3", "immobilisation_rate_coeff_no3", .None},
	{"immobilization_rate_coeff_nh4", "ImmobilisationRateCoeffNH4", .None},
	{"immobilization_rate_coeff_nh4", "immobilisation_rate_coeff_nh4", .None},
	{"denit1", "Denit1", .None},
	{"denit2", "Denit2", .None},
	{"denit3", "Denit3", .None},
	{"hydrolysis_km", "HydrolysisKM", .None},
	{"activation_energy", "ActivationEnergy", .None},
	{"hydrolysis_p1", "HydrolysisP1", .None},
	{"hydrolysis_p2", "HydrolysisP2", .None},
	{"atmospheric_resistance", "AtmosphericResistance", .None},
	{"n2o_production_rate", "N2OProductionRate", .None},
	{"inhibitor_nh3", "Inhibitor_NH3", .None},
	{"max_mineralization_depth", "MaxMineralisationDepth", .None},
	{"max_mineralization_depth", "max_mineralisation_depth", .None},
	{"use_kaiteew_temperature_on_decomposition", "__enable_kaiteew_TempOnDecompostion__", .None},
	{"use_kaiteew_temperature_on_decomposition", "enable_kaiteew_temp_on_decompostion", .None},
	{"use_kaiteew_temperature_on_decomposition", "enable_kaiteew_temperature_on_decomposition", .None},
	{"use_kaiteew_moisture_on_decomposition", "__enable_kaiteew_MoistOnDecompostion__", .None},
	{"use_kaiteew_moisture_on_decomposition", "enable_kaiteew_moist_on_decompostion", .None},
	{"use_kaiteew_moisture_on_decomposition", "enable_kaiteew_moisture_on_decomposition", .None},
	{"use_kaiteew_clay_on_decomposition", "__enable_kaiteew_ClayOnDecompostion__", .None},
	{"use_kaiteew_clay_on_decomposition", "enable_kaiteew_clay_on_decompostion", .None},
	{"use_kaiteew_clay_on_decomposition", "enable_kaiteew_clay_on_decomposition", .None},
	{"use_mineral_n_as_rates", "MineralNAsRates", .None},
	{"use_mineral_n_as_rates", "mineral_n_as_rates", .None},
	{"stics", "stics", .Stics},
}

@(rodata)
NAMES_STICS := [?]Name{
	{"use_n2o", "use_n2o", .None},
	{"use_nit", "use_nit", .None},
	{"use_denit", "use_denit", .None},
	{"code_vnit", "code_vnit", .None},
	{"code_tnit", "code_tnit", .None},
	{"code_rationit", "code_rationit", .None},
	{"code_hourly_wfps_nit", "code_hourly_wfps_nit", .None},
	{"code_pdenit", "code_pdenit", .None},
	{"code_ratiodenit", "code_ratiodenit", .None},
	{"code_hourly_wfps_denit", "code_hourly_wfps_denit", .None},
	{"hminn", "hminn", .None},
	{"hoptn", "hoptn", .None},
	{"phminnit", "pHminnit", .None},
	{"phminnit", "ph_min_nit", .None},
	{"phmaxnit", "pHmaxnit", .None},
	{"phmaxnit", "ph_max_nit", .None},
	{"nh4_min", "nh4_min", .None},
	{"phminden", "pHminden", .None},
	{"phminden", "ph_min_den", .None},
	{"phmaxden", "pHmaxden", .None},
	{"phmaxden", "ph_max_den", .None},
	{"wfpsc", "wfpsc", .None},
	{"tdenitopt_gauss", "tdenitopt_gauss", .None},
	{"scale_tdenitopt", "scale_tdenitopt", .None},
	{"kd", "Kd", .None},
	{"k_desat", "k_desat", .None},
	{"fnx", "fnx", .None},
	{"vnitmax", "vnitmax", .None},
	{"kamm", "Kamm", .None},
	{"tnitmin", "tnitmin", .None},
	{"tnitopt", "tnitopt", .None},
	{"tnitop2", "tnitop2", .None},
	{"tnitmax", "tnitmax", .None},
	{"tnitopt_gauss", "tnitopt_gauss", .None},
	{"scale_tnitopt", "scale_tnitopt", .None},
	{"rationit", "rationit", .None},
	{"organic_carbon_min_pdenit", "cmin_pdenit", .None},
	{"organic_carbon_max_pdenit", "cmax_pdenit", .None},
	{"min_pdenit", "min_pdenit", .None},
	{"max_pdenit", "max_pdenit", .None},
	{"ratiodenit", "ratiodenit", .None},
	{"profdenit", "profdenit", .None},
	{"vpotdenit", "vpotdenit", .None},
}

@(rodata)
NAMES_MODULE_CONFIG := [?]Name{
	{"module", "impl", .None},
}

@(rodata)
NAMES_CULTIVATION_METHOD := [?]Name{
	{"custom_id", "customId", .None},
	{"name", "name", .None},
	{"can_be_skipped", "can-be-skipped", .None},
	{"is_cover_crop", "is-cover-crop", .None},
	{"repeat", "repeat", .None},
}

@(rodata)
NAMES_WORKSTEP := [?]Name{
	{"date", "date", .None},
	{"days", "days", .None},
	{"after", "after", .None},
	{"run_at_start_of_day", "runAtStartOfDay", .None},
	{"at", "at", .None},
}

@(rodata)
NAMES_SOWING := [?]Name{
	{"plant_density", "PlantDensity", .None},
	{"initial_kcb", "initialKcb", .None},
}

@(rodata)
NAMES_TRANSPLANT := [?]Name{
	{"plant_density", "PlantDensity", .None},
	{"initial_kcb", "initialKcb", .None},
	{"initial_temperature_sum", "initialTemperatureSum", .None},
	{"initial_root_biomass", "initialRootBiomass", .None},
	{"initial_leaf_biomass", "initialLeafBiomass", .None},
	{"initial_shoot_biomass", "initialShootBiomass", .None},
	{"initial_lai", "initialLAI", .None},
	{"post_transplant_delay", "postTransplantDelay", .None},
	{"initial_stage", "initialStage", .None},
}

@(rodata)
NAMES_AUTOMATIC_SOWING := [?]Name{
	{"plant_density", "PlantDensity", .None},
	{"initial_kcb", "initialKcb", .None},
	{"earliest_date", "earliest-date", .None},
	{"latest_date", "latest-date", .None},
	{"min_temperature", "min-temp", .None},
	{"min_temperature", "min_temp_threshold", .None},
	{"days_in_temperature_window", "days-in-temp-window", .None},
	{"days_in_temperature_window", "days_in_temp_window", .None},
	{"min_asw", "min-%-asw", .None},
	{"min_asw", "min_percent_asw", .None},
	{"max_asw", "max-%-asw", .None},
	{"max_asw", "max_percent_asw", .None},
	{"max_precip_3_days", "max-3d-precip", .None},
	{"max_precip_3_days", "max_3day_precip_sum", .None},
	{"max_precip_current_day", "max-curr-day-precip", .None},
	{"max_precip_current_day", "max_current_day_precip_sum", .None},
	{"temperature_sum_above_base", "temp-sum-above-base-temp", .None},
	{"temperature_sum_above_base", "temp_sum_above_base_temp", .None},
	{"base_temperature", "base-temp", .None},
	{"base_temperature", "base_temp", .None},
	{"avg_soil_temperature", "avg-soil-temp", .Avg_Soil_Temp},
	{"avg_soil_temperature", "avg_soil_temp", .Avg_Soil_Temp},
}

@(rodata)
NAMES_HARVEST := [?]Name{
	{"layer", "incorporateIntoLayerNo", .None},
	{"layer", "incorporate_into_layer_no", .None},
	{"export", "exported", .None},
	{"optimize_carbon_conservation", "opt-carbon-conservation", .None},
	{"optimize_carbon_conservation", "opt_carbon_conservation", .None},
	{"crop_impact_on_humus_balance", "crop-impact-on-humus-balance", .None},
	{"residue_heq", "residue-heq", .None},
	{"organic_fertilizer_heq", "organic-fertilizer-heq", .None},
	{"max_residue_recover_fraction", "max-residue-recover-fraction", .None},
	{"leaf", "Leaf", .Harvest_Organ},
	{"shoot", "Shoot", .Harvest_Organ},
	{"fruit", "Fruit", .Harvest_Organ},
	{"struct", "Struct", .Harvest_Organ},
	{"sugar", "Sugar", .Harvest_Organ},
	{"crop_usage", "crop-usage", .None},
}

@(rodata)
NAMES_AUTOMATIC_HARVEST := [?]Name{
	{"layer", "incorporateIntoLayerNo", .None},
	{"layer", "incorporate_into_layer_no", .None},
	{"export", "exported", .None},
	{"optimize_carbon_conservation", "opt-carbon-conservation", .None},
	{"optimize_carbon_conservation", "opt_carbon_conservation", .None},
	{"crop_impact_on_humus_balance", "crop-impact-on-humus-balance", .None},
	{"residue_heq", "residue-heq", .None},
	{"organic_fertilizer_heq", "organic-fertilizer-heq", .None},
	{"max_residue_recover_fraction", "max-residue-recover-fraction", .None},
	{"leaf", "Leaf", .Harvest_Organ},
	{"shoot", "Shoot", .Harvest_Organ},
	{"fruit", "Fruit", .Harvest_Organ},
	{"struct", "Struct", .Harvest_Organ},
	{"sugar", "Sugar", .Harvest_Organ},
	{"crop_usage", "crop-usage", .None},
	{"latest_date", "latest-date", .None},
	{"min_asw", "min-%-asw", .None},
	{"min_asw", "min_percent_asw", .None},
	{"max_asw", "max-%-asw", .None},
	{"max_asw", "max_percent_asw", .None},
	{"max_precip_3_days", "max-3d-precip-sum", .None},
	{"max_precip_3_days", "max_3day_precip_sum", .None},
	{"max_precip_current_day", "max-curr-day-precip", .None},
	{"max_precip_current_day", "max_current_day_precip_sum", .None},
	{"harvest_time", "harvest-time", .None},
}

@(rodata)
NAMES_CUTTING := [?]Name{
	{"max_assimilation_rate_after_cut", "cut-max-assimilation-rate", .None},
	{"max_assimilation_rate_after_cut", "cut_max_assimilation_rate_fraction", .None},
	{"export", "export", .None},
	// the per-organ shares; today's "export": {"leaf": 80} (percent), the
	// converter moves it here as [80, "%"]
	{"export_shares", "export_shares", .None},
	{"organs", "organs", .None},
}

@(rodata)
NAMES_MINERAL_FERTILIZATION := [?]Name{
	{"fertilizer", "partition", .Mineral_Fertilizer},
	{"amount", "amount", .None},
	{"layer", "atLayer", .None},
	{"layer", "at_layer", .None},
	{"depth", "depth", .None},
}

@(rodata)
NAMES_N_DEMAND_FERTILIZATION := [?]Name{
	{"fertilizer", "partition", .Mineral_Fertilizer},
	{"n_demand", "N-demand", .None},
	{"depth", "depth", .None},
	{"stage", "stage", .None},
}

@(rodata)
NAMES_ORGANIC_FERTILIZATION := [?]Name{
	{"fertilizer", "parameters", .Organic_Fertilizer},
	{"amount", "amount", .None},
	{"layer", "incorporateIntoLayerNo", .None},
	{"layer", "incorporate_into_layer_no", .None},
	{"incorporate", "incorporation", .None},
}

@(rodata)
NAMES_TILLAGE := [?]Name{
	{"depth", "depth", .None},
}

@(rodata)
NAMES_IRRIGATION_WORKSTEP := [?]Name{
	{"parameters", "parameters", .Irrigation},
	{"amount", "amount", .None},
	{"layer", "atLayer", .None},
	{"layer", "at_layer", .None},
	{"depth", "depth", .None},
}

@(rodata)
NAMES_AUTOMATIC_IRRIGATION := [?]Name{
	{"parameters", "parameters", .Auto_Irrigation},
	{"start_stage", "startStage", .None},
	{"end_stage", "endStage", .None},
	{"irrigate_when_crop", "irrigateWhenCrop", .None},
	{"irrigate_when_crop", "irrigateCrop", .None},
}

@(rodata)
NAMES_SET_VALUE := [?]Name{
	{"output_id", "var", .None},
	{"value", "value", .None},
}

@(rodata)
NAMES_SAVE_STATE := [?]Name{
	{"path", "path", .None},
	{"to_json", "toJson", .None},
	{"no_of_previous_days_serialized_climate_data", "noOfPreviousDaysSerializedClimateData", .None},
}

@(rodata)
NAMES_CSV_OPTIONS := [?]Name{
	{"separator", "csv-separator", .None},
	{"column_names", "header", .None},
	{"data_start_line", "line-no-of-data-start", .None},
	{"data_start_line", "line_no_of_data_start", .None},
	{"header_lines", "no-of-climate-file-header-lines", .None},
	{"header_lines", "no_of_header_lines", .None},
	{"header_line", "line-no-of-header-line", .None},
	{"header_line", "line_no_of_header_line", .None},
	{"data_end_line", "line-no-of-data-end", .None},
	{"data_end_line", "line_no_of_data_end", .None},
	{"units_line", "line-no-of-units-line", .None},
	{"units_line", "line_no_of_units_line", .None},
	{"decimal_separator", "decimal-separator", .None},
	{"missing_values", "missing-values", .None},
}

@(rodata)
NAMES_SERIALIZED_STATE := [?]Name{
	{"load", "load", .Serialized_Load},
	{"save", "save", .Serialized_Save},
}

@(rodata)
NAMES_SERIALIZED_LOAD := [?]Name{
	{"at_start", "atStart", .None},
	{"from_json", "fromJson", .None},
	{"path", "path", .None},
	{"model_only", "modelOnly", .None},
}

@(rodata)
NAMES_SERIALIZED_SAVE := [?]Name{
	{"at_end", "atEnd", .None},
	{"at", "at", .None},
	{"to_json", "toJson", .None},
	{"path", "path", .None},
	{"no_of_previous_days_serialized_climate_data", "noOfPreviousDaysSerializedClimateData", .None},
}

@(rodata)
NAMES_AVG_SOIL_TEMP := [?]Name{
	{"depth", "depth", .None},
	{"days", "days", .None},
	{"min_temperature", "Tavg", .None},
	{"min_temperature", "tavg", .None},
}

@(rodata)
NAMES_MODULES := [?]Name{
	{"plugins", "Plugins", .None},
	{"soil_temperature", "SoilTemperature", .Module_Config},
	{"evapotranspiration", "Evapotranspiration", .Module_Config},
	{"soil_temperature_drivers", "SoilTemperatureDrivers", .None},
	{"evapotranspiration_drivers", "EvapotranspirationDrivers", .None},
}

// a Harvest's per-organ object ({"leaf": {"export_share": 0.8}})
@(rodata)
NAMES_HARVEST_ORGAN := [?]Name{
	{"export_share", "export", .None},
	{"export_share", "export_percentage", .None},
}

// Old names whose values are in percent where the new name's are fractions
// (to_new, the converter and format 2's reader give them as [value, "%"])
@(rodata)
OLD_NAMES_IN_PERCENT := [?]struct {
	kind: Names_Kind,
	old:  string,
}{
	{.Soil_Layer, "SoilMoisturePercentFC"},
	{.Soil_Layer, "moisture_percent_fc"},
	{.Soil_Layer, "SoilOrganicCarbon"},
	{.Stics, "cmin_pdenit"},
	{.Stics, "cmax_pdenit"},
	{.Harvest_Organ, "export"},
	{.Harvest_Organ, "export_percentage"},
	{.Automatic_Sowing, "min-%-asw"},
	{.Automatic_Sowing, "min_percent_asw"},
	{.Automatic_Sowing, "max-%-asw"},
	{.Automatic_Sowing, "max_percent_asw"},
	{.Automatic_Harvest, "min-%-asw"},
	{.Automatic_Harvest, "min_percent_asw"},
	{.Automatic_Harvest, "max-%-asw"},
	{.Automatic_Harvest, "max_percent_asw"},
	{.Cutting, "cut-max-assimilation-rate"},
	{.Cutting, "cut_max_assimilation_rate_fraction"},
	{.Auto_Irrigation, "set_to_%nFC"},
	{.Auto_Irrigation, "percent_nfc"},
	{.Auto_Irrigation, "trigger_if_nFC_below_%"},
}

// The workstep types and the kinds of their objects; OLD_WORKSTEP_TYPES:
// today's other names (the converter writes the new one, format 2 warns).
@(rodata)
WORKSTEP_TYPES := [?]struct {
	type: string,
	kind: Names_Kind,
}{
	{"Sowing", .Sowing},
	{"Transplant", .Transplant},
	{"AutomaticSowing", .Automatic_Sowing},
	{"Harvest", .Harvest},
	{"AutomaticHarvest", .Automatic_Harvest},
	{"Cutting", .Cutting},
	{"MineralFertilization", .Mineral_Fertilization},
	{"NDemandFertilization", .N_Demand_Fertilization},
	{"OrganicFertilization", .Organic_Fertilization},
	{"Tillage", .Tillage},
	{"Irrigation", .Irrigation_Workstep},
	{"AutomaticIrrigation", .Automatic_Irrigation},
	{"SetValue", .Set_Value},
	{"SaveState", .Save_State},
}

@(rodata)
OLD_WORKSTEP_TYPES := [?]struct {
	old, new: string,
}{
	{"Seed", "Sowing"},
	{"MineralFertiliserApplication", "MineralFertilization"},
	{"OrganicFertiliserApplication", "OrganicFertilization"},
	{"TillageApplication", "Tillage"},
	{"IrrigationApplication", "Irrigation"},
	{"SaveMonicaState", "SaveState"},
}

// A workstep type -> its new name and the kind of its object (.None: unknown);
// is_old: an old name.
workstep_type :: proc(type: string) -> (new: string, kind: Names_Kind, is_old: bool) {
	new = type
	for o in OLD_WORKSTEP_TYPES {
		if o.old == type {
			new, is_old = o.new, true
			break
		}
	}
	for t in WORKSTEP_TYPES {
		if t.type == new {
			return new, t.kind, is_old
		}
	}
	return type, .None, false
}

names_of :: proc(kind: Names_Kind) -> []Name {
	#partial switch kind {
	case .Site:
		return NAMES_SITE[:]
	case .Soil_Layer:
		return NAMES_SOIL_LAYER[:]
	case .Simulation:
		return NAMES_SIMULATION[:]
	case .Auto_Irrigation:
		return NAMES_AUTO_IRRIGATION[:]
	case .Irrigation:
		return NAMES_IRRIGATION[:]
	case .NMin_Application:
		return NAMES_NMIN_APPLICATION[:]
	case .Mineral_Fertilizer:
		return NAMES_MINERAL_FERTILIZER[:]
	case .Organic_Fertilizer:
		return NAMES_ORGANIC_FERTILIZER[:]
	case .Crop_Residue:
		return NAMES_CROP_RESIDUE[:]
	case .Species:
		return NAMES_SPECIES[:]
	case .Cultivar:
		return NAMES_CULTIVAR[:]
	case .Yield_Component:
		return NAMES_YIELD_COMPONENT[:]
	case .Crop_Module:
		return NAMES_CROP_MODULE[:]
	case .Environment:
		return NAMES_ENVIRONMENT[:]
	case .Soil_Moisture:
		return NAMES_SOIL_MOISTURE[:]
	case .Soil_Temperature:
		return NAMES_SOIL_TEMPERATURE[:]
	case .Soil_Transport:
		return NAMES_SOIL_TRANSPORT[:]
	case .Soil_Organic:
		return NAMES_SOIL_ORGANIC[:]
	case .Stics:
		return NAMES_STICS[:]
	case .Module_Config:
		return NAMES_MODULE_CONFIG[:]
	case .Cultivation_Method:
		return NAMES_CULTIVATION_METHOD[:]
	case .Workstep:
		return NAMES_WORKSTEP[:]
	case .Sowing:
		return NAMES_SOWING[:]
	case .Transplant:
		return NAMES_TRANSPLANT[:]
	case .Automatic_Sowing:
		return NAMES_AUTOMATIC_SOWING[:]
	case .Harvest:
		return NAMES_HARVEST[:]
	case .Automatic_Harvest:
		return NAMES_AUTOMATIC_HARVEST[:]
	case .Cutting:
		return NAMES_CUTTING[:]
	case .Mineral_Fertilization:
		return NAMES_MINERAL_FERTILIZATION[:]
	case .N_Demand_Fertilization:
		return NAMES_N_DEMAND_FERTILIZATION[:]
	case .Organic_Fertilization:
		return NAMES_ORGANIC_FERTILIZATION[:]
	case .Tillage:
		return NAMES_TILLAGE[:]
	case .Irrigation_Workstep:
		return NAMES_IRRIGATION_WORKSTEP[:]
	case .Automatic_Irrigation:
		return NAMES_AUTOMATIC_IRRIGATION[:]
	case .Set_Value:
		return NAMES_SET_VALUE[:]
	case .Save_State:
		return NAMES_SAVE_STATE[:]
	case .Csv_Options:
		return NAMES_CSV_OPTIONS[:]
	case .Serialized_State:
		return NAMES_SERIALIZED_STATE[:]
	case .Serialized_Load:
		return NAMES_SERIALIZED_LOAD[:]
	case .Serialized_Save:
		return NAMES_SERIALIZED_SAVE[:]
	case .Avg_Soil_Temp:
		return NAMES_AVG_SOIL_TEMP[:]
	case .Modules:
		return NAMES_MODULES[:]
	case .Intercropping:
		return NAMES_INTERCROPPING[:]
	case .Harvest_Organ:
		return NAMES_HARVEST_ORGAN[:]
	}
	return nil
}

// Old names whose true/false means the opposite of the new name's (a negative
// name turned around, docs/CONVENTIONS.md §2) - to_new, the converter and format 2's
// reader invert their value
@(rodata)
OLD_NAMES_INVERTED := [?]struct {
	kind: Names_Kind,
	old:  string,
}{
	{.Crop_Module, "__disable_daily_root_biomass_to_soil__"},
	{.Crop_Module, "disable_daily_root_biomass_to_soil"},
}
