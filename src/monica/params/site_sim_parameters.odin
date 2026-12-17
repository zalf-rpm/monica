// Tranche 2 of the src/core/monica-parameters.{h,cpp} port: the structs
// CentralParameterProvider holds, plus the small ones they nest.
//
// MineralFertilizerParameters, NMinApplicationParameters, IrrigationParameters,
// AutomaticIrrigationParameters, MeasuredGroundwaterTableInformation,
// SiteParameters, SimulationParameters, CropModuleParameters,
// EnvironmentParameters, CentralParameterProvider.
package params

import d "../../support/date"
import "../names"
import jx "../../support/jsonx"
import tl "../../support/tools"
import "../soil_params"
import "core:slice"
import "core:strconv"
import "core:strings"

// ---------------------------------------------------------------------------
// MineralFertilizerParameters
// ---------------------------------------------------------------------------

// C++: struct monica::MineralFertilizerParameters
Mineral_Fertilizer_Parameters :: struct {
	id:   string,
	name: string,
	urea: f64 `unit:"0-1"`,
	nh4:  f64 `unit:"0-1"`,
	no3:  f64 `unit:"0-1"`,
}

// C++: Errors mineralfertilizerparameters::merge(...)
mineral_fertilizer_parameters_merge :: proc(
	fp: ^Mineral_Fertilizer_Parameters,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.Mineral_Fertilizer, j)
	res := default_merge(fp, j, mineral_fertilizer_parameters_merge)

	jx.set_string_value(&fp.id, j, "id")
	jx.set_string_value(&fp.name, j, "name")
	jx.set_double_value(&fp.urea, j, "urea")
	jx.set_double_value(&fp.nh4, j, "nh4")
	jx.set_double_value(&fp.no3, j, "no3")

	return res
}

// C++: json11::Json mineralfertilizerparameters::to_json(...)
mineral_fertilizer_parameters_to_json :: proc(
	fp: ^Mineral_Fertilizer_Parameters,
	a: Allocator,
) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("MineralFertilizerParameters")},
		{"id", jx.s(fp.id, a)},
		{"name", jx.s(fp.name, a)},
		{"Carbamid", jx.f(fp.urea)},
		{"NH4", jx.f(fp.nh4)},
		{"NO3", jx.f(fp.no3)},
	)
}

// ---------------------------------------------------------------------------
// NMinApplicationParameters
// ---------------------------------------------------------------------------

// C++: struct monica::NMinApplicationParameters
NMin_Application_Parameters :: struct {
	min:   f64 `unit:"kgN ha-1" unit_guess:"high"`,
	max:   f64 `unit:"kgN ha-1" unit_guess:"high"`,
	delay: int `unit:"d" unit_guess:"high"`,
}

// C++: Errors nminapplicationparameters::merge(...)
nmin_application_parameters_merge :: proc(
	nap: ^NMin_Application_Parameters,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.NMin_Application, j)
	res := default_merge(nap, j, nmin_application_parameters_merge)

	jx.set_double_value(&nap.min, j, "min")
	jx.set_double_value(&nap.max, j, "max")
	jx.set_int_value(&nap.delay, j, "delay")

	return res
}

// C++: json11::Json nminapplicationparameters::to_json(...)
nmin_application_parameters_to_json :: proc(
	nap: ^NMin_Application_Parameters,
	a: Allocator,
) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("NMinApplicationParameters")},
		{"min", jx.f(nap.min)},
		{"max", jx.f(nap.max)},
		{"delayInDays", jx.i(nap.delay)},
	)
}

// ---------------------------------------------------------------------------
// IrrigationParameters
// ---------------------------------------------------------------------------

// C++: struct monica::IrrigationParameters
Irrigation_Parameters :: struct {
	nitrate_concentration: f64 `unit:"mg L-1"`,
	sulfate_concentration: f64 `unit:"mg L-1"`,
	is_drip_irrigation:    bool,
	fw:                    f64 `unit:"0-1" unit_guess:"high"`, // fraction of wetted soil surface [0-1]
}

// C++ default: fw{1.0}
make_irrigation_parameters :: proc() -> Irrigation_Parameters {
	return Irrigation_Parameters{fw = 1.0}
}

// C++: Errors irrigationparameters::merge(...)
irrigation_parameters_merge :: proc(ip: ^Irrigation_Parameters, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Irrigation, j)
	res := default_merge(ip, j, irrigation_parameters_merge)

	jx.set_double_value(&ip.nitrate_concentration, j, "nitrate_concentration")
	jx.set_double_value(&ip.sulfate_concentration, j, "sulfate_concentration")
	jx.set_bool_value(&ip.is_drip_irrigation, j, "is_drip_irrigation")
	// note: fw is clamped and only assigned when the key is a bare number
	if jx.is_number(jx.get(j, "fw")) {
		ip.fw = max(0.0, min(1.0, jx.number_value(jx.get(j, "fw"))))
	}

	return res
}

// C++: json11::Json irrigationparameters::to_json(...)
irrigation_parameters_to_json :: proc(ip: ^Irrigation_Parameters, a: Allocator) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("IrrigationParameters")},
		{"nitrateConcentration", jx.vu(ip.nitrate_concentration, "mg dm-3", a)},
		{"sulfateConcentration", jx.vu(ip.sulfate_concentration, "mg dm-3", a)},
		{"isDripIrrigation", jx.b(ip.is_drip_irrigation)},
		{"fw", jx.f(ip.fw)},
	)
}

// ---------------------------------------------------------------------------
// AutomaticIrrigationParameters
// ---------------------------------------------------------------------------

// C++: struct monica::AutomaticIrrigationParameters : public IrrigationParameters
//
// `using base` reproduces public data inheritance: aip.fw etc. resolve directly.
Automatic_Irrigation_Parameters :: struct {
	using base:                         Irrigation_Parameters,
	start_date:                         d.Date,
	end_date:                           d.Date,
	amount:                             f64 `unit:"mm" unit_guess:"high"`,
	fill_to_nfc:                        f64 `unit:"0-1"`, // the fraction of the nFC the layers are filled to; a [value, "%"] pair is read as percent
	trigger_below_nfc:                  f64 `unit:"0-1"`, // compared with the fraction of the nFC (soil_column.odin); a [value, "%"] pair is read as percent
	critical_moisture_depth:            f64 `unit:"m" unit_guess:"high"`,
	min_days_between_irrigation_events: int `unit:"d" unit_guess:"high"`,
}

// C++ defaults: amount{-1}, percent_nfc{-1}, threshold{-1}, critical_moisture_depth_m{0.3}
make_automatic_irrigation_parameters :: proc() -> Automatic_Irrigation_Parameters {
	return Automatic_Irrigation_Parameters {
		base = make_irrigation_parameters(),
		amount = -1.0,
		fill_to_nfc = -1.0,
		trigger_below_nfc = -1.0,
		critical_moisture_depth = 0.3,
	}
}

// C++: Errors automaticirrigationparameters::merge(...)
//
// end_date is read from "endDate", or from the old name "stopDate" (which wins
// if both are given). trigger_below_nfc: the C++'s "threshold" (a fraction,
// or [value, "%"]) or "trigger_if_nFC_below_%" (percent; renamed to
// [value, "%"] by names.to_new). fill_to_nfc: a fraction (the C++'s
// "set_to_%nFC", in percent, is renamed to [value, "%"] the same way). Unlike the C++ (where the latter wins), with
// both in one object the first is read.
automatic_irrigation_parameters_merge :: proc(
	aip: ^Automatic_Irrigation_Parameters,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.Auto_Irrigation, j)
	res := default_merge(aip, j, automatic_irrigation_parameters_merge)

	e := irrigation_parameters_merge(&aip.base, jx.get(j, "irrigation_parameters"))
	tl.append_errors(&res, e)

	jx.set_iso_date_value(&aip.start_date, j, "start_date")
	jx.set_iso_date_value(&aip.end_date, j, "end_date")
	jx.set_iso_date_value(&aip.end_date, j, "end_date") // compatibility, if there is a stopDate use this one
	jx.set_double_value(&aip.amount, j, "amount")
	// fractions; [value, "%"]: percent (the old "set_to_%nFC" and
	// "trigger_if_nFC_below_%" are renamed to it so, names.old_value)
	jx.set_double_value(&aip.fill_to_nfc, j, "fill_to_nfc", jx.transform_if_percent(j, "fill_to_nfc"))
	jx.set_double_value(&aip.trigger_below_nfc, j, "trigger_below_nfc", jx.transform_if_percent(j, "trigger_below_nfc"))
	jx.set_double_value(
		&aip.critical_moisture_depth,
		j,
		"critical_moisture_depth",
		jx.transform_if_not_meters(j, "critical_moisture_depth"),
	)
	jx.set_int_value(&aip.min_days_between_irrigation_events, j, "min_days_between_irrigation_events")

	return res
}

// C++: json11::Json automaticirrigationparameters::to_json(...)
automatic_irrigation_parameters_to_json :: proc(
	aip: ^Automatic_Irrigation_Parameters,
	a: Allocator,
) -> jx.Value {
	iso := d.to_iso_date_string(aip.start_date, "", a)
	end_iso := d.to_iso_date_string(aip.end_date, "", a)
	o := jx.obj(
		a,
		{"type", jx.sl("AutomaticIrrigationParameters")},
		{"startDate", jx.s(iso, a)},
		{"endDate", jx.s(end_iso, a)},
		{"irrigationParameters", irrigation_parameters_to_json(&aip.base, a)},
		{"trigger_if_nFC_below_%", jx.vu(aip.trigger_below_nfc * 100.0, "%", a)},
		{"calc_nFC_until_depth_m", jx.vu(aip.critical_moisture_depth, "m", a)},
		{
			"minDaysBetweenIrrigationEvents",
			jx.vu_int(aip.min_days_between_irrigation_events, "d", a),
		},
	)
	oo := o.(jx.Object)
	if aip.amount > 0 {
		jx.obj_set(&oo, "amount", jx.vu(aip.amount, "mm", a), a)
	} else {
		jx.obj_set(&oo, "set_to_%nFC", jx.vu(aip.fill_to_nfc * 100.0, "%", a), a)
	}
	return jx.Value(oo)
}

// ---------------------------------------------------------------------------
// MeasuredGroundwaterTableInformation
// ---------------------------------------------------------------------------

// C++: struct monica::MeasuredGroundwaterTableInformation
//
// The C++ keys the map by Tools::Date (a std::map, so ordered). Here the ISO
// string is the key and to_json sorts, which reproduces the ordering json11's
// std::map<string,Json> would have produced on output.
Measured_Groundwater_Table_Information :: struct {
	groundwater_information_available: bool,
	groundwater_info:                  map[string]f64 `unit:"m" unit_guess:"medium"`, // ISO date -> depth
}

// C++: Errors measuredgroundwatertableinformation::merge(...)
//
// Note: no defaultMerge call here, unlike every other merge in this file.
measured_groundwater_table_information_merge :: proc(
	gwi: ^Measured_Groundwater_Table_Information,
	j: jx.Value,
	a: Allocator,
) -> tl.Errors {
	res: tl.Errors

	// format 2: {"depths": {"1991-01-01": 1.2, ...}} - given means available
	if depths := jx.get(j, "depths"); !jx.is_null(depths) {
		if !jx.is_object(depths) {
			tl.append_error(&res, "groundwater_information.depths: an object {\"date\": depth [m], ...}")
			return res
		}
		gwi.groundwater_information_available = true
		if gwi.groundwater_info == nil {
			gwi.groundwater_info = make(map[string]f64, a)
		}
		for m in jx.object_items(depths) {
			key := d.to_iso_date_string(d.from_iso_date_string(m.key), "", a)
			gwi.groundwater_info[key] = jx.number_value(m.value)
		}
		return res
	}

	jx.set_bool_value(&gwi.groundwater_information_available, j, "groundwaterInformationAvailable")

	if jx.has_object_shape(j, "groundwaterInfo") {
		if gwi.groundwater_info == nil {
			gwi.groundwater_info = make(map[string]f64, a)
		}
		for _m in jx.object_items(jx.get(j, "groundwaterInfo")) {
			k, v := _m.key, _m.value
			// the C++ round-trips through Date::fromIsoDateString; normalise the
			// same way so a non-canonical key produces the same output key
			dd := d.from_iso_date_string(k)
			key := d.to_iso_date_string(dd, "", a)
			gwi.groundwater_info[key] = jx.number_value(v)
		}
	} else {
		dump := jx.dump(j, a)
		tl.append_errorf(&res, "Couldn't read 'groundwaterInfo' key from JSON object:\n%s", dump)
	}

	return res
}

// C++: json11::Json measuredgroundwatertableinformation::to_json(...)
measured_groundwater_table_information_to_json :: proc(
	gwi: ^Measured_Groundwater_Table_Information,
	a: Allocator,
) -> jx.Value {
	gi := make(jx.Object, 0, a)
	for k, v in gwi.groundwater_info {
		jx.obj_set(&gi, k, jx.f(v), a)
	}
	return jx.obj(
		a,
		{"type", jx.sl("MeasuredGroundwaterTableInformation")},
		{"groundwaterInformationAvailable", jx.b(gwi.groundwater_information_available)},
		{"groundwaterInfo", jx.Value(gi)},
	)
}

// C++: std::pair<bool,double> measuredgroundwatertableinformation::
//        getGroundwaterInformation(const MeasuredGroundwaterTableInformation*, Tools::Date)
get_groundwater_information :: proc(
	gwi: ^Measured_Groundwater_Table_Information,
	gw_date: d.Date,
	allocator := context.allocator,
) -> (
	available: bool,
	depth: f64,
) {
	if gwi.groundwater_information_available && len(gwi.groundwater_info) > 0 {
		key := d.to_iso_date_string(gw_date, "", allocator)
		if v, ok := gwi.groundwater_info[key]; ok {
			return true, v
		}
	}
	return false, 0
}

// ---------------------------------------------------------------------------
// SiteParameters
// ---------------------------------------------------------------------------

// C++: struct monica::SiteParameters
//
// The C++ `calculateAndSetPwpFcSatFunctions` map<string, std::function> is not a
// data member here (the port has no std::function); pwp_fc_sat_function selects the method by
// name at the point of use, via soil_params.pwp_fc_sat_method_from_name.
Site_Parameters :: struct {
	latitude:                               f64 `unit:"°" unit_guess:"high"`, // ZALF latitude
	slope:                                  f64 `unit:"m m-1"`,
	elevation:                              f64 `unit:"m"`,
	groundwater_depth:                      f64 `unit:"m"`,
	soil_cn_ratio:                          f64 `unit:"1" unit_guess:"high"`,
	drainage_coeff:                         f64 `unit:"1" unit_guess:"low"`,
	n_deposition:                           f64 `unit:"kgN ha-1 y-1"`,
	max_effective_rooting_depth:            f64 `unit:"m"`,
	impenetrable_layer_depth:               f64 `unit:"m"`,
	soil_specific_humus_balance_correction: f64 `unit:"Heq ha-1" unit_guess:"medium"`, // humus equivalents
	kc_factor_before_emergence:             f64 `unit:"1" unit_guess:"high"`, // the crop's Kc while sown but not emerged (stage 0)
	number_of_layers:                       int `unit:"1" unit_guess:"high"`,
	layer_thickness:                        f64 `unit:"m" unit_guess:"high"`,
	soil_parameters:                        [dynamic]soil_params.Soil_Parameters,
	init_soil_profile_spec:                 jx.Value, // the raw SoilProfileParameters array
	pwp_fc_sat_function:                    string,
}

// The C++ in-class initialisers
make_site_parameters :: proc() -> Site_Parameters {
	return Site_Parameters {
		latitude = 52.5,
		slope = 0.01,
		elevation = 50.0,
		groundwater_depth = 70.0,
		soil_cn_ratio = 10.0,
		drainage_coeff = 1.0,
		n_deposition = 30.0,
		max_effective_rooting_depth = 2.0,
		impenetrable_layer_depth = -1,
		soil_specific_humus_balance_correction = 0.0,
		kc_factor_before_emergence = 0.4,
		number_of_layers = 20,
		layer_thickness = 0.1,
		pwp_fc_sat_function = "Wessolek2009",
	}
}

// C++: Errors siteparameters::merge(SiteParameters*, Json)
//
// path_to_soil_dir replaces the C++'s calculateAndSetPwpFcSatFunctions map
// entry for "Wessolek2009" (see soil_parameters.odin's Pwp_Fc_Sat_Method doc
// comment) - it's threaded in as a parameter since this merge needs it, unlike
// the generic single-signature default_merge helper; the DEFAULT/= unwrap is
// therefore inlined here the same way environment_parameters_merge does.
site_parameters_merge :: proc(
	sp: ^Site_Parameters,
	j: jx.Value,
	path_to_soil_dir: string,
	allocator := context.allocator,
) -> tl.Errors {
	j := names.to_new(.Site, j)
	res: tl.Errors
	if jx.is_object(jx.get(j, "DEFAULT")) {
		res = site_parameters_merge(sp, jx.get(j, "DEFAULT"), path_to_soil_dir, allocator)
	}
	if jx.is_object(jx.get(j, "=")) {
		res = site_parameters_merge(sp, jx.get(j, "="), path_to_soil_dir, allocator)
	}

	jx.set_double_value(&sp.latitude, j, "latitude")
	jx.set_double_value(&sp.slope, j, "slope")
	jx.set_double_value(&sp.elevation, j, "elevation")
	jx.set_double_value(&sp.groundwater_depth, j, "groundwater_depth")
	jx.set_double_value(&sp.soil_cn_ratio, j, "soil_cn_ratio")
	jx.set_double_value(&sp.drainage_coeff, j, "drainage_coeff")
	jx.set_double_value(&sp.n_deposition, j, "n_deposition")
	jx.set_double_value(&sp.max_effective_rooting_depth, j, "max_effective_rooting_depth")
	jx.set_double_value(&sp.impenetrable_layer_depth, j, "impenetrable_layer_depth")
	jx.set_double_value(
		&sp.soil_specific_humus_balance_correction,
		j,
		"soil_specific_humus_balance_correction",
	)
	jx.set_double_value(&sp.kc_factor_before_emergence, j, "kc_factor_before_emergence")
	jx.set_string_value(&sp.pwp_fc_sat_function, j, "pwp_fc_sat_function")

	jx.set_int_value(&sp.number_of_layers, j, "number_of_layers")
	jx.set_double_value(&sp.layer_thickness, j, "layer_thickness")

	// C++: std::function selectedSetPwpFcSatFunction = noSetPwpFcSat; if (find in
	// calculateAndSetPwpFcSatFunctions) ... else warn
	method, found := soil_params.pwp_fc_sat_method_from_name(sp.pwp_fc_sat_function)
	if !found {
		tl.append_warningf(&res, "Couldn't find pwpFcSatFunction: %s", sp.pwp_fc_sat_function)
	}

	if jx.is_array(jx.get(j, "soil_profile")) {
		sp.init_soil_profile_spec = jx.get(j, "soil_profile")
		r := soil_params.create_equal_sized_soil_pms(
			method,
			path_to_soil_dir,
			jx.array_items(sp.init_soil_profile_spec),
			sp.layer_thickness,
			sp.number_of_layers,
			allocator,
		)
		if tl.success(r.errs) {
			sp.soil_parameters = r.result
			if len(sp.soil_parameters) == 0 {
				tl.append_error(&res, "Soil profile is empty!")
			}
		} else {
			tl.append_errors(&res, r.errs)
		}
	} else if jx.is_string(jx.get(j, "soil_profile")) &&
	   !strings.has_prefix(jx.string_value_of(jx.get(j, "soil_profile")), "capnp") {
		tl.append_error(
			&res,
			"Couldn't read 'SoilProfileParameters' JSON array from JSON object:\n",
		)
	}

	return res
}

// C++: json11::Json siteparameters::to_json(const SiteParameters*)
site_parameters_to_json :: proc(sp: ^Site_Parameters, a: Allocator) -> jx.Value {
	o := jx.obj(
		a,
		{"type", jx.sl("SiteParameters")},
		{
			"Latitude",
			jx.arr(a, jx.f(sp.latitude), jx.sl(""), jx.sl("latitude in decimal degrees")),
		},
		{"Slope", jx.vu(sp.slope, "m m-1", a)},
		{"HeightNN", jx.arr(a, jx.f(sp.elevation), jx.sl("m"), jx.sl("height above sea level"))},
		{"GroundwaterDepth", jx.vu(sp.groundwater_depth, "m", a)},
		{"Soil_CN_Ratio", jx.f(sp.soil_cn_ratio)},
		{"DrainageCoeff", jx.f(sp.drainage_coeff)},
		{"NDeposition", jx.vu(sp.n_deposition, "kg N ha-1 y-1", a)},
		{"MaxEffectiveRootingDepth", jx.vu(sp.max_effective_rooting_depth, "m", a)},
		{"ImpenetrableLayerDepth", jx.vu(sp.impenetrable_layer_depth, "m", a)},
		{
			"SoilSpecificHumusBalanceCorrection",
			jx.vu(sp.soil_specific_humus_balance_correction, "humus equivalents", a),
		},
		{"Bare_soil_KC_factor", jx.f(sp.kc_factor_before_emergence)},
	)
	oo := o.(jx.Object)
	soil_profile_params := make(jx.Array, 0, len(sp.soil_parameters), a)
	for &sp_item in sp.soil_parameters {
		append(&soil_profile_params, soil_params.soil_parameters_to_json(&sp_item, a))
	}
	jx.obj_set(&oo, "SoilProfileParameters", jx.Value(soil_profile_params), a)
	return jx.Value(oo)
}

// ---------------------------------------------------------------------------
// SimulationParameters
// ---------------------------------------------------------------------------

// C++: struct monica::SimulationParameters
Simulation_Parameters :: struct {
	start_date:                                  d.Date,
	end_date:                                    d.Date,
	use_nitrogen_response:                        bool,
	use_water_deficit_response:                   bool,
	use_emergence_flooding_control:               bool,
	use_emergence_moisture_control:               bool,
	use_frost_kill:                               bool,
	use_automatic_irrigation:                    bool,
	automatic_irrigation_parameters:             Automatic_Irrigation_Parameters,
	use_n_min_fertilizing:                       bool,
	n_min_fertilizer:                            Mineral_Fertilizer_Parameters,
	n_min_parameters:                            NMin_Application_Parameters,
	use_secondary_yields:                        bool,
	use_automatic_harvest_trigger:               bool,
	number_of_layers:                            int `unit:"1" unit_guess:"high"`,
	layer_thickness:                             f64 `unit:"m" unit_guess:"high"`,
	start_pv_index:                              int `unit:"" unit_guess:"high"`,
	n_min_fertilizing_doy:                       int `unit:"" unit_guess:"high"`,
	serialize_monica_state_at_end:               bool,
	serialize_monica_state_at_end_to_json:       bool,
	path_to_serialization_at_end_file:           string,
	serialize_monica_state_at:                   [dynamic]string, // the days to save the state at the end of: dates, patterns ("xxxx-12-31"), events ("Harvest")
	load_serialized_monica_state_at_start:       bool,
	deserialized_monica_state_from_json:         bool,
	path_to_load_serialization_file:             string,
	load_serialized_model_only:                  bool, // only the model, not the saved run (its crop rotation, worksteps, outputs)
	no_of_previous_days_serialized_climate_data: u64 `unit:"d" unit_guess:"high"`,
	dual_kc_method:                              bool, // FAO-56 Dual Kc evaporation partitioning
	modules:                                     Modules_Config, // NOTE(deviation): sim.json "Modules", see modules_config.odin
}

// The C++ in-class initialisers
make_simulation_parameters :: proc() -> Simulation_Parameters {
	return Simulation_Parameters {
		use_nitrogen_response = true,
		use_water_deficit_response = true,
		use_emergence_flooding_control = true,
		use_emergence_moisture_control = true,
		use_frost_kill = true,
		automatic_irrigation_parameters = make_automatic_irrigation_parameters(),
		use_secondary_yields = true,
		number_of_layers = 20,
		layer_thickness = 0.1,
	}
}

// C++: Errors simulationparameters::merge(SimulationParameters*, Json)
simulation_parameters_merge :: proc(sp: ^Simulation_Parameters, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Simulation, j)
	res := default_merge(sp, j, simulation_parameters_merge)

	jx.set_iso_date_value(&sp.start_date, j, "startDate")
	jx.set_iso_date_value(&sp.end_date, j, "endDate")

	jx.set_bool_value(&sp.use_nitrogen_response, j, "use_nitrogen_response")
	jx.set_bool_value(&sp.use_water_deficit_response, j, "use_water_deficit_response")
	jx.set_bool_value(&sp.use_emergence_flooding_control, j, "use_emergence_flooding_control")
	jx.set_bool_value(&sp.use_emergence_moisture_control, j, "use_emergence_moisture_control")
	jx.set_bool_value(&sp.use_frost_kill, j, "use_frost_kill")

	jx.set_bool_value(&sp.use_automatic_irrigation, j, "use_automatic_irrigation")
	// the C++ discards this merge's errors
	_ = automatic_irrigation_parameters_merge(
		&sp.automatic_irrigation_parameters,
		jx.get(j, "automatic_irrigation_parameters"),
	)

	jx.set_bool_value(
		&sp.use_n_min_fertilizing,
		j,
		"use_n_min_fertilizing",
	)
	_ = mineral_fertilizer_parameters_merge(
		&sp.n_min_fertilizer,
		jx.get(j, "n_min_fertilizer"),
	)
	_ = nmin_application_parameters_merge(&sp.n_min_parameters, jx.get(j, "n_min_parameters"))
	jx.set_int_value(&sp.n_min_fertilizing_doy, j, "n_min_fertilizing_doy")

	jx.set_bool_value(&sp.use_secondary_yields, j, "use_secondary_yields")
	jx.set_bool_value(&sp.use_automatic_harvest_trigger, j, "use_automatic_harvest_trigger")
	jx.set_int_value(&sp.number_of_layers, j, "NumberOfLayers")
	jx.set_double_value(&sp.layer_thickness, j, "LayerThickness")

	// "start_pv_index": not read - MONICA doesn't use it (format 2 dropped it)

	ser_state := names.to_new(.Serialized_State, jx.get(j, "serialized_state"))
	if jx.is_object(ser_state) && len(jx.object_items(ser_state)) > 0 {
		load_state := names.to_new(.Serialized_Load, jx.get(ser_state, "load"))
		if jx.is_object(load_state) {
			jx.set_bool_value(&sp.load_serialized_monica_state_at_start, load_state, "at_start")
			jx.set_bool_value(&sp.deserialized_monica_state_from_json, load_state, "from_json")
			jx.set_string_value(&sp.path_to_load_serialization_file, load_state, "path")
			jx.set_bool_value(&sp.load_serialized_model_only, load_state, "model_only")
		}
		save_state := names.to_new(.Serialized_Save, jx.get(ser_state, "save"))
		if jx.is_object(save_state) {
			jx.set_bool_value(&sp.serialize_monica_state_at_end, save_state, "at_end")
			jx.set_bool_value(&sp.serialize_monica_state_at_end_to_json, save_state, "to_json")
			jx.set_string_value(&sp.path_to_serialization_at_end_file, save_state, "path")
			jx.set_string_vector(&sp.serialize_monica_state_at, save_state, "at")
			sp.no_of_previous_days_serialized_climate_data = u64(
				max(0, jx.int_value(save_state, "no_of_previous_days_serialized_climate_data")),
			)
		}
	}

	// FAO-56 Dual Kc: "evapotranspiration_method": "FAO-56-Dual" activates the
	// Dual Kc pathway; any other value (or an absent key) keeps single-Kc.
	if jx.string_value_of(jx.get(j, "evapotranspiration_method")) == "FAO-56-Dual" {
		sp.dual_kc_method = true
	}

	tl.append_errors(&res, modules_config_merge(&sp.modules, jx.get(j, "Modules")))

	return res
}

// C++: json11::Json simulationparameters::to_json(const SimulationParameters*)
simulation_parameters_to_json :: proc(sp: ^Simulation_Parameters, a: Allocator) -> jx.Value {
	start_iso := d.to_iso_date_string(sp.start_date, "", a)
	end_iso := d.to_iso_date_string(sp.end_date, "", a)

	load_o := jx.obj(
		a,
		{"atStart", jx.b(sp.load_serialized_monica_state_at_start)},
		{"fromJson", jx.b(sp.deserialized_monica_state_from_json)},
		{"path", jx.s(sp.path_to_load_serialization_file, a)},
		{"modelOnly", jx.b(sp.load_serialized_model_only)},
	)
	at_days := make(jx.Array, 0, len(sp.serialize_monica_state_at), a)
	for s in sp.serialize_monica_state_at {
		append(&at_days, jx.s(s, a))
	}
	save_o := jx.obj(
		a,
		{"atEnd", jx.b(sp.serialize_monica_state_at_end)},
		{"toJson", jx.b(sp.serialize_monica_state_at_end_to_json)},
		{"path", jx.s(sp.path_to_serialization_at_end_file, a)},
		{"at", jx.Value(at_days)},
		{
			"noOfPreviousDaysSerializedClimateData",
			jx.i(int(sp.no_of_previous_days_serialized_climate_data)),
		},
	)
	ser_o := jx.obj(a, {"load", load_o}, {"save", save_o})

	res := jx.obj(
		a,
		{"type", jx.sl("SimulationParameters")},
		{"startDate", jx.s(start_iso, a)},
		{"endDate", jx.s(end_iso, a)},
		{"NitrogenResponseOn", jx.b(sp.use_nitrogen_response)},
		{"WaterDeficitResponseOn", jx.b(sp.use_water_deficit_response)},
		{"EmergenceFloodingControlOn", jx.b(sp.use_emergence_flooding_control)},
		{"EmergenceMoistureControlOn", jx.b(sp.use_emergence_moisture_control)},
		{"FrostKillOn", jx.b(sp.use_frost_kill)},
		{"UseAutomaticIrrigation", jx.b(sp.use_automatic_irrigation)},
		{
			"AutoIrrigationParams",
			automatic_irrigation_parameters_to_json(&sp.automatic_irrigation_parameters, a),
		},
		{"UseNMinMineralFertilisingMethod", jx.b(sp.use_n_min_fertilizing)},
		{
			"NMinFertiliserPartition",
			mineral_fertilizer_parameters_to_json(&sp.n_min_fertilizer, a),
		},
		{"NMinUserParams", nmin_application_parameters_to_json(&sp.n_min_parameters, a)},
		{"JulianDayAutomaticFertilising", jx.i(sp.n_min_fertilizing_doy)},
		{"UseSecondaryYields", jx.b(sp.use_secondary_yields)},
		{"UseAutomaticHarvestTrigger", jx.b(sp.use_automatic_harvest_trigger)},
		{"NumberOfLayers", jx.i(sp.number_of_layers)},
		{"LayerThickness", jx.f(sp.layer_thickness)},
		{"StartPVIndex", jx.i(sp.start_pv_index)},
		{"serializeMonicaStateAtEnd", jx.b(sp.serialize_monica_state_at_end)},
		{"serializedMonicaState", ser_o},
		{
			"evapotranspiration-method",
			jx.sl(sp.dual_kc_method ? "FAO-56-Dual" : "Penman-Monteith"),
		},
	)
	if mj, ok := modules_config_to_json(&sp.modules, a); ok {
		o := res.(jx.Object)
		jx.obj_set(&o, "Modules", mj, a)
		res = o
	}
	return res
}

// ---------------------------------------------------------------------------
// CropModuleParameters
// ---------------------------------------------------------------------------

// C++: struct monica::CropModuleParameters
Crop_Module_Parameters :: struct {
	canopy_reflection_coefficient:      f64 `unit:"0-1" unit_guess:"high"`,
	reference_max_assimilation_rate:    f64 `unit:"kgCO2 ha-1 h-1" unit_guess:"high"`,
	reference_leaf_area_index:          f64 `unit:"m2 m-2" unit_guess:"high"`,
	maintenance_respiration_parameter1: f64 `unit:"1" unit_guess:"low"`,
	maintenance_respiration_parameter2: f64 `unit:"1" unit_guess:"low"`,
	minimum_n_concentration_root:       f64 `unit:"kgN kgDM-1" unit_guess:"high"`,
	minimum_available_n:                f64 `unit:"kg m-2"`,
	reference_albedo:                   f64 `unit:"0-1" unit_guess:"high"`,
	// The FAO-56 ET0's latent heat of vaporization λ (core/shared/et0.odin); 0 (the
	// default): MONICA's constants (0.408 = 1/2.45, 0.000665 * pressure)
	latent_heat_of_vaporization:                           f64 `unit:"MJ kg-1"`,
	stomata_conductance_alpha:                             f64 `unit:"1" unit_guess:"medium"`,
	saturation_beta:                                       f64 `unit:"kPa"`, // divides the saturation deficit in kPa (crop_et0.odin)
	growth_respiration_reduction:                          f64 `unit:"0-1" unit_guess:"medium"`,
	max_crop_n_demand:                                     f64 `unit:"kgN ha-1 d-1" unit_guess:"medium"`,
	growth_respiration_parameter1:                         f64 `unit:"1" unit_guess:"low"`,
	growth_respiration_parameter2:                         f64 `unit:"°C" unit_guess:"medium"`,
	tortuosity:                                            f64 `unit:"1" unit_guess:"medium"`, // old AD
	use_root_depth_adjusted_to_soil:                 bool,
	time_under_anoxia_threshold:                           [dynamic]int `unit:"d" unit_guess:"high"`,
	use_wang_engel_temperature_response_in_phenology:      bool,
	use_wang_engel_temperature_response_in_photosynthesis: bool,
	use_hourly_fvcb_photosynthesis:                     bool,
	use_temperature_response_of_leaf_expansion:                      bool,
	use_daily_root_biomass_to_soil:                    bool,
	use_vernalization_factor_fix:                       bool,
	use_pasw_root_penetration:                          bool,
	use_intercropping:                                      bool,
	use_sequential_water_use:                                  bool,
	use_two_way_sync:                                          bool,
	// Odin only, off by default: one water balance for both crops (instead of
	// use_sequential_water_use, which it takes precedence over): both crops'
	// transpiration from the same morning moisture, shared by the first crop's
	// soil (core/intercropping/intercropping.odin, soil_water_apply)
	use_shared_water_use:                                      bool,
	intercropping_k_s:                                     f64 `unit:"1" unit_guess:"low"`,
	intercropping_k_t:                                     f64 `unit:"1" unit_guess:"low"`,
	intercropping_ph_reduction:                            f64 `unit:"0-1" unit_guess:"low"`,
	intercropping_dvs_ph_reduction:                        f64 `unit:"" unit_guess:"low"`,
	intercropping_auto_ph_reduction:                       bool,
	intercropping_reader_sr:                               string,
	intercropping_writer_sr:                               string,
}

// The defaults are general/crop.json (the C++'s in-class ones are mostly
// 0.0), and the C++'s for what the file hasn't
make_crop_module_parameters :: proc(a: Allocator) -> Crop_Module_Parameters {
	cmp := Crop_Module_Parameters {
		canopy_reflection_coefficient         = 0.08,
		reference_max_assimilation_rate       = 30,
		reference_leaf_area_index             = 1.44,
		maintenance_respiration_parameter1    = 0.08,
		maintenance_respiration_parameter2    = 44,
		minimum_n_concentration_root          = 0.005,
		minimum_available_n                   = 7.5e-05,
		reference_albedo                      = 0.23,
		stomata_conductance_alpha             = 40,
		saturation_beta                       = 2.5,
		growth_respiration_reduction          = 0.7,
		max_crop_n_demand                     = 6,
		growth_respiration_parameter1         = 0.1,
		growth_respiration_parameter2         = 38,
		tortuosity                            = 0.002,
		use_root_depth_adjusted_to_soil = true,
		use_daily_root_biomass_to_soil = true,
		use_two_way_sync                     = true,
		intercropping_ph_reduction           = 0.5,
		intercropping_dvs_ph_reduction            = 5.791262,
		intercropping_auto_ph_reduction      = true,
	}
	cmp.time_under_anoxia_threshold = make([dynamic]int, 0, 7, a)
	for _ in 0 ..< 7 {
		append(&cmp.time_under_anoxia_threshold, 365)
	}
	return cmp
}

// C++: Errors cropmoduleparameters::merge(CropModuleParameters*, Json)
crop_module_parameters_merge :: proc(cmp: ^Crop_Module_Parameters, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Crop_Module, j)
	res := default_merge(cmp, j, crop_module_parameters_merge)

	jx.set_double_value(&cmp.canopy_reflection_coefficient, j, "canopy_reflection_coefficient")
	jx.set_double_value(&cmp.reference_max_assimilation_rate, j, "reference_max_assimilation_rate")
	jx.set_double_value(&cmp.reference_leaf_area_index, j, "reference_leaf_area_index")
	jx.set_double_value(
		&cmp.maintenance_respiration_parameter1,
		j,
		"maintenance_respiration_parameter1",
	)
	jx.set_double_value(
		&cmp.maintenance_respiration_parameter2,
		j,
		"maintenance_respiration_parameter2",
	)
	jx.set_double_value(&cmp.minimum_n_concentration_root, j, "minimum_n_concentration_root")
	jx.set_double_value(&cmp.minimum_available_n, j, "minimum_available_n")
	jx.set_double_value(&cmp.reference_albedo, j, "reference_albedo")
	jx.set_double_value(&cmp.latent_heat_of_vaporization, j, "latent_heat_of_vaporization")
	jx.set_double_value(&cmp.stomata_conductance_alpha, j, "stomata_conductance_alpha")
	jx.set_double_value(&cmp.saturation_beta, j, "saturation_beta")
	jx.set_double_value(&cmp.growth_respiration_reduction, j, "growth_respiration_reduction")
	jx.set_double_value(&cmp.max_crop_n_demand, j, "max_crop_n_demand")
	jx.set_double_value(&cmp.growth_respiration_parameter1, j, "growth_respiration_parameter1")
	jx.set_double_value(&cmp.growth_respiration_parameter2, j, "growth_respiration_parameter2")
	jx.set_double_value(&cmp.tortuosity, j, "tortuosity")
	jx.set_bool_value(&cmp.use_root_depth_adjusted_to_soil, j, "use_root_depth_adjusted_to_soil")

	// a bare number fills every element; otherwise it is read as a vector
	if jx.is_number(jx.get(j, "time_under_anoxia_threshold")) {
		v := int(jx.number_value(jx.get(j, "time_under_anoxia_threshold")))
		for i in 0 ..< len(cmp.time_under_anoxia_threshold) {
			cmp.time_under_anoxia_threshold[i] = v
		}
	} else if jx.is_array(jx.get(j, "time_under_anoxia_threshold")) {
		nv := jx.int_vector_d(jx.get(j, "time_under_anoxia_threshold"), nil, 0, context.allocator)
		clear(&cmp.time_under_anoxia_threshold)
		for x in nv {
			append(&cmp.time_under_anoxia_threshold, x)
		}
		delete(nv)
	}

	jx.set_bool_value(
		&cmp.use_wang_engel_temperature_response_in_photosynthesis,
		j,
		"use_wang_engel_temperature_response_in_photosynthesis",
	)
	jx.set_bool_value(
		&cmp.use_wang_engel_temperature_response_in_phenology,
		j,
		"use_wang_engel_temperature_response_in_phenology",
	)
	jx.set_bool_value(
		&cmp.use_hourly_fvcb_photosynthesis,
		j,
		"use_hourly_fvcb_photosynthesis",
	)
	jx.set_bool_value(
		&cmp.use_temperature_response_of_leaf_expansion,
		j,
		"use_temperature_response_of_leaf_expansion",
	)
	jx.set_bool_value(
		&cmp.use_daily_root_biomass_to_soil,
		j,
		"use_daily_root_biomass_to_soil",
	)
	jx.set_bool_value(
		&cmp.use_vernalization_factor_fix,
		j,
		"use_vernalization_factor_fix",
	)
	jx.set_bool_value(&cmp.use_pasw_root_penetration, j, "use_pasw_root_penetration")

	ic := names.to_new(.Intercropping, jx.get(j, "intercropping"))
	jx.set_bool_value(&cmp.use_intercropping, ic, "use_intercropping")
	jx.set_bool_value(&cmp.use_sequential_water_use, ic, "use_sequential_water_use")
	jx.set_bool_value(&cmp.use_two_way_sync, ic, "use_two_way_sync")
	jx.set_bool_value(&cmp.use_shared_water_use, ic, "use_shared_water_use")
	jx.set_double_value(&cmp.intercropping_k_s, ic, "k_s")
	jx.set_double_value(&cmp.intercropping_k_t, ic, "k_t")
	jx.set_double_value(&cmp.intercropping_ph_reduction, ic, "ph_reduction")
	jx.set_double_value(&cmp.intercropping_dvs_ph_reduction, ic, "dvs_ph_reduction")
	jx.set_bool_value(&cmp.intercropping_auto_ph_reduction, ic, "use_auto_ph_reduction")
	jx.set_string_value(&cmp.intercropping_reader_sr, ic, "reader_sr")
	jx.set_string_value(&cmp.intercropping_writer_sr, ic, "writer_sr")

	return res
}

// C++: json11::Json cropmoduleparameters::to_json(const CropModuleParameters*)
//
// NOTE(c++-quirk): to_json omits __enable_PASW_root_penetration__ and the whole
// intercropping block, so a to_json/merge round trip drops them. Reproduced.
crop_module_parameters_to_json :: proc(cmp: ^Crop_Module_Parameters, a: Allocator) -> jx.Value {
	anoxia := make(jx.Array, 0, len(cmp.time_under_anoxia_threshold), a)
	for v in cmp.time_under_anoxia_threshold {
		append(&anoxia, jx.i(v))
	}

	return jx.obj(
		a,
		{"type", jx.sl("CropModuleParameters")},
		{"CanopyReflectionCoefficient", jx.f(cmp.canopy_reflection_coefficient)},
		{"ReferenceMaxAssimilationRate", jx.f(cmp.reference_max_assimilation_rate)},
		{"ReferenceLeafAreaIndex", jx.f(cmp.reference_leaf_area_index)},
		{"MaintenanceRespirationParameter1", jx.f(cmp.maintenance_respiration_parameter1)},
		{"MaintenanceRespirationParameter2", jx.f(cmp.maintenance_respiration_parameter2)},
		{"MinimumNConcentrationRoot", jx.f(cmp.minimum_n_concentration_root)},
		{"MinimumAvailableN", jx.f(cmp.minimum_available_n)},
		{"ReferenceAlbedo", jx.f(cmp.reference_albedo)},
		{"StomataConductanceAlpha", jx.f(cmp.stomata_conductance_alpha)},
		{"SaturationBeta", jx.f(cmp.saturation_beta)},
		{"GrowthRespirationRedux", jx.f(cmp.growth_respiration_reduction)},
		{"MaxCropNDemand", jx.f(cmp.max_crop_n_demand)},
		{"GrowthRespirationParameter1", jx.f(cmp.growth_respiration_parameter1)},
		{"GrowthRespirationParameter2", jx.f(cmp.growth_respiration_parameter2)},
		{"Tortuosity", jx.f(cmp.tortuosity)},
		{"AdjustRootDepthForSoilProps", jx.b(cmp.use_root_depth_adjusted_to_soil)},
		{"TimeUnderAnoxiaThreshold", jx.Value(anoxia)},
		{
			"__enable_Phenology_WangEngelTemperatureResponse__",
			jx.b(cmp.use_wang_engel_temperature_response_in_phenology),
		},
		{
			"__enable_Photosynthesis_WangEngelTemperatureResponse__",
			jx.b(cmp.use_wang_engel_temperature_response_in_photosynthesis),
		},
		{"__enable_hourly_FvCB_photosynthesis__", jx.b(cmp.use_hourly_fvcb_photosynthesis)},
		{"__enable_T_response_leaf_expansion__", jx.b(cmp.use_temperature_response_of_leaf_expansion)},
		{
			"__disable_daily_root_biomass_to_soil__",
			jx.b(!cmp.use_daily_root_biomass_to_soil),
		},
		{"__enable_vernalisation_factor_fix__", jx.b(cmp.use_vernalization_factor_fix)},
	)
}

// ---------------------------------------------------------------------------
// EnvironmentParameters
// ---------------------------------------------------------------------------

// C++: mas::schema::climate::RCP (a Cap'n Proto enum), here a plain enum
RCP :: enum {
	RCP19,
	RCP26,
	RCP34,
	RCP45,
	RCP60,
	RCP70,
	RCP85,
}

// C++: struct monica::EnvironmentParameters
Environment_Parameters :: struct {
	albedo:                      f64 `unit:"0-1" unit_guess:"high"`,
	rcp:                         RCP,
	atmospheric_co2:             f64 `unit:"ppm" unit_guess:"high"`,
	atmospheric_co2_by_year:     map[int]f64 `unit:"ppm" unit_guess:"high"`,
	atmospheric_o3:              f64 `unit:"ppb" unit_guess:"high"`,
	atmospheric_o3_by_year:      map[int]f64 `unit:"ppb" unit_guess:"high"`,
	wind_speed_height:           f64 `unit:"m" unit_guess:"high"`,
	leaching_depth:              f64 `unit:"m" unit_guess:"high"`,
	time_step:                   f64 `unit:"d" unit_guess:"high"`,
	max_groundwater_depth:       f64 `unit:"m" unit_guess:"high"`,
	min_groundwater_depth:       f64 `unit:"m" unit_guess:"high"`,
	min_groundwater_depth_month: int `unit:"" unit_guess:"high"`,
}

// The defaults are general/environment.json (the C++'s in-class ones lack
// leaching_depth and time_step)
make_environment_parameters :: proc() -> Environment_Parameters {
	return Environment_Parameters {
		leaching_depth = 1.6,
		time_step = 1,
		albedo = 0.23,
		rcp = .RCP85,
		wind_speed_height = 2.0,
		max_groundwater_depth = 18.0,
		min_groundwater_depth = 20.0,
		min_groundwater_depth_month = 3,
	}
}

// C++: the rcpNo2rcpEnum lambda inside environmentparameters::merge
@(private)
rcp_no_2_rcp_enum :: proc(rcp_no: int, res: ^tl.Errors) -> RCP {
	switch rcp_no {
	case 19:
		return .RCP19
	case 26:
		return .RCP26
	case 34:
		return .RCP34
	case 45:
		return .RCP45
	case 60:
		return .RCP60
	case 70:
		return .RCP70
	case 85:
		return .RCP85
	}
	tl.append_warningf(res, "RCP%d unknown. Default RCP 8.5 used.", rcp_no)
	return .RCP85
}

// C++: the rcp2str lambda inside environmentparameters::to_json
@(private)
rcp_2_str :: proc(rcp: RCP) -> string {
	switch rcp {
	case .RCP19:
		return "rcp19"
	case .RCP26:
		return "rcp26"
	case .RCP34:
		return "rcp34"
	case .RCP45:
		return "rcp45"
	case .RCP60:
		return "rcp60"
	case .RCP70:
		return "rcp70"
	case .RCP85:
		return "rcp85"
	}
	return "rcp85"
}

// C++: Errors environmentparameters::merge(EnvironmentParameters*, Json)
environment_parameters_merge :: proc(
	ep: ^Environment_Parameters,
	j: jx.Value,
	a: Allocator,
) -> tl.Errors {
	j := names.to_new(.Environment, j)
	res: tl.Errors
	// defaultMerge, spelled out because this merge takes an extra allocator
	if jx.is_object(jx.get(j, "DEFAULT")) {
		res = environment_parameters_merge(ep, jx.get(j, "DEFAULT"), a)
	}
	if jx.is_object(jx.get(j, "=")) {
		res = environment_parameters_merge(ep, jx.get(j, "="), a)
	}

	jx.set_double_value(&ep.albedo, j, "albedo")

	// rcp accepts "85" / "8.5" / "rcp85" / "rcp8.5" as strings, or a number
	// either as 8.5 or as 85. A non-numeric string throws in the C++ and is
	// caught, leaving rcp untouched; here parse failures do the same.
	rcp_j := jx.get(j, "rcp")
	if jx.is_string(rcp_j) {
		rcp_str := jx.string_value_of(rcp_j)
		switch len(rcp_str) {
		case 2:
			if v, ok := strconv.parse_int(rcp_str); ok {
				ep.rcp = rcp_no_2_rcp_enum(v, &res)
			} else {
				tl.append_warningf(&res, "%s unknown. Default RCP 8.5 used.", rcp_str)
			}
		case 3:
			if v, ok := strconv.parse_f64(rcp_str); ok {
				ep.rcp = rcp_no_2_rcp_enum(int(v * 10), &res)
			} else {
				tl.append_warningf(&res, "%s unknown. Default RCP 8.5 used.", rcp_str)
			}
		case 5:
			if v, ok := strconv.parse_int(rcp_str[3:]); ok {
				ep.rcp = rcp_no_2_rcp_enum(v, &res)
			} else {
				tl.append_warningf(&res, "%s unknown. Default RCP 8.5 used.", rcp_str)
			}
		case 6:
			if v, ok := strconv.parse_f64(rcp_str[3:]); ok {
				ep.rcp = rcp_no_2_rcp_enum(int(v * 10), &res)
			} else {
				tl.append_warningf(&res, "%s unknown. Default RCP 8.5 used.", rcp_str)
			}
		case:
			ep.rcp = .RCP85
		}
	} else if jx.is_number(rcp_j) {
		rcp_no := jx.number_value(rcp_j)
		if rcp_no < 10 {
			ep.rcp = rcp_no_2_rcp_enum(int(rcp_no * 10), &res)
		} else {
			ep.rcp = rcp_no_2_rcp_enum(int(rcp_no), &res)
		}
	}

	jx.set_double_value(&ep.atmospheric_co2, j, "atmospheric_co2")
	if jx.is_object(jx.get(j, "atmospheric_co2_by_year")) {
		clear(&ep.atmospheric_co2_by_year)
		if ep.atmospheric_co2_by_year == nil {
			ep.atmospheric_co2_by_year = make(map[int]f64, a)
		}
		for _m in jx.object_items(jx.get(j, "atmospheric_co2_by_year")) {
			k, v := _m.key, _m.value
			if year, ok := strconv.parse_int(k); ok {
				ep.atmospheric_co2_by_year[year] = jx.number_value(v)
			}
		}
	}
	jx.set_double_value(&ep.atmospheric_o3, j, "atmospheric_o3")
	if jx.is_object(jx.get(j, "atmospheric_o3_by_year")) {
		clear(&ep.atmospheric_o3_by_year)
		if ep.atmospheric_o3_by_year == nil {
			ep.atmospheric_o3_by_year = make(map[int]f64, a)
		}
		for _m in jx.object_items(jx.get(j, "atmospheric_o3_by_year")) {
			k, v := _m.key, _m.value
			if year, ok := strconv.parse_int(k); ok {
				ep.atmospheric_o3_by_year[year] = jx.number_value(v)
			}
		}
	}
	jx.set_double_value(&ep.wind_speed_height, j, "wind_speed_height")
	jx.set_double_value(&ep.leaching_depth, j, "leaching_depth")
	jx.set_double_value(&ep.time_step, j, "time_step")
	jx.set_double_value(&ep.max_groundwater_depth, j, "max_groundwater_depth")
	jx.set_double_value(&ep.min_groundwater_depth, j, "min_groundwater_depth")
	jx.set_int_value(&ep.min_groundwater_depth_month, j, "min_groundwater_depth_month")

	return res
}

// C++: json11::Json environmentparameters::to_json(const EnvironmentParameters*)
environment_parameters_to_json :: proc(ep: ^Environment_Parameters, a: Allocator) -> jx.Value {
	year_map_to_json :: proc(m: map[int]f64, a: Allocator) -> jx.Value {
		o := make(jx.Object, 0, a)
		for year, v in m {
			buf: [32]byte
			key := strconv.write_int(buf[:], i64(year), 10)
			jx.obj_set(&o, key, jx.f(v), a)
		}
		return jx.Value(o)
	}

	return jx.obj(
		a,
		{"type", jx.sl("EnvironmentParameters")},
		{"Albedo", jx.f(ep.albedo)},
		{"rcp", jx.sl(rcp_2_str(ep.rcp))},
		{"AtmosphericCO2", jx.f(ep.atmospheric_co2)},
		{"AtmosphericCO2s", year_map_to_json(ep.atmospheric_co2_by_year, a)},
		{"AtmosphericO3", jx.f(ep.atmospheric_o3)},
		{"AtmosphericO3s", year_map_to_json(ep.atmospheric_o3_by_year, a)},
		{"WindSpeedHeight", jx.f(ep.wind_speed_height)},
		{"LeachingDepth", jx.f(ep.leaching_depth)},
		{"timeStep", jx.f(ep.time_step)},
		{"MaxGroundwaterDepth", jx.f(ep.max_groundwater_depth)},
		{"MinGroundwaterDepth", jx.f(ep.min_groundwater_depth)},
		{"MinGroundwaterDepthMonth", jx.i(ep.min_groundwater_depth_month)},
	)
}

// ---------------------------------------------------------------------------
// CentralParameterProvider
// ---------------------------------------------------------------------------

// C++: struct monica::CentralParameterProvider
Central_Parameter_Provider :: struct {
	crop_params:                 Crop_Module_Parameters,
	env_params:                  Environment_Parameters,
	soil_moisture_mod_params:    Soil_Moisture_Module_Parameters,
	soil_temperature_mod_params: Soil_Temperature_Module_Parameters,
	soil_transport_mod_params:   Soil_Transport_Module_Parameters,
	soil_organic_mod_params:     Soil_Organic_Module_Parameters,
	sim_params:                  Simulation_Parameters,
	site_params:                 Site_Parameters,
	groundwater_information:     Measured_Groundwater_Table_Information,
}

make_central_parameter_provider :: proc(a: Allocator) -> Central_Parameter_Provider {
	return Central_Parameter_Provider {
		crop_params = make_crop_module_parameters(a),
		env_params = make_environment_parameters(),
		soil_moisture_mod_params = make_soil_moisture_module_parameters(),
		soil_temperature_mod_params = make_soil_temperature_module_parameters(),
		soil_organic_mod_params = make_soil_organic_module_parameters(),
		soil_transport_mod_params = make_soil_transport_module_parameters(),
		sim_params = make_simulation_parameters(),
		site_params = make_site_parameters(),
	}
}

// C++: Errors centralparameterprovider::merge(CentralParameterProvider*, Json)
//
// path_to_soil_dir is threaded through to site_parameters_merge - see its doc
// comment. The C++ instead pre-populates SiteParameters.calculateAndSetPwpFcSatFunctions
// with a closure over this same path before merge ever runs (monica-run-main.cpp:239-249).
central_parameter_provider_merge :: proc(
	cpp: ^Central_Parameter_Provider,
	j: jx.Value,
	path_to_soil_dir: string,
	a: Allocator,
) -> tl.Errors {
	res: tl.Errors

	tl.append_errors(
		&res,
		crop_module_parameters_merge(&cpp.crop_params, jx.get(j, "userCropParameters")),
	)
	tl.append_errors(
		&res,
		environment_parameters_merge(&cpp.env_params, jx.get(j, "userEnvironmentParameters"), a),
	)
	tl.append_errors(
		&res,
		soil_moisture_module_parameters_merge(
			&cpp.soil_moisture_mod_params,
			jx.get(j, "userSoilMoistureParameters"),
		),
	)
	tl.append_errors(
		&res,
		soil_temperature_module_parameters_merge(
			&cpp.soil_temperature_mod_params,
			jx.get(j, "userSoilTemperatureParameters"),
		),
	)
	tl.append_errors(
		&res,
		soil_transport_module_parameters_merge(
			&cpp.soil_transport_mod_params,
			jx.get(j, "userSoilTransportParameters"),
		),
	)
	tl.append_errors(
		&res,
		soil_organic_module_parameters_merge(
			&cpp.soil_organic_mod_params,
			jx.get(j, "userSoilOrganicParameters"),
		),
	)
	tl.append_errors(
		&res,
		simulation_parameters_merge(&cpp.sim_params, jx.get(j, "simulationParameters")),
	)
	tl.append_errors(
		&res,
		site_parameters_merge(&cpp.site_params, jx.get(j, "siteParameters"), path_to_soil_dir, a),
	)

	if !jx.is_null(jx.get(j, "groundwaterInformation")) {
		tl.append_errors(
			&res,
			measured_groundwater_table_information_merge(
				&cpp.groundwater_information,
				jx.get(j, "groundwaterInformation"),
				a,
			),
		)
	}

	return res
}

// C++: json11::Json centralparameterprovider::to_json(const CentralParameterProvider*)
//
// NOTE(c++-quirk): groundwaterInformation is commented out in the C++ to_json,
// so it is not emitted. Reproduced.
central_parameter_provider_to_json :: proc(
	cpp: ^Central_Parameter_Provider,
	a: Allocator,
) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("CentralParameterProvider")},
		{"userCropParameters", crop_module_parameters_to_json(&cpp.crop_params, a)},
		{"userEnvironmentParameters", environment_parameters_to_json(&cpp.env_params, a)},
		{
			"userSoilMoistureParameters",
			soil_moisture_module_parameters_to_json(&cpp.soil_moisture_mod_params, a),
		},
		{
			"userSoilTemperatureParameters",
			soil_temperature_module_parameters_to_json(&cpp.soil_temperature_mod_params, a),
		},
		{
			"userSoilTransportParameters",
			soil_transport_module_parameters_to_json(&cpp.soil_transport_mod_params, a),
		},
		{
			"userSoilOrganicParameters",
			soil_organic_module_parameters_to_json(&cpp.soil_organic_mod_params, a),
		},
		{"simulationParameters", simulation_parameters_to_json(&cpp.sim_params, a)},
		{"siteParameters", site_parameters_to_json(&cpp.site_params, a)},
	)
}

_ :: slice
