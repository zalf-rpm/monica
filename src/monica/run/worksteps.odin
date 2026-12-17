// The concrete workstep merge/apply/condition/reinit functions and
// make_*_workstep factories, spread across src/worksteps/*.cpp in the C++
// MONICA 3 - see workstep.odin's header comment for why they all
// live in this `run` package instead.
//
// make*Workstep's non-JSON overloads (e.g. makeIrrigationWorkstep(Date,
// double, ...)) are not ported: in the C++ only the JSON-taking overload is
// ever called (from run/workstep.cpp's makeWorkstep) - the others have no
// caller.
package run

import clim "../../support/climate"
import "../names"
import d "../../support/date"
import jx "../../support/jsonx"
import tl "../../support/tools"
import core "../core"
import intercropping "../core/intercropping"
import crop "../core/crop"
import shared "../core/shared"
import soil "../core/soil"
import mio "../io"
import p "../params"
import "core:log"
import "core:fmt"
import "core:strings"

// ---------------------------------------------------------------------------
// Sowing (src/worksteps/sowing.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(SowingData*, json11::Json)
//
// s.crop_params is default-constructed via make_crop_parameters() before the
// merge below, not left at Odin's zero value: C++'s CropParameters has
// in-class member defaults (e.g. SpeciesParameters::KC25/KO25/AEKC/AEKO/AEVC,
// the Farquhar-model constants), and species/cultivar JSON files routinely
// omit fields that are meant to just take those defaults. Without this,
// every such field silently reads back as 0 instead of its real default -
// this exact gap froze crop growth solid from the second phenological stage
// onward (KC25=KO25=0 makes vc_CO2CompensationPoint's Mkc*Oi/Mko a 0/0 NaN),
// caught by comparing a full run with the C++. The same
// "make_X() before merge" fix already applies to Env.params in
// run_monica.odin's env_merge.
sowing_merge :: proc(s: ^Sowing_Data, j: jx.Value, allocator := context.allocator) -> tl.Errors {
	j := names.to_new(.Sowing, j)
	res: tl.Errors
	s.crop_params = p.make_crop_parameters()


	// the crop: format 2's {is_perennial_crop, species, cultivar, residue,
	// perennial_phase: {species, cultivar}}, or today's {is-perennial-crop,
	// cropParams: {species, cultivar}, residueParams, perennialCropParams}
	jc := jx.get(j, "crop")
	if jx.is_object(jc) {
		old_shape := !jx.is_null(jx.get(jc, "cropParams"))
		cps := old_shape ? jx.get(jc, "cropParams") : jc
		perennial_key := old_shape ? "is-perennial-crop" : "is_perennial_crop"
		if jx.is_bool(jx.get(jc, perennial_key)) {
			s.is_perennial_crop = jx.bool_value_of(jx.get(jc, perennial_key))
		}

		if jx.has_object_shape(cps, "species") && jx.has_object_shape(cps, "cultivar") {
			_ = p.crop_parameters_merge(&s.crop_params, cps)
			for e in p.crop_parameters_check(&s.crop_params, allocator) {
				tl.append_error(&res, e)
			}

			if val, ok := s.is_perennial_crop.?; ok {
				s.crop_params.cultivar_params.is_perennial_crop = val
			} else {
				s.is_perennial_crop = s.crop_params.cultivar_params.is_perennial_crop
			}

			s.is_valid = true
		} else {
			tl.append_error(
				&res,
				strings.concatenate(
					{"Couldn't find the crop's 'species' or 'cultivar':\n", jx.dump(jc, allocator)},
					allocator,
				),
			)
			s.is_valid = false
		}

		if val, ok := s.is_perennial_crop.?; ok && val {
			jcps := jx.get(jc, old_shape ? "perennialCropParams" : "perennial_phase")
			if jx.has_object_shape(jcps, "species") && jx.has_object_shape(jcps, "cultivar") {
				s.separate_perennial_crop_params = new(p.Crop_Parameters, allocator)
				s.separate_perennial_crop_params^ = p.make_crop_parameters()
				_ = p.crop_parameters_merge(s.separate_perennial_crop_params, jcps)
				for e in p.crop_parameters_check(s.separate_perennial_crop_params, allocator) {
					tl.append_error(&res, fmt.aprintf("the perennial phase's %s", e, allocator = allocator))
				}
			}
		}

		residue := jx.get(jc, old_shape ? "residueParams" : "residue")
		if jx.is_object(residue) {
			_ = p.crop_residue_parameters_merge(&s.residue_params, residue)
		} else {
			tl.append_error(
				&res,
				strings.concatenate(
					{"Couldn't find the crop's residue parameters ('residue'):\n", jx.dump(jc, allocator)},
					allocator,
				),
			)
			s.is_valid = false
		}
	}

	jx.set_int_value(&s.plant_density, j, "plant_density")
	if s.plant_density > 0 {
		s.crop_params.species_params.plant_density = s.plant_density
	}
	// FAO-56 Dual Kc: optional initial Kcb at sowing (default 0.15 = bare soil)
	jx.set_double_value(&s.initial_kcb, j, "initial_kcb")

	return res
}

// C++: bool workstep::apply(SowingData*, Workstep*, MonicaModel*)
sowing_apply :: proc(
	s: ^Sowing_Data,
	ws: ^Workstep,
	model: ^core.Monica_Model,
	allocator := context.allocator,
) -> bool {
	workstep_apply_common(ws, model)

	model.days_with_crop = 0
	model.accumulated_n_stress = 0.0
	model.accumulated_water_stress = 0.0
	model.accumulated_heat_stress = 0.0
	model.accumulated_oxygen_stress = 0.0

	if s.is_valid {
		model.cultivation_method_count += 1

		model.current_crop_module = nil
		cm := new(crop.Crop_Module, allocator)
		cm^ = crop.make_crop_module(
			&model.soil_column,
			&s.crop_params,
			&s.residue_params,
			&model.site_params,
			&model.crop_mod_params,
			&model.sim_params,
			intercropping.ic_crop_hooks(model.intercropping),
			allocator,
		)
		model.current_crop_module = cm
		cm.max_potential_evapotranspiration = model.soil_moisture.mod_params.max_potential_evapotranspiration

		if s.separate_perennial_crop_params != nil {
			model.current_crop_module.perennial_crop_params = new(p.Crop_Parameters, allocator)
			model.current_crop_module.perennial_crop_params^ = crop.clone_crop_parameters(
				s.separate_perennial_crop_params^,
				allocator,
			)
		}

		if model.sim_params.use_n_min_fertilizing &&
		   !model.current_crop_module.crop_params.cultivar_params.is_winter_crop {
			shared.clear_top_dressing_params(&model.soil_column)
			fert_amount := core.monica_model_apply_mineral_fertiliser_via_n_min_method(
				model,
				model.sim_params.n_min_fertilizer,
				p.NMin_Crop_Parameters {
					sampling_depth = s.crop_params.species_params.sampling_depth,
					n_target = s.crop_params.species_params.target_n_sampling_depth,
					n_target30 = s.crop_params.species_params.target_n30,
				},
			)
			core.monica_model_add_daily_sum_fertiliser(model, fert_amount)
		}
	}

	// FAO-56 Dual Kc: push initial Kcb into the freshly created crop module
	if model.sim_params.dual_kc_method && model.current_crop_module != nil {
		model.current_crop_module.kcb_ini = s.initial_kcb
	}
	model.current_events["Sowing"] = true

	return true
}

// C++: Workstep monica::makeSowingWorkstep(json11::Json)
make_sowing_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Sowing_Data {
		plant_density = -1,
		initial_kcb   = 0.15,
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, sowing_merge(&ws.data.(Sowing_Data), j, allocator))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// Transplant (src/worksteps/transplant.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(TransplantData*, json11::Json)
transplant_merge :: proc(
	t: ^Transplant_Data,
	j: jx.Value,
	allocator := context.allocator,
) -> tl.Errors {
	j := names.to_new(.Transplant, j)
	// Mirrors Sowing's own merge (this is the only place that touches the
	// common Workstep fields, via mergeCommon, done once by the make*Workstep
	// factory - not repeated here).
	res := sowing_merge(&t.sowing, j, allocator)

	init_stage_v := jx.get(j, "initial_stage")
	if !jx.is_null(init_stage_v) {
		t.initial_stage = jx.int_value_of(init_stage_v)
	}
	jx.set_double_value(&t.initial_temperature_sum, j, "initial_temperature_sum")
	jx.set_double_value(&t.initial_root_biomass, j, "initial_root_biomass")
	jx.set_double_value(&t.initial_leaf_biomass, j, "initial_leaf_biomass")
	jx.set_double_value(&t.initial_shoot_biomass, j, "initial_shoot_biomass")
	jx.set_double_value(&t.initial_lai, j, "initial_lai")
	jx.set_int_value(&t.post_transplant_delay, j, "post_transplant_delay")
	// FAO-56 Dual Kc: optional initial Kcb at transplanting - re-parses the
	// same key sowing_merge (above) already parsed into this same promoted
	// field; harmless (idempotent), kept to mirror the C++'s two parse calls
	// (see Transplant_Data's doc comment for why there's only one field here)
	jx.set_double_value(&t.initial_kcb, j, "initial_kcb")

	return res // propagates ALL sub-errors (crop parse errors included)
}

// C++: bool workstep::apply(TransplantData*, Workstep*, MonicaModel*)
transplant_apply :: proc(
	t: ^Transplant_Data,
	ws: ^Workstep,
	model: ^core.Monica_Model,
	allocator := context.allocator,
) -> bool {
	sowing_apply(&t.sowing, ws, model, allocator)

	crop_module := model.current_crop_module
	if crop_module == nil {
		return false
	}

	crop.force_transplant_state(
		crop_module,
		t.initial_temperature_sum,
		t.initial_lai,
		t.initial_stage,
		t.initial_root_biomass,
		t.initial_leaf_biomass,
		t.initial_shoot_biomass,
		t.post_transplant_delay,
	)

	if model.sim_params.dual_kc_method {
		crop_module.kcb_ini = t.initial_kcb
	}
	model.current_events["Transplant"] = true

	return true
}

// C++: Workstep monica::makeTransplantWorkstep(json11::Json)
make_transplant_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Transplant_Data {
		sowing = {plant_density = -1, initial_kcb = 0.15},
		initial_stage = 2,
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, transplant_merge(&ws.data.(Transplant_Data), j, allocator))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// AutomaticSowing (src/worksteps/automatic-sowing.{h,cpp})
// ---------------------------------------------------------------------------

// C++: bool isSoilTemperatureOk(const vector<double>&, int, double) -
//        anonymous-namespace helper in automatic-sowing.cpp
@(private)
is_soil_temperature_ok :: proc(
	soil_temps: [dynamic]f64,
	window_days: int,
	target_avg_soil_temp: f64,
) -> bool {
	if len(soil_temps) == 0 {
		return false
	}
	sum := 0.0
	size := len(soil_temps)
	for i := size - 1; i >= 0 && i >= size - window_days; i -= 1 {
		sum += soil_temps[i]
	}
	avg := sum / f64(size > window_days ? window_days : size)
	return avg >= target_avg_soil_temp
}

// C++: Errors workstep::merge(AutomaticSowingData*, json11::Json)
automatic_sowing_merge :: proc(
	as: ^Automatic_Sowing_Data,
	j: jx.Value,
	allocator := context.allocator,
) -> tl.Errors {
	j := names.to_new(.Automatic_Sowing, j)
	res := sowing_merge(&as.sowing, j, allocator)

	jx.set_iso_date_value(&as.earliest_date, j, "earliest_date")
	jx.set_iso_date_value(&as.latest_date, j, "latest_date")
	jx.set_double_value(&as.min_temperature, j, "min_temperature")
	jx.set_int_value(&as.days_in_temperature_window, j, "days_in_temperature_window")
	jx.set_double_value(&as.min_asw, j, "min_asw", jx.transform_if_percent(j, "min_asw"))
	jx.set_double_value(&as.max_asw, j, "max_asw", jx.transform_if_percent(j, "max_asw"))
	jx.set_double_value(&as.max_precip_3_days, j, "max_precip_3_days")
	jx.set_double_value(&as.max_precip_current_day, j, "max_precip_current_day")
	jx.set_double_value(&as.temperature_sum_above_base, j, "temperature_sum_above_base")
	jx.set_double_value(&as.base_temperature, j, "base_temperature")

	avg_soil_temp := names.to_new(.Avg_Soil_Temp, jx.get(j, "avg_soil_temperature"))
	if jx.is_object(avg_soil_temp) {
		jx.set_double_value(&as.soil_depth_for_averaging, avg_soil_temp, "depth")
		jx.set_int_value(&as.days_in_soil_temp_window, avg_soil_temp, "days")
		jx.set_double_value(&as.sowing_if_above_avg_soil_temp, avg_soil_temp, "min_temperature")
		as.check_for_soil_temperature =
			as.soil_depth_for_averaging > 0 &&
			as.days_in_soil_temp_window > 0 &&
			as.sowing_if_above_avg_soil_temp > 0
	}

	return res
}

// C++: bool workstep::apply(AutomaticSowingData*, Workstep*, MonicaModel*)
automatic_sowing_apply :: proc(
	as: ^Automatic_Sowing_Data,
	ws: ^Workstep,
	model: ^core.Monica_Model,
	allocator := context.allocator,
) -> bool {
	current_date := model.current_step_date
	as.sowing_date = current_date

	sowing_apply(&as.sowing, ws, model, allocator)
	model.current_events["AutomaticSowing"] = true
	as.crop_seeded = true
	as.in_sowing_range = false

	return true
}

// C++: the function AutomaticSowing::registerDailyFunction returns: the
// average soil temperature of the layers down to soil_depth_for_averaging
@(private)
automatic_sowing_avg_soil_temp :: proc(as: ^Automatic_Sowing_Data, model: ^core.Monica_Model) -> f64 {
	avg_soil_temp := 0.0
	i := 0
	size := shared.get_layer_number_for_depth(&model.soil_column, as.soil_depth_for_averaging) + 1
	for ; i < size; i += 1 {
		// C++: model->soilTemperature->soilColumn->layers.at(int(i)).vs_SoilTemperature
		// NOTE(deviation): read from the model's soil column, which is the
		// same column - every soil temperature implementation writes there
		// (docs/crop2ml-modules.md §1.2), so this doesn't depend on which runs.
		avg_soil_temp += model.soil_column.layers[i].temperature
	}
	return avg_soil_temp / f64(i)
}

// The day's average soil temperature, kept for the condition (C++:
// run-monica.cpp's applyDailyFuncs, after the day's step)
automatic_sowing_record_daily :: proc(
	as: ^Automatic_Sowing_Data,
	model: ^core.Monica_Model,
	allocator := context.allocator,
) {
	if !as.check_for_soil_temperature {
		return
	}
	if as.avg_soil_temps == nil {
		as.avg_soil_temps = make([dynamic]f64, 0, 64, allocator)
	}
	append(&as.avg_soil_temps, automatic_sowing_avg_soil_temp(as, model))
}

// C++: bool workstep::condition(AutomaticSowingData*, MonicaModel*)
automatic_sowing_condition :: proc(as: ^Automatic_Sowing_Data, model: ^core.Monica_Model) -> bool {
	if as.crop_seeded {
		return false
	}

	current_date := model.current_step_date

	if !as.in_sowing_range && d.lt(current_date, as.abs_earliest_date) {
		return false
	} else {
		as.in_sowing_range = true
	}

	if as.in_sowing_range && d.ge(current_date, as.abs_latest_date) {
		return true
	}

	// check soil temperature if requested
	if as.check_for_soil_temperature {
		if !is_soil_temperature_ok(
			as.avg_soil_temps,
			as.days_in_soil_temp_window,
			as.sowing_if_above_avg_soil_temp,
		) {
			return false
		}
	}

	cd := model.climate_data
	current_cd := cd[len(cd) - 1]

	avg :: proc(cd: [dynamic][clim.ACD]f64, present: bit_set[clim.ACD], acd: clim.ACD, days_in_temp_window: int) -> f64 {
		n := min(len(cd), days_in_temp_window)
		sum := 0.0
		for i := len(cd) - 1; i >= len(cd) - n; i -= 1 {
			if acd in present {
				sum += cd[i][acd]
			}
		}
		return sum / f64(n)
	}

	// check temperature
	tok := false
	if as.crop_params.cultivar_params.is_winter_crop {
		avg_tavg := avg(cd, model.climate_present, .tavg, as.days_in_temperature_window)
		tok = avg_tavg <= as.min_temperature
	} else {
		avg_tmin := avg(cd, model.climate_present, .tmin, as.days_in_temperature_window)
		avg_tmin_ok := avg_tmin >= as.min_temperature
		tmin_ok := current_cd[.tmin] >= as.min_temperature
		tok = avg_tmin_ok && tmin_ok
	}

	if !tok {
		return false
	}

	// check soil moisture
	if !is_soil_moisture_ok(model, as.min_asw, as.max_asw) {
		return false
	}

	// check precipitation
	if !is_precipitation_ok(cd, model.climate_present, as.max_precip_3_days, as.max_precip_current_day) {
		return false
	}

	// check temperature sum since the start of the sowing window (including today)
	base_temp := as.base_temperature
	days_in_window := min(
		len(cd),
		max(0, d.number_of_days_to(as.abs_earliest_date, current_date) + 1),
	)
	temp_sum := 0.0
	if .tavg in model.climate_present {
		for m in cd[len(cd) - days_in_window:] {
			temp_sum += max(0.0, m[.tavg] - base_temp)
		}
	}
	if temp_sum < as.temperature_sum_above_base {
		return false
	}

	return true
}

// C++: bool workstep::reinit(AutomaticSowingData*, Workstep*, Date, bool, bool)
automatic_sowing_reinit :: proc(
	as: ^Automatic_Sowing_Data,
	ws: ^Workstep,
	date: d.Date,
	add_year: bool = false,
	force_init_year: bool = false,
) -> bool {
	_ = workstep_reinit_common(ws, date, add_year)

	as.crop_seeded = false
	as.in_sowing_range = false
	ws.date = d.Date{}
	as.sowing_date = d.Date{}

	// init first the latest date, if the latest date stays in current year, so
	// has to stay the earliest date (thus force current year) if there is a
	// forced current (init) year, this will force both dates to this year
	added_year1: bool
	as.abs_latest_date, added_year1 = make_init_abs_date(
		as.latest_date,
		date,
		add_year,
		force_init_year,
	)
	added_year2: bool
	as.abs_earliest_date, added_year2 = make_init_abs_date(
		as.earliest_date,
		date,
		add_year,
		force_init_year || !added_year1,
	)
	_ = added_year2

	return added_year1 // || addedYear2
}

// C++: Workstep monica::makeAutomaticSowingWorkstep(json11::Json)
make_automatic_sowing_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Automatic_Sowing_Data {
		sowing = {plant_density = -1, initial_kcb = 0.15},
		max_asw = 1,
		soil_depth_for_averaging = 0.30,
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, automatic_sowing_merge(&ws.data.(Automatic_Sowing_Data), j, allocator))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// Harvest (src/worksteps/harvest.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(HarvestData*, json11::Json)
harvest_merge :: proc(h: ^Harvest_Data, j: jx.Value, allocator := context.allocator) -> tl.Errors {
	j := names.to_new(.Harvest, j)
	res: tl.Errors

	jx.set_int_value(&h.layer, j, "layer")
	h.layer = max(1, h.layer)
	jx.set_bool_value(&h.export, j, "export")
	jx.set_bool_value(&h.opt_carb_mgmt_data.optimize_carbon_conservation, j, "optimize_carbon_conservation")
	jx.set_double_value(
		&h.opt_carb_mgmt_data.crop_impact_on_humus_balance,
		j,
		"crop_impact_on_humus_balance",
	)
	cu := jx.string_value(j, "crop_usage")
	if cu == "green-manure" {
		h.opt_carb_mgmt_data.crop_usage = .Green_Manure
	} else {
		h.opt_carb_mgmt_data.crop_usage = .Biomass_Production
	}
	jx.set_double_value(&h.opt_carb_mgmt_data.residue_heq, j, "residue_heq")
	jx.set_double_value(&h.opt_carb_mgmt_data.organic_fertilizer_heq, j, "organic_fertilizer_heq")
	jx.set_double_value(
		&h.opt_carb_mgmt_data.max_residue_recover_fraction,
		j,
		"max_residue_recover_fraction",
	)

	for organ_name in ([]string{"leaf", "shoot", "fruit", "struct", "sugar"}) {
		for _m in jx.object_items(j) {
			k, v := _m.key, _m.value
			if tl.to_lower(k, allocator) == organ_name && jx.is_object(v) {
				sv := core.Harvest_Spec_Value {
					export_share = 1.0,
					incorporate  = true,
				}
				organ := names.to_new(.Harvest_Organ, v, allocator)
				jx.set_double_value(&sv.export_share, organ, "export_share", jx.transform_if_percent(organ, "export_share"))
				if h.spec.organ_to_spec_val == nil {
					h.spec.organ_to_spec_val = make(map[int]core.Harvest_Spec_Value, 0, allocator)
				}
				h.spec.organ_to_spec_val[organ_id_from_name(k, &res)] = sv
			}
		}
	}

	return res
}

// C++: bool workstep::apply(HarvestData*, Workstep*, MonicaModel*)
harvest_apply :: proc(
	h: ^Harvest_Data,
	ws: ^Workstep,
	model: ^core.Monica_Model,
	allocator := context.allocator,
) -> bool {
	workstep_apply_common(ws, model)

	if model.current_crop_module != nil {
		core.monica_model_harvest_current_crop(
			model,
			h.export,
			h.spec,
			h.opt_carb_mgmt_data,
			h.layer - 1,
			allocator,
		)
		model.current_events["Harvest"] = true
	}

	return true
}

// C++: Workstep monica::makeHarvestWorkstep(json11::Json)
make_harvest_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Harvest_Data {
		export = true,
		layer = 1,
		opt_carb_mgmt_data = {max_residue_recover_fraction = 1, crop_usage = .Biomass_Production},
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, harvest_merge(&ws.data.(Harvest_Data), j, allocator))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// AutomaticHarvest (src/worksteps/automatic-harvest.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(AutomaticHarvestData*, json11::Json)
automatic_harvest_merge :: proc(
	ah: ^Automatic_Harvest_Data,
	j: jx.Value,
	allocator := context.allocator,
) -> tl.Errors {
	j := names.to_new(.Automatic_Harvest, j)
	res := harvest_merge(&ah.harvest, j, allocator)

	jx.set_iso_date_value(&ah.latest_date, j, "latest_date")
	jx.set_double_value(&ah.min_asw, j, "min_asw", jx.transform_if_percent(j, "min_asw"))
	jx.set_double_value(&ah.max_asw, j, "max_asw", jx.transform_if_percent(j, "max_asw"))
	jx.set_double_value(&ah.max_precip_3_days, j, "max_precip_3_days")
	jx.set_double_value(&ah.max_precip_current_day, j, "max_precip_current_day")
	jx.set_string_value(&ah.harvest_time, j, "harvest_time")

	return res
}

// C++: bool workstep::apply(AutomaticHarvestData*, Workstep*, MonicaModel*)
automatic_harvest_apply :: proc(
	ah: ^Automatic_Harvest_Data,
	ws: ^Workstep,
	model: ^core.Monica_Model,
	allocator := context.allocator,
) -> bool {
	harvest_apply(&ah.harvest, ws, model, allocator)

	model.current_events["AutomaticHarvest"] = true
	ah.crop_harvested = true

	return true
}

// C++: bool workstep::condition(AutomaticHarvestData*, MonicaModel*)
automatic_harvest_condition :: proc(
	ah: ^Automatic_Harvest_Data,
	model: ^core.Monica_Model,
) -> bool {
	condition_met := false

	cg := model.current_crop_module
	// got a crop and not yet harvested
	if cg != nil && !ah.crop_harvested {
		condition_met =
			d.ge(model.current_step_date, ah.abs_latest_date) ||
			(ah.harvest_time == "maturity" &&
					crop.maturity_reached(cg) &&
					is_soil_moisture_ok(model, ah.min_asw, ah.max_asw) &&
					is_precipitation_ok(
						model.climate_data, // harvest after or at latest date
						model.climate_present,// has maturity been reached// check soil moisture
						ah.max_precip_3_days,
						ah.max_precip_current_day,
					)) // check precipitation
	}

	return condition_met
}

// C++: bool workstep::reinit(AutomaticHarvestData*, Workstep*, Date, bool, bool)
automatic_harvest_reinit :: proc(
	ah: ^Automatic_Harvest_Data,
	ws: ^Workstep,
	date: d.Date,
	add_year: bool = false,
	force_init_year: bool = false,
) -> bool {
	_ = workstep_reinit_common(ws, date, add_year)

	ah.crop_harvested = false
	ws.date = d.Date{}

	added_year: bool
	ah.abs_latest_date, added_year = make_init_abs_date(
		ah.latest_date,
		date,
		add_year,
		force_init_year,
	)

	return added_year
}

// C++: Workstep monica::makeAutomaticHarvestWorkstep(json11::Json)
make_automatic_harvest_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Automatic_Harvest_Data {
		harvest_time               = "maturity",
		max_asw            = 9.99,
		max_precip_3_days        = 9999,
		max_precip_current_day = 9999,
	}
	{
		ahd := &ws.data.(Automatic_Harvest_Data)
		ahd.harvest.export = true
		ahd.harvest.layer = 1
		ahd.harvest.opt_carb_mgmt_data = {
			max_residue_recover_fraction = 1,
			crop_usage                   = .Biomass_Production,
		}
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(
		&res,
		automatic_harvest_merge(&ws.data.(Automatic_Harvest_Data), j, allocator),
	)
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// Cutting (src/worksteps/cutting.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(CuttingData*, json11::Json)
cutting_merge :: proc(c: ^Cutting_Data, j: jx.Value, allocator := context.allocator) -> tl.Errors {
	j := names.to_new(.Cutting, j)
	errors: tl.Errors

	export_v := jx.get(j, "export")
	export_ := jx.is_bool(export_v) ? jx.bool_value_of(export_v) : true

	for _m in jx.object_items(jx.get(j, "organs")) {
		k, v := _m.key, _m.value
		oid := organ_id_from_name(k, &errors)
		if oid == -1 {
			continue
		}
		val := crop.Cutting_Value{}
		arr := jx.array_items(v)
		if len(arr) > 0 {
			val.value = jx.number_value(arr[0])
		}
		if len(arr) > 1 {
			val.unit = .Percentage
			p2 := jx.string_value_of(arr[1])
			if p2 == "kg ha-1" {
				val.unit = .Biomass
			} else if p2 == "m2 m-2" && oid == 1 {
				val.unit = .LAI
			} else if p2 == "%" {
				val.value = val.value / 100.0
			} else {
				val.value = val.value / 100.0
				tl.append_error(
					&errors,
					strings.concatenate(
						{"Unknown unit: ", p2, " in Cutting workstep: ", jx.dump(j, allocator)},
						allocator,
					),
				)
			}
		}
		if len(arr) > 2 {
			col := jx.string_value_of(arr[2])
			if col == "cut" {
				val.cut_or_left = .Cut
			} else if col == "left" {
				val.cut_or_left = .Left
			} else {
				val.cut_or_left = .None
			}
		}

		if c.organ_id_2_cutting_spec == nil {
			c.organ_id_2_cutting_spec = make(map[int]crop.Cutting_Value, 0, allocator)
		}
		c.organ_id_2_cutting_spec[oid] = val
		if c.organ_id_2_export_fraction == nil {
			c.organ_id_2_export_fraction = make(map[int]f64, 0, allocator)
		}
		c.organ_id_2_export_fraction[oid] = export_ ? 1 : 0
	}

	// the exported share per organ: "export_shares" (fractions, [value, "%"]
	// in percent); today's "export" object is in percent (the C++ read whole
	// numbers)
	set_shares :: proc(c: ^Cutting_Data, shares: jx.Value, old_percent: bool, errors: ^tl.Errors, allocator: Allocator) {
		for _m in jx.object_items(shares) {
			k := _m.key
			oid := organ_id_from_name(k, errors)
			if oid == -1 {
				continue
			}
			if c.organ_id_2_export_fraction == nil {
				c.organ_id_2_export_fraction = make(map[int]f64, 0, allocator)
			}
			share := 0.0
			if old_percent {
				share = f64(jx.int_value_d(_m.value, 0)) / 100.0
			} else {
				jx.set_double_value(&share, shares, k, jx.transform_if_percent(shares, k))
			}
			c.organ_id_2_export_fraction[oid] = share
		}
	}
	if jx.is_object(export_v) {
		set_shares(c, export_v, true, &errors, allocator)
	}
	set_shares(c, jx.get(j, "export_shares"), false, &errors, allocator)

	jx.set_double_value(
		&c.max_assimilation_rate_after_cut,
		j,
		"max_assimilation_rate_after_cut",
		jx.transform_if_percent(j, "max_assimilation_rate_after_cut"),
	)

	return errors
}

// C++: bool workstep::apply(CuttingData*, Workstep*, MonicaModel*)
cutting_apply :: proc(c: ^Cutting_Data, ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	workstep_apply_common(ws, model)

	// no crop in the field: nothing to cut (as a Harvest; the C++ asserts)
	if model.current_crop_module == nil {
		return true
	}
	cm := model.current_crop_module
	residues, residue_n_concentration := crop.apply_cutting(
		cm,
		c.organ_id_2_cutting_spec,
		c.organ_id_2_export_fraction,
		c.max_assimilation_rate_after_cut,
	)
	if len(residues) > 0 {
		soil.soil_organic_add_organic_matter(
			&model.soil_organic,
			&cm.residue_params.base,
			residues,
			residue_n_concentration,
		)
	}
	model.current_events["Cutting"] = true

	return true
}

// C++: Workstep monica::makeCuttingWorkstep(json11::Json)
make_cutting_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Cutting_Data {
		max_assimilation_rate_after_cut = 1.0,
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, cutting_merge(&ws.data.(Cutting_Data), j, allocator))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// MineralFertilization (src/worksteps/mineral-fertilization.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(MineralFertilizationData*, json11::Json)
mineral_fertilization_merge :: proc(mf: ^Mineral_Fertilization_Data, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Mineral_Fertilization, j)
	res: tl.Errors
	if jx.has_object_shape(j, "fertilizer") {
		_ = p.mineral_fertilizer_parameters_merge(&mf.fertilizer, jx.get(j, "fertilizer"))
	}
	jx.set_double_value(&mf.amount, j, "amount")
	jx.set_int_value(&mf.layer, j, "layer")
	jx.set_double_value(&mf.depth, j, "depth")
	return res
}

// C++: bool workstep::apply(MineralFertilizationData*, Workstep*, MonicaModel*)
mineral_fertilization_apply :: proc(
	mf: ^Mineral_Fertilization_Data,
	ws: ^Workstep,
	model: ^core.Monica_Model,
) -> bool {
	workstep_apply_common(ws, model)
	// NOTE(deviation): atLayer/depth (not in the C++), see Mineral_Fertilization_Data
	layer := mf.layer - 1
	if layer < 0 && mf.depth > 0 {
		layer = shared.get_layer_number_for_depth(&model.soil_column, mf.depth)
	}
	layer = clamp(layer, 0, len(model.soil_column.layers) - 1)
	core.monica_model_apply_mineral_fertiliser(model, mf.fertilizer, mf.amount, layer)
	model.current_events["MineralFertilization"] = true
	return true
}

// C++: Workstep monica::makeMineralFertilizationWorkstep(json11::Json)
make_mineral_fertilization_workstep :: proc(
	j: jx.Value,
	allocator := context.allocator,
) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Mineral_Fertilization_Data{}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, mineral_fertilization_merge(&ws.data.(Mineral_Fertilization_Data), j))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// NDemandFertilization (src/worksteps/n-demand-fertilization.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(NDemandFertilizationData*, Workstep*, json11::Json)
//
// note: merge needs ws (it copies the just-parsed common date into
// initial_date).
n_demand_fertilization_merge :: proc(
	nd: ^N_Demand_Fertilization_Data,
	ws: ^Workstep,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.N_Demand_Fertilization, j)
	res: tl.Errors
	nd.initial_date = ws.date
	jx.set_double_value(&nd.n_demand, j, "n_demand")
	if jx.has_object_shape(j, "fertilizer") {
		_ = p.mineral_fertilizer_parameters_merge(&nd.fertilizer, jx.get(j, "fertilizer"))
	}
	jx.set_double_value(&nd.depth, j, "depth")
	jx.set_int_value(&nd.stage, j, "stage")

	return res
}

// C++: bool workstep::apply(NDemandFertilizationData*, Workstep*, MonicaModel*)
n_demand_fertilization_apply :: proc(
	nd: ^N_Demand_Fertilization_Data,
	ws: ^Workstep,
	model: ^core.Monica_Model,
) -> bool {
	workstep_apply_common(ws, model)

	rd := model.current_crop_module.rooting_depth
	applied_amount := shared.apply_mineral_fertiliser_via_n_demand(
		&model.soil_column,
		nd.fertilizer,
		rd < nd.depth ? rd : nd.depth,
		nd.n_demand,
	)
	// daily AND sum (SumNFert), as in the original C++ - the C-style
	// refactoring the port started from only added to the daily value
	core.monica_model_add_daily_sum_fertiliser(model, applied_amount)
	nd.applied_fertilizer = true
	// record date of application until next reinit
	ws.date = model.current_step_date
	model.current_events["NDemandFertilization"] = true

	return true
}

// C++: bool workstep::condition(NDemandFertilizationData*, Workstep*, MonicaModel*)
n_demand_fertilization_condition :: proc(
	nd: ^N_Demand_Fertilization_Data,
	ws: ^Workstep,
	model: ^core.Monica_Model,
) -> bool {
	condition_met := false

	cg := model.current_crop_module
	if cg != nil && !nd.applied_fertilizer {
		curr_stage := cg.developmental_stage + 1
		condition_met = d.is_valid(ws.date) || curr_stage == nd.stage // reached the requested stage
	}

	return condition_met
}

// C++: bool workstep::reinit(NDemandFertilizationData*, Workstep*, Date, bool, bool)
n_demand_fertilization_reinit :: proc(
	nd: ^N_Demand_Fertilization_Data,
	ws: ^Workstep,
	date: d.Date,
	add_year: bool = false,
	force_init_year: bool = false,
) -> bool {
	ws.date = nd.initial_date
	_ = workstep_reinit_common(ws, date, add_year, force_init_year)
	nd.applied_fertilizer = false

	// NOTE: original NDemandFertilization::reinit computes addedYear but
	// always returns false unconditionally - preserved exactly.
	return false
}

// C++: Workstep monica::makeNDemandFertilizationWorkstep(json11::Json)
make_n_demand_fertilization_workstep :: proc(
	j: jx.Value,
	allocator := context.allocator,
) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = N_Demand_Fertilization_Data {
		stage = 1,
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(
		&res,
		n_demand_fertilization_merge(&ws.data.(N_Demand_Fertilization_Data), ws, j),
	)
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// OrganicFertilization (src/worksteps/organic-fertilization.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(OrganicFertilizationData*, json11::Json)
organic_fertilization_merge :: proc(of: ^Organic_Fertilization_Data, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Organic_Fertilization, j)
	res: tl.Errors
	_ = p.organic_matter_parameters_merge(&of.fertilizer, jx.get(j, "fertilizer"))
	jx.set_double_value(&of.amount, j, "amount")
	jx.set_int_value(&of.layer, j, "layer")
	of.layer = max(1, of.layer)
	jx.set_bool_value(&of.incorporate, j, "incorporate")
	return res
}

// C++: bool workstep::apply(OrganicFertilizationData*, Workstep*, MonicaModel*)
organic_fertilization_apply :: proc(
	of: ^Organic_Fertilization_Data,
	ws: ^Workstep,
	model: ^core.Monica_Model,
) -> bool {
	workstep_apply_common(ws, model)
	core.monica_model_apply_organic_fertiliser(
		model,
		&of.fertilizer,
		of.amount,
		of.incorporate,
		of.layer - 1,
	)
	model.current_events["OrganicFertilization"] = true
	return true
}

// C++: Workstep monica::makeOrganicFertilizationWorkstep(json11::Json)
make_organic_fertilization_workstep :: proc(
	j: jx.Value,
	allocator := context.allocator,
) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Organic_Fertilization_Data {
		layer = 1,
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, organic_fertilization_merge(&ws.data.(Organic_Fertilization_Data), j))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// Tillage (src/worksteps/tillage.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(TillageData*, json11::Json)
tillage_merge :: proc(t: ^Tillage_Data, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Tillage, j)
	res: tl.Errors
	jx.set_double_value(&t.depth, j, "depth")
	return res
}

// C++: bool workstep::apply(TillageData*, Workstep*, MonicaModel*)
tillage_apply :: proc(t: ^Tillage_Data, ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	workstep_apply_common(ws, model)
	core.monica_model_apply_tillage(model, t.depth)
	model.current_events["Tillage"] = true
	return true
}

// C++: Workstep monica::makeTillageWorkstep(json11::Json)
make_tillage_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Tillage_Data {
		depth = 0.3,
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, tillage_merge(&ws.data.(Tillage_Data), j))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// Irrigation (src/worksteps/irrigation.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(IrrigationData*, json11::Json)
irrigation_merge :: proc(i: ^Irrigation_Data, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Irrigation_Workstep, j)
	res: tl.Errors
	jx.set_double_value(&i.amount, j, "amount")
	jx.set_int_value(&i.layer, j, "layer")
	jx.set_double_value(&i.depth, j, "depth")
	if jx.is_object(jx.get(j, "parameters")) {
		_ = p.irrigation_parameters_merge(&i.params, jx.get(j, "parameters"))
	}
	return res
}

// C++: bool workstep::apply(IrrigationData*, Workstep*, MonicaModel*)
irrigation_apply :: proc(i: ^Irrigation_Data, ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	workstep_apply_common(ws, model)

	layer := i.layer - 1
	if layer < 0 && i.depth > 0 {
		layer = shared.get_layer_number_for_depth(&model.soil_column, i.depth)
	}
	if layer >= 0 {
		layer = min(layer, len(model.soil_column.layers) - 1)
		core.monica_model_apply_irrigation_at_layer(
			model,
			i.amount,
			i.params.nitrate_concentration,
			layer,
		)
	} else {
		core.monica_model_apply_irrigation(model, i.amount, i.params.nitrate_concentration)
	}
	// FAO-56 Dual Kc: push event-level fw and isDrip into SoilMoisture for
	// today's ET calculation. LIMITATION: Auto-irrigation uses sim.json params
	// or defaults (fw=1.0, isDrip=false).
	if model.sim_params.dual_kc_method {
		model.soil_moisture.irrigation_wetted_fraction = i.params.fw
		model.soil_moisture.irrigation_is_drip = i.params.is_drip_irrigation
	}
	model.current_events["Irrigation"] = true

	return true
}

// C++: Workstep monica::makeIrrigationWorkstep(json11::Json)
make_irrigation_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Irrigation_Data {
		params = p.Irrigation_Parameters{fw = 1.0},
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, irrigation_merge(&ws.data.(Irrigation_Data), j))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// AutomaticIrrigation (src/worksteps/automatic-irrigation.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Errors workstep::merge(AutomaticIrrigationData*, json11::Json)
automatic_irrigation_merge :: proc(ai: ^Automatic_Irrigation_Data, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Automatic_Irrigation, j)
	res: tl.Errors

	jx.set_int_value(&ai.start_stage, j, "start_stage")
	// 1-based stages (user side) -> 0-based stages (model side)
	if ai.start_stage > -1 {
		ai.start_stage = max(0, ai.start_stage - 1)
	}

	jx.set_int_value(&ai.end_stage, j, "end_stage")
	// 1-based stages (user side) -> 0-based stages (model side)
	if ai.end_stage > -1 {
		ai.end_stage = min(7, ai.end_stage - 1)
	}

	jx.set_bool_value(&ai.irrigate_when_crop, j, "irrigate_when_crop")
	jx.set_bool_value(&ai.irrigate_when_crop, j, "irrigate_when_crop") // keep old name for compat reasons
	if ai.start_stage > -1 || ai.end_stage > -1 {
		ai.irrigate_when_crop = true
	}

	if jx.is_object(jx.get(j, "parameters")) {
		_ = p.automatic_irrigation_parameters_merge(&ai.params, jx.get(j, "parameters"))
	}

	if !ai.irrigate_when_crop && !d.is_valid(ai.params.end_date) {
		tl.append_warning(
			&res,
			"Warning: AutomaticIrrigation has not set endDate and " +
			"irrigateWhenCrop=false, so the automatic workstep won't be able to finish and only the " +
			"first iteration of the cultivation method where this workstep appears will run!",
		)
	}

	return res
}

// C++: bool workstep::apply(AutomaticIrrigationData*, MonicaModel*)
automatic_irrigation_apply :: proc(
	ai: ^Automatic_Irrigation_Data,
	model: ^core.Monica_Model,
) -> bool {
	if ai.done {
		return true
	}

	irrigation_triggered, irrigation_amount := shared.apply_irrigation_via_trigger(
		&model.soil_column,
		&ai.params,
		core.irrigation_crop_window(model.current_crop_module),
	)
	if irrigation_triggered {
		model.current_events["AutomaticIrrigation"] = true
		log.debugf(
			"%s: automatic irrigation, %v mm",
			d.to_iso_date_string(model.current_step_date, "", context.temp_allocator),
			irrigation_amount,
		)
		model.soil_organic.irrigation_amount += irrigation_amount
		core.monica_model_add_daily_sum_irrigation_water(model, irrigation_amount)
	}

	return false
}

// C++: bool workstep::condition(AutomaticIrrigationData*, MonicaModel*)
automatic_irrigation_condition :: proc(
	ai: ^Automatic_Irrigation_Data,
	model: ^core.Monica_Model,
) -> bool {
	if ai.done {
		return false
	}

	// meet the correct date range
	date_condition_met := true
	date := model.current_step_date
	if d.is_valid(ai.abs_start_date) && d.is_valid(ai.abs_end_date) {
		date_condition_met = d.ge(date, ai.abs_start_date) && d.le(date, ai.abs_end_date)
		if d.gt(date, ai.abs_end_date) {
			ai.done = true
		}
	} else if d.is_valid(ai.abs_start_date) {
		date_condition_met = d.ge(date, ai.abs_start_date)
	} else if d.is_valid(ai.abs_end_date) {
		date_condition_met = d.le(date, ai.abs_end_date)
		if d.gt(date, ai.abs_end_date) {
			ai.done = true
		}
	}
	if !date_condition_met {
		return ai.done
	}
	if !ai.irrigate_when_crop {
		return true // dates only; done is set via endDate above
	}

	// meet the correct crop stage
	crop_condition_met := date_condition_met
	cg := model.current_crop_module
	if cg != nil && ai.irrigate_when_crop {
		ai.crop_planted = true
		stage := cg.developmental_stage
		if ai.start_stage > -1 && ai.end_stage > -1 {
			crop_condition_met = stage >= ai.start_stage && stage <= ai.end_stage
			if stage > ai.end_stage {
				ai.done = true
			}
		} else if ai.start_stage > -1 {
			crop_condition_met = stage >= ai.start_stage
		} else if ai.end_stage > -1 {
			crop_condition_met = stage <= ai.end_stage
			if stage > ai.end_stage {
				ai.done = true
			}
		}
	} else if ai.crop_planted {
		ai.done = true
		ai.crop_planted = false
		crop_condition_met = false
	} else {
		crop_condition_met = false
	}

	return ai.done || crop_condition_met
}

// C++: bool workstep::reinit(AutomaticIrrigationData*, Workstep*, Date, bool, bool)
automatic_irrigation_reinit :: proc(
	ai: ^Automatic_Irrigation_Data,
	ws: ^Workstep,
	date: d.Date,
	add_year: bool = false,
	force_init_year: bool = false,
) -> bool {
	_ = workstep_reinit_common(ws, date, add_year)
	ws.date = d.Date{}

	start_added_year: bool
	ai.abs_start_date, start_added_year = make_init_abs_date(
		ai.params.start_date,
		date,
		add_year,
		force_init_year,
	)
	stop_added_year: bool
	ai.abs_end_date, stop_added_year = make_init_abs_date(
		ai.params.end_date,
		date,
		add_year,
		force_init_year,
	)
	_ = stop_added_year
	ai.done = false

	return start_added_year
}

// C++: Workstep monica::makeAutomaticIrrigationWorkstep(json11::Json)
make_automatic_irrigation_workstep :: proc(
	j: jx.Value,
	allocator := context.allocator,
) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Automatic_Irrigation_Data {
		start_stage = -1,
		end_stage   = -1,
		params      = p.make_automatic_irrigation_parameters(),
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, automatic_irrigation_merge(&ws.data.(Automatic_Irrigation_Data), j))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// SetValue (src/worksteps/set-value.{h,cpp})
// ---------------------------------------------------------------------------

// C++: Json workstep::(anonymous getValue lambda)(const MonicaModel*)
//
// The dispatcher for Set_Value_Data.get_value (workstep.odin) - see that
// struct's own doc comment for why this is data + a dispatcher instead of a
// closure.
set_value_get_value :: proc(s: ^Set_Value_Data, model: ^core.Monica_Model) -> jx.Value {
	switch s.get_value.kind {
	case .CONSTANT:
		return s.value
	case .OID_LOOKUP:
		if v, ok := mio.oid_get_value(model, s.get_value.source_oid); ok {
			return v
		}
	case .CALC_EXPR:
		return mio.calc_expr_eval(s.get_value.calc, model)
	case .NONE:
	}
	return jx.Value{}
}

// C++: Errors workstep::merge(SetValueData*, json11::Json)
set_value_merge :: proc(
	s: ^Set_Value_Data,
	j: jx.Value,
	allocator := context.allocator,
) -> tl.Errors {
	j := names.to_new(.Set_Value, j)
	res: tl.Errors

	oids := mio.parse_output_ids([]jx.Value{jx.get(j, "output_id")}, allocator = allocator)
	if len(oids) > 0 {
		s.oid = oids[0]
	} else {
		return res
	}

	s.value = jx.get(j, "value")
	if jx.is_array(s.value) {
		jva := jx.array_items(s.value)
		if len(jva) > 0 {
			if len(jva) == 4 && jx.is_string(jva[0]) && jx.string_value_of(jva[0]) == "=" {
				// C++: buildPrimitiveCalcExpression(J11Array(jva.begin()+1, jva.end()))
				// - the ["=", a, op, b] arithmetic form.
				//
				// NOTE(c++-quirk, NOT reproduced): the C++ assigns
				// `s->getValue = [f](auto mm){ return f(*mm); }` here
				// unconditionally, wrapping `f` even when
				// buildPrimitiveCalcExpression returned an EMPTY std::function
				// (two literal operands, an operand that names nothing, a
				// malformed array). The outer lambda is non-empty, so apply()'s
				// `if (!s->getValue) return true;` guard passes and the call
				// then throws std::bad_function_call. That is a crash, not a
				// value this port can match, so an unbuildable expression is
				// left as .NONE - the same "no write happens" outcome the guard
				// was plainly meant to produce.
				e := mio.build_primitive_calc_expression(jva[1:], allocator)
				if e.set {
					s.get_value = Set_Value_Get_Value {
						kind = .CALC_EXPR,
						calc = e,
					}
				}
			} else if jx.is_string(jva[0]) {
				oids2 := mio.parse_output_ids([]jx.Value{s.value}, allocator = allocator)
				if len(oids2) > 0 && mio.oid_has_getter(oids2[0]) {
					s.get_value = Set_Value_Get_Value {
						kind       = .OID_LOOKUP,
						source_oid = oids2[0],
					}
				}
			} else {
				// NOT in the C++: a literal per-layer value list,
				// "value": [0.05, 0.04, 0.03].
				//
				// The C++ treats *every* non-"=" array as an output-id spec,
				// so an array of numbers falls through parseOutputIds finding
				// nothing, get_value stays empty, and apply() silently writes
				// nothing at all. set_complex_values has handled an array
				// value since it was ported - it just had no way to receive
				// one, since only an oid returning a layer range could produce
				// it. Additive and unambiguous: an oid spec array always leads
				// with a string ("Mois"), a value array never does.
				s.get_value = Set_Value_Get_Value {
					kind = .CONSTANT,
				}
			}
		}
	} else {
		s.get_value = Set_Value_Get_Value {
			kind = .CONSTANT,
		}
	}

	return res
}

// C++: bool workstep::apply(SetValueData*, Workstep*, MonicaModel*)
set_value_apply :: proc(s: ^Set_Value_Data, ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	workstep_apply_common(ws, model)

	if s.get_value.kind == .NONE {
		return true
	}

	// C++: `setfs.find(s->oid.id)`, widened by the path tier - oid_set_value
	// writes through a compiled path when the oid has one and falls back to a
	// registered setf otherwise. Before this, only the two ids with a setf
	// (Stage, Mois) could be set at all; now any field reachable by a path is
	// settable, which is what makes SetValue useful for the state pokes
	// experiment designs actually need.
	//
	// The value is fetched only when there is somewhere to put it, matching
	// the C++'s ordering (`getValue` runs inside the `if`, not before it) -
	// it matters because reading an oid can allocate.
	if mio.oid_has_setter(s.oid) {
		v := set_value_get_value(s, model)
		mio.oid_set_value(model, s.oid, v)
	}

	model.current_events["SetValue"] = true

	return true
}

// C++: Workstep monica::makeSetValueWorkstep(json11::Json)
//
// The (Date, OId, Json) non-JSON overload is not ported - grepped src/ and
// confirmed it has no caller anywhere in this codebase, the same "only the
// JSON-taking overload is ever called" finding already made for every other
// make*Workstep (see this file's own header comment).
make_set_value_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.data = Set_Value_Data{}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, set_value_merge(&ws.data.(Set_Value_Data), j, allocator))
	ws.errors = res
	return ws
}

// ---------------------------------------------------------------------------
// SaveState (C++: SaveMonicaState, cultivation-method.cpp)
// ---------------------------------------------------------------------------

// C++: Errors SaveMonicaState::merge(json11::Json)
save_state_merge :: proc(s: ^Save_State_Data, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Save_State, j)
	res: tl.Errors
	jx.set_string_value(&s.path, j, "path")
	jx.set_bool_value(&s.to_json, j, "to_json")
	jx.set_int_value(&s.climate_days, j, "no_of_previous_days_serialized_climate_data")
	if s.path == "" {
		tl.append_error(&res, "SaveState: no \"path\" to save the state to")
	}
	return res
}

// C++: bool SaveMonicaState::apply(MonicaModel*) - but the run saves at the
// end of the day (run_monica), when the day is complete: here only marked.
save_state_apply :: proc(s: ^Save_State_Data, ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	workstep_apply_common(ws, model)
	s.pending = true
	model.current_events["SaveMonicaState"] = true
	return true
}

// C++: SaveMonicaState::SaveMonicaState(json11::Json) - run at the end of the
// day by default
make_save_state_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	ws := new_workstep(allocator)
	ws.run_at_start_of_day = false
	ws.data = Save_State_Data {
		climate_days = -1,
	}
	res := workstep_merge_common(ws, j)
	tl.append_errors(&res, save_state_merge(&ws.data.(Save_State_Data), j))
	ws.errors = res
	return ws
}
