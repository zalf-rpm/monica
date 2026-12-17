// Today's sim.json, crop.json and site.json -> one format 2 document
// (docs/format2/README.md, "Old formats: the converter"). monica-run convert
// writes it; MONICA runs today's files and env requests through it
// (env_format2.odin), so running the result gives the same output as the old
// files (the suite checks it, tests/format2_suite.sh).
//
// - names: the new ones (monica/names); a key MONICA doesn't read
//   becomes "x-<key>", with a warning
// - ["include-from-file", p] -> {"include": p}; {"=": ..., k: v} ->
//   {"include": ..., "override": {k: v}}
// - ["ref", "crops", id] in a Sowing -> the id, the crop in library.crops;
//   a fertilizer's ref the same in library.mineral_fertilizers /
//   organic_fertilizers; every other reference function (ref, %, KA5->clay,
//   ...) is replaced by its value
// - "__text" keys -> comments; switched off keys ("_key", "1 key") -> "x-<key>"
//   with the old content
package run

import nm "../names"
import "core:fmt"
import "core:strconv"
import "core:strings"
import jx "../../support/jsonx"
import tl "../../support/tools"

@(private = "file")
Conv :: struct {
	errs:      ^tl.Errors,
	a:         Allocator,
	crop_root: jx.Value,
	site_root: jx.Value,
	sim_root:  jx.Value,
	crops:     jx.Object, // library.crops
	min_ferts: jx.Object, // library.mineral_fertilizers
	org_ferts: jx.Object,
	lib_srcs:  map[string]string, // library id -> where it came from ("crops/WW")
	sim_comments: map[string][dynamic]string, // sim.json's "__" comments by the key after them
}

old_to_format2 :: proc(
	sim, crop, site: jx.Value,
	allocator := context.allocator,
) -> (
	doc: jx.Value,
	errs: tl.Errors,
) {
	a := allocator
	errs = tl.make_errors(a)
	c := Conv {
		errs      = &errs,
		a         = a,
		crop_root = crop,
		site_root = site,
		sim_root  = sim,
		crops     = make(jx.Object, 0, a),
		min_ferts = make(jx.Object, 0, a),
		org_ferts = make(jx.Object, 0, a),
		lib_srcs  = make(map[string]string, allocator = a),
	}

	out := make(jx.Object, 0, a)
	jx.obj_put(&out, "format", jx.s(FORMAT2, a))
	used_sim := make(map[string]bool, allocator = a)
	used_crop := make(map[string]bool, allocator = a)
	used_site := make(map[string]bool, allocator = a)
	use :: proc(m: ^map[string]bool, keys: ..string) {
		for k in keys {
			m[k] = true
		}
	}

	// sim.json's "__" comments: before what the key after them became
	c.sim_comments = comments_by_key(&c, sim)
	if v := jx.get(sim, "include-file-base-path"); !jx.is_null(v) {
		put_comments(&c, &out, "include-file-base-path")
		jx.obj_put(&out, "include_base_path", v)
	}
	use(&used_sim, "include-file-base-path", "crop.json", "site.json")

	// run
	csvo := jx.get(sim, "climate.csv-options")
	run_o := make(jx.Object, 0, a)
	put_comments(&c, &run_o, "debug?")
	if v := jx.get(csvo, "start-date"); !jx.is_null(v) {
		jx.obj_put(&run_o, "start", v)
	}
	if v := jx.get(csvo, "end-date"); !jx.is_null(v) {
		jx.obj_put(&run_o, "end", v)
	}
	// debug?: nothing read it - left out
	use(&used_sim, "debug?")
	jx.obj_put(&out, "run", jx.Value(run_o))

	// climate
	climate := make(jx.Object, 0, a)
	put_comments(&c, &climate, "climate.csv", "climate.csv-options")
	files := jx.get(sim, "climate.csv")
	if jx.is_string(files) {
		jx.obj_put(&climate, "files", jx.arr(a, files))
	} else if !jx.is_null(files) {
		jx.obj_put(&climate, "files", files)
	}
	if jx.is_object(csvo) {
		csv := make(jx.Object, 0, a)
		for m in jx.object_items(csvo) {
			switch m.key {
			case "start-date", "end-date", "latitude":
				continue
			case "tav", "tamp":
				// statistics of the climate, not reading options
				k := m.key == "tav" ? "annual_average_temperature" : "annual_temperature_amplitude"
				jx.obj_put(&climate, k, m.value)
				continue
			case "header-to-acd-names":
				jx.obj_put(&csv, "columns", climate_columns_to_new(&c, m.value))
				continue
			}
			put_converted(&c, &csv, m.key, m.value, .Csv_Options, "climate.csv-options")
		}
		jx.obj_put(&climate, "csv", jx.Value(csv))
	}
	use(&used_sim, "climate.csv", "climate.csv-options")
	jx.obj_put(&out, "climate", jx.Value(climate))

	// site
	site_new := conv_set(&c, jx.get(site, "SiteParameters"), .Site, site, "SiteParameters")
	so, _ := site_new.(jx.Object)
	if so == nil {
		so = make(jx.Object, 0, a)
	}
	for k in ([]string{"LayerThickness", "NumberOfLayers"}) {
		new_k := k == "LayerThickness" ? "layer_thickness" : "number_of_layers"
		sv := jx.get(sim, k)
		use(&used_sim, k)
		if jx.is_null(sv) {
			continue
		}
		if have := jx.get(jx.Value(so), new_k); !jx.is_null(have) {
			if jx.dump(have, context.temp_allocator) != jx.dump(sv, context.temp_allocator) {
				tl.append_warningf(
					&errs,
					"convert: %s differs in sim.json (%s) and site.json (%s): the site's is taken (both read it - format 2 has it once)",
					k,
					jx.dump(sv, context.temp_allocator),
					jx.dump(have, context.temp_allocator),
				)
			}
		} else {
			jx.obj_put(&so, new_k, sv)
		}
	}
	// {"groundwaterInformationAvailable": true, "groundwaterInfo": {date: depth}}
	// -> {"depths": {date: depth}} (not available: left out)
	if gwi := jx.get(site, "groundwaterInformation"); jx.bool_value_of(jx.get(gwi, "groundwaterInformationAvailable")) {
		jx.obj_put(&so, "groundwater_information", jx.obj(c.a, {"depths", jx.get(gwi, "groundwaterInfo")}))
	}
	use(&used_site, "SiteParameters", "groundwaterInformation")
	jx.obj_put(&out, "site", jx.Value(so))

	// parameters
	params := make(jx.Object, 0, a)
	simp := make(jx.Object, 0, a)
	for m in jx.object_items(sim) {
		if _, sub, ok := new_name(.Simulation, m.key); ok {
			put_comments(&c, &simp, m.key)
			put_converted(&c, &simp, m.key, m.value, .Simulation, "sim.json")
			use(&used_sim, m.key)
			_ = sub
		}
	}
	jx.obj_put(&params, "simulation", jx.Value(simp))
	Set_Src :: struct {
		key, new: string,
		kind:     nm.Names_Kind,
		from_crop: bool,
	}
	for s in ([]Set_Src {
			{"CropParameters", "crop_module", .Crop_Module, true},
			{"EnvironmentParameters", "environment", .Environment, false},
			{"SoilMoistureParameters", "soil_moisture", .Soil_Moisture, false},
			{"SoilOrganicParameters", "soil_organic", .Soil_Organic, false},
			{"SoilTemperatureParameters", "soil_temperature", .Soil_Temperature, false},
			{"SoilTransportParameters", "soil_transport", .Soil_Transport, false},
		}) {
		root := s.from_crop ? crop : site
		if v := jx.get(root, s.key); !jx.is_null(v) {
			jx.obj_put(&params, s.new, conv_set(&c, v, s.kind, root, s.key))
		}
		use(s.from_crop ? &used_crop : &used_site, s.key)
	}
	jx.obj_put(&out, "parameters", jx.Value(params))

	// the rotation(s) fill the library: before it is written
	rotation, rotations := rotations_to_new(&c, crop, "")
	use(&used_crop, "cropRotation", "cropRotations")
	// the C++'s second crop (cropRotation2/cropRotations2, runMonicaIC): an
	// intercrop (docs/intercropping.md)
	ic_rotation, ic_rotations := rotations_to_new(&c, crop, "2")
	use(&used_crop, "cropRotation2", "cropRotations2")
	// MONICA 3 ran it only with CropParameters.intercropping.is_intercropping
	// (runMonicaIC's isIC)
	if ic_rotation != nil || ic_rotations != nil {
		icj := jx.get(jx.get(crop, "CropParameters"), "intercropping")
		is_ic := jx.get(icj, "is_intercropping")
		if jx.is_null(is_ic) {
			is_ic = jx.get(icj, "use_intercropping")
		}
		if !jx.bool_value_of(is_ic) {
			tl.append_warning(c.errs, "convert: cropRotation2/cropRotations2: left out - CropParameters.intercropping.is_intercropping isn't true (MONICA 3 didn't run them either)")
			ic_rotation, ic_rotations = nil, nil
		}
	}
	// crop.json's other crops: the user's library, too
	for m in jx.object_items(jx.get(crop, "crops")) {
		if strings.has_prefix(m.key, "__") {
			continue
		}
		if !jx.obj_has(c.crops, m.key) {
			jx.obj_put(&c.crops, m.key, crop_to_new(&c, m.value, fmt.aprintf("crops.%s", m.key, allocator = a)))
		}
	}
	use(&used_crop, "crops")
	for _, src in c.lib_srcs {
		if slash := strings.index_byte(src, '/'); slash > 0 {
			used_crop[src[:slash]] = true
		}
	}

	library := make(jx.Object, 0, a)
	if len(c.crops) > 0 {
		jx.obj_put(&library, "crops", jx.Value(c.crops))
	}
	if len(c.min_ferts) > 0 {
		jx.obj_put(&library, "mineral_fertilizers", jx.Value(c.min_ferts))
	}
	if len(c.org_ferts) > 0 {
		jx.obj_put(&library, "organic_fertilizers", jx.Value(c.org_ferts))
	}
	// the output events and SetValue worksteps name MONICA 3's outputs: on
	// in a format 2 document only when it includes them
	jx.obj_put(&library, "outputs", monica3_include(a))
	if len(library) > 0 {
		jx.obj_put(&out, "library", jx.Value(library))
	}
	if rotation != nil {
		jx.obj_put(&out, "rotation", rotation)
	}
	if rotations != nil {
		jx.obj_put(&out, "rotations", rotations)
	}

	if mods := jx.get(sim, "Modules"); !jx.is_null(mods) {
		put_comments(&c, &out, "Modules")
		jx.obj_put(&out, "modules", conv_set(&c, mods, .Modules, sim, "Modules"))
	}
	use(&used_sim, "Modules")

	if o := jx.get(sim, "output"); !jx.is_null(o) {
		put_comments(&c, &out, "output")
		jx.obj_put(&out, "output", output_to_new(&c, o))
	}
	use(&used_sim, "output")

	// the intercrop: its rotation(s), its output the C++'s second one (output's
	// file-name2 and events2, the rest as output's)
	if ic_rotation != nil || ic_rotations != nil {
		ic := make(jx.Object, 0, a)
		if ic_rotation != nil {
			jx.obj_put(&ic, "rotation", ic_rotation)
		}
		if ic_rotations != nil {
			jx.obj_put(&ic, "rotations", ic_rotations)
		}
		o := jx.get(sim, "output")
		o2 := make(jx.Object, 0, a)
		for m in jx.object_items(o) {
			switch m.key {
			case "file-name", "events", "file-name2", "events2":
				continue
			}
			jx.obj_put(&o2, m.key, m.value)
		}
		if v := jx.get(o, "file-name2"); !jx.is_null(v) {
			jx.obj_put(&o2, "file-name", v)
		}
		if v := jx.get(o, "events2"); !jx.is_null(v) {
			jx.obj_put(&o2, "events", v)
		}
		jx.obj_put(&ic, "output", output_to_new(&c, jx.Value(o2)))
		ics := make(jx.Array, 0, 1, a)
		append(&ics, jx.Value(ic))
		jx.obj_put(&out, "intercrops", jx.Value(ics))
	}

	// the comments of keys that went nowhere (crop.json, site.json, ...): at the top
	rest := make(jx.Object, 0, a)
	for m in jx.object_items(sim) {
		put_comments(&c, &rest, m.key)
	}
	put_comments(&c, &rest, "")
	for m, i in rest {
		inject_at(&out, 1 + i, m)
	}

	// what's left: for scripts, MONICA doesn't read it
	leftovers(&c, &out, sim, used_sim, "sim.json", "")
	leftovers(&c, &out, crop, used_crop, "crop.json", "crop-")
	leftovers(&c, &out, site, used_site, "site.json", "site-")

	return jx.Value(out), errs
}

// "__text" keys: comments, by the key that follows them ("" after the last key)
@(private = "file")
comments_by_key :: proc(c: ^Conv, o: jx.Value) -> map[string][dynamic]string {
	m := make(map[string][dynamic]string, allocator = c.a)
	pending := make([dynamic]string, 0, c.a)
	for mem in jx.object_items(o) {
		if strings.has_prefix(mem.key, "__") {
			append(&pending, comment_text(c, mem.key, mem.value))
			continue
		}
		if len(pending) > 0 {
			m[mem.key] = pending
			pending = make([dynamic]string, 0, c.a)
		}
	}
	if len(pending) > 0 {
		m[""] = pending
	}
	return m
}

// the comments before these keys of sim.json, once
@(private = "file")
put_comments :: proc(c: ^Conv, to: ^jx.Object, keys: ..string) {
	for k in keys {
		if cs, ok := c.sim_comments[k]; ok {
			for text in cs {
				append(to, jx.Member{jx.COMMENT_KEY, jx.s(text, c.a)})
			}
			delete_key(&c.sim_comments, k)
		}
	}
}

@(private = "file")
comment_text :: proc(c: ^Conv, key: string, v: jx.Value) -> string {
	text := strings.trim_space(strings.trim_left(key, "_"))
	if s, ok := v.(jx.String); ok && len(s) > 0 {
		return strings.concatenate({text, ": ", string(s)}, c.a)
	}
	return text
}

@(private = "file")
leftovers :: proc(c: ^Conv, to: ^jx.Object, o: jx.Value, used: map[string]bool, file, prefix: string) {
	for m in jx.object_items(o) {
		if used[m.key] || strings.has_prefix(m.key, "__") {
			continue
		}
		key := strings.concatenate({"x-", prefix, m.key}, c.a)
		if !is_switched_off(m.key) {
			tl.append_warningf(c.errs, "convert: %s: '%s' isn't read by MONICA - kept as '%s'", file, m.key, key)
		}
		jx.obj_put(to, key, m.value)
	}
}

// "_key", "1 key": a key switched off by renaming it
@(private = "file")
is_switched_off :: proc(key: string) -> bool {
	if strings.has_prefix(key, "_") {
		return true
	}
	sp := strings.index_any(key, " _")
	if sp <= 0 {
		return false
	}
	for ch in key[:sp] {
		if ch < '0' || ch > '9' {
			return false
		}
	}
	return true
}

@(private = "file")
new_name :: proc(kind: nm.Names_Kind, old: string) -> (new: string, sub: nm.Names_Kind, ok: bool) {
	new, sub, ok, _ = nm.name_info(kind, old)
	return
}

// o[key] = the converted value, under the new name; unknown -> x-<key>
@(private = "file")
put_converted :: proc(c: ^Conv, to: ^jx.Object, key: string, v: jx.Value, kind: nm.Names_Kind, where_: string) {
	// "__text": a comment - unless MONICA reads it (__enable_..._fix__ switches)
	if _, _, known := new_name(kind, key); !known && strings.has_prefix(key, "__") {
		append(to, jx.Member{jx.COMMENT_KEY, jx.s(comment_text(c, key, v), c.a)})
		return
	}
	if key == "type" || key == "DEFAULT" || key == "=" {
		return // a parameter file's type tag; DEFAULT and "=": conv_set's
	}
	new, sub, ok := new_name(kind, key)
	if !ok {
		x := strings.concatenate({"x-", key}, c.a)
		if !is_switched_off(key) {
			tl.append_warningf(c.errs, "convert: %s: '%s' isn't read by MONICA - kept as '%s'", where_, key, x)
		}
		jx.obj_put(to, x, v)
		return
	}
	if jx.obj_has(to^, new) {
		return // an alias of a key that's there already: the merge read the first
	}
	val: jx.Value
	if sub != .None {
		sub_where := fmt.aprintf("%s.%s", where_, key, allocator = c.a)
		if arr, is_arr := v.(jx.Array); is_arr && !is_function_call(v) {
			items := make(jx.Array, 0, len(arr), c.a)
			for item in arr {
				append(&items, conv_set(c, item, sub, root_of(c, where_), sub_where))
			}
			val = jx.Value(items)
		} else {
			val = conv_set(c, v, sub, root_of(c, where_), sub_where)
		}
	} else {
		// [0, "80", ...]: a number as text where the unit goes is an old value
		// kept as a comment (monica-parameters 185f5ac: "old value moved to
		// comment") - MONICA read the first; the old one stays as
		// x-<name>_before
		v := v
		if before, ok := old_value_in_unit_slot(v); ok {
			v = jx.array_items(v)[0]
			jx.obj_put(to, new, conv_value_for(kind, new, nm.old_value(kind, key, v, c.a), where_, c.errs, c.a))
			jx.obj_put(to, strings.concatenate({"x-", new, "_before"}, c.a), jx.f(before))
			return
		}
		val = nm.old_value(kind, key, conv_value(c, v, root_of(c, where_)), c.a)
		val = conv_value_for(kind, new, val, where_, c.errs, c.a)
	}
	jx.obj_put(to, new, val)
}

// [number, "number", ...]: the text a number (an old value), not a unit
@(private = "file")
old_value_in_unit_slot :: proc(v: jx.Value) -> (before: f64, ok: bool) {
	arr, is_arr := v.(jx.Array)
	if !is_arr || len(arr) < 2 || !jx.is_number(arr[0]) || !jx.is_string(arr[1]) {
		return 0, false
	}
	return strconv.parse_f64(strings.trim_space(jx.string_value_of(arr[1])))
}

@(private = "file")
root_of :: proc(c: ^Conv, where_: string) -> jx.Value {
	switch {
	case strings.has_prefix(where_, "sim.json"), strings.has_prefix(where_, "climate"), strings.has_prefix(where_, "Modules"):
		return c.sim_root
	case strings.has_prefix(where_, "Site"), strings.has_prefix(where_, "Environment"), strings.has_prefix(where_, "Soil"):
		return c.site_root
	}
	return c.crop_root
}

// ["name", ...] with a reference function's name
@(private = "file")
is_function_call :: proc(v: jx.Value) -> bool {
	arr, ok := v.(jx.Array)
	if !ok || len(arr) == 0 {
		return false
	}
	name, is_str := arr[0].(jx.String)
	return is_str && is_reference_function(string(name))
}

// a value that isn't a parameter set: a reference function is replaced by
// its result, the rest stays
@(private = "file")
conv_value :: proc(c: ^Conv, v: jx.Value, root: jx.Value) -> jx.Value {
	if !is_function_call(v) {
		return v
	}
	r := find_and_replace_references(root, v, c.a)
	if tl.failure(r.errs) {
		tl.append_errors(c.errs, r.errs)
		return v
	}
	return r.result
}

// an include path with monica-parameters' directory names of MONICA 4
// (mineral-fertilisers/ -> mineral-fertilizers/; MONICA finds both)
@(private = "file")
new_include_path :: proc(p: jx.Value, a: Allocator) -> jx.Value {
	if !jx.is_string(p) {
		return p
	}
	if alt, is_old, ok := renamed_parameter_path(jx.string_value_of(p), a); ok && is_old {
		return jx.s(alt, a)
	}
	return p
}

// a parameter set of `kind` in today's form -> format 2's
@(private = "file")
conv_set :: proc(c: ^Conv, v: jx.Value, kind: nm.Names_Kind, root: jx.Value, where_: string) -> jx.Value {
	#partial switch x in v {
	case jx.Array:
		if len(x) == 2 && jx.string_value_of(x[0]) == "include-from-file" {
			return jx.obj(c.a, {"include", new_include_path(x[1], c.a)})
		}
		if is_function_call(v) {
			// a ref (or another function): its value, converted
			r := find_and_replace_references(root, v, c.a)
			if tl.failure(r.errs) {
				tl.append_errors(c.errs, r.errs)
				return v
			}
			return conv_set(c, r.result, kind, root, where_)
		}
		return v
	case jx.Object:
		base := jx.get(v, "=")
		if jx.is_null(base) {
			base = jx.get(v, "DEFAULT")
		}
		if base != nil {
			over := make(jx.Object, 0, c.a)
			for m in x {
				if m.key != "=" && m.key != "DEFAULT" {
					put_converted(c, &over, m.key, m.value, kind, where_)
				}
			}
			if arr, is_arr := base.(jx.Array); is_arr && len(arr) == 2 && jx.string_value_of(arr[0]) == "include-from-file" {
				return jx.obj(c.a, {"include", new_include_path(arr[1], c.a)}, {"override", jx.Value(over)})
			}
			// the base inline (or a ref): the overrides on top of its keys
			b := conv_set(c, base, kind, root, where_)
			if bo, ok := b.(jx.Object); ok && jx.is_null(jx.get(b, "include")) {
				merged := make(jx.Object, 0, len(bo) + len(over), c.a)
				for m in bo {
					jx.obj_put(&merged, m.key, m.value)
				}
				for m in over {
					if jx.is_object(jx.get(jx.Value(merged), m.key)) {
						tl.append_warningf(c.errs, "convert: %s.%s: the override replaces the whole object", where_, m.key)
					}
					jx.obj_set(&merged, m.key, m.value, c.a)
				}
				return jx.Value(merged)
			}
			if bo, ok := b.(jx.Object); ok {
				over_all := make(jx.Object, 0, c.a)
				for m in jx.object_items(jx.get(b, "override")) {
					jx.obj_put(&over_all, m.key, m.value)
				}
				for m in over {
					jx.obj_set(&over_all, m.key, m.value, c.a)
				}
				return jx.obj(c.a, {"include", jx.get(jx.Value(bo), "include")}, {"override", jx.Value(over_all)})
			}
			return b
		}
		out := make(jx.Object, 0, len(x), c.a)
		for m in x {
			put_converted(c, &out, m.key, m.value, kind, where_)
		}
		return jx.Value(out)
	}
	return v
}

// ---------------------------------------------------------------------------
// crops, rotations, worksteps, library

// ["ref", section, id] -> (section, id)
@(private = "file")
as_ref :: proc(v: jx.Value) -> (section, id: string, ok: bool) {
	arr, is_arr := v.(jx.Array)
	if !is_arr || len(arr) != 3 || jx.string_value_of(arr[0]) != "ref" {
		return
	}
	return jx.string_value_of(arr[1]), jx.string_value_of(arr[2]), true
}

// a library entry for a ref: its id (another one if the id is taken by
// another section's entry)
@(private = "file")
library_id :: proc(c: ^Conv, lib: ^jx.Object, section, id: string, kind: nm.Names_Kind, where_: string) -> string {
	src := strings.concatenate({section, "/", id}, c.a)
	lid := id
	for n := 2; ; n += 1 {
		have, taken := c.lib_srcs[lid]
		if !taken || have == src {
			break
		}
		lid = fmt.aprintf("%s-%d", id, n, allocator = c.a)
	}
	if lid in c.lib_srcs {
		return lid
	}
	c.lib_srcs[lid] = src
	target := jx.get(jx.get(c.crop_root, section), id)
	if jx.is_null(target) {
		tl.append_errorf(c.errs, "convert: %s: the ref [\"ref\", \"%s\", \"%s\"] points nowhere", where_, section, id)
	}
	entry := kind == .None ? crop_to_new(c, target, where_) : conv_set(c, target, kind, c.crop_root, where_)
	jx.obj_put(lib, lid, entry)
	return lid
}

@(private = "file")
crop_to_new :: proc(c: ^Conv, v: jx.Value, where_: string) -> jx.Value {
	if sec, id, ok := as_ref(v); ok {
		return jx.s(library_id(c, &c.crops, sec, id, .None, where_), c.a)
	}
	if is_function_call(v) {
		r := find_and_replace_references(c.crop_root, v, c.a)
		tl.append_errors(c.errs, r.errs)
		return crop_to_new(c, r.result, where_)
	}
	out := make(jx.Object, 0, c.a)
	for m in jx.object_items(v) {
		switch m.key {
		case "is-winter-crop":
			jx.obj_put(&out, "is_winter_crop", m.value)
		case "is-perennial-crop":
			jx.obj_put(&out, "is_perennial_crop", m.value)
		case "cropParams":
			jx.obj_put(&out, "species", conv_set(c, jx.get(m.value, "species"), .Species, c.crop_root, "species"))
			jx.obj_put(&out, "cultivar", conv_set(c, jx.get(m.value, "cultivar"), .Cultivar, c.crop_root, "cultivar"))
		case "perennialCropParams":
			jx.obj_put(&out, "perennial_phase", jx.obj(c.a,
				{"species", conv_set(c, jx.get(m.value, "species"), .Species, c.crop_root, "species")},
				{"cultivar", conv_set(c, jx.get(m.value, "cultivar"), .Cultivar, c.crop_root, "cultivar")},
			))
		case "residueParams":
			jx.obj_put(&out, "residue", conv_set(c, m.value, .Crop_Residue, c.crop_root, "residueParams"))
		case:
			if strings.has_prefix(m.key, "__") {
				append(&out, jx.Member{jx.COMMENT_KEY, jx.s(comment_text(c, m.key, m.value), c.a)})
			} else {
				x := strings.concatenate({"x-", m.key}, c.a)
				tl.append_warningf(c.errs, "convert: %s: '%s' isn't read by MONICA - kept as '%s'", where_, m.key, x)
				jx.obj_put(&out, x, m.value)
			}
		}
	}
	return jx.Value(out)
}

@(private = "file")
rotation_to_new :: proc(c: ^Conv, rot: jx.Value, where_: string) -> jx.Value {
	out := make(jx.Array, 0, c.a)
	for cm, i in jx.array_items(rot) {
		cm_where := fmt.aprintf("%s[%d]", where_, i, allocator = c.a)
		o := make(jx.Object, 0, c.a)
		for m in jx.object_items(cm) {
			if m.key == "worksteps" {
				wss := make(jx.Array, 0, c.a)
				for ws, k in jx.array_items(m.value) {
					append(&wss, workstep_to_new(c, ws, fmt.aprintf("%s.worksteps[%d]", cm_where, k, allocator = c.a)))
				}
				jx.obj_put(&o, "worksteps", jx.Value(wss))
			} else {
				put_converted(c, &o, m.key, m.value, .Cultivation_Method, cm_where)
			}
		}
		append(&out, jx.Value(o))
	}
	return jx.Value(out)
}

@(private = "file")
workstep_to_new :: proc(c: ^Conv, ws: jx.Value, where_: string) -> jx.Value {
	type, kind, _ := nm.workstep_type(jx.string_value_of(jx.get(ws, "type")))
	out := make(jx.Object, 0, c.a)
	for m in jx.object_items(ws) {
		switch m.key {
		case "type":
			jx.obj_put(&out, "type", jx.s(type, c.a))
			continue
		case "crop":
			if kind == .Sowing || kind == .Transplant || kind == .Automatic_Sowing {
				jx.obj_put(&out, "crop", crop_to_new(c, m.value, fmt.aprintf("%s.crop", where_, allocator = c.a)))
				continue
			}
		case "partition":
			if kind == .Mineral_Fertilization || kind == .N_Demand_Fertilization {
				jx.obj_put(&out, "fertilizer", fertilizer_to_new(c, &c.min_ferts, m.value, .Mineral_Fertilizer, where_))
				continue
			}
		case "export":
			// a Cutting's per-organ export in percent -> export_shares
			if kind == .Cutting && jx.is_object(m.value) {
				shares := make(jx.Object, 0, c.a)
				for o in jx.object_items(m.value) {
					v := o.value
					if jx.is_number(v) {
						// the C++ read whole numbers
						v = jx.arr(c.a, jx.f(f64(jx.int_value_d(v, 0))), jx.s("%", c.a))
					}
					jx.obj_put(&shares, o.key, v)
				}
				jx.obj_put(&out, "export_shares", jx.Value(shares))
				continue
			}
		case "parameters":
			#partial switch kind {
			case .Organic_Fertilization:
				jx.obj_put(&out, "fertilizer", fertilizer_to_new(c, &c.org_ferts, m.value, .Organic_Fertilizer, where_))
				continue
			case .Irrigation_Workstep:
				jx.obj_put(&out, "parameters", conv_set(c, m.value, .Irrigation, c.crop_root, where_))
				continue
			case .Automatic_Irrigation:
				jx.obj_put(&out, "parameters", conv_set(c, m.value, .Auto_Irrigation, c.crop_root, where_))
				continue
			}
		}
		if kind == .None {
			jx.obj_put(&out, m.key, m.value)
			continue
		}
		// the workstep's own names, then the common ones
		if _, _, ok := new_name(kind, m.key); ok {
			put_converted(c, &out, m.key, m.value, kind, where_)
		} else {
			put_converted(c, &out, m.key, m.value, .Workstep, where_)
		}
	}
	if kind == .None {
		tl.append_warningf(c.errs, "convert: %s: unknown workstep type '%s' - kept as it is", where_, type)
	}
	return jx.Value(out)
}

@(private = "file")
fertilizer_to_new :: proc(c: ^Conv, lib: ^jx.Object, v: jx.Value, kind: nm.Names_Kind, where_: string) -> jx.Value {
	if sec, id, ok := as_ref(v); ok {
		return jx.s(library_id(c, lib, sec, id, kind, where_), c.a)
	}
	return conv_set(c, v, kind, c.crop_root, where_)
}


// ---------------------------------------------------------------------------
// climate columns, output

// header-to-acd-names (by the file's header) -> columns (by MONICA's element)
@(private = "file")
climate_columns_to_new :: proc(c: ^Conv, h2a: jx.Value) -> jx.Value {
	out := make(jx.Object, 0, c.a)
	for m in jx.object_items(h2a) {
		header := m.key
		#partial switch v in m.value {
		case jx.String:
			if string(v) != header {
				jx.obj_put(&out, string(v), jx.s(header, c.a))
			}
		case jx.Array:
			// [name, op, value]: the old conversion -> a calc
			if len(v) == 3 {
				name := jx.string_value_of(v[0])
				spec := make(jx.Object, 0, c.a)
				if name != header {
					jx.obj_put(&spec, "from", jx.s(header, c.a))
				}
				jx.obj_put(&spec, "calc", jx.arr(c.a, jx.arr(c.a, v[1], v[2])))
				jx.obj_put(&out, name, jx.Value(spec))
			} else {
				tl.append_errorf(c.errs, "convert: header-to-acd-names.%s: expected [name, op, value]", header)
			}
		case jx.Object:
			name := jx.string_value_of(jx.get(m.value, "name"))
			if name == "pattern-date" {
				name = "date"
			}
			spec := make(jx.Object, 0, c.a)
			if name != header {
				jx.obj_put(&spec, "from", jx.s(header, c.a))
			}
			for k in ([]string{"unit", "calc", "pattern"}) {
				if x := jx.get(m.value, k); !jx.is_null(x) {
					jx.obj_put(&spec, k, x)
				}
			}
			jx.obj_put(&out, name, jx.Value(spec))
		}
	}
	return jx.Value(out)
}

// crop.json's cropRotation<suffix> and cropRotations<suffix> (suffix "" or
// "2", the C++'s second crop) in format 2; nil: not there
@(private = "file")
rotations_to_new :: proc(c: ^Conv, crop: jx.Value, suffix: string) -> (rotation, rotations: jx.Value) {
	a := c.a
	key := strings.concatenate({"cropRotation", suffix}, a)
	keys := strings.concatenate({"cropRotations", suffix}, a)
	if r := jx.get(crop, key); !jx.is_null(r) {
		rotation = rotation_to_new(c, r, key)
	}
	if rs := jx.get(crop, keys); !jx.is_null(rs) {
		list := make(jx.Array, 0, a)
		for r, i in jx.array_items(rs) {
			o := make(jx.Object, 0, a)
			for k in ([]string{"start", "end"}) {
				if v := jx.get(r, k); !jx.is_null(v) {
					jx.obj_put(&o, k, v)
				}
			}
			jx.obj_put(&o, "rotation", rotation_to_new(c, jx.get(r, "cropRotation"), fmt.aprintf("%s[%d]", keys, i, allocator = a)))
			append(&list, jx.Value(o))
		}
		rotations = jx.Value(list)
	}
	return
}

@(private = "file")
output_to_new :: proc(c: ^Conv, o: jx.Value) -> jx.Value {
	out := make(jx.Object, 0, c.a)
	if v := jx.get(o, "write-file?"); !jx.is_null(v) {
		jx.obj_put(&out, "write_file", v)
	}
	dir := jx.string_value_of(jx.get(o, "path-to-output"))
	name := jx.string_value_of(jx.get(o, "file-name"))
	if name != "" {
		file := name
		if dir != "" {
			file = strings.concatenate({strings.trim_right(dir, "/\\"), "/", name}, c.a)
		}
		jx.obj_put(&out, "file", jx.s(file, c.a))
	} else {
		// no file: nothing written (as before)
		jx.obj_put(&out, "write_file", jx.b(false))
	}
	if v := jx.get(o, "obj-outputs"); !jx.is_null(v) {
		jx.obj_put(&out, "rows_as_objects", v)
	}
	if jx.bool_value_of(jx.get(o, "use-legacy-output-fns?")) {
		tl.append_warning(c.errs, "convert: output: 'use-legacy-output-fns?' is gone (the output procedures it switched to gave the same values) - left out")
	}
	// the CSV options always: format 2's defaults aren't today's
	csvo := jx.get(o, "csv-options")
	csv := make(jx.Object, 0, c.a)
	jx.obj_put(&csv, "include_header_row", jx.b(jx.bool_value_of(jx.get(csvo, "include-header-row"))))
	jx.obj_put(&csv, "include_units_row", jx.b(jx.bool_value_of(jx.get(csvo, "include-units-row"))))
	jx.obj_put(&csv, "include_aggregation_rows", jx.b(jx.bool_value_of(jx.get(csvo, "include-aggregation-rows"))))
	jx.obj_put(&csv, "separator", jx.s(jx.string_value_of(jx.get(csvo, "csv-separator")), c.a))
	if v := jx.get(csvo, "precision"); !jx.is_null(v) {
		jx.obj_put(&csv, "precision", v)
	}
	jx.obj_put(&out, "csv", jx.Value(csv))

	events := make(jx.Array, 0, c.a)
	evs := jx.array_items(jx.get(o, "events"))
	for i := 0; i + 1 < len(evs); i += 2 {
		append(&events, jx.obj(c.a, {"event", evs[i]}, {"columns", evs[i + 1]}))
	}
	if len(evs) % 2 == 1 {
		tl.append_warning(c.errs, "convert: output.events: an event without its columns - left out")
	}
	jx.obj_put(&out, "events", jx.Value(events))

	for m in jx.object_items(o) {
		switch m.key {
		case "write-file?", "path-to-output", "file-name", "obj-outputs", "use-legacy-output-fns?", "csv-options", "events":
			continue
		case "file-name2", "events2":
			// the intercrop's (old_to_format2)
			continue
		case "file_per_event":
			// format 2's, also in a MONICA 3 sim.json (was monica-run -m)
			jx.obj_put(&out, m.key, m.value)
			continue
		}
		if strings.has_prefix(m.key, "__") {
			append(&out, jx.Member{jx.COMMENT_KEY, jx.s(comment_text(c, m.key, m.value), c.a)})
			continue
		}
		x := strings.concatenate({"x-", m.key}, c.a)
		if !is_switched_off(m.key) {
			tl.append_warningf(c.errs, "convert: output: '%s' isn't read by MONICA - kept as '%s'", m.key, x)
		}
		jx.obj_put(&out, x, m.value)
	}
	return jx.Value(out)
}

// One parameter set as a file of monica-parameters has it (old names, values
// with units or descriptions, "=" bases) in format 2's names - the same as a
// set inline in crop.json/site.json is converted (conv_set). `where_` names
// it in the warnings.
convert_parameter_set :: proc(
	v: jx.Value,
	kind: nm.Names_Kind,
	where_: string,
	allocator := context.allocator,
) -> (
	set: jx.Value,
	errs: tl.Errors,
) {
	errs = tl.make_errors(allocator)
	c := Conv {
		errs = &errs,
		a    = allocator,
	}
	set = conv_set(&c, v, kind, v, where_)
	return
}

// The kind of a monica-parameters file by its path (relative to the
// directory, '/'-separated); .None: not a parameter set (soil/'s tables,
// projects/ - it mixes the kinds, parameter_set_kind tells by the content).
parameter_file_kind :: proc(rel: string) -> nm.Names_Kind {
	parts := strings.split(rel, "/", context.temp_allocator)
	if len(parts) < 2 || !strings.has_suffix(rel, ".json") {
		return .None
	}
	switch parts[0] {
	case "crops":
		return len(parts) == 2 ? .Species : .Cultivar
	case "crop-residues":
		return .Crop_Residue
	case "mineral-fertilizers", "mineral-fertilisers": // the latter: before MONICA 4
		return .Mineral_Fertilizer
	case "organic-fertilizers", "organic-fertilisers":
		return .Organic_Fertilizer
	case "general":
		if len(parts) != 2 {
			return .None
		}
		switch parts[1] {
		case "crop.json":
			return .Crop_Module
		case "environment.json":
			return .Environment
		case "soil-moisture.json":
			return .Soil_Moisture
		case "soil-organic.json":
			return .Soil_Organic
		case "soil-temperature.json":
			return .Soil_Temperature
		case "soil-transport.json":
			return .Soil_Transport
		}
	}
	return .None
}

// The kind of a parameter set by its content: a species or cultivar names
// itself, MONICA 3's general sets carry their "type" (projects/fnr-eva/,
// ...); .None: none of these.
parameter_set_kind :: proc(v: jx.Value) -> nm.Names_Kind {
	if !jx.is_null(jx.get(v, "SpeciesName")) {
		return .Species
	}
	if !jx.is_null(jx.get(v, "CultivarName")) {
		return .Cultivar
	}
	switch jx.string_value(v, "type") {
	case "UserCropParameters":
		return .Crop_Module
	case "UserEnvironmentParameters":
		return .Environment
	case "UserSoilMoistureParameters":
		return .Soil_Moisture
	case "UserSoilOrganicParameters":
		return .Soil_Organic
	case "UserSoilTemperatureParameters":
		return .Soil_Temperature
	case "UserSoilTransportParameters":
		return .Soil_Transport
	}
	return .None
}
