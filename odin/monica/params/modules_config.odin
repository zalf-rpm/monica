// sim.json's "Modules" section: which implementation runs a process
// (plan-crop2ml-modules.md §1.4). No C++ counterpart - the C++ AMEI branch
// selected its modules through an if/else chain on customData instead.
//
//   "Modules": {
//     "SoilTemperature": {"impl": "internal", "mode": "integrated"},
//     "SoilTemperatureDrivers": [],
//     "Evapotranspiration": {"impl": "internal"},
//     "EvapotranspirationDrivers": [],
//     "Plugins": ["build/plugins/libx.so"]
//   }
//
// "Plugins": shared libraries with more modules (plan-module-plugins.md),
// loaded before the names are checked; paths relative to the working
// directory, ${VAR}s replaced, without an extension the platform's (.so,
// .dll) added.
//
// Absent means MONICA's own implementations, exactly as without this section.
// Only the shape is checked here; whether a name exists is the business of the
// process's name table in core (soil_temperature_impl.odin), which params
// can't import.
package params

import jx "../../support/jsonx"
import "../names"
import tl "../../support/tools"

// What a sim.json selects for one process. Empty strings are the defaults:
// impl "" is the same as "internal", mode "" the same as "integrated".
Module_Config :: struct {
	impl: string,
	mode: string,
}

Modules_Config :: struct {
	soil_temperature:           Module_Config,
	// modules run alongside MONICA's own implementation, only reported (§1.4)
	soil_temperature_drivers:   [dynamic]string,
	evapotranspiration:         Module_Config,
	evapotranspiration_drivers: [dynamic]string,
	plugins:                    [dynamic]string, // module plugin libraries to load
}

// The names every process's table accepts for MONICA's own implementation and
// for the only mode that exists so far.
MODULE_IMPL_INTERNAL :: "internal"
MODULE_MODE_INTEGRATED :: "integrated"

// True if nothing but MONICA's own implementations is configured, the
// situation in which "Modules" must not change a single output byte (R1).
modules_config_is_default :: proc(mc: ^Modules_Config) -> bool {
	internal :: proc(impl: string) -> bool {return impl == "" || impl == MODULE_IMPL_INTERNAL}
	return(
		internal(mc.soil_temperature.impl) &&
		len(mc.soil_temperature_drivers) == 0 &&
		internal(mc.evapotranspiration.impl) &&
		len(mc.evapotranspiration_drivers) == 0
	)
}

modules_config_merge :: proc(mc: ^Modules_Config, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Modules, j)
	res: tl.Errors
	if jx.is_null(j) {
		return res
	}
	if !jx.is_object(j) {
		tl.append_error(&res, "Modules: expected an object")
		return res
	}
	tl.append_errors(&res, module_config_merge(&mc.soil_temperature, jx.get(j, "soil_temperature"), "soil_temperature"))
	tl.append_errors(&res, drivers_merge(&mc.soil_temperature_drivers, j, "soil_temperature_drivers"))
	tl.append_errors(
		&res,
		module_config_merge(&mc.evapotranspiration, jx.get(j, "evapotranspiration"), "evapotranspiration"),
	)
	tl.append_errors(&res, drivers_merge(&mc.evapotranspiration_drivers, j, "evapotranspiration_drivers"))
	if v := jx.get(j, "plugins"); !jx.is_null(v) && !jx.is_array(v) {
		tl.append_error(&res, "Modules.plugins: expected an array of library paths")
	} else {
		jx.set_string_vector(&mc.plugins, j, "plugins")
	}
	return res
}

@(private = "file")
drivers_merge :: proc(drivers: ^[dynamic]string, j: jx.Value, key: string) -> tl.Errors {
	res: tl.Errors
	v := jx.get(j, key)
	if !jx.is_null(v) && !jx.is_array(v) {
		tl.append_errorf(&res, "Modules.%s: expected an array of module names", key)
	} else {
		jx.set_string_vector(drivers, j, key)
	}
	return res
}

@(private = "file")
module_config_merge :: proc(mc: ^Module_Config, j: jx.Value, process: string) -> tl.Errors {
	j := names.to_new(.Module_Config, j)
	res: tl.Errors
	if jx.is_null(j) {
		return res
	}
	if !jx.is_object(j) {
		tl.append_errorf(&res, "Modules.%s: expected an object like {{\"impl\": \"internal\"}}", process)
		return res
	}
	jx.set_string_value(&mc.impl, j, "impl")
	jx.set_string_value(&mc.mode, j, "mode")
	if mc.mode != "" && mc.mode != MODULE_MODE_INTEGRATED {
		tl.append_errorf(
			&res,
			"Modules.%s: unknown mode %q (only %q is supported)",
			process,
			mc.mode,
			MODULE_MODE_INTEGRATED,
		)
	}
	return res
}

// Written only when something is configured, so that an unconfigured env's
// JSON stays what it was before "Modules" existed.
modules_config_to_json :: proc(mc: ^Modules_Config, a: Allocator) -> (jx.Value, bool) {
	if mc.soil_temperature == {} &&
	   len(mc.soil_temperature_drivers) == 0 &&
	   mc.evapotranspiration == {} &&
	   len(mc.evapotranspiration_drivers) == 0 &&
	   len(mc.plugins) == 0 {
		return nil, false
	}
	names :: proc(ns: [dynamic]string, a: Allocator) -> jx.Value {
		vs := make([dynamic]jx.Value, 0, len(ns), a)
		for n in ns {
			append(&vs, jx.s(n, a))
		}
		return jx.arr(a, ..vs[:])
	}
	config :: proc(c: Module_Config, a: Allocator) -> jx.Value {
		return jx.obj(a, {"impl", jx.s(c.impl, a)}, {"mode", jx.s(c.mode, a)})
	}
	return jx.obj(
			a,
			{"SoilTemperature", config(mc.soil_temperature, a)},
			{"SoilTemperatureDrivers", names(mc.soil_temperature_drivers, a)},
			{"Evapotranspiration", config(mc.evapotranspiration, a)},
			{"EvapotranspirationDrivers", names(mc.evapotranspiration_drivers, a)},
			{"Plugins", names(mc.plugins, a)},
		),
		true
}
