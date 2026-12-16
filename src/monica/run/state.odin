// The model's state as JSON (docs/plan-serde.md): MONICA 3's
// serializeMonicaStateAtEnd / loadSerializedMonicaStateAtStart
// (run-monica.cpp), in a format of MONICA 4's own: the Odin fields with their
// names (support/serde), not the C++'s Cap'n Proto schema.
//
//   {"format": "monica-state/1", "monica": "4.0.0", "date": "1993-12-31",
//    "model": {...the Monica_Model...}}
//
// What is saved: everything in the model - the parameters, the soil, the
// crop, the modules' state, the climate of the last days - except the links
// that are not state (serde:"-": intercropping), procedures and allocators.
// What isn't: the run around the model (the crop rotation's position, the
// worksteps' records, the outputs), as in the C++. A run that loads a state
// starts at its env's first climate day with the loaded model, so its env
// should start the day after the saved one and grow on with the crop rotation
// from there.
//
// Loading writes the state into a model the run has just made from its own
// env (make_monica_model): what the state doesn't hold (the module
// procedures, the allocators) is that model's, and the pointers between the
// model's parts are set by the file's references (serde's "$ref"). The
// env's own end date and state settings (load/save, paths, the number of
// climate days) stay the run's, as in the C++.
package run

import "base:runtime"
import clim "../../support/climate"
import d "../../support/date"
import jx "../../support/jsonx"
import "../../support/serde"
import etm "../modules/evapotranspiration"
import pl "../modules/plugin"
import stm "../modules/soil_temperature"
import tl "../../support/tools"
import core "../core"
import p "../params"
import version "../version"
import "core:fmt"
import "core:os"
import "core:strings"

STATE_FORMAT :: "monica-state/1"

// the climate days a state keeps at least: the worksteps look 3 days back
// (is_precipitation_ok)
STATE_MIN_CLIMATE_DAYS :: 3

// The model's state as a JSON text. `climate_days`: the number of the last
// climate days to keep (at least STATE_MIN_CLIMATE_DAYS).
state_to_json :: proc(
	model: ^core.Monica_Model,
	climate_days: int,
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
	return jx.dump_pretty(doc, allocator), nil
}

// Fills `model` (made from the run's env) with the state in `text`.
state_from_json :: proc(model: ^core.Monica_Model, text: string, allocator := context.allocator) -> Maybe(string) {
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
	return nil
}

// Writes the model's state to `path`; the errors to `errors`.
state_save :: proc(model: ^core.Monica_Model, path: string, climate_days: int, errors: ^[dynamic]string, allocator := context.allocator) {
	text, err := state_to_json(model, climate_days, context.temp_allocator)
	if e, failed := err.?; failed {
		append(errors, fmt.aprintf("Error: saving the state: %s", e, allocator = allocator))
		return
	}
	file := tl.fix_system_separator(tl.replace_env_vars(path, context.temp_allocator), context.temp_allocator)
	if dir, _ := tl.split_path_to_file(file, context.temp_allocator); dir != "" {
		tl.ensure_dir_exists(dir, context.temp_allocator)
	}
	if werr := os.write_entire_file(file, transmute([]byte)text); werr != nil {
		append(errors, fmt.aprintf("Error: couldn't write the state to %q: %v", file, werr, allocator = allocator))
	}
}

// Loads the state at `path` into `model`; the errors to `errors`.
state_load :: proc(model: ^core.Monica_Model, path: string, errors: ^[dynamic]string, allocator := context.allocator) -> bool {
	file := tl.fix_system_separator(tl.replace_env_vars(path, context.temp_allocator), context.temp_allocator)
	data, rerr := os.read_entire_file(file, context.temp_allocator)
	if rerr != nil {
		append(errors, fmt.aprintf("Error: couldn't read the state %q: %v", file, rerr, allocator = allocator))
		return false
	}
	if e, failed := state_from_json(model, string(data), allocator).?; failed {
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
	model_sp.load_serialized_monica_state_at_start = env_sp.load_serialized_monica_state_at_start
	model_sp.deserialized_monica_state_from_json = env_sp.deserialized_monica_state_from_json
	model_sp.path_to_load_serialization_file = env_sp.path_to_load_serialization_file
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
