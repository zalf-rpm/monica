// Port of createEnvJsonFromJsonObjects from
// src/run/create-env-from-json-config.cpp.
package run

import "core:strings"
import clim "../../support/climate"
import jx "../../support/jsonx"
import tl "../../support/tools"

// C++: Json monica::createEnvJsonFromJsonObjects(map<string, Json> params)
//
// `params` carries the three parsed documents under the keys "crop", "site"
// and "sim".
//
// resolve_all (the C++'s behaviour, the default for library use): every
// reference in crop.json and site.json is resolved, also in parts the env
// doesn't take (a script may use them as resolved templates). Without it
// (monica-run, monica-module: nothing processes the documents afterwards)
// only the keys the env takes are resolved - crops defined but not in the
// rotation aren't read, and errors in them aren't reported. sim.json is
// always resolved whole: all of it becomes simulationParameters.
create_env_json_from_json_objects :: proc(
	crop_in, site_in, sim_in: jx.Value,
	allocator := context.allocator,
	resolve_all := true,
) -> jx.Value {
	// C++: for(auto& j : cropSiteSim) if(j.is_null()) return {};
	if jx.is_null(crop_in) || jx.is_null(site_in) || jx.is_null(sim_in) {
		return jx.Value{}
	}

	path_to_parameters := jx.string_value_of(jx.get(sim_in, "include-file-base-path"))

	// C++: auto addBasePath = [&](Json& j, const string& basePath)
	//
	// NOTE(c++-quirk): the lambda takes a `basePath` parameter but uses the
	// captured `pathToParameters` instead. Same value at every call site, so the
	// behaviour is unaffected; reproduced for comparability.
	add_base_path :: proc(j: jx.Value, path_to_parameters: string, allocator: Allocator) -> jx.Value {
		if jx.is_object(j) && jx.is_string(jx.get(j, "include-file-base-path")) {
			return j
		}
		m := make(jx.Object, 0, allocator)
		for _m in jx.object_items(j) {
			k, v := _m.key, _m.value
			jx.obj_set(&m, k, v, allocator)
		}
		jx.obj_set(&m, "include-file-base-path", jx.Value(
			jx.String(strings.clone(path_to_parameters, allocator)),
		), allocator)
		return jx.Value(m)
	}

	// collect all errors in all files and don't stop as early as possible
	errors: tl.Errors
	defer tl.errors_destroy(&errors)

	// `only`: resolve just these keys (references in them still see the
	// whole document); nil: all of it
	resolve :: proc(
		j_in: jx.Value,
		path_to_parameters: string,
		errors: ^tl.Errors,
		allocator: Allocator,
		only: []string = nil,
	) -> (
		jx.Value,
		bool,
	) {
		j := add_base_path(j_in, path_to_parameters, allocator)
		part := j
		if only != nil {
			o := jx.make_object(len(only), allocator)
			for k in only {
				if v, ok := jx.obj_get(jx.object_items(j), k); ok {
					jx.obj_put(&o, k, v)
				}
			}
			part = jx.Value(o)
		}
		r := find_and_replace_references(j, part, allocator)
		if tl.success(r.errs) {
			return r.result, true
		}
		tl.append_errors(errors, r.errs)
		return jx.Value{}, false
	}

	crop_keys := []string{"CropParameters", "cropRotation", "cropRotation2", "cropRotations", "cropRotations2"}
	site_keys := []string {
		"EnvironmentParameters",
		"SoilMoistureParameters",
		"SoilTemperatureParameters",
		"SoilTransportParameters",
		"SoilOrganicParameters",
		"SiteParameters",
		"groundwaterInformation",
	}
	cropj, ok1 := resolve(crop_in, path_to_parameters, &errors, allocator, nil if resolve_all else crop_keys)
	sitej, ok2 := resolve(site_in, path_to_parameters, &errors, allocator, nil if resolve_all else site_keys)
	simj, ok3 := resolve(sim_in, path_to_parameters, &errors, allocator)

	if !ok1 || !ok2 || !ok3 {
		tl.print_possible_errors(errors)
		return jx.Value{}
	}

	set :: proc(o: ^jx.Object, key: string, v: jx.Value, allocator: Allocator) {
		jx.obj_set(o, key, v, allocator)
	}
	str :: proc(s: string, allocator: Allocator) -> jx.Value {
		return jx.Value(jx.String(strings.clone(s, allocator)))
	}

	env := make(jx.Object, 0, allocator)
	set(&env, "type", str("Env", allocator), allocator)

	// store debug mode in env, take from sim.json, but prefer params map
	set(
		&env,
		"debugMode",
		jx.Value(jx.Boolean(jx.bool_value_of(jx.get(simj, "debug?")))),
		allocator,
	)

	cpp := make(jx.Object, 0, allocator)
	set(&cpp, "type", str("CentralParameterProvider", allocator), allocator)
	set(&cpp, "userCropParameters", jx.get(cropj, "CropParameters"), allocator)
	set(&cpp, "userEnvironmentParameters", jx.get(sitej, "EnvironmentParameters"), allocator)
	set(&cpp, "userSoilMoistureParameters", jx.get(sitej, "SoilMoistureParameters"), allocator)
	set(&cpp, "userSoilTemperatureParameters", jx.get(sitej, "SoilTemperatureParameters"), allocator)
	set(&cpp, "userSoilTransportParameters", jx.get(sitej, "SoilTransportParameters"), allocator)
	set(&cpp, "userSoilOrganicParameters", jx.get(sitej, "SoilOrganicParameters"), allocator)
	set(&cpp, "simulationParameters", simj, allocator)
	set(&cpp, "siteParameters", jx.get(sitej, "SiteParameters"), allocator)

	if !jx.is_null(jx.get(sitej, "groundwaterInformation")) {
		set(&cpp, "groundwaterInformation", jx.get(sitej, "groundwaterInformation"), allocator)
	}

	set(&env, "params", jx.Value(cpp), allocator)
	set(&env, "cropRotation", jx.get(cropj, "cropRotation"), allocator)
	if jx.is_array(jx.get(cropj, "cropRotation2")) {
		set(&env, "cropRotation2", jx.get(cropj, "cropRotation2"), allocator)
	}
	set(&env, "cropRotations", jx.get(cropj, "cropRotations"), allocator)
	if jx.is_array(jx.get(cropj, "cropRotations2")) {
		set(&env, "cropRotations2", jx.get(cropj, "cropRotations2"), allocator)
	}

	output := jx.get(simj, "output")
	set(&env, "events", jx.get(output, "events"), allocator)
	// NOTE(c++-quirk): the C++ tests `events` but assigns `events2`. Reproduced.
	if jx.is_array(jx.get(output, "events")) {
		set(&env, "events2", jx.get(output, "events2"), allocator)
	}

	// NOTE(deviation): the C++ nests this as outputs.output["obj-outputs?"],
	// while env_return_obj_outputs reads outputs["obj-outputs?"], so a
	// sim.json's "obj-outputs" never took effect there (C++ bug, to be fixed
	// on that side too). Flat here, where the reader - and Python's
	// zalfmas_common, which builds the same env - expect it.
	outputs := make(jx.Object, 0, allocator)
	set(
		&outputs,
		"obj-outputs?",
		jx.Value(jx.Boolean(jx.bool_value_of(jx.get(output, "obj-outputs")))),
		allocator,
	)
	// Not in the C++: forces build_output_table's lambdas ahead of the path
	// alias table, for A/B bisecting a moved CSV column
	// (plan-reflective-outputs.md §2.5).
	set(
		&outputs,
		"use-legacy-output-fns?",
		jx.Value(jx.Boolean(jx.bool_value_of(jx.get(output, "use-legacy-output-fns?")))),
		allocator,
	)
	set(&env, "outputs", jx.Value(outputs), allocator)

	set(&env, "pathToClimateCSV", jx.get(simj, "climate.csv"), allocator)

	csvos := make(jx.Object, 0, allocator)
	for _m in jx.object_items(jx.get(simj, "climate.csv-options")) {
		k, v := _m.key, _m.value
		jx.obj_set(&csvos, k, v, allocator)
	}
	set(
		&csvos,
		"latitude",
		jx.Value(jx.Float(jx.double_value_key_d(jx.get(sitej, "SiteParameters"), "Latitude", 0.0))),
		allocator,
	)
	set(&env, "csvViaHeaderOptions", jx.Value(csvos), allocator)

	// C++: env["climateData"] = printPossibleErrors(readClimateDataFromCSVFile[s]
	//        ViaHeaders(simj["climate.csv"], env["csvViaHeaderOptions"]));
	//
	// `CSVViaHeaderOptions(json11::Json)` is an implicit constructor in the C++
	// (climate-file-io.h) that just calls merge(); built explicitly here.
	csv_opts := clim.make_csv_via_header_options()
	_ = clim.csv_via_header_options_merge(&csv_opts, jx.Value(csvos), allocator)

	climate_csv := jx.get(simj, "climate.csv")
	if jx.is_string(climate_csv) && len(jx.string_value_of(climate_csv)) > 0 {
		path := jx.string_value_of(climate_csv)
		if !strings.contains(path, "capnp://") {
			eda := clim.read_climate_data_from_csv_file_via_headers(
				path,
				csv_opts,
				true,
				allocator,
			)
			da := tl.print_possible_errors_r(eda, true)
			set(&env, "climateData", clim.data_accessor_to_json(&da, allocator), allocator)
		}
	} else if jx.is_array(climate_csv) && len(jx.array_items(climate_csv)) > 0 {
		paths := make([dynamic]string, 0, len(jx.array_items(climate_csv)), allocator)
		for v in jx.array_items(climate_csv) {
			append(&paths, jx.string_value_of(v))
		}
		eda := clim.read_climate_data_from_csv_files_via_headers(paths[:], csv_opts, allocator)
		da := tl.print_possible_errors_r(eda, true)
		set(&env, "climateData", clim.data_accessor_to_json(&da, allocator), allocator)
	}

	return jx.Value(env)
}
