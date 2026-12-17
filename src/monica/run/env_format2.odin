// The env MONICA runs is a resolved format 2 document (format2.odin,
// docs/format2/README.md): env_merge reads it. Today's env - what
// create_env_json_from_json_objects makes and the zmq/capnp clients send
// ("type": "Env") - is converted to it first.
package run

import "core:log"
import "core:strings"
import mio "../io"
import p "../params"
import clim "../../support/climate"
import d "../../support/date"
import jx "../../support/jsonx"
import tl "../../support/tools"

// Today's env -> format 2, resolved: its parts as the sim.json, crop.json and
// site.json they came from, converted (old_to_format2) and resolved. The
// env's climate (climateData, climateCSV) stays as it is: climate.data,
// climate.text.
old_env_to_format2 :: proc(env: jx.Value, allocator := context.allocator) -> (doc: jx.Value, errs: tl.Errors) {
	a := allocator
	params := jx.get(env, "params")

	sim := make(jx.Object, 0, a)
	for m in jx.object_items(jx.get(params, "simulationParameters")) {
		jx.obj_put(&sim, m.key, m.value)
	}
	// the env's own (they win over what the sim.json had)
	if v := jx.get(env, "pathToClimateCSV"); !jx.is_null(v) {
		jx.obj_set(&sim, "climate.csv", v, a)
	}
	if v := jx.get(env, "csvViaHeaderOptions"); !jx.is_null(v) {
		jx.obj_set(&sim, "climate.csv-options", v, a)
	}
	if v := jx.get(env, "debugMode"); !jx.is_null(v) {
		jx.obj_set(&sim, "debug?", v, a)
	}
	{
		out := make(jx.Object, 0, a)
		for m in jx.object_items(jx.get(jx.Value(sim), "output")) {
			jx.obj_put(&out, m.key, m.value)
		}
		if v := jx.get(env, "events"); !jx.is_null(v) {
			jx.obj_set(&out, "events", v, a)
		}
		// the second crop's (intercropping)
		if v := jx.get(env, "events2"); !jx.is_null(v) {
			jx.obj_set(&out, "events2", v, a)
		}
		outputs := jx.get(env, "outputs")
		if v := jx.get(outputs, "obj-outputs?"); !jx.is_null(v) {
			jx.obj_set(&out, "obj-outputs", v, a)
		}
		jx.obj_set(&sim, "output", jx.Value(out), a)
	}

	crop := make(jx.Object, 0, a)
	put :: proc(o: ^jx.Object, key: string, v: jx.Value) {
		if !jx.is_null(v) {
			jx.obj_put(o, key, v)
		}
	}
	put(&crop, "CropParameters", jx.get(params, "userCropParameters"))
	put(&crop, "cropRotation", jx.get(env, "cropRotation"))
	put(&crop, "cropRotations", jx.get(env, "cropRotations"))
	put(&crop, "cropRotation2", jx.get(env, "cropRotation2"))
	put(&crop, "cropRotations2", jx.get(env, "cropRotations2"))

	site := make(jx.Object, 0, a)
	put(&site, "SiteParameters", jx.get(params, "siteParameters"))
	put(&site, "EnvironmentParameters", jx.get(params, "userEnvironmentParameters"))
	put(&site, "SoilMoistureParameters", jx.get(params, "userSoilMoistureParameters"))
	put(&site, "SoilTemperatureParameters", jx.get(params, "userSoilTemperatureParameters"))
	put(&site, "SoilTransportParameters", jx.get(params, "userSoilTransportParameters"))
	put(&site, "SoilOrganicParameters", jx.get(params, "userSoilOrganicParameters"))
	put(&site, "groundwaterInformation", jx.get(params, "groundwaterInformation"))

	f2, cerrs := old_to_format2(jx.Value(sim), jx.Value(crop), jx.Value(site), a)
	errs = tl.make_errors(a)
	// the converter's warnings are about keys MONICA doesn't read: not news
	append(&errs.errors, ..cerrs.errors[:])
	if tl.failure(errs) {
		return
	}
	d := f2.(jx.Object)
	climate := jx.get(jx.Value(d), "climate").(jx.Object)
	if v := jx.get(env, "climateData"); !jx.is_null(v) {
		jx.obj_put(&climate, "data", v)
	}
	if v := jx.get(env, "climateCSV"); jx.is_string(v) && jx.string_value_of(v) != "" {
		jx.obj_put(&climate, "text", v)
	}
	jx.obj_set(&d, "climate", jx.Value(climate), a)
	// the request's ids (servers), so a converted env is the same request
	if v := jx.get(env, "customId"); !jx.is_null(v) {
		jx.obj_set(&d, "custom_id", v, a)
	}
	if v := jx.get(env, "sharedId"); !jx.is_null(v) {
		jx.obj_set(&d, "shared_id", v, a)
	}

	r, rerrs := format2_resolve(jx.Value(d), "", a)
	append(&errs.errors, ..rerrs.errors[:])
	append(&errs.warnings, ..rerrs.warnings[:])
	return r, errs
}

// The env MONICA runs from a request: today's env (converted) or a format 2
// document (resolved; relative paths are relative to the current directory;
// `sets`: a server's parameter sets by hash).
env_document :: proc(
	j: jx.Value,
	allocator := context.allocator,
	sets: ^Request_Sets = nil,
) -> (
	doc: jx.Value,
	errs: tl.Errors,
) {
	if is_format2(j) {
		return format2_resolve(j, "", allocator, sets)
	}
	return old_env_to_format2(j, allocator)
}

// ---------------------------------------------------------------------------
// the servers' requests: format 2 natively, the old env converted

// What a server does with an old env ("type": "Env", not format 2) - the
// servers' --old-env option. Accept (default): converted, as before; Warn:
// converted, with a warning in the reply; Reject: an error in the reply.
// Lets a server phase the old env out without changing its clients.
Old_Env_Policy :: enum {
	Accept,
	Warn,
	Reject,
}

OLD_ENV_POLICY_NAMES := [Old_Env_Policy]string {
	.Accept = "accept",
	.Warn   = "warn",
	.Reject = "reject",
}

old_env_policy_from_string :: proc(s: string) -> (policy: Old_Env_Policy, ok: bool) {
	for name, p in OLD_ENV_POLICY_NAMES {
		if name == s {
			return p, true
		}
	}
	return .Accept, false
}

OLD_ENV_MESSAGE :: "the old env (\"type\": \"Env\") is deprecated on this server - send format 2 (\"format\": \"monica/2\"; `monica-run resolve converts FILE` an env)"

// Whether a server request is one MONICA runs: format 2 or the old env.
is_run_request :: proc(j: jx.Value) -> bool {
	return is_format2(j) || jx.string_value_of(jx.get(j, "type")) == "Env"
}

// The old env policy for a request: an error (Reject) or a warning (Warn) for
// an old env; nothing for format 2.
check_old_env :: proc(j: jx.Value, policy: Old_Env_Policy, allocator := context.allocator) -> (errs: tl.Errors) {
	errs = tl.make_errors(allocator)
	if is_format2(j) {
		return
	}
	switch policy {
	case .Accept:
	case .Warn:
		tl.append_warning(&errs, OLD_ENV_MESSAGE)
	case .Reject:
		tl.append_error(&errs, OLD_ENV_MESSAGE)
	}
	return
}

// A request's id the reply returns: format 2's "custom_id", the old env's "customId".
request_custom_id :: proc(j: jx.Value) -> jx.Value {
	return jx.get(j, is_format2(j) ? "custom_id" : "customId")
}

// A request's ZeroMQ routing id: format 2's "shared_id", the old env's "sharedId".
request_shared_id :: proc(j: jx.Value) -> string {
	return jx.string_value_of(jx.get(j, is_format2(j) ? "shared_id" : "sharedId"))
}

// C++: Errors monica::env_merge(Env*, Json) - for today's env or a format 2
// document (env_document); env.doc is the resolved document. `sets`: a
// server's parameter sets by hash (set_cache.odin).
env_merge :: proc(
	env: ^Env,
	j: jx.Value,
	path_to_soil_dir: string,
	allocator := context.allocator,
	sets: ^Request_Sets = nil,
) -> tl.Errors {
	doc, errs := env_document(j, allocator, sets)
	env.custom_id = request_custom_id(j)
	if tl.failure(errs) {
		return errs
	}
	tl.append_errors(&errs, env_merge_resolved(env, doc, path_to_soil_dir, allocator))
	return errs
}

// The env from a resolved format 2 document (format2_resolve).
env_merge_resolved :: proc(
	env: ^Env,
	doc: jx.Value,
	path_to_soil_dir: string,
	allocator := context.allocator,
) -> tl.Errors {
	res: tl.Errors
	a := allocator
	env.doc = doc

	// C++'s `Env env;` default-constructs CentralParameterProvider with its
	// in-class member defaults; a zero Odin one lacks those
	env.params = p.make_central_parameter_provider(a)
	cpp := &env.params
	params := jx.get(doc, "parameters")
	tl.append_errors(&res, p.crop_module_parameters_merge(&cpp.crop_params, jx.get(params, "crop_module")))
	tl.append_errors(&res, p.environment_parameters_merge(&cpp.env_params, jx.get(params, "environment"), a))
	tl.append_errors(&res, p.soil_moisture_module_parameters_merge(&cpp.soil_moisture_mod_params, jx.get(params, "soil_moisture")))
	tl.append_errors(&res, p.soil_temperature_module_parameters_merge(&cpp.soil_temperature_mod_params, jx.get(params, "soil_temperature")))
	tl.append_errors(&res, p.soil_transport_module_parameters_merge(&cpp.soil_transport_mod_params, jx.get(params, "soil_transport")))
	tl.append_errors(&res, p.soil_organic_module_parameters_merge(&cpp.soil_organic_mod_params, jx.get(params, "soil_organic")))
	tl.append_errors(&res, p.simulation_parameters_merge(&cpp.sim_params, jx.get(params, "simulation")))
	tl.append_errors(&res, p.modules_config_merge(&cpp.sim_params.modules, jx.get(doc, "modules")))

	// the simulation's layers: the site's (format 2 has them once)
	// the soil profile from a sturdy ref (sturdy_refs.odin)
	site := site_with_soil_from_sturdy_ref(jx.get(doc, "site"), &res, a)
	jx.set_double_value(&cpp.sim_params.layer_thickness, site, "layer_thickness")
	jx.set_int_value(&cpp.sim_params.number_of_layers, site, "number_of_layers")
	tl.append_errors(&res, p.site_parameters_merge(&cpp.site_params, site, path_to_soil_dir, a))
	if gwi := jx.get(site, "groundwater_information"); !jx.is_null(gwi) {
		tl.append_errors(&res, p.measured_groundwater_table_information_merge(&cpp.groundwater_information, gwi, a))
	}

	climate := jx.get(doc, "climate")
	env.climate_data = clim.make_data_accessor(a)
	tl.append_errors(&res, clim.data_accessor_merge(&env.climate_data, jx.get(climate, "data"), a))

	// the output: the events as the output code reads them (today's list
	// [event, columns, event, columns, ...])
	output := jx.get(doc, "output")
	env.events = output_events_as_list(output, a)
	// library.outputs: the run's own output names - for the SetValue
	// worksteps read below, and the run's columns (run_monica)
	definitions, monica3 := resolved_library_outputs(jx.get_path(doc, "library", "outputs"))
	mio.set_output_definitions(definitions, monica3)
	env.outputs = jx.Value(jx.obj(a,
		{"definitions", definitions},
		{"monica3-names?", jx.b(monica3)},
		{"obj-outputs?", jx.b(jx.bool_value_of(jx.get(output, "rows_as_objects")))},
	))

	rotations_merge(&res, doc, &env.crop_rotation, &env.crop_rotations, a)

	// the intercrops (run_monica_ic)
	clear(&env.intercrops)
	for icj in jx.array_items(jx.get(doc, "intercrops")) {
		ic: Intercrop
		rotations_merge(&res, icj, &ic.crop_rotation, &ic.crop_rotations, a)
		ic.events = output_events_as_list(jx.get(icj, "output"), a)
		append(&env.intercrops, ic)
	}

	return res
}

// The rotation(s) of a resolved document or intercrop
@(private = "file")
rotations_merge :: proc(
	res: ^tl.Errors,
	from: jx.Value,
	crop_rotation: ^[dynamic]Cultivation_Method,
	crop_rotations: ^[dynamic]Crop_Rotation,
	a := context.allocator,
) {
	tl.append_errors(res, extract_and_store(jx.get(from, "rotation"), crop_rotation, a))
	clear(crop_rotations)
	for r in jx.array_items(jx.get(from, "rotations")) {
		cr: Crop_Rotation
		jx.set_iso_date_value(&cr.start, r, "start")
		jx.set_iso_date_value(&cr.end, r, "end")
		tl.append_errors(res, extract_and_store(jx.get(r, "rotation"), &cr.crop_rotation, a))
		append(crop_rotations, cr)
	}
}

// An output's events as the output code reads them (today's list [event,
// columns, event, columns, ...])
@(private = "file")
output_events_as_list :: proc(output: jx.Value, a := context.allocator) -> jx.Value {
	events := make(jx.Array, 0, a)
	for e in jx.array_items(jx.get(output, "events")) {
		append(&events, jx.get(e, "event"))
		append(&events, jx.get(e, "columns"))
	}
	return jx.Value(events)
}

// The climate CSV reading options of a resolved document: climate.csv, its
// columns as the reader's header-to-acd-names, the run's time range, the
// site's latitude.
climate_csv_options :: proc(doc: jx.Value, allocator := context.allocator) -> clim.Csv_Via_Header_Options {
	a := allocator
	csv := jx.get_path(doc, "climate", "csv")
	o := make(jx.Object, 0, a)
	for m in jx.object_items(csv) {
		if m.key == "columns" {
			hn, nc := climate_columns_to_reader(m.value, a)
			jx.obj_put(&o, "header-to-acd-names", hn)
			if len(nc.(jx.Object)) > 0 {
				jx.obj_put(&o, "new_columns", nc)
			}
		} else {
			jx.obj_put(&o, m.key, m.value)
		}
	}
	run_s := jx.get(doc, "run")
	if v := jx.get(run_s, "start"); !jx.is_null(v) {
		jx.obj_put(&o, "start-date", v)
	}
	if v := jx.get(run_s, "end"); !jx.is_null(v) {
		jx.obj_put(&o, "end-date", v)
	}
	jx.obj_put(&o, "latitude", jx.f(jx.double_value_key_d(jx.get(doc, "site"), "latitude", 0.0)))
	// the climate's statistics (if not given: computed from the data)
	climate := jx.get(doc, "climate")
	if v := jx.get(climate, "annual_average_temperature"); !jx.is_null(v) {
		jx.obj_put(&o, "tav", v)
	}
	if v := jx.get(climate, "annual_temperature_amplitude"); !jx.is_null(v) {
		jx.obj_put(&o, "tamp", v)
	}
	opts := clim.make_csv_via_header_options()
	_ = clim.csv_via_header_options_merge(&opts, jx.Value(o), a)
	return opts
}

// The climate of an env without it (climate.data): from climate.text (the
// CSV's text) or climate.files. Nothing to read (the env has its climate, or
// names none): success with an empty result. On success the read climate is
// env.climate_data.
read_env_climate :: proc(env: ^Env, allocator := context.allocator) -> tl.EResult(clim.Data_Accessor) {
	// C++: EResult<DataAccessor> eda; - success() unless a read fails
	eda: tl.EResult(clim.Data_Accessor)
	eda.allocator = allocator
	if clim.data_accessor_is_valid(&env.climate_data) {
		return eda
	}
	climate := jx.get(env.doc, "climate")
	text := jx.string_value_of(jx.get(climate, "text"))
	paths := make([dynamic]string, 0, allocator)
	for v in jx.array_items(jx.get(climate, "files")) {
		if s := jx.string_value_of(v); s != "" && !is_sturdy_ref(s) {
			append(&paths, s)
		}
	}
	srs := climate_sturdy_refs(climate, allocator)
	if text == "" && len(paths) == 0 && len(srs) == 0 {
		return eda
	}
	opts := climate_csv_options(env.doc, allocator)
	switch {
	case text != "":
		eda = clim.read_climate_data_from_csv_string_via_headers(text, opts, allocator)
	case len(paths) == 1:
		// one file: with strict date checking (as the C++ reads sim.json's
		// "climate.csv" when it's a string)
		eda = clim.read_climate_data_from_csv_file_via_headers(paths[0], opts, true, allocator)
	case len(paths) > 1:
		eda = clim.read_climate_data_from_csv_files_via_headers(paths[:], opts, allocator)
	}
	// the sturdy refs' data (sturdy_refs.odin), merged in
	read_climate_sturdy_refs(&eda.result, srs, &eda.errs, allocator)
	if tl.success(eda.errs) && clim.data_accessor_is_valid(&eda.result) {
		env.climate_data = eda.result
		log.debugf(
			"climate %s: %s to %s",
			text != "" ? "from the document" : len(paths) > 0 ? strings.join(paths[:], ", ", context.temp_allocator) : "from sturdy refs",
			d.to_iso_date_string(clim.data_accessor_start_date(&env.climate_data), "", context.temp_allocator),
			d.to_iso_date_string(clim.data_accessor_end_date(&env.climate_data), "", context.temp_allocator),
		)
	}
	return eda
}
