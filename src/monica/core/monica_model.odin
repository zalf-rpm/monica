// The MonicaModel struct of monica-model.h (C++ MONICA 3) and
// monica-model.cpp's functions -
// makeMonicaModel, CO2ForDate (both overloads), groundwaterDepthForDate,
// clearEvents, the daily-sum accumulators, dailyReset, the fertiliser/
// irrigation/tillage apply wrappers, and setOtherCropHeightAndLAIt.
//
// serialize/deserialize: run/state.odin (JSON, support/serde). The
// Intercropping field and step()'s Intercropping-async branch are the link to
// the other crop's run (intercropping.odin): `intercropping`, the
// ic_after_crop_step/ic_after_soil_step calls in step(). Also dropped: both
// monicamodel::seedCrop overloads - the mas::schema::model::monica::
// CropSpec::Reader overload's only caller is
// run/daily-monica-fbp-component-main.cpp (an FBP entry point, not
// ported), and the CropParameters* overload is already commented out
// (dead code) in the C++ source itself. Sowing/AutomaticSowing worksteps
// inline the equivalent crop-construction logic directly,
// exactly like the real seedCrop's caller-less sibling would have.
//
// harvestCurrentCrop/incorporateCurrentCrop are at the end of this file.
// HarvestData::Spec/OptCarbonManagementData are hoisted into this package as
// Harvest_Spec/Harvest_Opt_Carbon_Management_Data, the same
// circular-dependency break used for Cutting_Value in crop_module.odin - the
// Harvest workstep lives in the `run` package, which imports `core`, so
// `core` cannot import it back.
//
// Every monicamodel:: function here is prefixed monica_model_ to avoid
// colliding with the same-named soilcolumn:: function it wraps (e.g.
// soilcolumn::applyIrrigation vs monicamodel::applyIrrigation both flatten
// into this one `core` package) - the same collision-avoidance convention
// already used for soil_temperature_step/soil_moisture_step/crop_module_step.
package core

import "base:runtime"
import clim "../../support/climate"
import "../../support/cr_math"
import d "../../support/date"
import p "../params"
import "../soil_params"
import "core:slice"
import "crop"
import "shared"
import "soil"
import "soil/stics"
import "intercropping"

// C++: struct monica::MonicaModel
Monica_Model :: struct {
	site_params:             p.Site_Parameters,
	env_params:              p.Environment_Parameters,
	crop_mod_params:         p.Crop_Module_Parameters,
	sim_params:              p.Simulation_Parameters,
	groundwater_information: p.Measured_Groundwater_Table_Information,
	soil_column:             shared.Soil_Column, // main soil data structure
	soil_temperature:        Soil_Temperature_Impl, // temperature code; see soil_temperature_impl.odin
	soil_moisture:           soil.Soil_Moisture, // moisture code
	soil_organic:            soil.Soil_Organic, // organic code
	soil_transport:          soil.Soil_Transport, // transport code
	current_crop_module:     ^crop.Crop_Module, // crop code for possibly planted crop; nil if none
	crop_to_soil:            shared.Crop_To_Soil, // what the soil components read from the crop today; crop_to_soil.odin

	// store applied fertiliser during one production process
	sum_mineral_fertilizer: f64 `unit:"kgN ha-1"`, // mineral N
	sum_organic_fertilizer: f64 `unit:"kgN ha-1"`, // organic N

	// stores the daily sum of applied fertiliser
	daily_sum_mineral_fertilizer:    f64 `unit:"kgN ha-1"`, // mineral N
	daily_sum_organic_fertilizer:    f64 `unit:"kgN ha-1"`, // organic N
	daily_sum_organic_fertilizer_dm: f64 `unit:"kgDM ha-1" unit_guess:"high"`,
	sum_organic_fertilizer_dm:       f64 `unit:"kgDM ha-1" unit_guess:"high"`,
	humus_balance_carry_over:        f64 `unit:"Heq ha-1"`,
	daily_sum_irrigation_water:      f64 `unit:"mm"`,
	opt_carbon_exported_residues:    f64 `unit:"kgDM ha-1"`,
	opt_carbon_returned_residues:    f64 `unit:"kgDM ha-1"`,
	current_step_date:               d.Date,
	// the climate data of every day so far (outputs read climate_data.#last.tavg),
	// and which elements the climate data has - the same every day
	climate_data: [dynamic][clim.ACD]f64,
	// what the model was made with (make_monica_model) - in the servers the
	// request's arena - for what the run adds to it later (the climate days,
	// worksteps' crops and residues), so that it goes with the request
	// (docs/performance.md O3)
	allocator:                     runtime.Allocator,
	climate_present:               bit_set[clim.ACD],
	current_events:                map[string]bool,
	previous_days_events:          map[string]bool,
	clear_crop_upon_next_day:      bool,
	days_with_crop:                int `unit:"d" unit_guess:"high"`,
	accumulated_n_stress:          f64 `unit:"1" unit_guess:"low"`,
	accumulated_water_stress:      f64 `unit:"1" unit_guess:"low"`,
	accumulated_heat_stress:       f64 `unit:"1" unit_guess:"low"`,
	accumulated_oxygen_stress:     f64 `unit:"1" unit_guess:"low"`,
	atmospheric_co2_concentration: f64 `unit:"ppm"`,
	atmospheric_o3_concentration:  f64 `unit:"ppb"`,
	groundwater_depth:             f64 `unit:"m"`,
	cultivation_method_count:      int `unit:"1"`,
	modules:                       Modules, // NOTE(deviation): modules run alongside, see soil_temperature_impl.odin
	// intercropping: this run's end of the link to the other crop's run (intercropping.odin); nil without
	intercropping:                 ^intercropping.Ic_Endpoint `serde:"-"`, // not state: the link (run/state.odin)
}

// C++: kj::Own<MonicaModel> monica::makeMonicaModel(const CentralParameterProvider&)
//
// Heap-allocated via `new` and never moved thereafter (risk register: every
// submodule below, and every CropModule created later by a Sowing/Transplant
// workstep, holds a pointer straight into these fields - &model.soil_column
// etc - so the model's address, and every field's address inside it, must
// stay stable for the whole run).
make_monica_model :: proc(
	cpp: ^p.Central_Parameter_Provider,
	allocator := context.allocator,
) -> ^Monica_Model {
	model := new(Monica_Model, allocator)
	model.allocator = allocator
	model.climate_data = make([dynamic][clim.ACD]f64, allocator)

	model.site_params = cpp.site_params
	model.env_params = cpp.env_params
	model.crop_mod_params = cpp.crop_params
	model.sim_params = cpp.sim_params
	model.groundwater_information = cpp.groundwater_information

	model.soil_column = shared.make_soil_column(
		model.sim_params.layer_thickness,
		cpp.soil_organic_mod_params.max_mineralization_depth,
		model.site_params.soil_parameters[:],
		allocator,
	)
	// NOTE(deviation): the implementation is chosen by sim.json's "Modules"
	// section (soil_temperature_impl.odin); without one it is
	// make_soil_temperature as in the C++. run_monica has checked the name.
	make_st, st_ok := soil_temperature_constructor(model.sim_params.modules.soil_temperature.module)
	assert(st_ok, "unknown modules.soil_temperature.module - check_modules_config wasn't called")
	model.soil_temperature = make_st(model, cpp, allocator)
	// NOTE(deviation): modules run alongside; nothing without sim.json
	// "Modules". Here, not later: they read the soil column as MONICA's own
	// soil temperature just did - make_soil_organic below moves part of the
	// organic carbon into its pools, which changes the organic matter.
	make_soil_temperature_drivers(model, cpp, allocator)
	model.soil_moisture = soil.make_soil_moisture(
		&model.soil_column,
		&model.site_params,
		cpp.soil_moisture_mod_params,
		&model.env_params,
		&model.crop_mod_params,
		model.sim_params.layer_thickness,
		allocator,
	)
	model.soil_organic = soil.make_soil_organic(&model.soil_column, cpp.soil_organic_mod_params)
	monica_model_choose_n_processes(model)
	model.soil_transport = soil.make_soil_transport(
		cpp.soil_transport_mod_params,
		&model.soil_column,
		&model.site_params,
		&model.env_params,
		&model.crop_mod_params,
	)

	// C++ in-class initialisers: std::set<std::string> currentEvents/
	// previousDaysEvents default-construct empty, never nullptr. Odin's zero
	// map value is nil, which panics on write (m[k] = v) - initialise both to
	// real, empty maps so monica_model_add_crop_events and clearEvents/
	// dailyReset's map reassignment can write to them from day one.
	model.current_events = make(map[string]bool, 0, allocator)
	model.previous_days_events = make(map[string]bool, 0, allocator)

	// The C++ wires fireEvent/addOrganicMatter/getSnowDepthAndCalcTempUnderSnow
	// callbacks into every CropModule; here the crop step returns its events,
	// gets the snow state and soil organic as parameters, and harvest and
	// cutting return their residues (docs/component-interfaces.md A4, A5, E1).

	// NOTE(deviation): evapotranspiration modules; nothing without sim.json
	// "Modules" (soil_evapotranspiration_impl.odin)
	make_evapotranspiration_modules(model, cpp, allocator)

	return model
}

// C++: [model](string event) { model->currentEvents.insert(std::move(event)); }
// - the crop step returns its events instead (Crop_Events).
monica_model_add_crop_events :: proc(model: ^Monica_Model, events: crop.Crop_Events) {
	names, n := crop.crop_event_names(events)
	for name in names[:n] {
		model.current_events[name] = true
	}
}

// C++: void monica::monicamodel::addDailySumFertiliser(MonicaModel*, double)
monica_model_add_daily_sum_fertiliser :: proc(model: ^Monica_Model, amount: f64) {
	model.daily_sum_mineral_fertilizer += amount
	model.sum_mineral_fertilizer += amount
}

// C++: void monica::monicamodel::addDailySumOrganicFertilizerDM(MonicaModel*, double)
monica_model_add_daily_sum_organic_fertilizer_dm :: proc(model: ^Monica_Model, amount_dm: f64) {
	model.daily_sum_organic_fertilizer_dm += amount_dm
	model.sum_organic_fertilizer_dm += amount_dm
}

// C++: void monica::monicamodel::addDailySumIrrigationWater(MonicaModel*, double)
monica_model_add_daily_sum_irrigation_water :: proc(model: ^Monica_Model, amount: f64) {
	model.daily_sum_irrigation_water += amount
}

// C++: void monica::monicamodel::resetFertiliserCounter(MonicaModel*)
monica_model_reset_fertiliser_counter :: proc(model: ^Monica_Model) {
	model.sum_mineral_fertilizer = 0
	model.sum_organic_fertilizer = 0
	model.sum_organic_fertilizer_dm = 0
}

// C++: void monica::monicamodel::addDailySumOrgFertiliser(MonicaModel*,
//        double, const OrganicMatterParameters&)
monica_model_add_daily_sum_org_fertiliser :: proc(
	model: ^Monica_Model,
	amount_fm: f64,
	params: ^p.Organic_Matter_Parameters,
) {
	aom_fast_factor := soil_params.AOM_TO_C * params.part_aom_to_aom_fast / params.cn_ratio_aom_fast
	aom_slow_factor := soil_params.AOM_TO_C * params.part_aom_to_aom_slow / params.cn_ratio_aom_slow
	som_factor :=
		(1 - (params.part_aom_to_aom_fast + params.part_aom_to_aom_slow)) *
		soil_params.AOM_TO_C /
		model.soil_column.layers[0].cn_ratio // TODO ask CN for correctness

	conversion :=
		aom_fast_factor +
		aom_slow_factor +
		som_factor +
		params.aom_nh4_content +
		params.aom_no3_content

	model.daily_sum_organic_fertilizer += amount_fm * params.aom_dry_matter_content * conversion
	model.sum_organic_fertilizer += amount_fm * params.aom_dry_matter_content * conversion
}

// C++: void monica::monicamodel::applyMineralFertiliser(MonicaModel*,
//        MineralFertilizerParameters, double)
monica_model_apply_mineral_fertiliser :: proc(
	model: ^Monica_Model,
	partition: p.Mineral_Fertilizer_Parameters,
	amount: f64,
	layer := 0, // NOTE(deviation): the C++ always uses the top layer
) {
	if !model.sim_params.use_n_min_fertilizing {
		shared.apply_mineral_fertiliser(&model.soil_column, partition, amount, layer)
		monica_model_add_daily_sum_fertiliser(model, amount)
	}
}

// C++: void monica::monicamodel::applyOrganicFertiliser(MonicaModel*, const
//        OrganicMatterParameters&, double, bool, int)
monica_model_apply_organic_fertiliser :: proc(
	model: ^Monica_Model,
	params: ^p.Organic_Matter_Parameters,
	amount_fm: f64,
	incorporation: bool,
	incorporate_into_layer_index: int = 0,
) {
	model.soil_organic.incorporation = incorporation
	soil.soil_organic_add_organic_matter_amount(
		&model.soil_organic,
		params,
		amount_fm,
		params.n_concentration,
		incorporate_into_layer_index,
	)
	monica_model_add_daily_sum_org_fertiliser(model, amount_fm, params)
	monica_model_add_daily_sum_organic_fertilizer_dm(
		model,
		amount_fm * params.aom_dry_matter_content,
	)
}

// C++: double monica::monicamodel::applyMineralFertiliserViaNMinMethod(
//        MonicaModel*, MineralFertilizerParameters, NMinCropParameters)
monica_model_apply_mineral_fertiliser_via_n_min_method :: proc(
	model: ^Monica_Model,
	partition: p.Mineral_Fertilizer_Parameters,
	cps: p.NMin_Crop_Parameters,
) -> f64 {
	ups := &model.sim_params.n_min_parameters
	return shared.apply_mineral_fertiliser_via_n_min_method(
		&model.soil_column,
		partition,
		cps.sampling_depth,
		cps.n_target,
		cps.n_target30,
		ups.min,
		ups.max,
		ups.delay,
	)
}

// C++: void monica::monicamodel::dailyReset(MonicaModel*)
monica_model_daily_reset :: proc(model: ^Monica_Model, allocator := context.allocator) {
	model.daily_sum_irrigation_water = 0.0
	model.daily_sum_mineral_fertilizer = 0.0
	model.daily_sum_organic_fertilizer = 0.0
	model.daily_sum_organic_fertilizer_dm = 0.0
	model.opt_carbon_exported_residues = 0.0
	model.opt_carbon_returned_residues = 0.0
	monica_model_clear_events(model)

	if model.clear_crop_upon_next_day {
		model.current_crop_module = nil
		model.clear_crop_upon_next_day = false
	}
}

// C++: void monica::monicamodel::applyIrrigation(MonicaModel*, double,
//        double, double)
//
// sulfateConcentration is accepted-but-unused in the C++ too (parameter name
// commented out there); dropped from the signature rather than kept as an
// unused parameter, since Odin has no anonymous-parameter equivalent to
// silence it.
monica_model_apply_irrigation :: proc(
	model: ^Monica_Model,
	amount: f64,
	nitrate_concentration: f64 = 0,
) {
	// if the production process has still some defined manual irrigation dates
	if !model.sim_params.use_automatic_irrigation {
		shared.apply_irrigation(&model.soil_column, amount, nitrate_concentration)
		model.soil_organic.irrigation_amount += amount
		monica_model_add_daily_sum_irrigation_water(model, amount)
	}
}

// NOT in the C++ master: monica_model_apply_irrigation into a layer (subsurface
// irrigation, see apply_irrigation_at_layer).
monica_model_apply_irrigation_at_layer :: proc(
	model: ^Monica_Model,
	amount: f64,
	nitrate_concentration: f64,
	layer: int,
) {
	if !model.sim_params.use_automatic_irrigation {
		shared.apply_irrigation_at_layer(&model.soil_column, amount, nitrate_concentration, layer)
		model.soil_organic.irrigation_amount += amount
		monica_model_add_daily_sum_irrigation_water(model, amount)
	}
}

// C++: void monica::monicamodel::applyTillage(MonicaModel*, double)
monica_model_apply_tillage :: proc(model: ^Monica_Model, depth: f64) {
	shared.apply_tillage(&model.soil_column, depth)
}

// C++: double monica::monicamodel::CO2ForDate(double year, double julianDay,
//        bool isLeapYear, RCP)
co2_for_date :: proc(year, julian_day: f64, is_leap_year: bool, rcp: p.RCP = .RCP85) -> f64 {
	decimal_date := year + julian_day / (is_leap_year ? 366.0 : 365.0)

	co2 := 0.0
	switch rcp {
	case .RCP19:
		co2 =
			309.61 +
			110.21 / (1 + cr_math.exp(-(0.0819 * (decimal_date - 1995.41)))) +
			(2.5 * cr_math.sin((decimal_date - 0.5) / 0.1592))
	case .RCP26:
		co2 =
			306.23 +
			158.52 / (1 + cr_math.exp(-(0.0601 * (decimal_date - 2005.77)))) +
			(2.5 * cr_math.sin((decimal_date - 0.5) / 0.1592))
	case .RCP34:
		co2 =
			302.24 +
			185.07 / (1 + cr_math.exp(-(0.0512 * (decimal_date - 2010.26)))) +
			(2.5 * cr_math.sin((decimal_date - 0.5) / 0.1592))
	case .RCP45:
		co2 =
			292.83 +
			348.08 / (1 + cr_math.exp(-(0.0349 * (decimal_date - 2036.46)))) +
			(2.5 * cr_math.sin((decimal_date - 0.5) / 0.1592))
	case .RCP60:
		co2 =
			287.56 +
			474.21 / (1 + cr_math.exp(-(0.0301 * (decimal_date - 2052.37)))) +
			(2.5 * cr_math.sin((decimal_date - 0.5) / 0.1592))
	case .RCP70:
		co2 =
			277.25 +
			1338.47 / (1 + cr_math.exp(-(0.0237 * (decimal_date - 2110.06)))) +
			(2.5 * cr_math.sin((decimal_date - 0.5) / 0.1592))
	case .RCP85:
		fallthrough
	case:
		co2 =
			294.27 +
			2361.06 / (1 + cr_math.exp(-(0.0287 * (decimal_date - 2120.53)))) +
			(2.5 * cr_math.sin((decimal_date - 0.5) / 0.1592))
	}

	return co2
}

// C++: double monica::monicamodel::CO2ForDate(const Date&, RCP)
co2_for_date_from_date :: proc(dt: d.Date, rcp: p.RCP = .RCP85) -> f64 {
	return co2_for_date(f64(d.year(dt)), f64(d.julian_day(dt)), d.is_leap_year(dt), rcp)
}

// C++: double monica::monicamodel::groundwaterDepthForDate(double, double,
//        int, double, bool)
groundwater_depth_for_date :: proc(
	max_gw_depth_m: f64,
	min_gw_depth_m: f64,
	min_gw_depth_month: int,
	julian_day: f64,
	is_leap_year: bool,
) -> f64 {
	days := 365.0
	if is_leap_year {
		days = 366.0
	}

	mean_gw_depth_m := (max_gw_depth_m + min_gw_depth_m) / 2.0
	gw_amplitude_m := (max_gw_depth_m - min_gw_depth_m) / 2.0

	sinus := cr_math.sin(
		((julian_day / days * 360.0) - 90.0 - ((f64(min_gw_depth_month) * 30.0) - 15.0)) *
		3.14159265358979 /
		180.0,
	)

	gw_depth_m := mean_gw_depth_m + (sinus * gw_amplitude_m)

	if gw_depth_m < 0.0 {
		gw_depth_m = 20.0
	}

	return gw_depth_m
}

// C++: void monica::monicamodel::clearEvents(MonicaModel*)
//
// Odin maps are reference-like (assignment aliases the same backing store),
// so - unlike C++'s std::set copy-assignment, a genuine deep copy -
// previousDaysEvents is handed the old currentEvents map as-is and
// currentEvents gets the map previousDaysEvents had, cleared - rather than
// clearing currentEvents in place after the alias (which would also empty
// previousDaysEvents, since they'd share the same backing store). The two maps
// are reused, not one made per day (docs/performance.md O3).
monica_model_clear_events :: proc(model: ^Monica_Model) {
	model.previous_days_events, model.current_events = model.current_events, model.previous_days_events
	clear(&model.current_events)
}

// Today's climate data (the last day of model.climate_data).
monica_model_today :: proc(model: ^Monica_Model) -> clim.Day {
	return {model.climate_data[len(model.climate_data) - 1], model.climate_present}
}

// ---------------------------------------------------------------------------
// harvestCurrentCrop / incorporateCurrentCrop, and the HarvestData::Spec /
// OptCarbonManagementData payload types they need, hoisted from the Harvest
// workstep (src/worksteps/harvest.h) for the same reason Cutting_Value was
// hoisted into crop_module.odin: `core` cannot import the `run` package that
// will own the Harvest workstep itself.
// ---------------------------------------------------------------------------

// C++: enum HarvestData::CropUsage { greenManure = 0, biomassProduction }
Harvest_Crop_Usage :: enum {
	Green_Manure,
	Biomass_Production,
}

// C++: struct HarvestData::Spec::Value
Harvest_Spec_Value :: struct {
	export_share: f64 `unit:"0-1"`, // of the organ's biomass; the C++'s exportPercentage (in %, default 100)
	incorporate:  bool, // C++ in-class default: true
}

// C++: struct HarvestData::Spec
Harvest_Spec :: struct {
	organ_to_spec_val: map[int]Harvest_Spec_Value,
}

// C++: struct HarvestData::OptCarbonManagementData
Harvest_Opt_Carbon_Management_Data :: struct {
	optimize_carbon_conservation:      bool,
	crop_impact_on_humus_balance: f64 `unit:"Heq ha-1" unit_guess:"medium"`,
	max_residue_recover_fraction: f64 `unit:"0-1" unit_guess:"high"`, // C++ in-class default: 1
	crop_usage:                   Harvest_Crop_Usage, // C++ in-class default: biomassProduction
	residue_heq:                  f64 `unit:"Heq tDM-1" unit_guess:"medium"`,
	organic_fertilizer_heq:       f64 `unit:"Heq tDM-1" unit_guess:"medium"`,
}

// C++: void monica::monicamodel::harvestCurrentCrop(MonicaModel*, bool,
//        const HarvestData::Spec&, HarvestData::OptCarbonManagementData, int)
//
// Iterates spec.organ2specVal in ascending key order to match C++
// std::map's sorted iteration - the accumulators below (cropYield,
// primaryCropYield, sumOrganResidueBiomassAsOverlay,
// sumOrganResidueBiomassToIncorporate) are order-sensitive floating-point
// sums (applyCutting sorts its keys for the same reason).
monica_model_harvest_current_crop :: proc(
	model: ^Monica_Model,
	exported: bool,
	spec: Harvest_Spec,
	opt_carb_mgmt_data: Harvest_Opt_Carbon_Management_Data = {
		max_residue_recover_fraction = 1,
		crop_usage = .Biomass_Production,
	},
	incorporate_into_layer_index: int = 0,
	allocator := context.allocator,
) {
	if model.current_crop_module != nil {
		cm := model.current_crop_module

		// prepare to add root and crop residues to soilorganic (AOMs)
		// dead root biomass has already been added daily, so just living root
		// biomass is left
		root_biomass := cm.organ_green_biomass[0]
		roots := crop.add_and_distribute_root_biomass_in_soil(cm, root_biomass, allocator)
		if len(roots) > 0 {
			soil.soil_organic_add_organic_matter(
				&model.soil_organic,
				&cm.residue_params.base,
				roots,
				cm.n_concentration_root,
			)
		}
		delete(roots)

		if exported && len(spec.organ_to_spec_val) == 0 {
			if opt_carb_mgmt_data.optimize_carbon_conservation {
				residue_biomass := crop.get_residue_biomass(cm, false, -1)
				// kg ha-1, secondary yield is ignored with this approach
				crop_contrib_to_humus := opt_carb_mgmt_data.crop_impact_on_humus_balance
				applied_organic_fertilizer_dry_matter := model.sum_organic_fertilizer_dm // kg ha-1
				intermediate_humus_balance :=
					model.humus_balance_carry_over +
					crop_contrib_to_humus +
					applied_organic_fertilizer_dry_matter /
						1000.0 *
						opt_carb_mgmt_data.organic_fertilizer_heq -
					model.site_params.soil_specific_humus_balance_correction
				potential_humus_from_residues :=
					residue_biomass / 1000.0 * opt_carb_mgmt_data.residue_heq

				fraction_to_be_left_on_field := 0.0
				if potential_humus_from_residues > 0 {
					fraction_to_be_left_on_field =
						-intermediate_humus_balance / potential_humus_from_residues
					if fraction_to_be_left_on_field > 1 {
						fraction_to_be_left_on_field = 1.0
					} else if fraction_to_be_left_on_field < 0 {
						fraction_to_be_left_on_field = 0.0
					}
				}

				if opt_carb_mgmt_data.crop_usage == .Green_Manure {
					// if the crop is used as green manure, all the residues are
					// incorporated regardless the humus balance
					fraction_to_be_left_on_field = 1.0
				}

				// calculate theoretical residue removal
				model.opt_carbon_returned_residues = residue_biomass * fraction_to_be_left_on_field
				model.opt_carbon_exported_residues =
					residue_biomass - model.opt_carbon_returned_residues

				// adjust it if technically unfeasible
				max_exported_residues :=
					residue_biomass * opt_carb_mgmt_data.max_residue_recover_fraction
				if model.opt_carbon_exported_residues > max_exported_residues {
					model.opt_carbon_exported_residues = max_exported_residues
					model.opt_carbon_returned_residues =
						residue_biomass - model.opt_carbon_exported_residues
				}

				soil.soil_organic_add_organic_matter_amount(
					&model.soil_organic,
					&cm.residue_params.base,
					model.opt_carbon_returned_residues,
					crop.get_residues_n_concentration(cm, -1),
					incorporate_into_layer_index,
					allocator,
				)

				model.humus_balance_carry_over =
					intermediate_humus_balance +
					model.opt_carbon_returned_residues / 1000.0 * opt_carb_mgmt_data.residue_heq
			} else { 	// old default behavior
				residue_biomass := crop.get_residue_biomass(
					cm,
					model.sim_params.use_secondary_yields,
					-1,
				)
				residue_n_concentration := crop.get_residues_n_concentration(cm, -1)
				soil.soil_organic_add_organic_matter_amount(
					&model.soil_organic,
					&cm.residue_params.base,
					residue_biomass,
					residue_n_concentration,
					incorporate_into_layer_index,
					allocator,
				)
			}
		} else if len(spec.organ_to_spec_val) != 0 { 	// harvest with a more detailed specification
			crop_yield := 0.0
			primary_crop_yield := 0.0
			sum_organ_residue_biomass_as_overlay := 0.0
			sum_organ_residue_biomass_to_incorporate := 0.0
			primary_yield_organ_ids := crop.organ_ids_for_primary_yield(cm, allocator)

			keys := make([dynamic]int, 0, len(spec.organ_to_spec_val), allocator)
			for k in spec.organ_to_spec_val {
				append(&keys, k)
			}
			slice.sort(keys[:])

			for organ_id in keys {
				spec_val := spec.organ_to_spec_val[organ_id]
				// ignore root, is probably an error, when the user specified the
				// root organ (0) as something to harvest
				if organ_id == 0 {
					continue
				}
				organ_biomass := cm.organ_biomass[organ_id]
				organ_yield := organ_biomass * spec_val.export_share
				crop_yield += organ_yield
				if primary_yield_organ_ids[organ_id + 1] {
					primary_crop_yield += organ_yield
				}
				if spec_val.incorporate {
					sum_organ_residue_biomass_to_incorporate += organ_biomass - organ_yield
				} else {
					sum_organ_residue_biomass_as_overlay += organ_biomass - organ_yield
				}
			}
			total_residue_biomass := crop.get_residue_biomass(cm, false, crop_yield)
			total_residue_biomass_to_incorporate :=
				total_residue_biomass - sum_organ_residue_biomass_as_overlay
			residues_n_concentration := crop.get_residues_n_concentration(cm, primary_crop_yield)
			soil.soil_organic_add_organic_matter_amount(
				&model.soil_organic,
				&cm.residue_params.base,
				total_residue_biomass_to_incorporate,
				residues_n_concentration,
				incorporate_into_layer_index,
				allocator,
			)
		} else {
			// prepare to add the total plant to soilorganic (AOMs)
			aboveground_biomass := cm.aboveground_biomass
			aboveground_biomass_n_concentration := cm.n_concentration_aboveground_biomass
			soil.soil_organic_add_organic_matter_amount(
				&model.soil_organic,
				&cm.residue_params.base,
				aboveground_biomass,
				aboveground_biomass_n_concentration,
				incorporate_into_layer_index,
				allocator,
			)
		}
	}

	model.clear_crop_upon_next_day = true
}

// C++: void monica::monicamodel::incorporateCurrentCrop(MonicaModel*)
monica_model_incorporate_current_crop :: proc(
	model: ^Monica_Model,
	allocator := context.allocator,
) {
	if model.current_crop_module != nil {
		cm := model.current_crop_module

		// prepare to add root and crop residues to soilorganic (AOMs)
		total_biomass := cm.total_biomass
		total_n_content :=
			crop.get_aboveground_biomass_n_content(cm) + cm.n_concentration_root * cm.organ_biomass[0]
		total_n_concentration := total_n_content / total_biomass

		soil.soil_organic_add_organic_matter_amount(
			&model.soil_organic,
			&cm.residue_params.base,
			total_biomass,
			total_n_concentration,
			0,
			allocator,
		)
	}

	model.clear_crop_upon_next_day = true
}

// ---------------------------------------------------------------------------
// step() / generalStep() / cropStep() - the daily orchestration entry
// points.
//
// step(): the Intercropping-async branch is the link to the other crop's run
// (intercropping.odin), nil without intercropping.
// ---------------------------------------------------------------------------

// C++: void monica::monicamodel::step(MonicaModel*)
monica_model_step :: proc(model: ^Monica_Model, allocator := context.allocator) {
	// C++: moved here from generalStep, so that the crop module's ET0 and the
	// soil moisture's see the same day's CO2
	date := model.current_step_date
	daily_climate := monica_model_today(model)
	// first try to get CO2 concentration from climate data
	if co2v, ok := clim.day_get(daily_climate, .co2); ok {
		model.atmospheric_co2_concentration = co2v
	} else if co2s, ok2 := model.env_params.atmospheric_co2_by_year[d.year(date)]; ok2 {
		// try to get yearly values from UserEnvironmentParameters
		model.atmospheric_co2_concentration = co2s
		// potentially use MONICA algorithm to calculate CO2 concentration
	} else if int(model.env_params.atmospheric_co2) <= 0 {
		model.atmospheric_co2_concentration = co2_for_date_from_date(date, model.env_params.rcp)
		// if everything fails value in UserEnvironmentParameters for the whole simulation
	} else {
		model.atmospheric_co2_concentration = model.env_params.atmospheric_co2
	}

	if model.current_crop_module != nil && !model.clear_crop_upon_next_day {
		monica_model_crop_step(model, allocator)
	}
	// intercropping: the day's crop exchange without a crop (C++: the
	// Intercropping-async branch), the moisture of the other crop's run
	if model.intercropping != nil {
		intercropping.ic_after_crop_step(model.intercropping)
	}

	monica_model_general_step(model, allocator)

	if model.intercropping != nil {
		intercropping.ic_after_soil_step(model.intercropping)
	}
}

// C++: void monica::monicamodel::generalStep(MonicaModel*)
//
// soil_temperature_step takes soil_coverage/snow_depth/temp_under_snow as
// explicit parameters instead of reading them through a `monica` back-
// pointer the way the C++ SoilTemperature does (see soil_temperature.odin).
monica_model_general_step :: proc(model: ^Monica_Model, allocator := context.allocator) {
	date := model.current_step_date
	julday := d.julian_day(date)
	leap_year := d.is_leap_year(date)

	daily_climate := monica_model_today(model)
	tmin := daily_climate.values[.tmin]

	// The crop as the soil components see it today (crop_to_soil.odin):
	// after the crop step and the worksteps before it. Nothing below changes
	// the crop.
	model.crop_to_soil = crop_to_soil_of(model.current_crop_module, model.clear_crop_upon_next_day)
	// intercropping with shared water use: B's transpiration for A's soil
	ic := model.intercropping
	shared_water := ic != nil && ic.use_shared_water_use
	if shared_water && ic.side == .B {
		intercropping.ic_post_water_claims(ic, model.crop_to_soil, len(model.soil_column.layers))
	}
	tavg := daily_climate.values[.tavg]
	tmax := daily_climate.values[.tmax]
	precip := daily_climate.values[.precip]
	wind := daily_climate.values[.wind]
	globrad := daily_climate.values[.globrad]

	// test if data for relhumid are available; if not, value is set to -1.0
	relhumid := -1.0
	if v, ok := clim.day_get(daily_climate, .relhumid); ok {
		relhumid = v
	}

	// as for the crop step: -1.0 without sunshine hours in the climate data
	sunhours := -1.0
	if v, ok := clim.day_get(daily_climate, .sunhours); ok {
		sunhours = v
	}

	// test if simulated gw or measured values should be used
	gw_available, gw_depth := p.get_groundwater_information(
		&model.groundwater_information,
		date,
		allocator,
	)
	if gw_available {
		model.groundwater_depth = max(0.0, gw_depth)
	} else {
		model.groundwater_depth = groundwater_depth_for_date(
			model.env_params.max_groundwater_depth,
			model.env_params.min_groundwater_depth,
			model.env_params.min_groundwater_depth_month,
			f64(julday),
			leap_year,
		)
	}

	shared.delete_aom_pool(&model.soil_column)

	possible_delayed_fertilizer_amount := shared.apply_possible_delayed_fertilizer(&model.soil_column)
	monica_model_add_daily_sum_fertiliser(model, possible_delayed_fertilizer_amount)
	possible_top_dressing_amount := shared.apply_possible_top_dressing(&model.soil_column)
	monica_model_add_daily_sum_fertiliser(model, possible_top_dressing_amount)

	if model.current_crop_module != nil &&
	   model.sim_params.use_n_min_fertilizing &&
	   model.current_crop_module.crop_params.cultivar_params.is_winter_crop &&
	   int(julday) == model.sim_params.n_min_fertilizing_doy {
		shared.clear_top_dressing_params(&model.soil_column)
		sps := model.current_crop_module.crop_params.species_params
		fertilizer_amount := monica_model_apply_mineral_fertiliser_via_n_min_method(
			model,
			model.sim_params.n_min_fertilizer,
			p.NMin_Crop_Parameters {
				sampling_depth = sps.sampling_depth,
				n_target = sps.target_n_sampling_depth,
				n_target30 = sps.target_n30,
			},
		)
		monica_model_add_daily_sum_fertiliser(model, fertilizer_amount)
	}

	soil_coverage := model.crop_to_soil.soil_coverage // 0 without a crop
	// NOTE(deviation): dispatch on the configured implementation
	// (soil_temperature_impl.odin); MONICA's own gets exactly the C++ call.
	modules_day: Soil_Temperature_Daily
	if soil_temperature_modules_configured(model) {
		modules_day = soil_temperature_daily(model, int(julday), daily_climate, soil_coverage)
	}
	switch &st in model.soil_temperature {
	case soil.Soil_Temperature:
		soil.soil_temperature_step(
			&st,
			tmin,
			tmax,
			globrad,
			soil_coverage,
			model.soil_moisture.snow_component.snow_depth,
			model.soil_moisture.frost_component.temperature_under_snow,
		)
	case ^Soil_Temperature_Module:
		soil_temperature_module_step(model, st, &modules_day)
		soil_temperature_module_scatter(model, st)
	}
	// NOTE(deviation): modules configured to run alongside, on the same values
	for d in model.modules.soil_temperature_stepping {
		soil_temperature_module_step(model, d, &modules_day)
	}

	// first try to get ReferenceEvapotranspiration from climate data
	et0 := -1.0
	if v, ok := clim.day_get(daily_climate, .et0); ok {
		et0 = v
	}

	// plan-code-structure.md C: the components' mass balances (mass_balance.odin)
	water_start: f64
	when MONICA_BALANCE_CHECKS {
		water_start = balance_water_start(model)
	}
	other_transpiration: []f64
	if shared_water && ic.side == .A {
		other_transpiration = intercropping.ic_take_water_claims(ic, len(model.soil_column.layers))
	}
	soil.soil_moisture_step(
		&model.soil_moisture,
		soil.Soil_Moisture_In {
			crop = model.crop_to_soil,
			groundwater_depth = model.groundwater_depth,
			precipitation = precip,
			max_air_temperature = tmax,
			min_air_temperature = tmin,
			mean_air_temperature = tavg,
			relative_humidity = relhumid / 100.0,
			wind_speed = wind,
			wind_speed_height = model.env_params.wind_speed_height,
			global_radiation = globrad,
			sunshine_hours = sunhours,
			julian_day = int(julday),
			external_et0 = et0,
			irrigation = model.daily_sum_irrigation_water,
			dual_kc_method = model.sim_params.dual_kc_method,
			other_transpiration = other_transpiration,
		},
	)
	when MONICA_BALANCE_CHECKS {
		balance_check_water(model, water_start)
	}
	if shared_water {
		if ic.side == .A {
			intercropping.ic_post_shared_water(ic, &model.soil_moisture)
		} else {
			intercropping.ic_take_shared_water(ic, &model.soil_moisture)
		}
	}
	n_start: Balance_Start
	when MONICA_BALANCE_CHECKS {
		n_start = balance_n_start(model)
	}

	if model.soil_organic.mod_params.use_mineral_n_as_rates {
		soil.soil_n_step_as_rates(
			&model.soil_organic,
			&model.soil_transport,
			tavg,
			precip,
			wind,
			model.crop_to_soil,
		)
		when MONICA_BALANCE_CHECKS {
			balance_check_n_c(model, n_start)
		}
	} else {
		soil.soil_organic_step(&model.soil_organic, tavg, precip, wind, model.crop_to_soil)
		when MONICA_BALANCE_CHECKS {
			balance_check_n_c(model, n_start, .Organic)
			n_start = balance_n_start(model)
		}
		soil.soil_transport_step(&model.soil_transport, model.crop_to_soil)
		when MONICA_BALANCE_CHECKS {
			balance_check_n_c(model, n_start, .Transport)
		}
	}
}

// C++: void monica::monicamodel::cropStep(MonicaModel*)
//
// The commented-out VOC-emissions block at the end of the C++ function
// (never compiled there either) is not ported.
monica_model_crop_step :: proc(model: ^Monica_Model, allocator := context.allocator) {
	date := model.current_step_date
	daily_climate := monica_model_today(model)

	// do nothing if there is no crop
	if model.current_crop_module == nil {
		return
	}

	model.days_with_crop += 1

	// C++ genuine dead store: computed (`unsigned int julday =
	// date.julianDay();`) but never read anywhere in the rest of cropStep -
	// kept for fidelity, like the port's other C++ dead stores ("_ = x").
	julday := d.julian_day(date)
	_ = julday

	tavg := daily_climate.values[.tavg]
	tmax := daily_climate.values[.tmax]
	tmin := daily_climate.values[.tmin]
	globrad := daily_climate.values[.globrad]

	// first try to get CO2 concentration from climate data
	if o3v, ok := clim.day_get(daily_climate, .o3); ok {
		model.atmospheric_o3_concentration = o3v
	} else if o3s, ok2 := model.env_params.atmospheric_o3_by_year[d.year(date)]; ok2 {
		// try to get yearly values from UserEnvironmentParameters
		model.atmospheric_o3_concentration = o3s
		// if everything fails value in UserEnvironmentParameters for the whole simulation
	} else {
		model.atmospheric_o3_concentration = model.env_params.atmospheric_o3
	}

	// test if data for sunhours are available; if not, value is set to -1.0
	sunhours := -1.0
	if v, ok := clim.day_get(daily_climate, .sunhours); ok {
		sunhours = v
	}

	// test if data for relhumid are available; if not, value is set to -1.0
	relhumid := -1.0
	if v, ok := clim.day_get(daily_climate, .relhumid); ok {
		relhumid = v
	}

	wind := -1.0
	if v, ok := clim.day_get(daily_climate, .wind); ok {
		wind = v
	}

	precip := daily_climate.values[.precip]

	// check if reference evapotranspiration was provided via climate files
	et0 := -1.0
	if v, ok := clim.day_get(daily_climate, .et0); ok {
		et0 = v
	}

	wind_speed_height := model.env_params.wind_speed_height

	// what the crop reads from the soil column today (crop_to_soil.odin)
	model.current_crop_module.soil = shared.soil_to_crop_of(&model.soil_column)
	events := crop.crop_module_step(
		model.current_crop_module,
		tavg,
		tmax,
		tmin,
		globrad,
		sunhours,
		date,
		(relhumid / 100.0),
		wind,
		wind_speed_height,
		model.atmospheric_co2_concentration,
		model.atmospheric_o3_concentration,
		precip,
		et0,
		snow_for_crop(&model.soil_moisture),
		monica_model_dead_roots_sink(model),
		allocator,
	)
	monica_model_add_crop_events(model, events)

	if model.sim_params.use_automatic_irrigation &&
	   (!d.is_valid(model.sim_params.automatic_irrigation_parameters.start_date) ||
			   d.le(model.sim_params.automatic_irrigation_parameters.start_date, date)) &&
	   (!d.is_valid(model.sim_params.automatic_irrigation_parameters.end_date) ||
			   d.le(date, model.sim_params.automatic_irrigation_parameters.end_date)) {
		irrigation_triggered, irrigation_amount := shared.apply_irrigation_via_trigger(
			&model.soil_column,
			&model.sim_params.automatic_irrigation_parameters,
			irrigation_crop_window(model.current_crop_module),
		)
		if irrigation_triggered {
			model.soil_organic.irrigation_amount += irrigation_amount
			monica_model_add_daily_sum_irrigation_water(model, irrigation_amount)
		}
	}

	model.accumulated_n_stress += model.current_crop_module.crop_n_reduction
	model.accumulated_water_stress += model.current_crop_module.transpiration_deficit
	model.accumulated_heat_stress += model.current_crop_module.crop_heat_reduction
	model.accumulated_oxygen_stress += model.current_crop_module.oxygen_deficit
}

// Soil organic's nitrification, denitrification and N2O production: MONICA's
// (make_soil_organic) or, each on its own, STICS' (the research package
// soil/stics) per Soil_Organic_Module_Parameters.stics_params.
monica_model_choose_n_processes :: proc(model: ^Monica_Model) {
	so := &model.soil_organic
	sp := &so.mod_params.stics_params
	if sp.use_nit {
		so.nitrify = stics.nitrification
	}
	if sp.use_denit {
		so.denitrify = stics.denitrification
	}
	if sp.use_n2o {
		so.produce_n2o = stics.n2o_production
	}
}
