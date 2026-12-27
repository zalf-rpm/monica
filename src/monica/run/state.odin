// The model's state as JSON (docs/how-to-use.md, "Saving and loading the model state"): MONICA 3's
// serializeMonicaStateAtEnd / loadSerializedMonicaStateAtStart
// (run-monica.cpp), in a format of MONICA 4's own: the Odin fields with their
// names (support/serde), not the C++'s Cap'n Proto schema.
//
//   {"format": "monica-state/1", "monica": "4.0.0", "date": "1993-12-31",
//    "model": {...the Monica_Model...}, "run": {...}}
//
// What is saved: everything in the model - the parameters, the soil, the
// crop, the modules' state, the climate of the last days - except the links
// that are not state (serde:"-": intercropping), procedures and allocators.
// And the run around the model ("run", Run_Position; not in the C++): the
// crop rotation's position, what the worksteps have recorded (an automatic
// sowing's window and soil temperatures, an automatic irrigation's "done",
// the dates a reinit has set) and the outputs in progress (a yearly or crop
// row not finished yet). So a state can be saved on any day: a run that
// loads it continues the day after the saved one exactly as the run straight
// through would (tests/check_state.py) - its env must be the saved run's
// (the same crop rotation and worksteps; an error otherwise), its climate
// may start earlier (skipped to the day after) and end anywhere.
// Saved at the run's end (save.at_end), at the end of the days save.at names
// (dates, patterns, events; "{date}" in the path) and of the days a SaveState
// workstep (MONICA 3's SaveMonicaState) is applied on: save_states_of_the_day.
// A path ending in ".gz" is written as gzip (support/deflate); a gzip file is
// recognised on loading by its first bytes.
// load.model_only takes only the model, as the C++: the run starts at its
// env's first climate day and its crop rotation anew (a spin-up for other
// scenarios).
//
// Loading writes the state into a model the run has just made from its own
// env (make_monica_model): what the state doesn't hold (the module
// procedures, the allocators) is that model's, and the pointers between the
// model's parts are set by the file's references (serde's "$ref"). The
// env's own end date and state settings (load/save, paths, the number of
// climate days) stay the run's, as in the C++. The run's state is written
// into the env's crop rotations the same way: only what a run changes, the
// rest is the env's.
package run

import "base:runtime"
import clim "../../support/climate"
import d "../../support/date"
import jx "../../support/jsonx"
import "../../support/deflate"
import "../../support/serde"
import etm "../modules/evapotranspiration"
import pl "../modules/plugin"
import stm "../modules/soil_temperature"
import tl "../../support/tools"
import core "../core"
import mio "../io"
import p "../params"
import version "../version"
import cdeflate "core:compress/deflate"
import "core:fmt"
import vmem "core:mem/virtual"
import "core:os"
import "core:reflect"
import "core:slice"
import "core:strings"

STATE_FORMAT :: "monica-state/1"

// in a state's path: replaced by the saved day
STATE_PATH_DATE :: "{date}"

// the climate days a state keeps at least: the worksteps look 3 days back
// (is_precipitation_ok)
STATE_MIN_CLIMATE_DAYS :: 3

// The model's state as a JSON text. `climate_days`: the number of the last
// climate days to keep (at least STATE_MIN_CLIMATE_DAYS).
state_to_json :: proc(
	model: ^core.Monica_Model,
	climate_days: int,
	run: jx.Value = nil,
	allocator := context.allocator,
) -> (
	text: string,
	err: Maybe(string),
) {
	// only the last days of the climate: a view on them while encoding
	saved := model.climate_data
	defer model.climate_data = saved
	keep := max(STATE_MIN_CLIMATE_DAYS, climate_days)
	if len(saved) > keep {
		raw := transmute(runtime.Raw_Dynamic_Array)saved
		raw.data = &saved[len(saved) - keep]
		raw.len = keep
		raw.cap = keep
		model.climate_data = transmute([dynamic][clim.ACD]f64)raw
	}

	v, e := serde.encode(model, core.Monica_Model, context.temp_allocator, STATE_HOOKS[:])
	if e, failed := e.?; failed {
		return "", serde.error_string(e, allocator)
	}
	doc := jx.obj(
		context.temp_allocator,
		{"format", jx.sl(STATE_FORMAT)},
		{"monica", jx.sl(version.VERSION)},
		{"date", jx.s(d.to_iso_date_string(model.current_step_date, "", context.temp_allocator), context.temp_allocator)},
		{"model", v},
	)
	if run != nil {
		o := doc.(jx.Object)
		jx.obj_put(&o, "run", run)
		doc = jx.Value(o)
	}
	return jx.dump_pretty(doc, allocator), nil
}

// Fills `model` (made from the run's env) with the state in `text`.
state_from_json :: proc(
	model: ^core.Monica_Model,
	text: string,
	allocator := context.allocator,
	run: ^jx.Value = nil,
) -> Maybe(string) {
	parsed := jx.parse_json_string(text, context.temp_allocator)
	if len(parsed.errors) > 0 {
		return strings.join(parsed.errors[:], "; ", allocator)
	}
	doc := parsed.result
	if f := jx.string_value_of(jx.get(doc, "format")); f != STATE_FORMAT {
		return fmt.aprintf("not a MONICA 4 state (\"format\": %q, not %q)", f, STATE_FORMAT, allocator = allocator)
	}
	m := jx.get(doc, "model")
	if !jx.is_object(m) {
		return strings.clone("no \"model\" in the state", allocator)
	}
	if e, failed := serde.decode(m, model, core.Monica_Model, allocator, STATE_HOOKS[:]).?; failed {
		return serde.error_string(e, allocator)
	}
	if run != nil {
		run^ = jx.clone(jx.get(doc, "run"), allocator)
	}
	return nil
}

// Writes the model's state to `path`; the errors to `errors`.
state_save :: proc(
	model: ^core.Monica_Model,
	path: string,
	climate_days: int,
	errors: ^[dynamic]string,
	allocator := context.allocator,
	run: jx.Value = nil,
) {
	text, err := state_to_json(model, climate_days, run, context.temp_allocator)
	if e, failed := err.?; failed {
		append(errors, fmt.aprintf("Error: saving the state: %s", e, allocator = allocator))
		return
	}
	// "{date}": the saved day (several saves in a run)
	day := d.to_iso_date_string(model.current_step_date, "", context.temp_allocator)
	path, _ := strings.replace_all(path, STATE_PATH_DATE, day, context.temp_allocator)
	file := tl.fix_system_separator(tl.replace_env_vars(path, context.temp_allocator), context.temp_allocator)
	if dir, _ := tl.split_path_to_file(file, context.temp_allocator); dir != "" {
		tl.ensure_dir_exists(dir, context.temp_allocator)
	}
	// a path ending in ".gz": gzip (support/deflate)
	content := transmute([]byte)text
	if strings.has_suffix(file, ".gz") {
		content = deflate.gzip_compress(content, context.temp_allocator)
	}
	if werr := os.write_entire_file(file, content); werr != nil {
		append(errors, fmt.aprintf("Error: couldn't write the state to %q: %v", file, werr, allocator = allocator))
	}
}

// Loads the state at `path` into `model`; the errors to `errors`.
state_load :: proc(
	model: ^core.Monica_Model,
	path: string,
	errors: ^[dynamic]string,
	allocator := context.allocator,
	run: ^jx.Value = nil,
) -> bool {
	file := tl.fix_system_separator(tl.replace_env_vars(path, context.temp_allocator), context.temp_allocator)
	data, rerr := os.read_entire_file(file, context.temp_allocator)
	if rerr != nil {
		append(errors, fmt.aprintf("Error: couldn't read the state %q: %v", file, rerr, allocator = allocator))
		return false
	}
	// gzip, whatever the name (its first two bytes)
	if len(data) >= 2 && data[0] == 0x1f && data[1] == 0x8b {
		buf := make([dynamic]u8, context.temp_allocator)
		if gerr := cdeflate.decompress_gzip_from_bytes(&buf, data, allocator = context.temp_allocator); gerr != nil {
			append(errors, fmt.aprintf("Error: couldn't unpack the state %q (gzip): %v", file, gerr, allocator = allocator))
			return false
		}
		data = buf[:]
	}
	if e, failed := state_from_json(model, string(data), allocator, run).?; failed {
		append(errors, fmt.aprintf("Error: loading the state %q: %s", file, e, allocator = allocator))
		return false
	}
	return true
}

// After a load: the run's own state settings, not the saved run's (C++
// runMonicaIC sets noOfPreviousDaysSerializedClimateData from the env too).
state_settings_from :: proc(model_sp, env_sp: ^p.Simulation_Parameters) {
	model_sp.serialize_monica_state_at_end = env_sp.serialize_monica_state_at_end
	model_sp.serialize_monica_state_at_end_to_json = env_sp.serialize_monica_state_at_end_to_json
	model_sp.path_to_serialization_at_end_file = env_sp.path_to_serialization_at_end_file
	model_sp.serialize_monica_state_at = env_sp.serialize_monica_state_at
	model_sp.load_serialized_monica_state_at_start = env_sp.load_serialized_monica_state_at_start
	model_sp.deserialized_monica_state_from_json = env_sp.deserialized_monica_state_from_json
	model_sp.path_to_load_serialization_file = env_sp.path_to_load_serialization_file
	model_sp.load_serialized_model_only = env_sp.load_serialized_model_only
	model_sp.no_of_previous_days_serialized_climate_data = env_sp.no_of_previous_days_serialized_climate_data
}

// A module (stm.Module, etm.Module: the same layout) is a pointer and its
// type: written as {"Type": its state}, a plugin's as {"plugin": what the
// plugin's state_save gives}. Loaded into the module the run has made, which
// must be of the same type.
@(private = "file")
STATE_HOOKS := [?]serde.Hook {
	{stm.Module, module_state_encode, module_state_decode},
	{etm.Module, module_state_encode, module_state_decode},
}

@(private = "file")
Any_Module :: struct {
	data: rawptr,
	type: typeid,
}

@(private = "file")
module_state_encode :: proc(data: rawptr, a: runtime.Allocator) -> (jx.Value, Maybe(string)) {
	m := (^Any_Module)(data)
	if m.data == nil {
		return jx.Value(jx.Null(nil)), nil
	}
	if m.type == pl.Instance {
		inst := (^pl.Instance)(m.data)
		text, ok := pl.instance_state_save(inst)
		if !ok {
			return nil, fmt.aprintf("the plugin module %s can't save its state", inst.info.name, allocator = a)
		}
		parsed := jx.parse_json_string(text, a)
		if len(parsed.errors) > 0 {
			return nil, fmt.aprintf("the plugin module %s: %s", inst.info.name, parsed.errors[0], allocator = a)
		}
		return jx.obj(a, {"plugin", parsed.result}), nil
	}
	v, err := serde.encode(m.data, m.type, a)
	if e, failed := err.?; failed {
		return nil, serde.error_string(e, a)
	}
	return jx.obj(a, {fmt.aprintf("%v", m.type, allocator = a), v}), nil
}

@(private = "file")
module_state_decode :: proc(v: jx.Value, data: rawptr, a: runtime.Allocator) -> Maybe(string) {
	m := (^Any_Module)(data)
	o, ok := v.(jx.Object)
	if !ok || len(o) != 1 || m.data == nil {
		if jx.is_null(v) && m.data == nil {
			return nil
		}
		return strings.clone("the module in the state is not the one this run has made (sim.json's Modules)", a)
	}
	if m.type == pl.Instance {
		if o[0].key != "plugin" {
			return fmt.aprintf("the state has the built-in module %s, this run a plugin's", o[0].key, allocator = a)
		}
		inst := (^pl.Instance)(m.data)
		if err := pl.instance_state_load(inst, jx.dump(o[0].value, context.temp_allocator)); err != "" {
			return fmt.aprintf("the plugin module %s: %s", inst.info.name, err, allocator = a)
		}
		return nil
	}
	if name := fmt.tprintf("%v", m.type); o[0].key != name {
		return fmt.aprintf("the state has the module %s, this run %s", o[0].key, name, allocator = a)
	}
	if e, failed := serde.decode(o[0].value, m.data, m.type, a).?; failed {
		return serde.error_string(e, a)
	}
	return nil
}

// ---------------------------------------------------------------------------
// The run around the model
// ---------------------------------------------------------------------------

// run_monica's state besides the model: where the crop rotation is, what the
// worksteps have recorded, the outputs in progress. Saved as the state's
// "run" and restored into a run made from the same env (its crop rotations,
// cultivation methods and worksteps the same), so that the run continues as
// if it hadn't stopped.
Run_Position :: struct {
	crop_rotations: []Crop_Rotation,
	crit:           ^int,
	cmit:           ^int,
	shadow:         ^[dynamic]^Cultivation_Method, // run_monica's crop_rotation
	current_cm:     ^^Cultivation_Method,
	next_abs_date:  ^d.Date, // next_absolute_cm_application_date
	store:          []Store_Data,
}

// The run's state as JSON (into the state's "run").
run_state_encode :: proc(r: Run_Position, a: runtime.Allocator) -> (jx.Value, Maybe(string)) {
	crs := make(jx.Array, 0, len(r.crop_rotations), a)
	for &cr in r.crop_rotations {
		cms := make(jx.Array, 0, len(cr.crop_rotation), a)
		for &cm in cr.crop_rotation {
			wss := make(jx.Array, 0, len(cm.all_worksteps), a)
			for ws in cm.all_worksteps {
				append(&wss, workstep_state_encode(ws, a))
			}
			append(
				&cms,
				jx.obj(
					a,
					{"worksteps", jx.Value(wss)},
					{"absolute", workstep_indices(cm.all_worksteps[:], cm.all_abs_worksteps[:], a)},
					{"unfinished_dynamic", workstep_indices(cm.all_worksteps[:], cm.unfinished_dynamic_worksteps[:], a)},
				),
			)
		}
		append(&crs, jx.Value(cms))
	}
	shadow := make(jx.Array, 0, len(r.shadow), a)
	for cm in r.shadow {
		append(&shadow, cm_position(r.crop_rotations, cm, a))
	}
	outputs := make(jx.Array, 0, len(r.store), a)
	for &sd in r.store {
		cols, err := serde.encode(&sd.intermediate_results, type_of(sd.intermediate_results), a, JSON_VALUE_HOOKS[:])
		if e, failed := err.?; failed {
			return nil, serde.error_string(e, a)
		}
		append(
			&outputs,
			jx.obj(
				a,
				{"event", jx.clone(sd.spec.orig_spec, a)},
				{"columns", jx.clone(sd.orig_columns, a)},
				{"within_start_end", maybe_bool_json(sd.within_event_start_end_range)},
				{"within_from_to", maybe_bool_json(sd.within_event_from_to_range)},
				{"intermediate_results", cols},
			),
		)
	}
	return jx.obj(
			a,
			{"crop_rotation_index", jx.i(r.crit^)},
			{"cultivation_method_index", jx.i(r.cmit^)},
			{"rotation", jx.Value(shadow)},
			{"current_cultivation_method", cm_position(r.crop_rotations, r.current_cm^, a)},
			{"next_absolute_date", date_json(r.next_abs_date^, a)},
			{"crop_rotations", jx.Value(crs)},
			{"outputs", jx.Value(outputs)},
		),
		nil
}

// Restores the run's state `v` (the state's "run") into the run `r`, made from
// the same env. The outputs are matched by their event and columns: one the
// state doesn't have starts anew.
run_state_decode :: proc(v: jx.Value, r: Run_Position, a: runtime.Allocator) -> Maybe(string) {
	NOT_THIS :: "the state's crop rotation is not this run's (a state continues the run it was saved from; serialized_state.load.model_only: only the model)"
	crs := jx.array_items(jx.get(v, "crop_rotations"))
	if len(crs) != len(r.crop_rotations) {
		return fmt.aprintf("%s: %d crop rotations, this run %d", NOT_THIS, len(crs), len(r.crop_rotations), allocator = a)
	}
	for &cr, i in r.crop_rotations {
		cms := jx.array_items(crs[i])
		if len(cms) != len(cr.crop_rotation) {
			return fmt.aprintf("%s: %d cultivation methods, this run %d", NOT_THIS, len(cms), len(cr.crop_rotation), allocator = a)
		}
		for &cm, j in cr.crop_rotation {
			wss := jx.array_items(jx.get(cms[j], "worksteps"))
			if len(wss) != len(cm.all_worksteps) {
				return fmt.aprintf(
					"%s: %d worksteps in cultivation method %d, this run %d",
					NOT_THIS,
					len(wss),
					j + 1,
					len(cm.all_worksteps),
					allocator = a,
				)
			}
			for ws, k in cm.all_worksteps {
				if e, failed := workstep_state_decode(wss[k], ws, a).?; failed {
					return fmt.aprintf("%s: workstep %d of cultivation method %d: %s", NOT_THIS, k + 1, j + 1, e, allocator = a)
				}
			}
			workstep_list_decode(jx.get(cms[j], "absolute"), cm.all_worksteps[:], &cm.all_abs_worksteps) or_return
			workstep_list_decode(jx.get(cms[j], "unfinished_dynamic"), cm.all_worksteps[:], &cm.unfinished_dynamic_worksteps) or_return
		}
	}
	r.crit^ = jx.int_value_of(jx.get(v, "crop_rotation_index"))
	r.cmit^ = jx.int_value_of(jx.get(v, "cultivation_method_index"))
	clear(r.shadow)
	for pos in jx.array_items(jx.get(v, "rotation")) {
		cm := cm_at(r.crop_rotations, pos)
		if cm == nil {
			return strings.clone("the state's crop rotation refers to a cultivation method this run hasn't", a)
		}
		append(r.shadow, cm)
	}
	cur := jx.get(v, "current_cultivation_method")
	r.current_cm^ = cm_at(r.crop_rotations, cur)
	if r.current_cm^ == nil && !jx.is_null(cur) {
		return strings.clone("the state's current cultivation method is not one of this run's", a)
	}
	date_from_json(jx.get(v, "next_absolute_date"), r.next_abs_date, a) or_return

	saved := jx.array_items(jx.get(v, "outputs"))
	used := make([]bool, len(saved), context.temp_allocator)
	for &sd in r.store {
		event := jx.dump(sd.spec.orig_spec, context.temp_allocator)
		columns := jx.dump(sd.orig_columns, context.temp_allocator)
		for o, i in saved {
			if used[i] ||
			   jx.dump(jx.get(o, "event"), context.temp_allocator) != event ||
			   jx.dump(jx.get(o, "columns"), context.temp_allocator) != columns {
				continue
			}
			used[i] = true
			sd.within_event_start_end_range = maybe_bool_from_json(jx.get(o, "within_start_end"))
			sd.within_event_from_to_range = maybe_bool_from_json(jx.get(o, "within_from_to"))
			clear(&sd.intermediate_results)
			ir := jx.get(o, "intermediate_results")
			if e, failed := serde.decode(ir, &sd.intermediate_results, type_of(sd.intermediate_results), store_data_allocator(&sd), JSON_VALUE_HOOKS[:]).?; failed {
				return serde.error_string(e, a)
			}
			break
		}
	}
	return nil
}

// A workstep's records: what its application and reinit change (the rest is
// the env's).
@(private = "file")
workstep_state_encode :: proc(ws: ^Workstep, a: runtime.Allocator) -> jx.Value {
	o := make(jx.Object, 0, 12, a)
	jx.obj_put(&o, "type", jx.s(workstep_type_name(ws), a))
	jx.obj_put(&o, "date", date_json(ws.date, a))
	jx.obj_put(&o, "abs_date", date_json(ws.abs_date, a))
	jx.obj_put(&o, "days_after_event_count", jx.i(ws.days_after_event_count))
	jx.obj_put(&o, "days_after_event_count_activated", jx.b(ws.days_after_event_count_activated))
	jx.obj_put(&o, "is_active", jx.b(ws.is_active))
	#partial switch &w in ws.data {
	case Automatic_Sowing_Data:
		jx.obj_put(&o, "sowing_date", date_json(w.sowing_date, a))
		jx.obj_put(&o, "abs_earliest_date", date_json(w.abs_earliest_date, a))
		jx.obj_put(&o, "abs_latest_date", date_json(w.abs_latest_date, a))
		temps := make(jx.Array, 0, len(w.avg_soil_temps), a)
		for t in w.avg_soil_temps {
			append(&temps, jx.f(t))
		}
		jx.obj_put(&o, "avg_soil_temps", jx.Value(temps))
		jx.obj_put(&o, "in_sowing_range", jx.b(w.in_sowing_range))
		jx.obj_put(&o, "crop_seeded", jx.b(w.crop_seeded))
	case Automatic_Harvest_Data:
		jx.obj_put(&o, "abs_latest_date", date_json(w.abs_latest_date, a))
		jx.obj_put(&o, "crop_harvested", jx.b(w.crop_harvested))
	case N_Demand_Fertilization_Data:
		jx.obj_put(&o, "applied_fertilizer", jx.b(w.applied_fertilizer))
	case Automatic_Irrigation_Data:
		jx.obj_put(&o, "abs_start_date", date_json(w.abs_start_date, a))
		jx.obj_put(&o, "abs_end_date", date_json(w.abs_end_date, a))
		jx.obj_put(&o, "done", jx.b(w.done))
		jx.obj_put(&o, "crop_planted", jx.b(w.crop_planted))
	}
	return jx.Value(o)
}

@(private = "file")
workstep_state_decode :: proc(v: jx.Value, ws: ^Workstep, a: runtime.Allocator) -> Maybe(string) {
	if t, name := jx.string_value_of(jx.get(v, "type")), workstep_type_name(ws); t != name {
		return fmt.aprintf("a %s in the state, a %s in this run", t, name, allocator = a)
	}
	date_from_json(jx.get(v, "date"), &ws.date, a) or_return
	date_from_json(jx.get(v, "abs_date"), &ws.abs_date, a) or_return
	ws.days_after_event_count = jx.int_value_of(jx.get(v, "days_after_event_count"))
	ws.days_after_event_count_activated = jx.bool_value_of(jx.get(v, "days_after_event_count_activated"))
	ws.is_active = jx.bool_value_of(jx.get(v, "is_active"))
	#partial switch &w in ws.data {
	case Automatic_Sowing_Data:
		date_from_json(jx.get(v, "sowing_date"), &w.sowing_date, a) or_return
		date_from_json(jx.get(v, "abs_earliest_date"), &w.abs_earliest_date, a) or_return
		date_from_json(jx.get(v, "abs_latest_date"), &w.abs_latest_date, a) or_return
		clear(&w.avg_soil_temps)
		temps := jx.array_items(jx.get(v, "avg_soil_temps"))
		if len(temps) > 0 && w.avg_soil_temps == nil {
			w.avg_soil_temps = make([dynamic]f64, 0, max(64, len(temps)), a)
		}
		for t in temps {
			append(&w.avg_soil_temps, jx.number_value(t))
		}
		w.in_sowing_range = jx.bool_value_of(jx.get(v, "in_sowing_range"))
		w.crop_seeded = jx.bool_value_of(jx.get(v, "crop_seeded"))
	case Automatic_Harvest_Data:
		date_from_json(jx.get(v, "abs_latest_date"), &w.abs_latest_date, a) or_return
		w.crop_harvested = jx.bool_value_of(jx.get(v, "crop_harvested"))
	case N_Demand_Fertilization_Data:
		w.applied_fertilizer = jx.bool_value_of(jx.get(v, "applied_fertilizer"))
	case Automatic_Irrigation_Data:
		date_from_json(jx.get(v, "abs_start_date"), &w.abs_start_date, a) or_return
		date_from_json(jx.get(v, "abs_end_date"), &w.abs_end_date, a) or_return
		w.done = jx.bool_value_of(jx.get(v, "done"))
		w.crop_planted = jx.bool_value_of(jx.get(v, "crop_planted"))
	}
	return nil
}

@(private = "file")
workstep_type_name :: proc(ws: ^Workstep) -> string {
	return fmt.tprintf("%v", reflect.union_variant_typeid(ws.data))
}

// the positions of `sub`'s worksteps in `all`
@(private = "file")
workstep_indices :: proc(all, sub: []^Workstep, a: runtime.Allocator) -> jx.Value {
	is := make(jx.Array, 0, len(sub), a)
	for ws in sub {
		i, _ := slice.linear_search(all, ws)
		append(&is, jx.i(i))
	}
	return jx.Value(is)
}

@(private = "file")
workstep_list_decode :: proc(v: jx.Value, all: []^Workstep, list: ^[dynamic]^Workstep) -> Maybe(string) {
	clear(list)
	for i in jx.array_items(v) {
		k := jx.int_value_of(i)
		if k < 0 || k >= len(all) {
			return "the state's workstep lists don't fit this run's worksteps"
		}
		append(list, all[k])
	}
	return nil
}

// a cultivation method as [crop rotation, cultivation method] (null: none)
@(private = "file")
cm_position :: proc(crs: []Crop_Rotation, cm: ^Cultivation_Method, a: runtime.Allocator) -> jx.Value {
	for &cr, i in crs {
		for &c, j in cr.crop_rotation {
			if &c == cm {
				return jx.arr(a, jx.i(i), jx.i(j))
			}
		}
	}
	return jx.Value(jx.Null(nil))
}

@(private = "file")
cm_at :: proc(crs: []Crop_Rotation, v: jx.Value) -> ^Cultivation_Method {
	p := jx.array_items(v)
	if len(p) != 2 {
		return nil
	}
	i, j := jx.int_value_of(p[0]), jx.int_value_of(p[1])
	if i < 0 || i >= len(crs) || j < 0 || j >= len(crs[i].crop_rotation) {
		return nil
	}
	return &crs[i].crop_rotation[j]
}

@(private = "file")
date_json :: proc(date: d.Date, a: runtime.Allocator) -> jx.Value {
	date := date
	v, _ := serde.encode(&date, d.Date, a)
	return v
}

@(private = "file")
date_from_json :: proc(v: jx.Value, date: ^d.Date, a: runtime.Allocator) -> Maybe(string) {
	date^ = {}
	if e, failed := serde.decode(v, date, d.Date, a).?; failed {
		return serde.error_string(e, a)
	}
	return nil
}

@(private = "file")
maybe_bool_json :: proc(m: Maybe(bool)) -> jx.Value {
	if b, ok := m.?; ok {
		return jx.b(b)
	}
	return jx.Value(jx.Null(nil))
}

@(private = "file")
maybe_bool_from_json :: proc(v: jx.Value) -> Maybe(bool) {
	if jx.is_bool(v) {
		return jx.bool_value_of(v)
	}
	return nil
}

// The outputs' values (jx.Value) as themselves, not as serde's unions.
@(private = "file")
JSON_VALUE_HOOKS := [?]serde.Hook{{jx.Value, json_value_encode, json_value_decode}}

@(private = "file")
json_value_encode :: proc(data: rawptr, a: runtime.Allocator) -> (jx.Value, Maybe(string)) {
	return jx.clone((^jx.Value)(data)^, a), nil
}

@(private = "file")
json_value_decode :: proc(v: jx.Value, data: rawptr, a: runtime.Allocator) -> Maybe(string) {
	(^jx.Value)(data)^ = jx.clone(v, a)
	return nil
}

// ---------------------------------------------------------------------------
// Saving during a run
// ---------------------------------------------------------------------------

// save.at (serialize_monica_state_at) as the days' expressions: dates,
// patterns ("xxxx-12-31") and events ("Harvest"), as an output event's "at".
// An error (a text) when several states would go to one file: the path needs
// "{date}" then.
state_save_days :: proc(
	sp: ^p.Simulation_Parameters,
	days: ^[dynamic]Spec_Expr,
	allocator := context.allocator,
) -> string {
	for s in sp.serialize_monica_state_at {
		e := spec_create_expression_func(jx.sl(s))
		if e.kind == .NONE {
			return fmt.aprintf("serialized_state.save.at: %q is no day (a date, a pattern as \"xxxx-12-31\", an event)", s, allocator = allocator)
		}
		append(days, e)
	}
	if len(days) == 0 {
		return ""
	}
	path := sp.path_to_serialization_at_end_file
	if path == "" {
		return strings.clone("serialized_state.save.at: no \"path\" to save the states to", allocator)
	}
	one_day := len(days) == 1 && days[0].kind == .DATE && days[0].year != nil && days[0].month != nil && days[0].day != nil
	if !strings.contains(path, STATE_PATH_DATE) && (!one_day || sp.serialize_monica_state_at_end) {
		return fmt.aprintf(
			"serialized_state.save.at: several states would overwrite each other in %q - put %s into the path (replaced by the day)",
			path,
			STATE_PATH_DATE,
			allocator = allocator,
		)
	}
	return ""
}

// The saves at the end of a day (run_monica): the simulation's (save.at, or
// at_end after the last day) and those of the SaveState worksteps applied
// that day - all with the same run state, the day complete.
save_states_of_the_day :: proc(
	model: ^core.Monica_Model,
	r: Run_Position,
	simulation_save: bool,
	ws_saves: []Save_State_Data,
	out: ^mio.Output,
	allocator := context.allocator,
) {
	// the encoding's own memory, freed after the saves (in the day loop the temp
	// allocator is the day's arena, whose alignment the maps can't have)
	scratch: vmem.Arena
	if aerr := vmem.arena_init_growing(&scratch); aerr != nil {
		append(&out.errors, fmt.aprintf("Error: saving the state: no memory (%v)", aerr, allocator = allocator))
		return
	}
	defer vmem.arena_destroy(&scratch)
	context.temp_allocator = vmem.arena_allocator(&scratch)

	run, err := run_state_encode(r, context.temp_allocator)
	if e, failed := err.?; failed {
		append(&out.errors, fmt.aprintf("Error: saving the state: %s", e, allocator = allocator))
		return
	}
	sp := &model.sim_params
	days := int(sp.no_of_previous_days_serialized_climate_data)
	if simulation_save {
		state_save(model, sp.path_to_serialization_at_end_file, days, &out.errors, allocator, run)
	}
	for s in ws_saves {
		state_save(model, s.path, s.climate_days > -1 ? s.climate_days : days, &out.errors, allocator, run)
	}
}
