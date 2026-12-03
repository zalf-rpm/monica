// Format 2 (plan-format2.md) -> today's three documents.
//
// A format 2 document becomes the sim.json, crop.json and site.json it
// stands for, with today's names, includes as ["include-from-file", path] and
// "override" as "=" - and then goes the way those documents go
// (create_env_json_from_json_objects: the lazy resolution, the include cache,
// the merges). So format 2 runs exactly as the old files it is converted
// from (format2_convert.odin), which the suite checks byte for byte.
//
// The names: monica/run/format2_names.odin (generated). A key is its new
// name, or - with a warning - its old one; anything else is an error with the
// closest known name. "x-..." keys are left out everywhere.
//
// Library ids are replaced by the library entry itself (not a "ref"): an id
// in sim.json's part (n_min_fertilizer_partition) couldn't refer into
// crop.json, and an entry no rotation uses isn't written.
//
// Not yet (an error says so): climate "data"/"capnp", new climate columns
// ("value", "calc" without "from"), per-event output files, "sha256".
package run

import nm "../names"
import "core:fmt"
import "core:strings"
import jx "../../support/jsonx"
import tl "../../support/tools"

FORMAT2 :: "monica/2"

Format2_Old :: struct {
	sim, crop, site: jx.Value,
}

@(private = "file")
F2 :: struct {
	errs:      ^tl.Errors,
	a:         Allocator,
	dir:       string, // the document's directory, "" or ending in '/'
	library:   jx.Value, // the library section (old names inside)
	lib_crops: jx.Value, // library.crops, translated
	lib_min:   jx.Value,
	lib_org:   jx.Value,
}

is_format2 :: proc(doc: jx.Value) -> bool {
	return jx.string_value_of(jx.get(doc, "format")) == FORMAT2
}

// `dir`: the document's directory ("" or ending in a separator), for section
// includes and relative paths (climate files, the output file).
format2_to_old :: proc(
	doc: jx.Value,
	dir: string,
	allocator := context.allocator,
) -> (
	old: Format2_Old,
	errs: tl.Errors,
) {
	a := allocator
	errs = tl.make_errors(a)
	f := F2 {
		errs = &errs,
		a    = a,
		dir  = dir,
	}

	if !jx.is_object(doc) {
		tl.append_error(&errs, "format 2: the document isn't an object")
		return
	}
	if !is_format2(doc) {
		tl.append_errorf(&errs, "format 2: \"format\" must be \"%s\"", FORMAT2)
		return
	}

	TOP :: []string {
		"format", "include_base_path", "run", "climate", "site", "parameters", "library",
		"rotation", "rotations", "modules", "output",
	}
	check_keys(&f, doc, TOP, "")

	sim := make(jx.Object, 0, a)
	crop := make(jx.Object, 0, a)
	site := make(jx.Object, 0, a)

	base := jx.get(doc, "include_base_path")
	jx.obj_put(&sim, "include-file-base-path", jx.is_string(base) ? base : jx.s("${MONICA_PARAMETERS}/", a))

	// the library first: the rest refers to it
	f.library = section(&f, doc, "library")
	check_keys(&f, f.library, {"crops", "mineral_fertilizers", "organic_fertilizers"}, "library")
	f.lib_crops = section(&f, f.library, "crops", "library.")
	f.lib_min = section(&f, f.library, "mineral_fertilizers", "library.")
	f.lib_org = section(&f, f.library, "organic_fertilizers", "library.")

	// run
	run_s := section(&f, doc, "run")
	check_keys(&f, run_s, {"start", "end", "debug"}, "run")
	if dbg := jx.get(run_s, "debug"); !jx.is_null(dbg) {
		jx.obj_put(&sim, "debug?", dbg)
	}

	// climate
	climate := section(&f, doc, "climate")
	check_keys(&f, climate, {"files", "csv", "data", "capnp"}, "climate")
	if !jx.is_null(jx.get(climate, "data")) || !jx.is_null(jx.get(climate, "capnp")) {
		tl.append_error(&errs, "format 2: climate \"data\" and \"capnp\" aren't supported yet - use \"files\"")
	}
	files := jx.get(climate, "files")
	if jx.is_array(files) && len(jx.array_items(files)) == 1 {
		jx.obj_put(&sim, "climate.csv", jx.array_items(files)[0])
	} else if !jx.is_null(files) {
		jx.obj_put(&sim, "climate.csv", files)
	}
	csvos := translate(&f, jx.get(climate, "csv"), .Csv_Options, "climate.csv", {"columns"})
	csvo, _ := csvos.(jx.Object)
	if csvo == nil {
		csvo = make(jx.Object, 0, a)
	}
	if cols := jx.get(jx.get(climate, "csv"), "columns"); !jx.is_null(cols) {
		jx.obj_set(&csvo, "header-to-acd-names", climate_columns_to_old(&f, cols), a)
	}
	for k in ([]string{"start", "end"}) {
		if v := jx.get(run_s, k); !jx.is_null(v) {
			jx.obj_set(&csvo, k == "start" ? "start-date" : "end-date", v, a)
		}
	}
	jx.obj_put(&sim, "climate.csv-options", jx.Value(csvo))

	// site
	site_s := section(&f, doc, "site")
	gwi := jx.get(site_s, "groundwater_information")
	site_params := translate(&f, site_s, .Site, "site", {"groundwater_information"})
	jx.obj_put(&site, "SiteParameters", site_params)
	if !jx.is_null(gwi) {
		jx.obj_put(&site, "groundwaterInformation", gwi)
	}
	// the simulation's layers: once, in the site (today read from both)
	for k in ([]string{"LayerThickness", "NumberOfLayers"}) {
		if v := jx.get(site_params, k); !jx.is_null(v) {
			jx.obj_put(&sim, k, v)
		}
	}

	// parameters
	params := section(&f, doc, "parameters")
	check_keys(
		&f,
		params,
		{"simulation", "crop", "environment", "soil_moisture", "soil_organic", "soil_temperature", "soil_transport"},
		"parameters",
	)
	simp := param_set(&f, jx.get(params, "simulation"), .Simulation, "parameters.simulation")
	if jx.is_object(simp) {
		for m in jx.object_items(simp) {
			jx.obj_set(&sim, m.key, m.value, a)
		}
	} else if !jx.is_null(simp) {
		tl.append_error(&errs, "format 2: parameters.simulation must be an object")
	}
	put_set :: proc(f: ^F2, to: ^jx.Object, key: string, v: jx.Value, kind: nm.Names_Kind, where_: string) {
		if !jx.is_null(v) {
			jx.obj_put(to, key, param_set(f, v, kind, where_))
		}
	}
	put_set(&f, &crop, "CropParameters", jx.get(params, "crop"), .Crop_Module, "parameters.crop")
	put_set(&f, &site, "EnvironmentParameters", jx.get(params, "environment"), .Environment, "parameters.environment")
	put_set(&f, &site, "SoilMoistureParameters", jx.get(params, "soil_moisture"), .Soil_Moisture, "parameters.soil_moisture")
	put_set(&f, &site, "SoilOrganicParameters", jx.get(params, "soil_organic"), .Soil_Organic, "parameters.soil_organic")
	put_set(&f, &site, "SoilTemperatureParameters", jx.get(params, "soil_temperature"), .Soil_Temperature, "parameters.soil_temperature")
	put_set(&f, &site, "SoilTransportParameters", jx.get(params, "soil_transport"), .Soil_Transport, "parameters.soil_transport")

	// modules
	if mods := section(&f, doc, "modules"); !jx.is_null(mods) {
		jx.obj_set(&sim, "Modules", translate(&f, mods, .Modules, "modules"), a)
	}

	// rotation(s)
	if rot := section(&f, doc, "rotation"); !jx.is_null(rot) {
		jx.obj_put(&crop, "cropRotation", rotation_to_old(&f, rot, "rotation"))
	}
	if rots := section(&f, doc, "rotations"); !jx.is_null(rots) {
		out := make(jx.Array, 0, a)
		for r, i in jx.array_items(rots) {
			where_ := fmt.aprintf("rotations[%d]", i, allocator = a)
			check_keys(&f, r, {"start", "end", "rotation"}, where_)
			o := make(jx.Object, 0, a)
			for k in ([]string{"start", "end"}) {
				if v := jx.get(r, k); !jx.is_null(v) {
					jx.obj_put(&o, k, v)
				}
			}
			jx.obj_put(&o, "cropRotation", rotation_to_old(&f, jx.get(r, "rotation"), where_))
			append(&out, jx.Value(o))
		}
		jx.obj_put(&crop, "cropRotations", jx.Value(out))
	}

	// output
	if out := section(&f, doc, "output"); !jx.is_null(out) {
		jx.obj_put(&sim, "output", output_to_old(&f, out))
	}

	old = {jx.Value(sim), jx.Value(crop), jx.Value(site)}
	return
}

// ---------------------------------------------------------------------------
// sections, keys, names

// doc[key], or the file it includes ({"include": "file.jsonc"}, relative to
// the document)
@(private = "file")
section :: proc(f: ^F2, doc: jx.Value, key: string, prefix := "") -> jx.Value {
	v := jx.get(doc, key)
	inc, is_inc := include_only(v)
	if !is_inc {
		return v
	}
	path := inc
	if !tl.is_absolute_path(path) {
		path = strings.concatenate({f.dir, path}, f.a)
	}
	r := jx.read_and_parse_json_file(path, f.a)
	if tl.failure(r.errs) {
		tl.append_errors(f.errs, r.errs)
		tl.append_errorf(f.errs, "format 2: %s%s: couldn't read the include '%s'", prefix, key, path)
		return nil
	}
	return r.result
}

// {"include": "path"} and nothing else (but x-* keys)
@(private = "file")
include_only :: proc(v: jx.Value) -> (path: string, ok: bool) {
	o, is_obj := v.(jx.Object)
	if !is_obj {
		return
	}
	for m in o {
		if m.key == "include" {
			path, ok = m.value.(jx.String)
		} else if !strings.has_prefix(m.key, "x-") {
			return "", false
		}
	}
	return
}

// the keys of a structure (not a parameter set): unknown ones are errors
@(private = "file")
check_keys :: proc(f: ^F2, v: jx.Value, known: []string, where_: string) {
	for m in jx.object_items(v) {
		if strings.has_prefix(m.key, "x-") || slice_has(known, m.key) {
			continue
		}
		tl.append_errorf(
			f.errs,
			"format 2: %s: unknown key '%s'%s",
			where_ == "" ? "the document" : where_,
			m.key,
			did_you_mean(m.key, known, f.a),
		)
	}
}

@(private = "file")
slice_has :: proc(s: []string, k: string) -> bool {
	for x in s {
		if x == k {
			return true
		}
	}
	return false
}

// " - did you mean 'x'?" for the closest of `known`, if it's close
did_you_mean :: proc(key: string, known: []string, a: Allocator) -> string {
	best, best_d := "", max(int)
	lk := strings.to_lower(key, context.temp_allocator)
	for k in known {
		d := edit_distance(lk, strings.to_lower(k, context.temp_allocator))
		if d < best_d {
			best, best_d = k, d
		}
	}
	if best != "" && best_d <= max(2, len(key) / 3) {
		return fmt.aprintf(" - did you mean '%s'?", best, allocator = a)
	}
	return ""
}

@(private = "file")
edit_distance :: proc(a, b: string) -> int {
	prev := make([]int, len(b) + 1, context.temp_allocator)
	cur := make([]int, len(b) + 1, context.temp_allocator)
	for j in 0 ..= len(b) {
		prev[j] = j
	}
	for i in 1 ..= len(a) {
		cur[0] = i
		for j in 1 ..= len(b) {
			cost := a[i - 1] == b[j - 1] ? 0 : 1
			cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
		}
		prev, cur = cur, prev
	}
	return prev[len(b)]
}

// the old name for a new one (the first of the kind's names), or for an old
// one (with a warning); "" for an unknown key
@(private = "file")
old_name :: proc(f: ^F2, kind: nm.Names_Kind, key: string, where_: string) -> (old: string, sub: nm.Names_Kind) {
	names := nm.names_of(kind)
	for n in names {
		if n.new == key {
			return n.old, n.sub
		}
	}
	for n in names {
		if n.old == key {
			tl.append_warningf(f.errs, "format 2: %s: '%s' is the old name of '%s'", where_, key, n.new)
			return n.old, n.sub
		}
	}
	news := make([dynamic]string, 0, len(names), context.temp_allocator)
	for n in names {
		append(&news, n.new)
	}
	tl.append_errorf(f.errs, "format 2: %s: unknown key '%s'%s", where_, key, did_you_mean(key, news[:], f.a))
	return "", .None
}

// An object of `kind` with the old names; nested objects of a sub-kind are
// parameter sets themselves. `skip`: keys the caller handles.
@(private = "file")
translate :: proc(f: ^F2, v: jx.Value, kind: nm.Names_Kind, where_: string, skip: []string = nil) -> jx.Value {
	o, ok := v.(jx.Object)
	if !ok {
		return v
	}
	out := make(jx.Object, 0, len(o), f.a)
	for m in o {
		if strings.has_prefix(m.key, "x-") || slice_has(skip, m.key) {
			continue
		}
		old, sub := old_name(f, kind, m.key, where_)
		if old == "" {
			continue
		}
		if jx.obj_has(out, old) {
			tl.append_errorf(f.errs, "format 2: %s: '%s' given twice (new and old name)", where_, m.key)
			continue
		}
		val := m.value
		if sub != .None {
			sub_where := fmt.aprintf("%s.%s", where_, m.key, allocator = f.a)
			if arr, is_arr := val.(jx.Array); is_arr {
				items := make(jx.Array, 0, len(arr), f.a)
				for item in arr {
					append(&items, param_set(f, item, sub, sub_where))
				}
				val = jx.Value(items)
			} else {
				val = param_set(f, val, sub, sub_where)
			}
		}
		jx.obj_put(&out, old, val)
	}
	return jx.Value(out)
}

// A parameter set: an object, {"include": p}, {"include": p, "override": {...}},
// or - for fertilizers - a library id.
@(private = "file")
param_set :: proc(f: ^F2, v: jx.Value, kind: nm.Names_Kind, where_: string) -> jx.Value {
	#partial switch x in v {
	case jx.String:
		#partial switch kind {
		case .Mineral_Fertilizer:
			return library_entry(f, f.lib_min, string(x), .Mineral_Fertilizer, "library.mineral_fertilizers", where_)
		case .Organic_Fertilizer:
			return library_entry(f, f.lib_org, string(x), .Organic_Fertilizer, "library.organic_fertilizers", where_)
		}
		return v
	case jx.Object:
		inc := jx.get(v, "include")
		if jx.is_null(inc) {
			if !jx.is_null(jx.get(v, "sha256")) {
				tl.append_errorf(f.errs, "format 2: %s: \"sha256\" isn't supported yet", where_)
			}
			return translate(f, v, kind, where_)
		}
		for m in x {
			if m.key != "include" && m.key != "override" && !strings.has_prefix(m.key, "x-") {
				tl.append_errorf(
					f.errs,
					"format 2: %s: next to \"include\" only \"override\", not '%s'",
					where_,
					m.key,
				)
			}
		}
		from_file := jx.Value(jx.arr(f.a, jx.s("include-from-file", f.a), inc))
		over := jx.get(v, "override")
		if jx.is_null(over) {
			return from_file
		}
		o := make(jx.Object, 0, f.a)
		jx.obj_put(&o, "=", from_file)
		for m in jx.object_items(translate(f, over, kind, fmt.aprintf("%s.override", where_, allocator = f.a))) {
			jx.obj_put(&o, m.key, m.value)
		}
		return jx.Value(o)
	}
	return v
}

@(private = "file")
library_entry :: proc(
	f: ^F2,
	lib: jx.Value,
	id: string,
	kind: nm.Names_Kind,
	lib_name: string,
	where_: string,
) -> jx.Value {
	e := jx.get(lib, id)
	if jx.is_null(e) {
		keys := jx.object_keys_sorted(lib, context.temp_allocator)
		tl.append_errorf(
			f.errs,
			"format 2: %s: '%s' isn't in %s%s",
			where_,
			id,
			lib_name,
			did_you_mean(id, keys, f.a),
		)
		return nil
	}
	return param_set(f, e, kind, fmt.aprintf("%s.%s", lib_name, id, allocator = f.a))
}

// ---------------------------------------------------------------------------
// crops, rotations, worksteps

// a crop (library entry or inline): {is_winter_crop, is_perennial_crop,
// species, cultivar, residue, perennial: {species, cultivar}} -> the old
// {"is-winter-crop", "cropParams": {...}, "residueParams", "perennialCropParams"}
@(private = "file")
crop_to_old :: proc(f: ^F2, v: jx.Value, where_: string) -> jx.Value {
	if id, is_id := v.(jx.String); is_id {
		e := jx.get(f.lib_crops, string(id))
		if jx.is_null(e) {
			keys := jx.object_keys_sorted(f.lib_crops, context.temp_allocator)
			tl.append_errorf(f.errs, "format 2: %s: crop '%s' isn't in library.crops%s", where_, string(id), did_you_mean(string(id), keys, f.a))
			return nil
		}
		return crop_to_old(f, e, fmt.aprintf("library.crops.%s", string(id), allocator = f.a))
	}
	if !jx.is_object(v) {
		tl.append_errorf(f.errs, "format 2: %s: a crop is a library id or an object", where_)
		return nil
	}
	check_keys(
		f,
		v,
		{"is_winter_crop", "is_perennial_crop", "species", "cultivar", "residue", "perennial"},
		where_,
	)
	o := make(jx.Object, 0, f.a)
	if w := jx.get(v, "is_winter_crop"); !jx.is_null(w) {
		jx.obj_put(&o, "is-winter-crop", w)
	}
	if p := jx.get(v, "is_perennial_crop"); !jx.is_null(p) {
		jx.obj_put(&o, "is-perennial-crop", p)
	}
	sw := fmt.aprintf("%s.species", where_, allocator = f.a)
	cw := fmt.aprintf("%s.cultivar", where_, allocator = f.a)
	jx.obj_put(&o, "cropParams", jx.Value(jx.obj(f.a,
		{"species", param_set(f, jx.get(v, "species"), .Species, sw)},
		{"cultivar", param_set(f, jx.get(v, "cultivar"), .Cultivar, cw)},
	)))
	if per := jx.get(v, "perennial"); !jx.is_null(per) {
		check_keys(f, per, {"species", "cultivar"}, fmt.aprintf("%s.perennial", where_, allocator = f.a))
		jx.obj_put(&o, "perennialCropParams", jx.Value(jx.obj(f.a,
			{"species", param_set(f, jx.get(per, "species"), .Species, sw)},
			{"cultivar", param_set(f, jx.get(per, "cultivar"), .Cultivar, cw)},
		)))
	}
	if r := jx.get(v, "residue"); !jx.is_null(r) {
		jx.obj_put(&o, "residueParams", param_set(f, r, .Crop_Residue, fmt.aprintf("%s.residue", where_, allocator = f.a)))
	}
	return jx.Value(o)
}

@(private = "file")
rotation_to_old :: proc(f: ^F2, rot: jx.Value, where_: string) -> jx.Value {
	if !jx.is_array(rot) {
		tl.append_errorf(f.errs, "format 2: %s must be a list of cultivation methods", where_)
		return nil
	}
	out := make(jx.Array, 0, f.a)
	for cm, i in jx.array_items(rot) {
		cm_where := fmt.aprintf("%s[%d]", where_, i, allocator = f.a)
		o := translate(f, cm, .Cultivation_Method, cm_where, {"worksteps"}).(jx.Object)
		wss := make(jx.Array, 0, f.a)
		for ws, k in jx.array_items(jx.get(cm, "worksteps")) {
			append(&wss, workstep_to_old(f, ws, fmt.aprintf("%s.worksteps[%d]", cm_where, k, allocator = f.a)))
		}
		jx.obj_put(&o, "worksteps", jx.Value(wss))
		append(&out, jx.Value(o))
	}
	return jx.Value(out)
}

@(private = "file")
workstep_kind :: proc(type: string) -> nm.Names_Kind {
	switch type {
	case "Sowing", "Seed":
		return .Sowing
	case "Transplant":
		return .Transplant
	case "AutomaticSowing":
		return .Automatic_Sowing
	case "Harvest":
		return .Harvest
	case "AutomaticHarvest":
		return .Automatic_Harvest
	case "Cutting":
		return .Cutting
	case "MineralFertilization", "MineralFertiliserApplication":
		return .Mineral_Fertilization
	case "NDemandFertilization":
		return .N_Demand_Fertilization
	case "OrganicFertilization", "OrganicFertiliserApplication":
		return .Organic_Fertilization
	case "Tillage", "TillageApplication":
		return .Tillage
	case "Irrigation", "IrrigationApplication":
		return .Irrigation_Workstep
	case "AutomaticIrrigation":
		return .Automatic_Irrigation
	case "SetValue":
		return .Set_Value
	}
	return .None
}

@(private = "file")
workstep_to_old :: proc(f: ^F2, ws: jx.Value, where_: string) -> jx.Value {
	type := jx.string_value_of(jx.get(ws, "type"))
	kind := workstep_kind(type)
	if kind == .None {
		tl.append_errorf(f.errs, "format 2: %s: unknown workstep type '%s'", where_, type)
		return ws
	}
	out := make(jx.Object, 0, f.a)
	for m in jx.object_items(ws) {
		if strings.has_prefix(m.key, "x-") {
			continue
		}
		switch m.key {
		case "type":
			jx.obj_put(&out, "type", m.value)
			continue
		case "crop":
			if kind == .Sowing || kind == .Transplant || kind == .Automatic_Sowing {
				jx.obj_put(&out, "crop", crop_to_old(f, m.value, fmt.aprintf("%s.crop", where_, allocator = f.a)))
				continue
			}
		case "partition":
			if kind == .Mineral_Fertilization || kind == .N_Demand_Fertilization {
				jx.obj_put(&out, "partition", param_set(f, m.value, .Mineral_Fertilizer, fmt.aprintf("%s.partition", where_, allocator = f.a)))
				continue
			}
		case "parameters":
			#partial switch kind {
			case .Organic_Fertilization:
				jx.obj_put(&out, "parameters", param_set(f, m.value, .Organic_Fertilizer, fmt.aprintf("%s.parameters", where_, allocator = f.a)))
				continue
			case .Irrigation_Workstep:
				jx.obj_put(&out, "parameters", param_set(f, m.value, .Irrigation, fmt.aprintf("%s.parameters", where_, allocator = f.a)))
				continue
			case .Automatic_Irrigation:
				jx.obj_put(&out, "parameters", param_set(f, m.value, .Auto_Irrigation, fmt.aprintf("%s.parameters", where_, allocator = f.a)))
				continue
			}
		}
		// the workstep's own keys, then the common ones
		old, sub := workstep_old_name(f, kind, m.key, where_)
		if old == "" {
			continue
		}
		val := m.value
		if sub != .None {
			val = param_set(f, val, sub, fmt.aprintf("%s.%s", where_, m.key, allocator = f.a))
		}
		jx.obj_put(&out, old, val)
	}
	return jx.Value(out)
}

@(private = "file")
workstep_old_name :: proc(f: ^F2, kind: nm.Names_Kind, key: string, where_: string) -> (string, nm.Names_Kind) {
	for k in ([]nm.Names_Kind{kind, .Workstep}) {
		for n in nm.names_of(k) {
			if n.new == key {
				return n.old, n.sub
			}
		}
	}
	for k in ([]nm.Names_Kind{kind, .Workstep}) {
		for n in nm.names_of(k) {
			if n.old == key {
				tl.append_warningf(f.errs, "format 2: %s: '%s' is the old name of '%s'", where_, key, n.new)
				return n.old, n.sub
			}
		}
	}
	news := make([dynamic]string, 0, context.temp_allocator)
	for k in ([]nm.Names_Kind{kind, .Workstep}) {
		for n in nm.names_of(k) {
			append(&news, n.new)
		}
	}
	append(&news, "type")
	tl.append_errorf(f.errs, "format 2: %s: unknown key '%s'%s", where_, key, did_you_mean(key, news[:], f.a))
	return "", .None
}

// ---------------------------------------------------------------------------
// climate columns, output

// columns, keyed by MONICA's element -> the old header-to-acd-names, keyed by
// the file's header
@(private = "file")
climate_columns_to_old :: proc(f: ^F2, cols: jx.Value) -> jx.Value {
	out := make(jx.Object, 0, f.a)
	for m in jx.object_items(cols) {
		if strings.has_prefix(m.key, "x-") {
			continue
		}
		where_ := fmt.aprintf("climate.csv.columns.%s", m.key, allocator = f.a)
		target := m.key
		header := target
		spec: jx.Object
		#partial switch v in m.value {
		case jx.String:
			header = string(v)
		case jx.Object:
			check_keys(f, m.value, {"from", "unit", "calc", "pattern", "value"}, where_)
			from := jx.get(m.value, "from")
			// a new column: a constant, or a calc with its start value first
			// (["tmin", ["+", "tmax"]]); a calc of only [op, operand] steps
			// converts the column of the same name (or "from")
			calc := jx.array_items(jx.get(m.value, "calc"))
			if !jx.is_null(jx.get(m.value, "value")) || (len(calc) > 0 && !jx.is_array(calc[0])) {
				tl.append_errorf(f.errs, "format 2: %s: new columns (without \"from\") aren't supported yet", where_)
				continue
			}
			if jx.is_string(from) {
				header = jx.string_value_of(from)
			}
			spec = make(jx.Object, 0, f.a)
			pattern := jx.get(m.value, "pattern")
			jx.obj_put(&spec, "name", jx.s(jx.is_null(pattern) ? target : "pattern-date", f.a))
			for k in ([]string{"unit", "calc", "pattern"}) {
				if x := jx.get(m.value, k); !jx.is_null(x) {
					jx.obj_put(&spec, k, x)
				}
			}
		case:
			tl.append_errorf(f.errs, "format 2: %s: a column is the file's header or an object", where_)
			continue
		}
		if jx.obj_has(out, header) {
			tl.append_errorf(f.errs, "format 2: %s: the column '%s' for two elements isn't supported yet", where_, header)
			continue
		}
		jx.obj_put(&out, header, spec != nil ? jx.Value(spec) : jx.s(target, f.a))
	}
	return jx.Value(out)
}

OUTPUT_CSV_NAMES :: [][2]string {
	{"include_header_row", "include-header-row"},
	{"include_units_row", "include-units-row"},
	{"include_aggregation_rows", "include-aggregation-rows"},
	{"separator", "csv-separator"},
	{"precision", "precision"},
}

@(private = "file")
output_to_old :: proc(f: ^F2, out: jx.Value) -> jx.Value {
	check_keys(
		f,
		out,
		{"write_file", "file", "file_per_event", "obj_outputs", "csv", "events", "use_legacy_output_fns"},
		"output",
	)
	o := make(jx.Object, 0, f.a)
	// written when there is a file to write to (unless "write_file": false)
	write_file := jx.get(out, "write_file")
	jx.obj_put(&o, "write-file?", jx.is_null(write_file) ? jx.b(jx.is_string(jx.get(out, "file"))) : write_file)
	if file := jx.get(out, "file"); jx.is_string(file) {
		p := jx.string_value_of(file)
		if !tl.is_absolute_path(p) {
			p = strings.concatenate({f.dir, p}, f.a)
		}
		dir, name := tl.split_path_to_file(p, f.a)
		dir = strings.trim_right(dir, "/\\")
		jx.obj_put(&o, "path-to-output", jx.s(dir == "" ? "." : dir, f.a))
		jx.obj_put(&o, "file-name", jx.s(name, f.a))
	}
	if jx.bool_value_of(jx.get(out, "file_per_event")) {
		tl.append_error(f.errs, "format 2: output.file_per_event isn't supported yet - use monica-run -m")
	}
	if v := jx.get(out, "obj_outputs"); !jx.is_null(v) {
		jx.obj_put(&o, "obj-outputs", v)
	}
	if v := jx.get(out, "use_legacy_output_fns"); !jx.is_null(v) {
		jx.obj_put(&o, "use-legacy-output-fns?", v)
	}
	// the CSV: "," with a header and a units row, unless said otherwise
	{
		csv := jx.get(out, "csv")
		c := make(jx.Object, 0, f.a)
		jx.obj_put(&c, "include-header-row", jx.b(true))
		jx.obj_put(&c, "include-units-row", jx.b(true))
		jx.obj_put(&c, "include-aggregation-rows", jx.b(false))
		jx.obj_put(&c, "csv-separator", jx.s(",", f.a))
		known := make([dynamic]string, 0, context.temp_allocator)
		for n in OUTPUT_CSV_NAMES {
			append(&known, n[0])
		}
		check_keys(f, csv, known[:], "output.csv")
		for n in OUTPUT_CSV_NAMES {
			if v := jx.get(csv, n[0]); !jx.is_null(v) {
				jx.obj_set(&c, n[1], v, f.a)
			}
		}
		jx.obj_put(&o, "csv-options", jx.Value(c))
	}
	if evs := jx.get(out, "events"); !jx.is_null(evs) {
		flat := make(jx.Array, 0, f.a)
		for e, i in jx.array_items(evs) {
			where_ := fmt.aprintf("output.events[%d]", i, allocator = f.a)
			check_keys(f, e, {"event", "columns", "file"}, where_)
			if !jx.is_null(jx.get(e, "file")) {
				tl.append_errorf(f.errs, "format 2: %s: a \"file\" per event isn't supported yet", where_)
			}
			append(&flat, jx.get(e, "event"))
			append(&flat, jx.get(e, "columns"))
		}
		jx.obj_put(&o, "events", jx.Value(flat))
	}
	return jx.Value(o)
}
