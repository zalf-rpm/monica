// Port of the module-parameter structs from src/core/monica-parameters.{h,cpp}:
// SoilMoistureModuleParameters, SoilTemperatureModuleParameters,
// SoilTransportModuleParameters, SticsParameters and
// SoilOrganicModuleParameters, with their merge/to_json.
//
// These are the structs fed by monica-parameters/general/*.json. Field names are
// kept exactly as in the C++ (CONVENTIONS §2); only the procedures are
// snake_cased. Cap'n Proto serialize/deserialize is not ported.
package params

import jx "../../support/jsonx"
import "../names"
import tl "../../support/tools"
import "base:runtime"

Allocator :: runtime.Allocator

// C++: Errors Tools::defaultMerge(json11::Json j, const function<Errors(Json)>& merge)
//
// Parametric rather than a closure table: the C++ lambdas only ever capture the
// target pointer, which is passed explicitly here.
//
// NOTE(c++-quirk): the second branch ASSIGNS to res rather than appending, so a
// value carrying both "DEFAULT" and "=" reports only the "=" errors. Reproduced.
default_merge :: proc(
	target: ^$T,
	j: jx.Value,
	merge: proc(_: ^T, _: jx.Value) -> tl.Errors,
) -> tl.Errors {
	res: tl.Errors
	if jx.is_object(jx.get(j, "DEFAULT")) {
		res = merge(target, jx.get(j, "DEFAULT"))
	}
	if jx.is_object(jx.get(j, "=")) {
		res = merge(target, jx.get(j, "="))
	}
	return res
}

// ---------------------------------------------------------------------------
// SoilMoistureModuleParameters
// ---------------------------------------------------------------------------

// C++: struct monica::SoilMoistureModuleParameters
//
// The C++ also carries a `std::function<double(string,size_t)> getCapillaryRiseRate`
// member; that callback is not part of the data struct here (the port has no
// std::function) - the capillary-rise lookup is wired up at the call site
// instead.
Soil_Moisture_Module_Parameters :: struct {
	saturated_hydraulic_conductivity:        f64 `unit:"mm d-1" unit_guess:"medium"`,
	surface_roughness:                       f64 `unit:"m" unit_guess:"medium"`,
	groundwater_discharge:                   f64 `unit:"mm d-1"`, // the percolation rate at the groundwater table
	hydraulic_conductivity_reduction:        f64 `unit:"0-1" unit_guess:"high"`,
	snow_accumulation_threshold_temperature: f64 `unit:"°C" unit_guess:"high"`,
	kc_factor_without_crop:                  f64 `unit:"1" unit_guess:"high"`, // the Kc on days without a crop (bare soil)
	temperature_limit_for_liquid_water:      f64 `unit:"°C" unit_guess:"high"`,
	correction_snow:                         f64 `unit:"1" unit_guess:"high"`,
	correction_rain:                         f64 `unit:"1" unit_guess:"high"`,
	snow_max_additional_density:             f64 `unit:"kg L-1" unit_guess:"medium"`,
	new_snow_density_min:                    f64 `unit:"kg L-1" unit_guess:"medium"`,
	snow_retention_capacity_min:             f64 `unit:"0-1" unit_guess:"medium"`,
	refreeze_parameter1:                     f64 `unit:"1" unit_guess:"low"`,
	refreeze_parameter2:                     f64 `unit:"1" unit_guess:"low"`,
	refreeze_temperature:                    f64 `unit:"°C" unit_guess:"high"`,
	snow_melt_temperature:                   f64 `unit:"°C" unit_guess:"high"`,
	snow_packing:                            f64 `unit:"1" unit_guess:"low"`,
	snow_retention_capacity_max:             f64 `unit:"0-1" unit_guess:"medium"`,
	evaporation_zeta:                        f64 `unit:"1" unit_guess:"medium"`,
	xsa_critical_soil_moisture:              f64 `unit:"1" unit_guess:"medium"`,
	maximum_evaporation_impact_depth:        f64 `unit:"dm"`, // compared with depths in dm (soil_evapotranspiration.odin, the evaporation loop)
	max_percolation_rate:                    f64 `unit:"mm d-1" unit_guess:"high"`,
	moisture_init_value:                     f64 `unit:"0-1" unit_guess:"medium"`,
	// NOTE(deviation): not in the C++, where the cap is the literal 6.5 (from HERMES).
	// The potential evapotranspiration [mm d-1] is capped at this value: the crop's
	// and the bare soil's, the dual Kc soil evaporation and the Crop2ML ET modules'.
	max_potential_evapotranspiration: f64 `unit:"mm d-1"`,
	// NOTE(deviation): not in the C++, off by default (= the C++). With standing water
	// on the surface, the water evaporates in place of the soil, not of the crop: only
	// with the share of the potential that reaches the ground, (1 - soil coverage) x
	// ET0 x 1.1 (capped), the soil evaporates from what is left once the water is gone,
	// and the crop's transpiration is taken from the layers as the crop computed it.
	// Off: the water evaporates with the whole potential x 1.1 / Kc and soil moisture
	// replaces the crop's transpiration by coverage x evaporation reducer x what is
	// left, which the crop module never learns about. Only MONICA's own ET (no
	// Modules.Evapotranspiration).
	use_pond_evaporation_by_coverage: bool,
	// NOTE(deviation): not in the C++, off by default (= the C++). The daily
	// infiltration is limited by the free pore space down to infiltration_depth
	// (instead of the top layer's), with the moisture deficit averaged over that
	// depth, and fills those layers from the top; so it no longer depends on the
	// layer thickness.
	use_infiltration_by_depth: bool,
	// Odin only, not in the C++, off by default: after infiltration and
	// percolation, the evaporation, the crop's transpiration and the capillary
	// rise are computed from the same state and soil_water_apply
	// (core/soil/soil_moisture.odin) limits and applies them, instead of taking them
	// in sequence with the 0.01 minimum moisture that adds water.
	use_water_as_rates: bool,
	infiltration_depth:    f64 `unit:"m"`,
	// NOTE(deviation): not in the C++; the three only act with the FAO-56 dual Kc
	// (evapotranspiration_method "FAO-56-Dual"); their defaults are the C++.
	// use_dual_kc_without_crop: the soil evaporation also on days without an emerged
	// crop (bare soil, sown) from the dual Kc - Ke = Kr x Kc_max with Kcb 0 - instead
	// of the bare-soil Kc x the HERMES reducers (off = the C++: only with a crop).
	use_dual_kc_without_crop:        bool,
	// use_texture_kr: Kr from the top layer's texture (Amazirh et al. 2021, Merlin et
	// al. 2016): [0.5 - 0.5 cos(pi theta / theta_sat)]^P, P from theta_1/2 = 0.20 +
	// 0.28 clay - 0.16 sand, instead of FAO-56's TEW/REW (off = the C++); the FAO
	// Kr where sand or clay is unknown.
	use_texture_kr:                  bool,
	// use_hermes_reducer_with_dual_kc: the HERMES moisture reducer (e_reducer_1) also
	// on the dual Kc's soil evaporation, which Kr already reduces for a dry topsoil
	// (on = the C++).
	use_hermes_reducer_with_dual_kc: bool,
}

// HERMES' cap of the potential evapotranspiration, MONICA's literal 6.5 so far
DEFAULT_MAX_POTENTIAL_EVAPOTRANSPIRATION :: 6.5 // [mm d-1]
// MONICA's original layer thickness, used with use_infiltration_by_depth
DEFAULT_INFILTRATION_DEPTH :: 0.1 // [m]

// The defaults are MONICA's general parameters, monica-parameters/
// general/soil-moisture.json (tests/general_defaults_test.odin) - a format 2
// document that leaves the set out gets them. (The C++'s in-class defaults
// are all 0.0.) Plus the cap, the infiltration depth and
// use_hermes_reducer_with_dual_kc (not in the C++).
make_soil_moisture_module_parameters :: proc() -> Soil_Moisture_Module_Parameters {
	return {
		saturated_hydraulic_conductivity = 8640,
		surface_roughness = 0.02,
		groundwater_discharge = 3,
		hydraulic_conductivity_reduction = 0.1,
		snow_accumulation_threshold_temperature = 1.8,
		kc_factor_without_crop = 0.75,
		temperature_limit_for_liquid_water = -3,
		correction_snow = 1.14,
		correction_rain = 1,
		snow_max_additional_density = 0.25,
		new_snow_density_min = 0.1,
		snow_retention_capacity_min = 0.05,
		refreeze_parameter1 = 1.5,
		refreeze_parameter2 = 0.36,
		refreeze_temperature = -1.7,
		snow_melt_temperature = 0.31,
		snow_packing = 0.01,
		snow_retention_capacity_max = 0.17,
		evaporation_zeta = 40,
		xsa_critical_soil_moisture = 0.1,
		maximum_evaporation_impact_depth = 5,
		max_percolation_rate = 10,
		max_potential_evapotranspiration = DEFAULT_MAX_POTENTIAL_EVAPOTRANSPIRATION,
		infiltration_depth = DEFAULT_INFILTRATION_DEPTH,
		use_hermes_reducer_with_dual_kc = true,
	}
}

// C++: Errors soilmoisturemoduleparameters::merge(SoilMoistureModuleParameters*, Json)
soil_moisture_module_parameters_merge :: proc(
	smp: ^Soil_Moisture_Module_Parameters,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.Soil_Moisture, j)
	res := default_merge(smp, j, soil_moisture_module_parameters_merge)

	jx.set_double_value(
		&smp.saturated_hydraulic_conductivity,
		j,
		"saturated_hydraulic_conductivity",
	)
	jx.set_double_value(&smp.surface_roughness, j, "surface_roughness")
	jx.set_double_value(&smp.groundwater_discharge, j, "groundwater_discharge")
	jx.set_double_value(&smp.hydraulic_conductivity_reduction, j, "hydraulic_conductivity_reduction")
	jx.set_double_value(
		&smp.snow_accumulation_threshold_temperature,
		j,
		"snow_accumulation_threshold_temperature",
	)
	jx.set_double_value(&smp.kc_factor_without_crop, j, "kc_factor_without_crop")
	jx.set_double_value(
		&smp.temperature_limit_for_liquid_water,
		j,
		"temperature_limit_for_liquid_water",
	)
	jx.set_double_value(&smp.correction_snow, j, "correction_snow")
	jx.set_double_value(&smp.correction_rain, j, "correction_rain")
	jx.set_double_value(&smp.snow_max_additional_density, j, "snow_max_additional_density")
	jx.set_double_value(&smp.new_snow_density_min, j, "new_snow_density_min")
	jx.set_double_value(&smp.snow_retention_capacity_min, j, "snow_retention_capacity_min")
	jx.set_double_value(&smp.refreeze_parameter1, j, "refreeze_parameter1")
	jx.set_double_value(&smp.refreeze_parameter2, j, "refreeze_parameter2")
	jx.set_double_value(&smp.refreeze_temperature, j, "refreeze_temperature")
	jx.set_double_value(&smp.snow_melt_temperature, j, "snow_melt_temperature")
	jx.set_double_value(&smp.snow_packing, j, "snow_packing")
	jx.set_double_value(&smp.snow_retention_capacity_max, j, "snow_retention_capacity_max")
	jx.set_double_value(&smp.evaporation_zeta, j, "evaporation_zeta")
	jx.set_double_value(&smp.xsa_critical_soil_moisture, j, "xsa_critical_soil_moisture")
	jx.set_double_value(&smp.maximum_evaporation_impact_depth, j, "maximum_evaporation_impact_depth")
	jx.set_double_value(&smp.max_percolation_rate, j, "max_percolation_rate")
	jx.set_double_value(&smp.moisture_init_value, j, "moisture_init_value")
	jx.set_double_value(
		&smp.max_potential_evapotranspiration,
		j,
		"max_potential_evapotranspiration",
	)
	jx.set_bool_value(&smp.use_pond_evaporation_by_coverage, j, "use_pond_evaporation_by_coverage")
	jx.set_bool_value(&smp.use_infiltration_by_depth, j, "use_infiltration_by_depth")
	jx.set_bool_value(&smp.use_water_as_rates, j, "use_water_as_rates")
	jx.set_double_value(&smp.infiltration_depth, j, "infiltration_depth")
	jx.set_bool_value(&smp.use_dual_kc_without_crop, j, "use_dual_kc_without_crop")
	jx.set_bool_value(&smp.use_texture_kr, j, "use_texture_kr")
	jx.set_bool_value(&smp.use_hermes_reducer_with_dual_kc, j, "use_hermes_reducer_with_dual_kc")

	return res
}

// C++: json11::Json soilmoisturemoduleparameters::to_json(const SoilMoistureModuleParameters*)
soil_moisture_module_parameters_to_json :: proc(
	smp: ^Soil_Moisture_Module_Parameters,
	a: Allocator,
) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("SoilMoistureModuleParameters")},
		{"SaturatedHydraulicConductivity", jx.f(smp.saturated_hydraulic_conductivity)},
		{"SurfaceRoughness", jx.f(smp.surface_roughness)},
		{"GroundwaterDischarge", jx.f(smp.groundwater_discharge)},
		{"HydraulicConductivityRedux", jx.f(smp.hydraulic_conductivity_reduction)},
		{"SnowAccumulationTresholdTemperature", jx.f(smp.snow_accumulation_threshold_temperature)},
		{"KcFactor", jx.f(smp.kc_factor_without_crop)},
		{"TemperatureLimitForLiquidWater", jx.f(smp.temperature_limit_for_liquid_water)},
		{"CorrectionSnow", jx.f(smp.correction_snow)},
		{"CorrectionRain", jx.f(smp.correction_rain)},
		{"SnowMaxAdditionalDensity", jx.f(smp.snow_max_additional_density)},
		{"NewSnowDensityMin", jx.f(smp.new_snow_density_min)},
		{"SnowRetentionCapacityMin", jx.f(smp.snow_retention_capacity_min)},
		{"RefreezeParameter1", jx.f(smp.refreeze_parameter1)},
		{"RefreezeParameter2", jx.f(smp.refreeze_parameter2)},
		{"RefreezeTemperature", jx.f(smp.refreeze_temperature)},
		{"SnowMeltTemperature", jx.f(smp.snow_melt_temperature)},
		{"SnowPacking", jx.f(smp.snow_packing)},
		{"SnowRetentionCapacityMax", jx.f(smp.snow_retention_capacity_max)},
		{"EvaporationZeta", jx.f(smp.evaporation_zeta)},
		{"XSACriticalSoilMoisture", jx.f(smp.xsa_critical_soil_moisture)},
		{"MaximumEvaporationImpactDepth", jx.f(smp.maximum_evaporation_impact_depth)},
		{"MaxPercolationRate", jx.f(smp.max_percolation_rate)},
		{"MoistureInitValue", jx.f(smp.moisture_init_value)},
		{"MaxPotentialEvapotranspiration", jx.f(smp.max_potential_evapotranspiration)},
		{"PondEvaporationByCoverage", jx.b(smp.use_pond_evaporation_by_coverage)},
		{"InfiltrationByDepth", jx.b(smp.use_infiltration_by_depth)},
		{"InfiltrationDepth", jx.f(smp.infiltration_depth)},
		{"use_water_as_rates", jx.b(smp.use_water_as_rates)},
		{"use_dual_kc_without_crop", jx.b(smp.use_dual_kc_without_crop)},
		{"use_texture_kr", jx.b(smp.use_texture_kr)},
		{"use_hermes_reducer_with_dual_kc", jx.b(smp.use_hermes_reducer_with_dual_kc)},
	)
}

// ---------------------------------------------------------------------------
// SoilTemperatureModuleParameters
// ---------------------------------------------------------------------------

// C++: struct monica::SoilTemperatureModuleParameters
Soil_Temperature_Module_Parameters :: struct {
	n_tau:                         f64 `unit:"1" unit_guess:"medium"`,
	initial_surface_temperature:   f64 `unit:"°C" unit_guess:"high"`,
	base_temperature:              f64 `unit:"°C" unit_guess:"high"`,
	quartz_density:                f64 `unit:"kg m-3"`,
	air_density:                   f64 `unit:"kg m-3"`,
	water_density:                 f64 `unit:"kg m-3"`,
	humus_density:                 f64 `unit:"kg m-3"`,
	specific_heat_capacity_air:    f64 `unit:"J kg-1 K-1"`,
	specific_heat_capacity_quartz: f64 `unit:"J kg-1 K-1"`,
	specific_heat_capacity_water:  f64 `unit:"J kg-1 K-1"`,
	specific_heat_capacity_humus:  f64 `unit:"J kg-1 K-1"`,
	soil_albedo:                   f64 `unit:"0-1" unit_guess:"high"`,
	soil_moisture:                 f64 `unit:"m3 m-3" unit_guess:"high"`, // C++ default 0.25
}

// The defaults are general/soil-temperature.json (the C++'s: soil_moisture
// 0.25, everything else 0.0)
make_soil_temperature_module_parameters :: proc() -> Soil_Temperature_Module_Parameters {
	return Soil_Temperature_Module_Parameters {
		n_tau = 0.65,
		initial_surface_temperature = 10,
		base_temperature = 9.5,
		quartz_density = 2650,
		air_density = 1.25,
		water_density = 1000,
		humus_density = 1300,
		specific_heat_capacity_air = 1005,
		specific_heat_capacity_quartz = 750,
		specific_heat_capacity_water = 4192,
		specific_heat_capacity_humus = 1920,
		soil_albedo = 0.7,
		soil_moisture = 0.25,
	}
}

// C++: Errors soiltemperaturemoduleparameters::merge(...)
soil_temperature_module_parameters_merge :: proc(
	stp: ^Soil_Temperature_Module_Parameters,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.Soil_Temperature, j)
	res := default_merge(stp, j, soil_temperature_module_parameters_merge)

	jx.set_double_value(&stp.n_tau, j, "n_tau")
	jx.set_double_value(&stp.initial_surface_temperature, j, "initial_surface_temperature")
	jx.set_double_value(&stp.base_temperature, j, "base_temperature")
	jx.set_double_value(&stp.quartz_density, j, "quartz_density")
	jx.set_double_value(&stp.air_density, j, "air_density")
	jx.set_double_value(&stp.water_density, j, "water_density")
	jx.set_double_value(&stp.humus_density, j, "humus_density")
	jx.set_double_value(&stp.specific_heat_capacity_air, j, "specific_heat_capacity_air")
	jx.set_double_value(&stp.specific_heat_capacity_quartz, j, "specific_heat_capacity_quartz")
	jx.set_double_value(&stp.specific_heat_capacity_water, j, "specific_heat_capacity_water")
	jx.set_double_value(&stp.specific_heat_capacity_humus, j, "specific_heat_capacity_humus")
	jx.set_double_value(&stp.soil_albedo, j, "soil_albedo")
	jx.set_double_value(&stp.soil_moisture, j, "soil_moisture")

	return res
}

// C++: json11::Json soiltemperaturemoduleparameters::to_json(...)
soil_temperature_module_parameters_to_json :: proc(
	stp: ^Soil_Temperature_Module_Parameters,
	a: Allocator,
) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("SoilTemperatureModuleParameters")},
		{"NTau", jx.f(stp.n_tau)},
		{"InitialSurfaceTemperature", jx.f(stp.initial_surface_temperature)},
		{"BaseTemperature", jx.f(stp.base_temperature)},
		{"QuartzRawDensity", jx.f(stp.quartz_density)},
		{"DensityAir", jx.f(stp.air_density)},
		{"DensityWater", jx.f(stp.water_density)},
		{"DensityHumus", jx.f(stp.humus_density)},
		{"SpecificHeatCapacityAir", jx.f(stp.specific_heat_capacity_air)},
		{"SpecificHeatCapacityQuartz", jx.f(stp.specific_heat_capacity_quartz)},
		{"SpecificHeatCapacityWater", jx.f(stp.specific_heat_capacity_water)},
		{"SpecificHeatCapacityHumus", jx.f(stp.specific_heat_capacity_humus)},
		{"SoilAlbedo", jx.f(stp.soil_albedo)},
		{"SoilMoisture", jx.f(stp.soil_moisture)},
	)
}

// ---------------------------------------------------------------------------
// SoilTransportModuleParameters
// ---------------------------------------------------------------------------

// C++: struct monica::SoilTransportModuleParameters
Soil_Transport_Module_Parameters :: struct {
	dispersion_length:              f64 `unit:"m" unit_guess:"medium"`,
	ad:                             f64 `unit:"1" unit_guess:"medium"`,
	diffusion_coefficient_standard: f64 `unit:"m2 d-1" unit_guess:"medium"`,
	n_deposition:                   f64 `unit:"kgN ha-1 y-1" unit_guess:"high"`,
}

// The defaults are general/soil-transport.json (the C++'s are 0.0)
make_soil_transport_module_parameters :: proc() -> Soil_Transport_Module_Parameters {
	return Soil_Transport_Module_Parameters{dispersion_length = 0.049, ad = 0.002, diffusion_coefficient_standard = 0.000214}
}

// C++: Errors soiltransportmoduleparameters::merge(...)
soil_transport_module_parameters_merge :: proc(
	stp: ^Soil_Transport_Module_Parameters,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.Soil_Transport, j)
	res := default_merge(stp, j, soil_transport_module_parameters_merge)

	jx.set_double_value(&stp.dispersion_length, j, "dispersion_length")
	jx.set_double_value(&stp.ad, j, "ad")
	jx.set_double_value(&stp.diffusion_coefficient_standard, j, "diffusion_coefficient_standard")
	// "n_deposition": not read - MONICA uses the site's (format 2 has it there only)

	return res
}

// C++: json11::Json soiltransportmoduleparameters::to_json(...)
soil_transport_module_parameters_to_json :: proc(
	stp: ^Soil_Transport_Module_Parameters,
	a: Allocator,
) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("SoilTransportModuleParameters")},
		{"DispersionLength", jx.f(stp.dispersion_length)},
		{"AD", jx.f(stp.ad)},
		{"DiffusionCoefficientStandard", jx.f(stp.diffusion_coefficient_standard)},
		{"NDeposition", jx.f(stp.n_deposition)},
	)
}

// ---------------------------------------------------------------------------
// SticsParameters
// ---------------------------------------------------------------------------

// C++: struct monica::SticsParameters
Stics_Parameters :: struct {
	use_n2o:                bool,
	use_nit:                bool,
	use_denit:              bool,
	code_vnit:              int `unit:"" unit_guess:"high"`,
	code_tnit:              int `unit:"" unit_guess:"high"`,
	code_rationit:          int `unit:"" unit_guess:"high"`,
	code_hourly_wfps_nit:   int `unit:"" unit_guess:"high"`,
	code_pdenit:            int `unit:"" unit_guess:"high"`,
	code_ratiodenit:        int `unit:"" unit_guess:"high"`,
	code_hourly_wfps_denit: int `unit:"" unit_guess:"high"`,
	hminn:                  f64 `unit:"0-1" unit_guess:"medium"`,
	hoptn:                  f64 `unit:"0-1" unit_guess:"medium"`,
	phminnit:               f64 `unit:"1" unit_guess:"high"`,
	phmaxnit:               f64 `unit:"1" unit_guess:"high"`,
	nh4_min:                f64 `unit:"mgN kg-1"`,
	phminden:               f64 `unit:"1" unit_guess:"high"`,
	phmaxden:               f64 `unit:"1" unit_guess:"high"`,
	wfpsc:                  f64 `unit:"0-1" unit_guess:"high"`,
	tdenitopt_gauss:        f64 `unit:"°C"`,
	scale_tdenitopt:        f64 `unit:"°C"`,
	kd:                     f64 `unit:"mgN L-1"`,
	k_desat:                f64 `unit:"d-1"`,
	fnx:                    f64 `unit:"d-1"`,
	vnitmax:                f64 `unit:"mgN kg-1 d-1"`,
	kamm:                   f64 `unit:"mgN L-1"`,
	tnitmin:                f64 `unit:"°C"`,
	tnitopt:                f64 `unit:"°C"`,
	tnitop2:                f64 `unit:"°C"`,
	tnitmax:                f64 `unit:"°C"`,
	tnitopt_gauss:          f64 `unit:"°C"`,
	scale_tnitopt:          f64 `unit:"°C"`,
	rationit:               f64 `unit:"0-1" unit_guess:"high"`,
	organic_carbon_min_pdenit: f64 `unit:"kgC kg-1"`, // the C++'s cmin_pdenit (in %): min_pdenit at and below it
	organic_carbon_max_pdenit: f64 `unit:"kgC kg-1"`, // the C++'s cmax_pdenit (in %): max_pdenit at and above it
	min_pdenit:             f64 `unit:"mgN kg-1 d-1"`,
	max_pdenit:             f64 `unit:"mgN kg-1 d-1"`,
	ratiodenit:             f64 `unit:"0-1" unit_guess:"high"`,
	profdenit:              f64 `unit:"cm"`,
	vpotdenit:              f64 `unit:"kgN ha-1 d-1"`,
}

// The C++ in-class initialisers
make_stics_parameters :: proc() -> Stics_Parameters {
	return Stics_Parameters {
		code_vnit = 1,
		code_tnit = 2,
		code_rationit = 2,
		code_hourly_wfps_nit = 2,
		code_pdenit = 1,
		code_ratiodenit = 2,
		code_hourly_wfps_denit = 2,
		hminn = 0.3,
		hoptn = 0.9,
		phminnit = 4.0,
		phmaxnit = 7.2,
		nh4_min = 1.0,
		phminden = 5.6, // general/soil-organic.json (the C++: 7.2)
		phmaxden = 9.2,
		wfpsc = 0.62,
		tdenitopt_gauss = 47,
		scale_tdenitopt = 25,
		kd = 148,
		k_desat = 3.0,
		fnx = 0.8,
		vnitmax = 27.3,
		kamm = 24,
		tnitmin = 5.0,
		tnitopt = 30.0,
		tnitop2 = 35.0,
		tnitmax = 58.0,
		tnitopt_gauss = 32.5,
		scale_tnitopt = 16.0,
		rationit = 0.0016,
		organic_carbon_min_pdenit = 0.01,
		organic_carbon_max_pdenit = 0.06,
		min_pdenit = 1.0,
		max_pdenit = 20.0,
		ratiodenit = 0.2,
		profdenit = 20,
		vpotdenit = 2.0,
	}
}

// C++: Errors sticsparameters::merge(SticsParameters*, Json)
stics_parameters_merge :: proc(sp: ^Stics_Parameters, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Stics, j)
	res := default_merge(sp, j, stics_parameters_merge)

	jx.set_bool_value(&sp.use_n2o, j, "use_n2o")
	jx.set_bool_value(&sp.use_nit, j, "use_nit")
	jx.set_bool_value(&sp.use_denit, j, "use_denit")
	jx.set_int_value(&sp.code_vnit, j, "code_vnit")
	jx.set_int_value(&sp.code_tnit, j, "code_tnit")
	jx.set_int_value(&sp.code_rationit, j, "code_rationit")
	jx.set_int_value(&sp.code_hourly_wfps_nit, j, "code_hourly_wfps_nit")
	jx.set_int_value(&sp.code_pdenit, j, "code_pdenit")
	jx.set_int_value(&sp.code_ratiodenit, j, "code_ratiodenit")
	jx.set_int_value(&sp.code_hourly_wfps_denit, j, "code_hourly_wfps_denit")
	jx.set_double_value(&sp.hminn, j, "hminn")
	jx.set_double_value(&sp.hoptn, j, "hoptn")
	jx.set_double_value(&sp.phminnit, j, "phminnit")
	jx.set_double_value(&sp.phmaxnit, j, "phmaxnit")
	jx.set_double_value(&sp.nh4_min, j, "nh4_min")
	jx.set_double_value(&sp.phminden, j, "phminden")
	jx.set_double_value(&sp.phmaxden, j, "phmaxden")
	jx.set_double_value(&sp.wfpsc, j, "wfpsc")
	jx.set_double_value(&sp.tdenitopt_gauss, j, "tdenitopt_gauss")
	jx.set_double_value(&sp.scale_tdenitopt, j, "scale_tdenitopt")
	jx.set_double_value(&sp.kd, j, "kd")
	jx.set_double_value(&sp.k_desat, j, "k_desat")
	jx.set_double_value(&sp.fnx, j, "fnx")
	jx.set_double_value(&sp.vnitmax, j, "vnitmax")
	jx.set_double_value(&sp.kamm, j, "kamm")
	jx.set_double_value(&sp.tnitmin, j, "tnitmin")
	jx.set_double_value(&sp.tnitopt, j, "tnitopt")
	jx.set_double_value(&sp.tnitop2, j, "tnitop2")
	jx.set_double_value(&sp.tnitmax, j, "tnitmax")
	jx.set_double_value(&sp.tnitopt_gauss, j, "tnitopt_gauss")
	jx.set_double_value(&sp.scale_tnitopt, j, "scale_tnitopt")
	jx.set_double_value(&sp.rationit, j, "rationit")
	jx.set_double_value(&sp.organic_carbon_min_pdenit, j, "organic_carbon_min_pdenit", jx.transform_if_percent(j, "organic_carbon_min_pdenit"))
	jx.set_double_value(&sp.organic_carbon_max_pdenit, j, "organic_carbon_max_pdenit", jx.transform_if_percent(j, "organic_carbon_max_pdenit"))
	jx.set_double_value(&sp.min_pdenit, j, "min_pdenit")
	jx.set_double_value(&sp.max_pdenit, j, "max_pdenit")
	jx.set_double_value(&sp.ratiodenit, j, "ratiodenit")
	jx.set_double_value(&sp.profdenit, j, "profdenit")
	jx.set_double_value(&sp.vpotdenit, j, "vpotdenit")

	return res
}

// C++: json11::Json sticsparameters::to_json(const SticsParameters*)
//
// NOTE(c++-quirk): every numeric field is wrapped as a [value, ""] pair EXCEPT
// vpotdenit, which is emitted bare. Reproduced.
stics_parameters_to_json :: proc(sp: ^Stics_Parameters, a: Allocator) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("SticsParameters")},
		{"use_n2o", jx.b(sp.use_n2o)},
		{"use_nit", jx.b(sp.use_nit)},
		{"use_denit", jx.b(sp.use_denit)},
		{"code_vnit", jx.vu_int(sp.code_vnit, "", a)},
		{"code_tnit", jx.vu_int(sp.code_tnit, "", a)},
		{"code_rationit", jx.vu_int(sp.code_rationit, "", a)},
		{"code_hourly_wfps_nit", jx.vu_int(sp.code_hourly_wfps_nit, "", a)},
		{"code_pdenit", jx.vu_int(sp.code_pdenit, "", a)},
		{"code_ratiodenit", jx.vu_int(sp.code_ratiodenit, "", a)},
		{"code_hourly_wfps_denit", jx.vu_int(sp.code_hourly_wfps_denit, "", a)},
		{"hminn", jx.vu(sp.hminn, "", a)},
		{"hoptn", jx.vu(sp.hoptn, "", a)},
		{"pHminnit", jx.vu(sp.phminnit, "", a)},
		{"pHmaxnit", jx.vu(sp.phmaxnit, "", a)},
		{"nh4_min", jx.vu(sp.nh4_min, "", a)},
		{"pHminden", jx.vu(sp.phminden, "", a)},
		{"pHmaxden", jx.vu(sp.phmaxden, "", a)},
		{"wfpsc", jx.vu(sp.wfpsc, "", a)},
		{"tdenitopt_gauss", jx.vu(sp.tdenitopt_gauss, "", a)},
		{"scale_tdenitopt", jx.vu(sp.scale_tdenitopt, "", a)},
		{"Kd", jx.vu(sp.kd, "", a)},
		{"k_desat", jx.vu(sp.k_desat, "", a)},
		{"fnx", jx.vu(sp.fnx, "", a)},
		{"vnitmax", jx.vu(sp.vnitmax, "", a)},
		{"Kamm", jx.vu(sp.kamm, "", a)},
		{"tnitmin", jx.vu(sp.tnitmin, "", a)},
		{"tnitopt", jx.vu(sp.tnitopt, "", a)},
		{"tnitop2", jx.vu(sp.tnitop2, "", a)},
		{"tnitmax", jx.vu(sp.tnitmax, "", a)},
		{"tnitopt_gauss", jx.vu(sp.tnitopt_gauss, "", a)},
		{"scale_tnitopt", jx.vu(sp.scale_tnitopt, "", a)},
		{"rationit", jx.vu(sp.rationit, "", a)},
		{"cmin_pdenit", jx.vu(sp.organic_carbon_min_pdenit * 100.0, "%", a)},
		{"cmax_pdenit", jx.vu(sp.organic_carbon_max_pdenit * 100.0, "%", a)},
		{"min_pdenit", jx.vu(sp.min_pdenit, "", a)},
		{"max_pdenit", jx.vu(sp.max_pdenit, "", a)},
		{"ratiodenit", jx.vu(sp.ratiodenit, "", a)},
		{"profdenit", jx.vu(sp.profdenit, "", a)},
		{"vpotdenit", jx.f(sp.vpotdenit)}, // the quirk: bare, not a [value, unit] pair
	)
}

// ---------------------------------------------------------------------------
// SoilOrganicModuleParameters
// ---------------------------------------------------------------------------

// C++: struct monica::SoilOrganicModuleParameters
Soil_Organic_Module_Parameters :: struct {
	som_slow_decomposition_coeff_standard:       f64 `unit:"d-1"`,
	som_fast_decomposition_coeff_standard:       f64 `unit:"d-1"`,
	smb_slow_maint_rate_standard:                f64 `unit:"d-1"`,
	smb_fast_maint_rate_standard:                f64 `unit:"d-1"`,
	smb_slow_death_rate_standard:                f64 `unit:"d-1"`,
	smb_fast_death_rate_standard:                f64 `unit:"d-1"`,
	smb_utilization_efficiency:                  f64 `unit:"0-1"`,
	som_slow_utilization_efficiency:             f64 `unit:"0-1" unit_guess:"high"`,
	som_fast_utilization_efficiency:             f64 `unit:"0-1" unit_guess:"high"`,
	aom_slow_utilization_efficiency:             f64 `unit:"0-1" unit_guess:"high"`,
	aom_fast_utilization_efficiency:             f64 `unit:"0-1" unit_guess:"high"`,
	aom_fast_max_c_to_n:                         f64 `unit:"1" unit_guess:"high"`,
	part_som_fast_to_som_slow:                   f64 `unit:"kg kg-1" unit_guess:"high"`,
	part_smb_slow_to_som_fast:                   f64 `unit:"kg kg-1" unit_guess:"high"`,
	part_smb_fast_to_som_fast:                   f64 `unit:"kg kg-1" unit_guess:"high"`,
	part_som_to_smb_slow:                        f64 `unit:"kg kg-1" unit_guess:"high"`,
	part_som_to_smb_fast:                        f64 `unit:"kg kg-1" unit_guess:"high"`,
	cn_ratio_smb:                                f64 `unit:"1" unit_guess:"high"`,
	limit_clay_effect:                           f64 `unit:"kg kg-1"`,
	q10_factor:                                  f64 `unit:"1" unit_guess:"high"`,
	temperature_decomposition_optimal:           f64 `unit:"°C"`,
	moisture_decomposition_optimal:              f64 `unit:"0-1"`,
	ammonia_oxidation_rate_coeff_standard:       f64 `unit:"d-1"`,
	nitrite_oxidation_rate_coeff_standard:       f64 `unit:"d-1"`,
	transport_rate_coeff:                        f64 `unit:"d-1"`,
	specific_anaerobic_denitrification:          f64 `unit:"gN gC-1"`,
	immobilization_rate_coeff_no3:               f64 `unit:"d-1"`,
	immobilization_rate_coeff_nh4:               f64 `unit:"d-1"`,
	denit1:                                      f64 `unit:"1" unit_guess:"low"`,
	denit2:                                      f64 `unit:"1" unit_guess:"low"`,
	denit3:                                      f64 `unit:"1" unit_guess:"low"`,
	hydrolysis_km:                               f64 `unit:"mol L-1" unit_guess:"low"`,
	activation_energy:                           f64 `unit:"J mol-1" unit_guess:"high"`,
	hydrolysis_p1:                               f64 `unit:"1" unit_guess:"low"`,
	hydrolysis_p2:                               f64 `unit:"1" unit_guess:"low"`,
	atmospheric_resistance:                      f64 `unit:"s m-1"`,
	n2o_production_rate:                         f64 `unit:"d-1"`,
	inhibitor_nh3:                               f64 `unit:"kgN m-3"`,
	max_mineralization_depth:                    f64 `unit:"m" unit_guess:"high"`,
	use_kaiteew_temperature_on_decomposition: bool,
	use_kaiteew_moisture_on_decomposition:    bool,
	use_kaiteew_clay_on_decomposition:        bool,
	stics_params:                                Stics_Parameters,
	// MONICA 4 only, not in the C++ (docs/open-issues.md, a model change): soil
	// mineral N as rate/state with explicit limiting (core/soil/soil_mineral_n.odin)
	// instead of the in-place sequence. MONICA 3 name "MineralNAsRates".
	// Off by default.
	use_mineral_n_as_rates: bool,
}

// The defaults are general/soil-organic.json (the C++'s in-class
// initialisers differ in 15 values, e.g. q10_factor 2.9)
make_soil_organic_module_parameters :: proc() -> Soil_Organic_Module_Parameters {
	return Soil_Organic_Module_Parameters {
		som_slow_decomposition_coeff_standard = 1.3e-05,
		som_fast_decomposition_coeff_standard = 8.6e-05,
		smb_slow_maint_rate_standard = 1.00e-3,
		smb_fast_maint_rate_standard = 1.00e-2,
		smb_slow_death_rate_standard = 0.0054,
		smb_fast_death_rate_standard = 0.12,
		smb_utilization_efficiency = 0.43,
		som_slow_utilization_efficiency = 0.49,
		som_fast_utilization_efficiency = 0.35,
		aom_slow_utilization_efficiency = 0.16,
		aom_fast_utilization_efficiency = 0.27,
		aom_fast_max_c_to_n = 1000.0,
		part_som_fast_to_som_slow = 0.30,
		part_smb_slow_to_som_fast = 0.61,
		part_smb_fast_to_som_fast = 0.66,
		part_som_to_smb_slow = 0.0150,
		part_som_to_smb_fast = 0.0002,
		cn_ratio_smb = 6.70,
		limit_clay_effect = 0.25,
		q10_factor = 3.15,
		temperature_decomposition_optimal = 38.2,
		moisture_decomposition_optimal = 0.45,
		ammonia_oxidation_rate_coeff_standard = 1.0e-1,
		nitrite_oxidation_rate_coeff_standard = 0.2,
		transport_rate_coeff = 0.1,
		specific_anaerobic_denitrification = 0.1,
		immobilization_rate_coeff_no3 = 0.5,
		immobilization_rate_coeff_nh4 = 0.5,
		denit1 = 0.2,
		denit2 = 0.8,
		denit3 = 0.9,
		hydrolysis_km = 0.00334,
		activation_energy = 41000.0,
		hydrolysis_p1 = 4.259e-12,
		hydrolysis_p2 = 1.408e-12,
		atmospheric_resistance = 0.0025,
		n2o_production_rate = 0.015,
		inhibitor_nh3 = 1.0,
		max_mineralization_depth = 0.4,
		use_kaiteew_temperature_on_decomposition = true,
		use_kaiteew_moisture_on_decomposition = true,
		use_kaiteew_clay_on_decomposition = true,
		stics_params = make_stics_parameters(),
	}
}

// C++: Errors soilorganicmoduleparameters::merge(SoilOrganicModuleParameters*, Json)
soil_organic_module_parameters_merge :: proc(
	sop: ^Soil_Organic_Module_Parameters,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.Soil_Organic, j)
	res := default_merge(sop, j, soil_organic_module_parameters_merge)

	jx.set_double_value(&sop.som_slow_decomposition_coeff_standard, j, "som_slow_decomposition_coeff_standard")
	jx.set_double_value(&sop.som_fast_decomposition_coeff_standard, j, "som_fast_decomposition_coeff_standard")
	jx.set_double_value(&sop.smb_slow_maint_rate_standard, j, "smb_slow_maint_rate_standard")
	jx.set_double_value(&sop.smb_fast_maint_rate_standard, j, "smb_fast_maint_rate_standard")
	jx.set_double_value(&sop.smb_slow_death_rate_standard, j, "smb_slow_death_rate_standard")
	jx.set_double_value(&sop.smb_fast_death_rate_standard, j, "smb_fast_death_rate_standard")
	jx.set_double_value(&sop.smb_utilization_efficiency, j, "smb_utilization_efficiency")
	jx.set_double_value(&sop.som_slow_utilization_efficiency, j, "som_slow_utilization_efficiency")
	jx.set_double_value(&sop.som_fast_utilization_efficiency, j, "som_fast_utilization_efficiency")
	jx.set_double_value(&sop.aom_slow_utilization_efficiency, j, "aom_slow_utilization_efficiency")
	jx.set_double_value(&sop.aom_fast_utilization_efficiency, j, "aom_fast_utilization_efficiency")
	jx.set_double_value(&sop.aom_fast_max_c_to_n, j, "aom_fast_max_c_to_n")
	jx.set_double_value(&sop.part_som_fast_to_som_slow, j, "part_som_fast_to_som_slow")
	jx.set_double_value(&sop.part_smb_slow_to_som_fast, j, "part_smb_slow_to_som_fast")
	jx.set_double_value(&sop.part_smb_fast_to_som_fast, j, "part_smb_fast_to_som_fast")
	jx.set_double_value(&sop.part_som_to_smb_slow, j, "part_som_to_smb_slow")
	jx.set_double_value(&sop.part_som_to_smb_fast, j, "part_som_to_smb_fast")
	jx.set_double_value(&sop.cn_ratio_smb, j, "cn_ratio_smb")
	jx.set_double_value(&sop.limit_clay_effect, j, "limit_clay_effect")
	jx.set_double_value(&sop.q10_factor, j, "q10_factor")
	jx.set_double_value(&sop.temperature_decomposition_optimal, j, "temperature_decomposition_optimal")
	jx.set_double_value(&sop.moisture_decomposition_optimal, j, "moisture_decomposition_optimal")
	jx.set_double_value(
		&sop.ammonia_oxidation_rate_coeff_standard,
		j,
		"ammonia_oxidation_rate_coeff_standard",
	)
	jx.set_double_value(
		&sop.nitrite_oxidation_rate_coeff_standard,
		j,
		"nitrite_oxidation_rate_coeff_standard",
	)
	jx.set_double_value(&sop.transport_rate_coeff, j, "transport_rate_coeff")
	jx.set_double_value(&sop.specific_anaerobic_denitrification, j, "specific_anaerobic_denitrification")
	jx.set_double_value(&sop.immobilization_rate_coeff_no3, j, "immobilization_rate_coeff_no3")
	jx.set_double_value(&sop.immobilization_rate_coeff_nh4, j, "immobilization_rate_coeff_nh4")
	jx.set_double_value(&sop.denit1, j, "denit1")
	jx.set_double_value(&sop.denit2, j, "denit2")
	jx.set_double_value(&sop.denit3, j, "denit3")
	jx.set_double_value(&sop.hydrolysis_km, j, "hydrolysis_km")
	jx.set_double_value(&sop.activation_energy, j, "activation_energy")
	jx.set_double_value(&sop.hydrolysis_p1, j, "hydrolysis_p1")
	jx.set_double_value(&sop.hydrolysis_p2, j, "hydrolysis_p2")
	jx.set_double_value(&sop.atmospheric_resistance, j, "atmospheric_resistance")
	jx.set_double_value(&sop.n2o_production_rate, j, "n2o_production_rate")
	jx.set_double_value(&sop.inhibitor_nh3, j, "inhibitor_nh3")
	jx.set_double_value(&sop.max_mineralization_depth, j, "max_mineralization_depth")

	jx.set_bool_value(
		&sop.use_kaiteew_temperature_on_decomposition,
		j,
		"use_kaiteew_temperature_on_decomposition",
	)
	jx.set_bool_value(
		&sop.use_kaiteew_moisture_on_decomposition,
		j,
		"use_kaiteew_moisture_on_decomposition",
	)
	jx.set_bool_value(
		&sop.use_kaiteew_clay_on_decomposition,
		j,
		"use_kaiteew_clay_on_decomposition",
	)

	jx.set_bool_value(&sop.use_mineral_n_as_rates, j, "use_mineral_n_as_rates")

	if jx.is_object(jx.get(j, "stics")) {
		e := stics_parameters_merge(&sop.stics_params, jx.get(j, "stics"))
		tl.append_errors(&res, e)
	}

	return res
}

// C++: json11::Json soilorganicmoduleparameters::to_json(const SoilOrganicModuleParameters*)
//
// NOTE(c++-quirk): to_json is lossy - it emits neither the three
// __enable_kaiteew_*__ flags nor the nested stics_params, so a to_json/merge
// round trip does not preserve them. Reproduced.
soil_organic_module_parameters_to_json :: proc(
	sop: ^Soil_Organic_Module_Parameters,
	a: Allocator,
) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("SoilOrganicModuleParameters")},
		{"SOM_SlowDecCoeffStandard", jx.vu(sop.som_slow_decomposition_coeff_standard, "d-1", a)},
		{"SOM_FastDecCoeffStandard", jx.vu(sop.som_fast_decomposition_coeff_standard, "d-1", a)},
		{"SMB_SlowMaintRateStandard", jx.vu(sop.smb_slow_maint_rate_standard, "d-1", a)},
		{"SMB_FastMaintRateStandard", jx.vu(sop.smb_fast_maint_rate_standard, "d-1", a)},
		{"SMB_SlowDeathRateStandard", jx.vu(sop.smb_slow_death_rate_standard, "d-1", a)},
		{"SMB_FastDeathRateStandard", jx.vu(sop.smb_fast_death_rate_standard, "d-1", a)},
		{"SMB_UtilizationEfficiency", jx.vu(sop.smb_utilization_efficiency, "d-1", a)},
		{"SOM_SlowUtilizationEfficiency", jx.vu(sop.som_slow_utilization_efficiency, "", a)},
		{"SOM_FastUtilizationEfficiency", jx.vu(sop.som_fast_utilization_efficiency, "", a)},
		{"AOM_SlowUtilizationEfficiency", jx.vu(sop.aom_slow_utilization_efficiency, "", a)},
		{"AOM_FastUtilizationEfficiency", jx.vu(sop.aom_fast_utilization_efficiency, "", a)},
		{"AOM_FastMaxC_to_N", jx.vu(sop.aom_fast_max_c_to_n, "", a)},
		{"PartSOM_Fast_to_SOM_Slow", jx.vu(sop.part_som_fast_to_som_slow, "", a)},
		{"PartSMB_Slow_to_SOM_Fast", jx.vu(sop.part_smb_slow_to_som_fast, "", a)},
		{"PartSMB_Fast_to_SOM_Fast", jx.vu(sop.part_smb_fast_to_som_fast, "", a)},
		{"PartSOM_to_SMB_Slow", jx.vu(sop.part_som_to_smb_slow, "", a)},
		{"PartSOM_to_SMB_Fast", jx.vu(sop.part_som_to_smb_fast, "", a)},
		{"CN_Ratio_SMB", jx.vu(sop.cn_ratio_smb, "", a)},
		{"LimitClayEffect", jx.vu(sop.limit_clay_effect, "kg kg-1", a)},
		{"QTenFactor", jx.vu(sop.q10_factor, "", a)},
		{"TempDecOptimal", jx.vu(sop.temperature_decomposition_optimal, "°C", a)},
		{"MoistureDecOptimal", jx.vu(sop.moisture_decomposition_optimal, "%", a)},
		{
			"AmmoniaOxidationRateCoeffStandard",
			jx.vu(sop.ammonia_oxidation_rate_coeff_standard, "d-1", a),
		},
		{
			"NitriteOxidationRateCoeffStandard",
			jx.vu(sop.nitrite_oxidation_rate_coeff_standard, "d-1", a),
		},
		{"TransportRateCoeff", jx.vu(sop.transport_rate_coeff, "d-1", a)},
		{
			"SpecAnaerobDenitrification",
			jx.vu(sop.specific_anaerobic_denitrification, "g gas-N g CO2-C-1", a),
		},
		{"ImmobilisationRateCoeffNO3", jx.vu(sop.immobilization_rate_coeff_no3, "d-1", a)},
		{"ImmobilisationRateCoeffNH4", jx.vu(sop.immobilization_rate_coeff_nh4, "d-1", a)},
		{"Denit1", jx.vu(sop.denit1, "", a)},
		{"Denit2", jx.vu(sop.denit2, "", a)},
		{"Denit3", jx.vu(sop.denit3, "", a)},
		{"HydrolysisKM", jx.vu(sop.hydrolysis_km, "", a)},
		{"ActivationEnergy", jx.vu(sop.activation_energy, "", a)},
		{"HydrolysisP1", jx.vu(sop.hydrolysis_p1, "", a)},
		{"HydrolysisP2", jx.vu(sop.hydrolysis_p2, "", a)},
		{"AtmosphericResistance", jx.vu(sop.atmospheric_resistance, "s m-1", a)},
		{"N2OProductionRate", jx.vu(sop.n2o_production_rate, "d-1", a)},
		{"Inhibitor_NH3", jx.vu(sop.inhibitor_nh3, "kg N m-3", a)},
		{"MaxMineralisationDepth", jx.f(sop.max_mineralization_depth)},
	)
}
