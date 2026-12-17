// Tranche 3b of the src/core/monica-parameters.{h,cpp} port: SpeciesParameters,
// CultivarParameters, CropParameters.
package params

import jx "../../support/jsonx"
import "../names"
import tl "../../support/tools"
import "core:fmt"
import "core:strings"

// ---------------------------------------------------------------------------
// SpeciesParameters
// ---------------------------------------------------------------------------

// C++: struct monica::SpeciesParameters
Species_Parameters :: struct {
	name:                                        string,
	carboxylation_pathway:                       int `unit:"" unit_guess:"high"`, // old TEMPTYP
	default_radiation_use_efficiency:            f64 `unit:"kgCO2 ha-1 h-1 J-1 m2 s" unit_guess:"low"`,
	part_biological_n_fixation:                  f64 `unit:"0-1" unit_guess:"high"`,
	initial_kc_factor:                           f64 `unit:"1" unit_guess:"high"`, // old Kcini
	luxury_n_coeff:                              f64 `unit:"1" unit_guess:"medium"`,
	max_crop_diameter:                           f64 `unit:"m" unit_guess:"high"`,
	stage_at_max_height:                         f64 `unit:"" unit_guess:"high"`,
	stage_at_max_diameter:                       f64 `unit:"" unit_guess:"high"`,
	minimum_n_concentration:                     f64 `unit:"kgN kgDM-1" unit_guess:"medium"`,
	minimum_temperature_for_assimilation:        f64 `unit:"°C" unit_guess:"high"`, // old MINTMP
	optimum_temperature_for_assimilation:        f64 `unit:"°C" unit_guess:"high"`,
	maximum_temperature_for_assimilation:        f64 `unit:"°C" unit_guess:"high"`,
	n_concentration_aboveground_biomass:         f64 `unit:"kgN kgDM-1" unit_guess:"high"`, // initial value of old GEHOB
	n_concentration_b0:                          f64 `unit:"1" unit_guess:"medium"`,
	n_concentration_pn:                          f64 `unit:"1" unit_guess:"medium"`,
	n_concentration_root:                        f64 `unit:"kgN kgDM-1" unit_guess:"high"`, // initial value to WUGEH
	development_acceleration_by_nitrogen_stress: int `unit:"" unit_guess:"high"`,
	field_condition_modifier:                    f64 `unit:"1" unit_guess:"high"`,
	assimilate_reallocation:                     f64 `unit:"0-1" unit_guess:"medium"`,
	base_temperature:                            [dynamic]f64 `unit:"°C" unit_guess:"high"`, // old BAS
	organ_maintenance_respiration:               [dynamic]f64 `unit:"kgCH2O kgDM-1 d-1" unit_guess:"medium" index:"root,leaf,shoot,fruit,struct,sugar"`, // old MAIRT
	organ_growth_respiration:                    [dynamic]f64 `unit:"kgCH2O kgDM-1" unit_guess:"medium" index:"root,leaf,shoot,fruit,struct,sugar"`, // old MAIRT
	stage_max_root_n_concentration:              [dynamic]f64 `unit:"kgN kgDM-1" unit_guess:"medium"`, // old WGMAX
	initial_organ_biomass:                       [dynamic]f64 `unit:"kgDM ha-1" unit_guess:"high"`,
	critical_oxygen_content:                     [dynamic]f64 `unit:"m3 m-3" unit_guess:"medium"`, // old LUKRIT
	stage_mobilization_from_storage_coeff:       [dynamic]f64 `unit:"0-1" unit_guess:"medium"`,
	aboveground_organ:                           [dynamic]bool, // old KOMP
	storage_organ:                               [dynamic]bool,
	sampling_depth:                              f64 `unit:"m" unit_guess:"high"`,
	target_n_sampling_depth:                     f64 `unit:"kgN ha-1" unit_guess:"high"`,
	target_n30:                                  f64 `unit:"kgN ha-1" unit_guess:"high"`,
	max_n_uptake_parameter:                      f64 `unit:"kgN m-1 d-1" unit_guess:"medium"`,
	root_distribution_parameter:                 f64 `unit:"1" unit_guess:"low"`,
	plant_density:                               int `unit:"plants m-2"`,
	root_growth_lag:                             f64 `unit:"°C d" unit_guess:"medium"`,
	minimum_temperature_root_growth:             f64 `unit:"°C" unit_guess:"high"`,
	initial_rooting_depth:                       f64 `unit:"m" unit_guess:"high"`,
	root_penetration_rate:                       f64 `unit:"m °C-1 d-1" unit_guess:"medium"`,
	root_form_factor:                            f64 `unit:"m-1"`, // multiplies a depth in m (crop_root_system.odin)
	specific_root_length:                        f64 `unit:"m g-1" unit_guess:"medium"`,
	stage_after_cut:                             int `unit:"" unit_guess:"high"`, // stage number is zero-based
	limiting_temperature_heat_stress:            f64 `unit:"°C" unit_guess:"high"`,
	cutting_delay:                               int `unit:"d" unit_guess:"high"`,
	drought_impact_on_fertility_factor:          f64 `unit:"1" unit_guess:"medium"`,
	ef_mono:                                     f64 `unit:"ug gDW-1 h-1" unit_guess:"high"`, // [ug gDW-1 h-1] Monoterpenes emitted right after synthesis
	ef_monos:                                    f64 `unit:"ug gDW-1 h-1" unit_guess:"high"`, // [ug gDW-1 h-1] Monoterpenes stored then emitted
	ef_iso:                                      f64 `unit:"ug gDW-1 h-1" unit_guess:"high"`, // Isoprene emission factor
	vcmax25:                                     f64 `unit:"umol m-2 s-1" unit_guess:"high"`, // max RubP saturated rate of carboxylation at 25oC (umol m-2 s-1)
	aekc:                                        f64 `unit:"J mol-1" unit_guess:"high"`, // activation energy for Michaelis-Menten constant for CO2 (J mol-1)
	aeko:                                        f64 `unit:"J mol-1" unit_guess:"high"`, // activation energy for Michaelis-Menten constant for O2 (J mol-1)
	aevc:                                        f64 `unit:"J mol-1" unit_guess:"high"`, // activation energy for photosynthesis (J mol-1)
	kc25:                                        f64 `unit:"umol mol-1" unit_guess:"high"`, // Michaelis-Menten constant for CO2 at 25oC (umol mol-1 ubar-1)
	ko25:                                        f64 `unit:"mmol mol-1" unit_guess:"high"`, // Michaelis-Menten constant for O2 at 25oC (mmol mol-1 mbar-1)
	transition_stage_leaf_exp:                   int `unit:""`,
	dormancy_start_doy:                          int `unit:"" unit_guess:"high"`, // start dormancy of perennial crops at that DOY (0 = unset)
	dormancy_end_doy:                            int `unit:"" unit_guess:"high"`, // end dormancy, start accumulating temperature sums (0 = unset)
}

// C++ in-class initialisers
make_species_parameters :: proc() -> Species_Parameters {
	return Species_Parameters {
		field_condition_modifier = 1.0,
		ef_mono = 0.5,
		ef_monos = 0.5,
		aekc = 65800.0,
		aeko = 1400.0,
		aevc = 68800.0,
		kc25 = 460.0,
		ko25 = 330.0,
		transition_stage_leaf_exp = -1,
	}
}

// C++: Errors speciesparameters::merge(SpeciesParameters*, Json)
species_parameters_merge :: proc(sp: ^Species_Parameters, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Species, j)
	res := default_merge(sp, j, species_parameters_merge)

	jx.set_string_value(&sp.name, j, "name")
	jx.set_int_value(&sp.carboxylation_pathway, j, "carboxylation_pathway")
	jx.set_double_value(&sp.default_radiation_use_efficiency, j, "default_radiation_use_efficiency")
	jx.set_double_value(&sp.part_biological_n_fixation, j, "part_biological_n_fixation")
	jx.set_double_value(&sp.initial_kc_factor, j, "initial_kc_factor")
	jx.set_double_value(&sp.luxury_n_coeff, j, "luxury_n_coeff")
	jx.set_double_value(&sp.max_crop_diameter, j, "max_crop_diameter")
	jx.set_double_value(&sp.stage_at_max_height, j, "stage_at_max_height")
	jx.set_double_value(&sp.stage_at_max_diameter, j, "stage_at_max_diameter")
	jx.set_double_value(&sp.minimum_n_concentration, j, "minimum_n_concentration")
	jx.set_double_value(
		&sp.minimum_temperature_for_assimilation,
		j,
		"minimum_temperature_for_assimilation",
	)
	jx.set_double_value(
		&sp.optimum_temperature_for_assimilation,
		j,
		"optimum_temperature_for_assimilation",
	)
	jx.set_double_value(
		&sp.maximum_temperature_for_assimilation,
		j,
		"maximum_temperature_for_assimilation",
	)
	jx.set_double_value(
		&sp.n_concentration_aboveground_biomass,
		j,
		"n_concentration_aboveground_biomass",
	)
	jx.set_double_value(&sp.n_concentration_b0, j, "n_concentration_b0")
	jx.set_double_value(&sp.n_concentration_pn, j, "n_concentration_pn")
	jx.set_double_value(&sp.n_concentration_root, j, "n_concentration_root")
	jx.set_int_value(
		&sp.development_acceleration_by_nitrogen_stress,
		j,
		"development_acceleration_by_nitrogen_stress",
	)
	jx.set_double_value(&sp.field_condition_modifier, j, "field_condition_modifier")
	jx.set_double_value(&sp.assimilate_reallocation, j, "assimilate_reallocation")
	jx.set_double_vector(&sp.base_temperature, j, "base_temperature")
	jx.set_double_vector(&sp.organ_maintenance_respiration, j, "organ_maintenance_respiration")
	jx.set_double_vector(&sp.organ_growth_respiration, j, "organ_growth_respiration")
	jx.set_double_vector(&sp.stage_max_root_n_concentration, j, "stage_max_root_n_concentration")
	jx.set_double_vector(&sp.initial_organ_biomass, j, "initial_organ_biomass")
	jx.set_double_vector(&sp.critical_oxygen_content, j, "critical_oxygen_content")

	jx.set_double_vector(&sp.stage_mobilization_from_storage_coeff, j, "stage_mobilization_from_storage_coeff")
	if len(sp.stage_mobilization_from_storage_coeff) == 0 {
		resize(&sp.stage_mobilization_from_storage_coeff, len(sp.critical_oxygen_content))
	}

	jx.set_bool_vector(&sp.aboveground_organ, j, "aboveground_organ")
	jx.set_bool_vector(&sp.storage_organ, j, "storage_organ")
	jx.set_double_value(&sp.sampling_depth, j, "sampling_depth")
	jx.set_double_value(&sp.target_n_sampling_depth, j, "target_n_sampling_depth")
	jx.set_double_value(&sp.target_n30, j, "target_n30")
	jx.set_double_value(&sp.max_n_uptake_parameter, j, "max_n_uptake_parameter")
	jx.set_double_value(&sp.root_distribution_parameter, j, "root_distribution_parameter")
	jx.set_int_value(&sp.plant_density, j, "plant_density")
	jx.set_double_value(&sp.root_growth_lag, j, "root_growth_lag")
	jx.set_double_value(&sp.minimum_temperature_root_growth, j, "minimum_temperature_root_growth")
	jx.set_double_value(&sp.initial_rooting_depth, j, "initial_rooting_depth")
	jx.set_double_value(&sp.root_penetration_rate, j, "root_penetration_rate")
	jx.set_double_value(&sp.root_form_factor, j, "root_form_factor")
	jx.set_double_value(&sp.specific_root_length, j, "specific_root_length")
	jx.set_int_value(&sp.stage_after_cut, j, "stage_after_cut")
	if sp.stage_after_cut > 0 {
		sp.stage_after_cut -= 1
	}
	jx.set_double_value(&sp.limiting_temperature_heat_stress, j, "limiting_temperature_heat_stress")
	jx.set_int_value(&sp.cutting_delay, j, "cutting_delay")
	jx.set_double_value(
		&sp.drought_impact_on_fertility_factor,
		j,
		"drought_impact_on_fertility_factor",
	)

	jx.set_double_value(&sp.ef_mono, j, "ef_mono")
	jx.set_double_value(&sp.ef_monos, j, "ef_monos")
	jx.set_double_value(&sp.ef_iso, j, "ef_iso")
	jx.set_double_value(&sp.vcmax25, j, "vcmax25")
	jx.set_double_value(&sp.aekc, j, "aekc")
	jx.set_double_value(&sp.aevc, j, "aevc")
	jx.set_double_value(&sp.aeko, j, "aeko")
	jx.set_double_value(&sp.kc25, j, "kc25")
	jx.set_double_value(&sp.ko25, j, "ko25")

	jx.set_int_value(&sp.transition_stage_leaf_exp, j, "transition_stage_leaf_exp")
	jx.set_int_value(&sp.dormancy_start_doy, j, "dormancy_start_doy")
	jx.set_int_value(&sp.dormancy_end_doy, j, "dormancy_end_doy")

	return res
}

// C++: json11::Json speciesparameters::to_json(const SpeciesParameters*)
species_parameters_to_json :: proc(sp: ^Species_Parameters, a: Allocator) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("SpeciesParameters")},
		{"SpeciesName", jx.s(sp.name, a)},
		{"CarboxylationPathway", jx.i(sp.carboxylation_pathway)},
		{"DefaultRadiationUseEfficiency", jx.f(sp.default_radiation_use_efficiency)},
		{"PartBiologicalNFixation", jx.f(sp.part_biological_n_fixation)},
		{"InitialKcFactor", jx.f(sp.initial_kc_factor)},
		{"LuxuryNCoeff", jx.f(sp.luxury_n_coeff)},
		{"MaxCropDiameter", jx.f(sp.max_crop_diameter)},
		{"StageAtMaxHeight", jx.f(sp.stage_at_max_height)},
		{"StageAtMaxDiameter", jx.f(sp.stage_at_max_diameter)},
		{"MinimumNConcentration", jx.f(sp.minimum_n_concentration)},
		{"MinimumTemperatureForAssimilation", jx.f(sp.minimum_temperature_for_assimilation)},
		{"OptimumTemperatureForAssimilation", jx.f(sp.optimum_temperature_for_assimilation)},
		{"MaximumTemperatureForAssimilation", jx.f(sp.maximum_temperature_for_assimilation)},
		{"NConcentrationAbovegroundBiomass", jx.f(sp.n_concentration_aboveground_biomass)},
		{"NConcentrationB0", jx.f(sp.n_concentration_b0)},
		{"NConcentrationPN", jx.f(sp.n_concentration_pn)},
		{"NConcentrationRoot", jx.f(sp.n_concentration_root)},
		{
			"DevelopmentAccelerationByNitrogenStress",
			jx.i(sp.development_acceleration_by_nitrogen_stress),
		},
		{"FieldConditionModifier", jx.f(sp.field_condition_modifier)},
		{"AssimilateReallocation", jx.f(sp.assimilate_reallocation)},
		{"BaseTemperature", prim_arr_f64(sp.base_temperature[:], a)},
		{"OrganMaintenanceRespiration", prim_arr_f64(sp.organ_maintenance_respiration[:], a)},
		{"OrganGrowthRespiration", prim_arr_f64(sp.organ_growth_respiration[:], a)},
		{"StageMaxRootNConcentration", prim_arr_f64(sp.stage_max_root_n_concentration[:], a)},
		{"InitialOrganBiomass", prim_arr_f64(sp.initial_organ_biomass[:], a)},
		{"CriticalOxygenContent", prim_arr_f64(sp.critical_oxygen_content[:], a)},
		{"StageMobilFromStorageCoeff", prim_arr_f64(sp.stage_mobilization_from_storage_coeff[:], a)},
		{"AbovegroundOrgan", prim_arr_bool(sp.aboveground_organ[:], a)},
		{"StorageOrgan", prim_arr_bool(sp.storage_organ[:], a)},
		{"SamplingDepth", jx.f(sp.sampling_depth)},
		{"TargetNSamplingDepth", jx.f(sp.target_n_sampling_depth)},
		{"TargetN30", jx.f(sp.target_n30)},
		{"MaxNUptakeParam", jx.f(sp.max_n_uptake_parameter)},
		{"RootDistributionParam", jx.f(sp.root_distribution_parameter)},
		{"PlantDensity", jx.vu_int(sp.plant_density, "plants m-2", a)},
		{"RootGrowthLag", jx.f(sp.root_growth_lag)},
		{"MinimumTemperatureRootGrowth", jx.f(sp.minimum_temperature_root_growth)},
		{"InitialRootingDepth", jx.f(sp.initial_rooting_depth)},
		{"RootPenetrationRate", jx.f(sp.root_penetration_rate)},
		{"RootFormFactor", jx.f(sp.root_form_factor)},
		{"SpecificRootLength", jx.f(sp.specific_root_length)},
		{"StageAfterCut", jx.i(sp.stage_after_cut)},
		{"LimitingTemperatureHeatStress", jx.f(sp.limiting_temperature_heat_stress)},
		{"CuttingDelayDays", jx.i(sp.cutting_delay)},
		{"DroughtImpactOnFertilityFactor", jx.f(sp.drought_impact_on_fertility_factor)},
		{"EF_MONO", jx.vu(sp.ef_mono, "ug gDW-1 h-1", a)},
		{"EF_MONOS", jx.vu(sp.ef_monos, "ug gDW-1 h-1", a)},
		{"EF_ISO", jx.vu(sp.ef_iso, "ug gDW-1 h-1", a)},
		{"VCMAX25", jx.vu(sp.vcmax25, "umol m-2 s-1", a)},
		{"AEKC", jx.vu(sp.aekc, "J mol-1", a)},
		{"AEKO", jx.vu(sp.aeko, "J mol-1", a)},
		{"AEVC", jx.vu(sp.aevc, "J mol-1", a)},
		{"KC25", jx.vu(sp.kc25, "umol mol-1 ubar-1", a)},
		{"KO25", jx.vu(sp.ko25, "mmol mol-1 mbar-1", a)},
		{"TransitionStageLeafExp", jx.vu_int(sp.transition_stage_leaf_exp, "1-7", a)},
		{"DormancyStartDoy", jx.i(sp.dormancy_start_doy)},
		{"DormancyEndDoy", jx.i(sp.dormancy_end_doy)},
	)
}

// C++: size_t speciesparameters::numberOfDevelopmentalStages(const SpeciesParameters*)
species_parameters_number_of_developmental_stages :: proc(sp: ^Species_Parameters) -> int {
	return len(sp.base_temperature)
}

// C++: size_t speciesparameters::numberOfOrgans(const SpeciesParameters*) - old NRKOM
species_parameters_number_of_organs :: proc(sp: ^Species_Parameters) -> int {
	return len(sp.organ_growth_respiration)
}

// ---------------------------------------------------------------------------
// CultivarParameters
// ---------------------------------------------------------------------------

// C++: struct monica::CultivarParameters
Cultivar_Parameters :: struct {
	name:                                   string,
	description:                            string,
	is_perennial_crop:                      bool,
	max_assimilation_rate:                  f64 `unit:"kgCO2 ha-1 h-1" unit_guess:"high"`, // old MAXAMAX
	light_extinction_coefficient:           f64 `unit:"1" unit_guess:"high"`,
	max_crop_height:                        f64 `unit:"m"`,
	residue_n_ratio:                        f64 `unit:"1" unit_guess:"medium"`,
	lt50:                                   f64 `unit:"°C" unit_guess:"high"`,
	crop_height_p1:                         f64 `unit:"1" unit_guess:"medium"`,
	crop_height_p2:                         f64 `unit:"1" unit_guess:"medium"`,
	crop_specific_max_rooting_depth:        f64 `unit:"m"`, // old WUMAXPF
	assimilate_partitioning_coeff:          [dynamic][dynamic]f64 `unit:"0-1" unit_guess:"high"`, // old PRO
	organ_senescence_rate:                  [dynamic][dynamic]f64 `unit:"d-1" unit_guess:"medium"`, // old DEAD
	base_daylength:                         [dynamic]f64 `unit:"h"`, // old DLBAS
	optimum_temperature:                    [dynamic]f64 `unit:"°C"`,
	daylength_requirement:                  [dynamic]f64 `unit:"h"`, // old DEC
	drought_stress_threshold:               [dynamic]f64 `unit:"0-1" unit_guess:"high"`, // old DRYswell
	specific_leaf_area:                     [dynamic]f64 `unit:"ha kg-1"`, // old LAIFKT
	stage_kc_factor:                        [dynamic]f64 `unit:"1"`, // old Kc
	stage_temperature_sum:                  [dynamic]f64 `unit:"°C d"`, // old TSUM
	vernalization_requirement:              [dynamic]f64 `unit:"d" unit_guess:"high"`, // old VSCHWELL
	heat_sum_irrigation_start:              f64 `unit:"°C d" unit_guess:"high"`,
	heat_sum_irrigation_end:                f64 `unit:"°C d" unit_guess:"high"`,
	critical_temperature_heat_stress:       f64 `unit:"°C"`,
	begin_sensitive_phase_heat_stress:      f64 `unit:"°C d"`,
	end_sensitive_phase_heat_stress:        f64 `unit:"°C d"`,
	frost_hardening:                        f64 `unit:"1" unit_guess:"low"`,
	frost_dehardening:                      f64 `unit:"1" unit_guess:"low"`,
	low_temperature_exposure:               f64 `unit:"1" unit_guess:"low"`,
	respiratory_stress:                     f64 `unit:"1" unit_guess:"low"`,
	latest_harvest_doy:                     int `unit:"" unit_guess:"high"`,
	primary_yield_components:               [dynamic]Yield_Component,
	secondary_yield_components:             [dynamic]Yield_Component,
	cutting_components:                     [dynamic]Yield_Component,
	early_ref_leaf_exp:                     f64 `unit:"°C" unit_guess:"medium"`, // 12 = wheat (first guess)
	ref_leaf_exp:                           f64 `unit:"°C" unit_guess:"medium"`, // 20 = wheat, 22 = maize (first guess)
	min_development_temperature_wang_engel: f64 `unit:"°C" unit_guess:"high"`,
	opt_development_temperature_wang_engel: f64 `unit:"°C" unit_guess:"high"`,
	max_development_temperature_wang_engel: f64 `unit:"°C" unit_guess:"high"`,
	is_winter_crop:                         bool,
}

// C++ in-class initialisers
make_cultivar_parameters :: proc() -> Cultivar_Parameters {
	return Cultivar_Parameters {
		light_extinction_coefficient = 0.8,
		latest_harvest_doy = -1,
		early_ref_leaf_exp = 12.0,
		ref_leaf_exp = 20.0,
	}
}

// C++: Errors cultivarparameters::merge(CultivarParameters*, Json)
cultivar_parameters_merge :: proc(cp: ^Cultivar_Parameters, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Cultivar, j)
	res := default_merge(cp, j, cultivar_parameters_merge)

	merge_yield_components :: proc(arr: jx.Value) -> [dynamic]Yield_Component {
		ycs := make([dynamic]Yield_Component, 0, context.allocator)
		for jyc in jx.array_items(arr) {
			yc := make_yield_component()
			_ = yield_component_merge(&yc, jyc)
			append(&ycs, yc)
		}
		return ycs
	}

	if jx.is_array(jx.get(j, "primary_yield_components")) {
		cp.primary_yield_components = merge_yield_components(
			jx.get(j, "primary_yield_components"),
		)
	} else {
		tl.append_errorf(
			&res,
			"Couldn't read 'OrganIdsForPrimaryYield' key from JSON object:\n%s",
			jx.dump(j),
		)
	}

	if jx.is_array(jx.get(j, "secondary_yield_components")) {
		cp.secondary_yield_components = merge_yield_components(
			jx.get(j, "secondary_yield_components"),
		)
	} else {
		tl.append_errorf(
			&res,
			"Couldn't read 'OrganIdsForSecondaryYield' key from JSON object:\n%s",
			jx.dump(j),
		)
	}

	if jx.is_array(jx.get(j, "cutting_components")) {
		cp.cutting_components = merge_yield_components(jx.get(j, "cutting_components"))
	} else {
		tl.append_warningf(
			&res,
			"Couldn't read 'OrganIdsForCutting' key from JSON object:\n%s",
			jx.dump(j),
		)
	}

	jx.set_string_value(&cp.name, j, "name")
	jx.set_string_value(&cp.description, j, "description")
	jx.set_bool_value(&cp.is_perennial_crop, j, "is_perennial_crop")
	jx.set_double_value(&cp.max_assimilation_rate, j, "max_assimilation_rate")
	jx.set_double_value(&cp.light_extinction_coefficient, j, "light_extinction_coefficient")
	jx.set_double_value(&cp.max_crop_height, j, "max_crop_height")
	jx.set_double_value(&cp.residue_n_ratio, j, "residue_n_ratio")
	jx.set_double_value(&cp.lt50, j, "lt50")
	jx.set_double_value(&cp.crop_height_p1, j, "crop_height_p1")
	jx.set_double_value(&cp.crop_height_p2, j, "crop_height_p2")
	jx.set_double_value(&cp.crop_specific_max_rooting_depth, j, "crop_specific_max_rooting_depth")
	jx.set_double_vector(&cp.base_daylength, j, "base_daylength")
	jx.set_double_vector(&cp.optimum_temperature, j, "optimum_temperature")
	jx.set_double_vector(&cp.daylength_requirement, j, "daylength_requirement")
	jx.set_double_vector(&cp.drought_stress_threshold, j, "drought_stress_threshold")
	jx.set_double_vector(&cp.specific_leaf_area, j, "specific_leaf_area")
	jx.set_double_vector(&cp.stage_kc_factor, j, "stage_kc_factor")
	jx.set_double_vector(&cp.stage_temperature_sum, j, "stage_temperature_sum")
	jx.set_double_vector(&cp.vernalization_requirement, j, "vernalization_requirement")
	jx.set_double_value(&cp.heat_sum_irrigation_start, j, "heat_sum_irrigation_start")
	jx.set_double_value(&cp.heat_sum_irrigation_end, j, "heat_sum_irrigation_end")
	jx.set_double_value(&cp.critical_temperature_heat_stress, j, "critical_temperature_heat_stress")
	jx.set_double_value(&cp.begin_sensitive_phase_heat_stress, j, "begin_sensitive_phase_heat_stress")
	jx.set_double_value(&cp.end_sensitive_phase_heat_stress, j, "end_sensitive_phase_heat_stress")
	jx.set_double_value(&cp.frost_hardening, j, "frost_hardening")
	jx.set_double_value(&cp.frost_dehardening, j, "frost_dehardening")
	jx.set_double_value(&cp.low_temperature_exposure, j, "low_temperature_exposure")
	jx.set_double_value(&cp.respiratory_stress, j, "respiratory_stress")
	jx.set_int_value(&cp.latest_harvest_doy, j, "latest_harvest_doy")
	jx.set_bool_value(&cp.is_winter_crop, j, "is_winter_crop")

	if jx.is_array(jx.get(j, "assimilate_partitioning_coeff")) {
		apcs := jx.array_items(jx.get(j, "assimilate_partitioning_coeff"))
		resize(&cp.assimilate_partitioning_coeff, len(apcs))
		for js, idx in apcs {
			cp.assimilate_partitioning_coeff[idx] = jx.double_vector(js)
		}
	}
	if jx.is_array(jx.get(j, "organ_senescence_rate")) {
		osrs := jx.array_items(jx.get(j, "organ_senescence_rate"))
		resize(&cp.organ_senescence_rate, len(osrs))
		for js, idx in osrs {
			cp.organ_senescence_rate[idx] = jx.double_vector(js)
		}
	}

	jx.set_double_value(&cp.early_ref_leaf_exp, j, "early_ref_leaf_exp")
	jx.set_double_value(&cp.ref_leaf_exp, j, "ref_leaf_exp")

	jx.set_double_value(&cp.min_development_temperature_wang_engel, j, "min_development_temperature_wang_engel")
	jx.set_double_value(&cp.opt_development_temperature_wang_engel, j, "opt_development_temperature_wang_engel")
	jx.set_double_value(&cp.max_development_temperature_wang_engel, j, "max_development_temperature_wang_engel")

	return res
}

// C++: json11::Json cultivarparameters::to_json(const CultivarParameters*)
cultivar_parameters_to_json :: proc(cp: ^Cultivar_Parameters, a: Allocator) -> jx.Value {
	apcs := make(jx.Array, 0, len(cp.assimilate_partitioning_coeff), a)
	for row in cp.assimilate_partitioning_coeff {
		append(&apcs, prim_arr_f64(row[:], a))
	}

	osrs := make(jx.Array, 0, len(cp.organ_senescence_rate), a)
	for row in cp.organ_senescence_rate {
		append(&osrs, prim_arr_f64(row[:], a))
	}

	yield_components_to_json :: proc(ycs: []Yield_Component, a: Allocator) -> jx.Value {
		out := make(jx.Array, 0, len(ycs), a)
		for yc in ycs {
			yc := yc
			append(&out, yield_component_to_json(&yc, a))
		}
		return jx.Value(out)
	}

	return jx.obj(
		a,
		{"type", jx.sl("CultivarParameters")},
		{"CultivarName", jx.s(cp.name, a)},
		{"Description", jx.s(cp.description, a)},
		{"Perennial", jx.b(cp.is_perennial_crop)},
		{"MaxAssimilationRate", jx.f(cp.max_assimilation_rate)},
		{"LightExtinctionCoefficient", jx.f(cp.light_extinction_coefficient)},
		{"MaxCropHeight", jx.vu(cp.max_crop_height, "m", a)},
		{"ResidueNRatio", jx.f(cp.residue_n_ratio)},
		{"LT50cultivar", jx.f(cp.lt50)},
		{"CropHeightP1", jx.f(cp.crop_height_p1)},
		{"CropHeightP2", jx.f(cp.crop_height_p2)},
		{"CropSpecificMaxRootingDepth", jx.f(cp.crop_specific_max_rooting_depth)},
		{"AssimilatePartitioningCoeff", jx.Value(apcs)},
		{"OrganSenescenceRate", jx.Value(osrs)},
		{"BaseDaylength", jx.arr(a, prim_arr_f64(cp.base_daylength[:], a), jx.sl("h"))},
		{
			"OptimumTemperature",
			jx.arr(a, prim_arr_f64(cp.optimum_temperature[:], a), jx.sl("°C")),
		},
		{
			"DaylengthRequirement",
			jx.arr(a, prim_arr_f64(cp.daylength_requirement[:], a), jx.sl("h")),
		},
		{"DroughtStressThreshold", prim_arr_f64(cp.drought_stress_threshold[:], a)},
		{
			"SpecificLeafArea",
			jx.arr(a, prim_arr_f64(cp.specific_leaf_area[:], a), jx.sl("ha kg-1")),
		},
		{"StageKcFactor", jx.arr(a, prim_arr_f64(cp.stage_kc_factor[:], a), jx.sl("1;0"))},
		{
			"StageTemperatureSum",
			jx.arr(a, prim_arr_f64(cp.stage_temperature_sum[:], a), jx.sl("°C d")),
		},
		{"VernalisationRequirement", prim_arr_f64(cp.vernalization_requirement[:], a)},
		{"HeatSumIrrigationStart", jx.f(cp.heat_sum_irrigation_start)},
		{"HeatSumIrrigationEnd", jx.f(cp.heat_sum_irrigation_end)},
		{"CriticalTemperatureHeatStress", jx.vu(cp.critical_temperature_heat_stress, "°C", a)},
		{"BeginSensitivePhaseHeatStress", jx.vu(cp.begin_sensitive_phase_heat_stress, "°C d", a)},
		{"EndSensitivePhaseHeatStress", jx.vu(cp.end_sensitive_phase_heat_stress, "°C d", a)},
		{"FrostHardening", jx.f(cp.frost_hardening)},
		{"FrostDehardening", jx.f(cp.frost_dehardening)},
		{"LowTemperatureExposure", jx.f(cp.low_temperature_exposure)},
		{"RespiratoryStress", jx.f(cp.respiratory_stress)},
		{"LatestHarvestDoy", jx.i(cp.latest_harvest_doy)},
		{
			"OrganIdsForPrimaryYield",
			yield_components_to_json(cp.primary_yield_components[:], a),
		},
		{
			"OrganIdsForSecondaryYield",
			yield_components_to_json(cp.secondary_yield_components[:], a),
		},
		{"OrganIdsForCutting", yield_components_to_json(cp.cutting_components[:], a)},
		{"EarlyRefLeafExp", jx.f(cp.early_ref_leaf_exp)},
		{"RefLeafExp", jx.f(cp.ref_leaf_exp)},
		{"MinTempDev_WE", jx.f(cp.min_development_temperature_wang_engel)},
		{"OptTempDev_WE", jx.f(cp.opt_development_temperature_wang_engel)},
		{"MaxTempDev_WE", jx.f(cp.max_development_temperature_wang_engel)},
		{"WinterCrop", jx.b(cp.is_winter_crop)},
	)
}

// C++: inline size_t cultivarparameters::numberOfDevelopmentalStages(const CultivarParameters*)
cultivar_parameters_number_of_developmental_stages :: proc(cp: ^Cultivar_Parameters) -> int {
	return len(cp.base_daylength)
}

// ---------------------------------------------------------------------------
// CropParameters
// ---------------------------------------------------------------------------

// C++: struct monica::CropParameters
Crop_Parameters :: struct {
	species_params:  Species_Parameters,
	cultivar_params: Cultivar_Parameters,
	// Maybe, because unset should fall back to CropModuleParameters'
	// __enable_vernalisation_factor_fix__ default, not to false.
	use_vernalization_factor_fix: Maybe(bool),
}

make_crop_parameters :: proc() -> Crop_Parameters {
	return Crop_Parameters {
		species_params = make_species_parameters(),
		cultivar_params = make_cultivar_parameters(),
	}
}

// C++: Errors cropparameters::merge(CropParameters*, Json j) - single-document overload
crop_parameters_merge :: proc(cp: ^Crop_Parameters, j: jx.Value) -> tl.Errors {
	evff := jx.get(j, "__enable_vernalisation_factor_fix__")
	if !jx.is_null(evff) && jx.is_bool(evff) {
		cp.use_vernalization_factor_fix = jx.bool_value_of(evff)
	}
	return crop_parameters_merge_sj_cj(cp, jx.get(j, "species"), jx.get(j, "cultivar"))
}

// C++: Errors cropparameters::merge(CropParameters*, Json sj, Json cj) - split-document overload
crop_parameters_merge_sj_cj :: proc(
	cp: ^Crop_Parameters,
	sj: jx.Value,
	cj: jx.Value,
) -> tl.Errors {
	res: tl.Errors
	tl.append_errors(&res, species_parameters_merge(&cp.species_params, sj))
	tl.append_errors(&res, cultivar_parameters_merge(&cp.cultivar_params, cj))
	return res
}

// What MONICA would otherwise crash on: the species' stages (base_temperature)
// and organs (organ_growth_respiration) give the length of the per stage and
// per organ arrays - shorter ones are errors (a species file as the cultivar,
// a cultivar of another species). Longer ones MONICA always accepted.
crop_parameters_check :: proc(cp: ^Crop_Parameters, a: Allocator) -> (errs: [dynamic]string) {
	errs = make([dynamic]string, a)
	sp, cv := &cp.species_params, &cp.cultivar_params
	crop := crop_name(cp, context.temp_allocator)
	stages := species_parameters_number_of_developmental_stages(sp)
	organs := species_parameters_number_of_organs(sp)
	if stages == 0 || organs == 0 {
		append(&errs, fmt.aprintf("crop '%s': the species has no %s - is it a species file?", crop, stages == 0 ? "stages (base_temperature)" : "organs (organ_growth_respiration)", allocator = a))
		return
	}
	if len(cv.stage_temperature_sum) == 0 && len(cv.specific_leaf_area) == 0 && len(cv.assimilate_partitioning_coeff) == 0 {
		append(&errs, fmt.aprintf("crop '%s': the cultivar has no values per stage (stage_temperature_sum, specific_leaf_area, ...) - is it a cultivar file?", crop, allocator = a))
		return
	}
	Short :: struct {
		key:  string,
		have: int,
	}
	// the arrays shorter than n, one error per set and kind of count
	report :: proc(errs: ^[dynamic]string, crop, set: string, shorts: []Short, n: int, what, hint: string, a: Allocator) {
		if len(shorts) == 0 {
			return
		}
		b := strings.builder_make(context.temp_allocator)
		for x, i in shorts {
			fmt.sbprintf(&b, "%s%s (%d)", i == 0 ? "" : ", ", x.key, x.have)
		}
		append(errs, fmt.aprintf("crop '%s': the %s has fewer values than the species' %d %s: %s%s", crop, set, n, what, strings.to_string(b), hint, allocator = a))
	}
	sp_organs, sp_stages, cv_stages, cv_organs: [dynamic]Short
	sp_organs.allocator, sp_stages.allocator, cv_stages.allocator, cv_organs.allocator = context.temp_allocator, context.temp_allocator, context.temp_allocator, context.temp_allocator
	add :: proc(list: ^[dynamic]Short, key: string, have, n: int) {
		if have < n {
			append(list, Short{key, have})
		}
	}
	add(&sp_organs, "organ_maintenance_respiration", len(sp.organ_maintenance_respiration), organs)
	add(&sp_organs, "initial_organ_biomass", len(sp.initial_organ_biomass), organs)
	add(&sp_organs, "aboveground_organ", len(sp.aboveground_organ), organs)
	add(&sp_organs, "storage_organ", len(sp.storage_organ), organs)
	add(&sp_stages, "stage_max_root_n_concentration", len(sp.stage_max_root_n_concentration), stages)
	add(&sp_stages, "critical_oxygen_content", len(sp.critical_oxygen_content), stages)
	add(&cv_stages, "stage_temperature_sum", len(cv.stage_temperature_sum), stages)
	add(&cv_stages, "base_daylength", len(cv.base_daylength), stages)
	add(&cv_stages, "optimum_temperature", len(cv.optimum_temperature), stages)
	add(&cv_stages, "daylength_requirement", len(cv.daylength_requirement), stages)
	add(&cv_stages, "drought_stress_threshold", len(cv.drought_stress_threshold), stages)
	add(&cv_stages, "specific_leaf_area", len(cv.specific_leaf_area), stages)
	add(&cv_stages, "stage_kc_factor", len(cv.stage_kc_factor), stages)
	add(&cv_stages, "vernalization_requirement", len(cv.vernalization_requirement), stages)
	add(&cv_stages, "assimilate_partitioning_coeff", len(cv.assimilate_partitioning_coeff), stages)
	add(&cv_stages, "organ_senescence_rate", len(cv.organ_senescence_rate), stages)
	for row, i in cv.assimilate_partitioning_coeff {
		add(&cv_organs, fmt.tprintf("assimilate_partitioning_coeff[%d]", i), len(row), organs)
	}
	for row, i in cv.organ_senescence_rate {
		add(&cv_organs, fmt.tprintf("organ_senescence_rate[%d]", i), len(row), organs)
	}
	report(&errs, crop, "species", sp_organs[:], organs, "organs", "", a)
	report(&errs, crop, "species", sp_stages[:], stages, "stages", "", a)
	report(&errs, crop, "cultivar", cv_stages[:], stages, "stages", " - a cultivar of this species?", a)
	report(&errs, crop, "cultivar", cv_organs[:], organs, "organs", " - a cultivar of this species?", a)
	return
}

// C++: json11::Json cropparameters::to_json(const CropParameters*)
crop_parameters_to_json :: proc(cp: ^Crop_Parameters, a: Allocator) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("CropParameters")},
		{"species", species_parameters_to_json(&cp.species_params, a)},
		{"cultivar", cultivar_parameters_to_json(&cp.cultivar_params, a)},
	)
}

// C++: inline string cropparameters::cropName(const CropParameters*) - old FRUCHT$(AKF)
crop_name :: proc(cp: ^Crop_Parameters, a: Allocator) -> string {
	return strings.concatenate(
		{cp.species_params.name, "/", cp.cultivar_params.name},
		a,
	)
}

// ---------------------------------------------------------------------------
// local helpers
// ---------------------------------------------------------------------------

// C++: template<class Collection> J11Array Tools::toPrimJsonArray(const Collection&)
@(private)
prim_arr_f64 :: proc(vals: []f64, a: Allocator) -> jx.Value {
	out := make(jx.Array, 0, len(vals), a)
	for v in vals {
		append(&out, jx.f(v))
	}
	return jx.Value(out)
}

@(private)
prim_arr_bool :: proc(vals: []bool, a: Allocator) -> jx.Value {
	out := make(jx.Array, 0, len(vals), a)
	for v in vals {
		append(&out, jx.b(v))
	}
	return jx.Value(out)
}
