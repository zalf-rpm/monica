// Port of the SoilParameters half of src/soil/soil.{h,cpp}: the struct itself,
// merge/to_json, the resolved-value getters, and createSoilPMs /
// createEqualSizedSoilPMs.
//
// C++'s SoilParameters.calculateAndSetPwpFcSat is a std::function<Errors(SoilParameters*)>,
// built by wrapping createEqualSizedSoilPMs's 2-arg
// function<Errors(SoilParameters*,int)> parameter in a closure that captures the
// per-layer repeat index `i`. The port has no std::function, so this is not
// ported as a stored closure field: Soil_Parameters has no
// calculateAndSetPwpFcSat field at all. Instead soil_parameters_merge takes the
// method selector, the soil-table directory and the layer number as explicit
// parameters and dispatches with apply_pwp_fc_sat_method (enum + switch, see
// soil_pwp_fc_sat.odin) - observably identical, no closures needed.
package soil_params

import jx "../../support/jsonx"
import "../names"
import tl "../../support/tools"
import "base:runtime"
import "core:strings"

Allocator :: runtime.Allocator

// C++: enum-ised selector for SiteParameters::calculateAndSetPwpFcSatFunctions,
// which in the C++ maps pwpFcSatFunction strings to functions registered once in
// main() (monica-run-main.cpp:240-249): "Wessolek2009" ->
// getInitializedUpdateUnsetPwpFcSatfromKA5textureClassFunction(pathToSoilDir),
// "VanGenuchten"/"VanGenuchtenVereecken" -> updateUnsetPwpFcSatFromVanGenuchtenVereecken,
// "VanGenuchtenToth" -> updateUnsetPwpFcSatFromVanGenuchtenToth, "Toth" ->
// updateUnsetPwpFcSatFromToth. An unregistered name (or NONE) falls back to
// noSetPwpFcSat, matching the C++'s `std::function selectedSetPwpFcSatFunction =
// noSetPwpFcSat;` default.
Pwp_Fc_Sat_Method :: enum {
	NONE,
	WESSOLEK2009,
	VAN_GENUCHTEN_VEREECKEN,
	VAN_GENUCHTEN_TOTH,
	TOTH,
}

// C++: the pwpFcSatFunction string -> map lookup in siteparameters::merge
// (monica-parameters.cpp:1117-1123).
pwp_fc_sat_method_from_name :: proc(name: string) -> (Pwp_Fc_Sat_Method, bool) {
	switch name {
	case "Wessolek2009":
		return .WESSOLEK2009, true
	case "VanGenuchten", "VanGenuchtenVereecken":
		return .VAN_GENUCHTEN_VEREECKEN, true
	case "VanGenuchtenToth":
		return .VAN_GENUCHTEN_TOTH, true
	case "Toth":
		return .TOTH, true
	}
	return .NONE, false
}

// C++: struct Soil::SoilParameters (data members only - see the package comment
// for calculateAndSetPwpFcSat)
Soil_Parameters :: struct {
	sand:                    f64 `unit:"kg kg-1" unit_guess:"high"`, // [kg kg-1]
	clay:                    f64 `unit:"kg kg-1" unit_guess:"high"`, // [kg kg-1] (Ton)
	ph:                      f64 `unit:"1" unit_guess:"high"`,
	stone_content:           f64 `unit:"m3 m-3" unit_guess:"high"`, // [m3 m-3]
	lambda:                  f64 `unit:"1" unit_guess:"medium"`,
	field_capacity:          f64 `unit:"m3 m-3" unit_guess:"high"`, // [m3 m-3]
	pore_volume:             f64 `unit:"m3 m-3" unit_guess:"high"`, // [m3 m-3]
	permanent_wilting_point: f64 `unit:"m3 m-3" unit_guess:"high"`, // [m3 m-3]
	ka5_texture_class:       string,
	nh4:                     f64 `unit:"kgN m-3" unit_guess:"high"`, // [kg NH4-N m-3]
	no3:                     f64 `unit:"kgN m-3" unit_guess:"high"`, // [kg NO3-N m-3]
	cn_ratio:                f64 `unit:"1" unit_guess:"high"`,
	initial_moisture_of_fc:  f64 `unit:"1"`, // the initial moisture as a fraction of the FC (above 1 up to saturation)
	thickness:               f64 `unit:"m" unit_guess:"high"`, // layer thickness in m

	// Raw/override values; -1 means "unset" and the resolved value has to be
	// computed via the corresponding soil_xyz() proc below (e.g. from the other
	// value + clay content, or from organic carbon<->matter conversion). Read/
	// write the override directly if that's really what's needed, otherwise use
	// the resolved getter.
	raw_density:    f64 `unit:"kg m-3" unit_guess:"high"`, // [kg m-3]
	bulk_density:   f64 `unit:"kg m-3" unit_guess:"high"`, // [kg m-3]
	organic_carbon: f64 `unit:"kg kg-1" unit_guess:"high"`, // [kg kg-1]
	organic_matter: f64 `unit:"kg kg-1" unit_guess:"high"`, // [kg kg-1]
}

// C++ in-class initialisers
make_soil_parameters :: proc() -> Soil_Parameters {
	return Soil_Parameters {
		sand = -1.0,
		clay = -1.0,
		ph = 6.9,
		lambda = -1.0,
		field_capacity = -1.0,
		pore_volume = -1.0,
		permanent_wilting_point = -1.0,
		nh4 = 0.0005,
		no3 = 0.005,
		cn_ratio = 10.0,
		initial_moisture_of_fc = 1.0,
		raw_density = -1.0,
		bulk_density = -1.0,
		organic_carbon = -1.0,
		organic_matter = -1.0,
	}
}

// C++: Errors Soil::noSetPwpFcSat(SoilParameters*, int)
no_set_pwp_fc_sat :: proc(sp: ^Soil_Parameters) -> tl.Errors {
	errors: tl.Errors
	if sp.field_capacity < 0 {
		tl.append_error(&errors, "Field capacity not set!")
	}
	if sp.pore_volume < 0 {
		tl.append_error(&errors, "Saturation not set!")
	}
	if sp.permanent_wilting_point < 0 {
		tl.append_error(&errors, "Permanent wilting point not set!")
	}
	return errors
}

// C++: double soilparameters::soilSiltContent(const SoilParameters*) - (Schluff)
soil_silt_content :: proc(sp: ^Soil_Parameters) -> f64 {
	return 1.0 - sp.sand - sp.clay
}

// C++: double soilparameters::soilRawDensity(const SoilParameters*)
soil_raw_density :: proc(sp: ^Soil_Parameters) -> f64 {
	if sp.raw_density < 0 {
		// f64(...): 0.009 * 100.0 in double, as the C++ (CONVENTIONS §1, constant folding)
		return ((sp.bulk_density / 1000.0) - (f64(0.009) * 100.0 * sp.clay)) * 1000.0
	}
	return sp.raw_density
}

// C++: double soilparameters::soilBulkDensity(const SoilParameters*)
soil_bulk_density :: proc(sp: ^Soil_Parameters) -> f64 {
	if sp.bulk_density < 0 {
		return ((sp.raw_density / 1000.0) + (f64(0.009) * 100.0 * sp.clay)) * 1000.0
	}
	return sp.bulk_density
}

// C++: double soilparameters::soilOrganicCarbon(const SoilParameters*)
soil_organic_carbon :: proc(sp: ^Soil_Parameters) -> f64 {
	if sp.organic_carbon < 0 {
		return sp.organic_matter * SOM_TO_C
	}
	return sp.organic_carbon
}

// C++: double soilparameters::soilOrganicMatter(const SoilParameters*)
soil_organic_matter :: proc(sp: ^Soil_Parameters) -> f64 {
	if sp.organic_matter < 0 {
		return sp.organic_carbon / SOM_TO_C
	}
	return sp.organic_matter
}

// C++: bool soilparameters::isValid(const SoilParameters*)
//
// The C++ also logs each failure via debug() (a build-time-gated debug
// stream); not reproduced, it's not part of any oracle's output.
soil_parameters_is_valid :: proc(sp: ^Soil_Parameters) -> bool {
	is_valid := true
	if sp.field_capacity < 0 {
		is_valid = false
	}
	if sp.pore_volume < 0 {
		is_valid = false
	}
	if sp.permanent_wilting_point < 0 {
		is_valid = false
	}
	if sp.sand < 0 {
		is_valid = false
	}
	if sp.clay < 0 {
		is_valid = false
	}
	if sp.ph < 0 {
		is_valid = false
	}
	if sp.stone_content < 0 {
		is_valid = false
	}
	if sp.pore_volume < 0 {
		is_valid = false
	}
	if sp.permanent_wilting_point < 0 {
		is_valid = false
	}
	return is_valid
}

// C++: Errors soilparameters::merge(SoilParameters*, json11::Json)
//
// method/path_to_soil_dir/layer_no replace the C++'s stored
// calculateAndSetPwpFcSat closure - see the package comment.
soil_parameters_merge :: proc(
	sp: ^Soil_Parameters,
	j: jx.Value,
	method: Pwp_Fc_Sat_Method,
	path_to_soil_dir: string,
	layer_no: int,
	allocator := context.allocator,
	layer_thickness := 0.1, // of the simulation's layers (layer_no's)
) -> tl.Errors {
	j := names.to_new(.Soil_Layer, j)
	es: tl.Errors

	jx.set_double_value(&sp.sand, j, "sand", jx.transform_if_percent(j, "sand"))
	jx.set_double_value(&sp.clay, j, "clay", jx.transform_if_percent(j, "clay"))
	jx.set_double_value(&sp.ph, j, "ph")
	jx.set_double_value(
		&sp.stone_content,
		j,
		"stone_content",
		jx.transform_if_percent(j, "stone_content"),
	)
	jx.set_double_value(&sp.lambda, j, "lambda")
	jx.set_double_value(
		&sp.field_capacity,
		j,
		"field_capacity",
		jx.transform_if_percent(j, "field_capacity"),
	)
	jx.set_double_value(&sp.pore_volume, j, "pore_volume", jx.transform_if_percent(j, "pore_volume"))
	jx.set_double_value(
		&sp.permanent_wilting_point,
		j,
		"permanent_wilting_point",
		jx.transform_if_percent(j, "permanent_wilting_point"),
	)
	jx.set_string_value(&sp.ka5_texture_class, j, "ka5_texture_class")
	jx.set_double_value(&sp.nh4, j, "nh4")
	jx.set_double_value(&sp.no3, j, "no3")
	jx.set_double_value(&sp.cn_ratio, j, "cn_ratio")
	jx.set_double_value(&sp.initial_moisture_of_fc, j, "initial_moisture_of_fc", jx.transform_if_percent(j, "initial_moisture_of_fc"))
	jx.set_double_value(&sp.raw_density, j, "raw_density")
	jx.set_double_value(&sp.bulk_density, j, "bulk_density")
	// a fraction like the others (the C++'s SoilOrganicCarbon, always in
	// percent, is renamed to [value, "%"] - names.OLD_NAMES_IN_PERCENT)
	jx.set_double_value(&sp.organic_carbon, j, "organic_carbon", jx.transform_if_percent(j, "organic_carbon"))
	jx.set_double_value(
		&sp.organic_matter,
		j,
		"organic_matter",
		jx.transform_if_percent(j, "organic_matter"),
	)

	st := sp.ka5_texture_class
	// use internally just uppercase chars
	sp.ka5_texture_class = strings.to_upper(sp.ka5_texture_class, allocator)

	if sp.sand < 0 && len(sp.ka5_texture_class) > 0 {
		res := ka5_texture_2_sand(sp.ka5_texture_class, allocator)
		if tl.success(res.errs) {
			sp.sand = res.result
		} else {
			tl.append_errors(&es, res.errs)
		}
	}

	if sp.clay < 0 && len(sp.ka5_texture_class) > 0 {
		res := ka5_texture_2_clay(sp.ka5_texture_class, allocator)
		if tl.success(res.errs) {
			sp.clay = res.result
		} else {
			tl.append_errors(&es, res.errs)
		}
	}

	if sp.clay >= 0 && sp.sand >= 0 && len(sp.ka5_texture_class) == 0 {
		sp.ka5_texture_class = sand_and_clay_2_ka5_texture(sp.sand, sp.clay)
	}

	// restrict sceleton to 80%, else FC, PWP and SAT could be calculated too low,
	// so that the water transport algorithm gets unstable
	if sp.stone_content > 0 {
		sp.stone_content = min(sp.stone_content, 0.8)
	}

	tl.append_errors(
		&es,
		apply_pwp_fc_sat_method(method, sp, layer_no, path_to_soil_dir, allocator, layer_thickness),
	)

	// restrict FC, PWP and SAT else the water transport algorithm gets instable
	if sp.field_capacity < 0.05 {
		tl.append_warningf(
			&es,
			"Field capacity is too low (%g%%). Is being set to 5%%.",
			sp.field_capacity * 100,
		)
		sp.field_capacity = 0.05
	}
	if sp.permanent_wilting_point < 0.01 {
		tl.append_warningf(
			&es,
			"Permanent wilting point is too low (%g%%). Is being set to 1%%.",
			sp.permanent_wilting_point * 100,
		)
		sp.permanent_wilting_point = 0.01
	}
	if sp.pore_volume < 0.1 {
		tl.append_warningf(
			&es,
			"Saturation is too low (%g%%). Is being set to 10%%.",
			sp.pore_volume * 100,
		)
		sp.pore_volume = 0.1
	}

	if sp.lambda < 0 && sp.sand > 0 && sp.clay > 0 {
		sp.lambda = sand_and_clay_2_lambda(sp.sand, sp.clay)
	}

	if len(sp.ka5_texture_class) > 0 {
		r := ka5_texture_2_sand(sp.ka5_texture_class, allocator)
		if tl.failure(r.errs) {
			tl.append_errorf(&es, "KA5TextureClass (%s) is unknown.", st)
		}
	}
	if sp.clay < 0 || sp.clay > 1.0 {
		tl.append_errorf(&es, "Clay content (%g) is out of bounds [0, 1].", sp.clay)
	}
	if sp.ph < 0 || sp.ph > 14 {
		tl.append_errorf(&es, "pH value (%g) is out of bounds [0, 14].", sp.ph)
	}
	if sp.stone_content < 0 || sp.stone_content > 1.0 {
		tl.append_errorf(&es, "Sceleton (%g) is out of bounds [0, 1].", sp.stone_content)
	}
	if sp.field_capacity < 0 || sp.field_capacity > 1.0 {
		tl.append_errorf(&es, "FieldCapacity (%g) is out of bounds [0, 1].", sp.field_capacity)
	}
	if sp.pore_volume < 0 || sp.pore_volume > 1.0 {
		tl.append_errorf(&es, "PoreVolume (%g) is out of bounds [0, 1].", sp.pore_volume)
	}
	if sp.permanent_wilting_point < 0 || sp.permanent_wilting_point > 1.0 {
		tl.append_errorf(
			&es,
			"PermanentWiltingPoint (%g) is out of bounds [0, 1].",
			sp.permanent_wilting_point,
		)
	}
	// initial moisture may be above field capacity, up to saturation (= PoreVolume / FC)
	max_of_fc := sp.field_capacity > 0 ? sp.pore_volume / sp.field_capacity : 1
	if sp.initial_moisture_of_fc < 0 || sp.initial_moisture_of_fc > max_of_fc {
		tl.append_errorf(
			&es,
			"initial_moisture_of_fc (%g) is out of bounds [0, %g] (0 to saturation).",
			sp.initial_moisture_of_fc,
			max_of_fc,
		)
	}
	if sp.bulk_density < 0 && (sp.raw_density < 0 || sp.raw_density > 2000) {
		tl.append_warningf(
			&es,
			"SoilRawDensity (%g) is out of bounds [0, 2000].",
			sp.raw_density,
		)
	}
	if sp.raw_density < 0 && (sp.bulk_density < 0 || sp.bulk_density > 2000) {
		tl.append_warningf(
			&es,
			"SoilBulkDensity (%g) is out of bounds [0, 2000].",
			sp.bulk_density,
		)
	}
	if sp.organic_matter < 0 && (sp.organic_carbon < 0 || sp.organic_carbon > 1.0) {
		tl.append_errorf(
			&es,
			"organic_carbon (%g) is out of bounds [0, 1].",
			sp.organic_carbon,
		)
	}
	if sp.organic_carbon < 0 && (sp.organic_matter < 0 || sp.organic_matter > 1.0) {
		tl.append_errorf(
			&es,
			"SoilOrganicMatter content (%g) is out of bounds [0, 1].",
			sp.organic_matter,
		)
	}

	return es
}

// C++: json11::Json soilparameters::to_json(const SoilParameters*)
soil_parameters_to_json :: proc(sp: ^Soil_Parameters, a: Allocator) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("SoilParameters")},
		{"Sand", jx.vu(sp.sand, "% [0-1]", a)},
		{"Clay", jx.vu(sp.clay, "% [0-1]", a)},
		{"pH", jx.f(sp.ph)},
		{"Sceleton", jx.vu(sp.stone_content, "vol% [0-1] (m3 m-3)", a)},
		{"Lambda", jx.f(sp.lambda)},
		{"FieldCapacity", jx.vu(sp.field_capacity, "vol% [0-1] (m3 m-3)", a)},
		{"PoreVolume", jx.vu(sp.pore_volume, "vol% [0-1] (m3 m-3)", a)},
		{"PermanentWiltingPoint", jx.vu(sp.permanent_wilting_point, "vol% [0-1] (m3 m-3)", a)},
		{"KA5TextureClass", jx.s(sp.ka5_texture_class, a)},
		{"SoilAmmonium", jx.vu(sp.nh4, "kg NH4-N m-3", a)},
		{"SoilNitrate", jx.vu(sp.no3, "kg NO3-N m-3", a)},
		{"CN", jx.f(sp.cn_ratio)},
		{"SoilRawDensity", jx.vu(sp.raw_density, "kg m-3", a)},
		{"SoilBulkDensity", jx.vu(sp.bulk_density, "kg m-3", a)},
		{"SoilOrganicCarbon", jx.vu(sp.organic_carbon * 100.0, "mass% [0-100]", a)},
		{"SoilOrganicMatter", jx.vu(sp.organic_matter, "mass% [0-1]", a)},
		{"SoilMoisturePercentFC", jx.vu(sp.initial_moisture_of_fc * 100.0, "% [0-100]", a)},
	)
}

// C++: EResult<SoilPMs> Soil::createEqualSizedSoilPMs(setPwpFcSat, jsonSoilPMs,
//        layerThickness, numberOfLayers)
create_equal_sized_soil_pms :: proc(
	method: Pwp_Fc_Sat_Method,
	path_to_soil_dir: string,
	json_soil_pms: []jx.Value,
	layer_thickness: f64 = 0.1,
	number_of_layers: int = 20,
	allocator := context.allocator,
) -> tl.EResult([dynamic]Soil_Parameters) {
	errors: tl.Errors
	soil_pms := make([dynamic]Soil_Parameters, 0, allocator)
	layer_count := 0

	for spi := 0; spi < len(json_soil_pms); spi += 1 {
		sp_json := names.to_new(.Soil_Layer, json_soil_pms[spi], allocator)

		// repeat layers if there is an associated Thickness parameter
		repeat_layer := 1
		if !jx.is_null(jx.get(sp_json, "thickness")) {
			transf := jx.transform_if_not_meters(sp_json, "thickness")
			lt := jx.apply_transform(
				transf,
				jx.double_value_key_d(sp_json, "thickness", layer_thickness),
			)
			no_of_monica_layers := int(tl.round(lt / layer_thickness))
			repeat_layer = min(max(1, no_of_monica_layers), number_of_layers - layer_count)
		}

		// simply repeat the last layer as often as necessary to fill the layers
		if spi + 1 == len(json_soil_pms) {
			repeat_layer = number_of_layers - layer_count
		}

		for i := 1; i <= repeat_layer; i += 1 {
			sps := make_soil_parameters()
			es := soil_parameters_merge(
				&sps,
				sp_json,
				method,
				path_to_soil_dir,
				layer_count + i,
				allocator,
				layer_thickness,
			)
			append(&soil_pms, sps)
			if tl.failure(es) {
				tl.append_errorf(
					&errors,
					"Config-layer:%d Monica-layer:%d:",
					spi + 1,
					layer_count + i,
				)
				tl.append_errors(&errors, es)
			}
		}

		layer_count += repeat_layer
	}

	res: tl.EResult([dynamic]Soil_Parameters)
	res.allocator = allocator
	res.result = soil_pms
	tl.append_errors(&res, errors)
	return res
}

// C++: EResult<SoilPMs> Soil::createSoilPMs(setPwpFcSat, jsonSoilPMs)
create_soil_pms :: proc(
	method: Pwp_Fc_Sat_Method,
	path_to_soil_dir: string,
	json_soil_pms: []jx.Value,
	allocator := context.allocator,
) -> tl.EResult([dynamic]Soil_Parameters) {
	errors: tl.Errors
	soil_pms := make([dynamic]Soil_Parameters, 0, allocator)

	for sp_json in json_soil_pms {
		sps := make_soil_parameters()
		es := soil_parameters_merge(&sps, sp_json, method, path_to_soil_dir, -1, allocator)
		transf := jx.transform_if_not_meters(sp_json, "Thickness")
		lt := jx.apply_transform(transf, jx.double_value_key_d(sp_json, "Thickness", 0.1))
		sps.thickness = lt
		append(&soil_pms, sps)
		if tl.failure(es) {
			tl.append_errors(&errors, es)
		}
	}

	res: tl.EResult([dynamic]Soil_Parameters)
	res.allocator = allocator
	res.result = soil_pms
	tl.append_errors(&res, errors)
	return res
}
