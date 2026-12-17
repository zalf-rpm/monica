// Format 2 (docs/format2/README.md): a document -> the env MONICA runs.
//
// The env is the same document, resolved: sections from their files, every
// parameter set an object (its include read, its override applied), library
// ids replaced by the entries, the output's defaults filled in, paths relative
// to the document made usable from anywhere - in the same structure and with
// the same (new) names, so what a script changes in the env it finds in the
// file. env_merge (run_monica.odin) reads it; today's files and env requests
// are converted to format 2 first (format2_convert.odin, old_env_to_format2).
//
// The names: monica/names. A key of the document is its new name, or - with a
// warning - its old one; anything else is an error with the closest known
// name. "x-..." keys are left out everywhere. Included parameter files (today
// monica-parameters, in the old names, with "=", "include-from-file" and the
// other reference functions) are read as they are and renamed, without
// warnings.
//
// A server's request may give parameter sets by content hash ({"sha256": ...},
// set_cache.odin); the server's sets come with `sets`.
//
// Cap'n Proto sturdy refs (climate.capnp, site.soil_profile "capnp://..."):
// kept as they are, read by a program that can (sturdy_refs.odin).
package run

import mio "../io"
import nm "../names"
import "core:fmt"
import "core:strings"
import jx "../../support/jsonx"
import tl "../../support/tools"

FORMAT2 :: "monica/2"

// The structure's keys (format2_schema.odin writes the same)
F2_TOP_KEYS :: []string {
	"format", "include_base_path", "run", "climate", "site", "parameters", "library",
	"rotation", "rotations", "modules", "output", "intercrops", "custom_id", "shared_id",
}
F2_LIBRARY_KEYS :: []string{"crops", "mineral_fertilizers", "organic_fertilizers", "outputs"}
F2_RUN_KEYS :: []string{"start", "end"}
F2_CLIMATE_KEYS :: []string {
	"files", "csv", "data", "text", "capnp", "annual_average_temperature",
	"annual_temperature_amplitude",
}
F2_ROTATIONS_KEYS :: []string{"start", "end", "rotation"}
F2_INTERCROP_KEYS :: []string{"rotation", "rotations", "output"}
F2_CROP_KEYS :: []string{"is_winter_crop", "is_perennial_crop", "species", "cultivar", "residue", "perennial_phase"}
F2_COLUMN_KEYS :: []string{"from", "unit", "calc", "pattern", "value"}
F2_OUTPUT_KEYS :: []string{"write_file", "file", "file_per_event", "rows_as_objects", "csv", "events"}
F2_EVENT_KEYS :: []string{"event", "columns", "file", "name"}
// an entry of output.events that is a shortcut: {"include": ...} and what
// replaces the shortcut's own
F2_EVENT_INCLUDE_KEYS :: []string{"include", "event", "file", "name"}
// A set a document leaves out is the struct's defaults, which are MONICA's
// general parameters (monica-parameters/general/*.json,
// tests/general_defaults_test.odin) - nothing is read for it.
F2_PARAMS :: [?]struct {
	key:  string,
	kind: nm.Names_Kind,
} {
	{"simulation", .Simulation},
	{"crop_module", .Crop_Module},
	{"environment", .Environment},
	{"soil_moisture", .Soil_Moisture},
	{"soil_organic", .Soil_Organic},
	{"soil_temperature", .Soil_Temperature},
	{"soil_transport", .Soil_Transport},
}

@(private = "file")
F2 :: struct {
	errs:      ^tl.Errors,
	a:         Allocator,
	dir:       string, // the document's directory, "" or ending in '/'
	base_path: string, // include_base_path, env vars replaced
	lib_crops: jx.Value, // the library's sections, as written
	lib_min:   jx.Value,
	lib_org:   jx.Value,
	resolved:  map[string]jx.Value, // "crops/WW" -> the entry, resolved
	sets:      ^Request_Sets, // a server's sets by hash; nil: none
}

is_format2 :: proc(doc: jx.Value) -> bool {
	return jx.string_value_of(jx.get(doc, "format")) == FORMAT2
}

// `dir`: the document's directory ("" or ending in a separator), for section
// includes and relative paths (climate files, the output file).
format2_resolve :: proc(
	doc: jx.Value,
	dir: string,
	allocator := context.allocator,
	sets: ^Request_Sets = nil,
) -> (
	env: jx.Value,
	errs: tl.Errors,
) {
	a := allocator
	errs = tl.make_errors(a)
	f := F2 {
		errs     = &errs,
		a        = a,
		dir      = dir,
		resolved = make(map[string]jx.Value, allocator = a),
		sets     = sets,
	}

	if !jx.is_object(doc) {
		tl.append_error(&errs, "format 2: the document isn't an object")
		return
	}
	if !is_format2(doc) {
		tl.append_errorf(&errs, "format 2: \"format\" must be \"%s\"", FORMAT2)
		return
	}

	check_keys(&f, doc, F2_TOP_KEYS, "")

	out := make(jx.Object, 0, a)
	jx.obj_put(&out, "format", jx.s(FORMAT2, a))

	base := jx.string_value_key_d(doc, "include_base_path", "${MONICA_PARAMETERS}/")
	f.base_path = tl.replace_env_vars(base, a)
	// a relative include_base_path is relative to the document, as every
	// other path in it (one from an environment variable: as that says)
	if !tl.is_absolute_path(f.base_path) && !strings.contains(base, "${") {
		f.base_path = strings.concatenate({f.dir, f.base_path}, a)
	}
	jx.obj_put(&out, "include_base_path", jx.s(base, a))

	// the library first: the rest refers to it (only what is used is read)
	library := section(&f, doc, "library")
	check_keys(&f, library, F2_LIBRARY_KEYS, "library")
	f.lib_crops = section(&f, library, "crops", "library.")
	f.lib_min = section(&f, library, "mineral_fertilizers", "library.")
	f.lib_org = section(&f, library, "organic_fertilizers", "library.")
	// the output definitions: kept (as one object), the run reads them
	// (MONICA 3's names stay an include: [{"include": "monica:monica3"}, defs])
	if outs, monica3 := library_outputs(&f, library); outs != nil || monica3 {
		v := outs != nil ? outs : jx.Value(make(jx.Object, 0, a))
		if monica3 {
			v = jx.arr(a, monica3_include(a), v)
		}
		jx.obj_put(&out, "library", jx.obj(a, {"outputs", v}))
	}

	// run
	run_s := section(&f, doc, "run")
	check_keys(&f, run_s, F2_RUN_KEYS, "run")
	jx.obj_put(&out, "run", without_x(&f, run_s))

	// climate
	climate := section(&f, doc, "climate")
	check_keys(&f, climate, F2_CLIMATE_KEYS, "climate")
	{
		c := make(jx.Object, 0, a)
		// sturdy refs to TimeSeries services: a list
		if srs := jx.get(climate, "capnp"); !jx.is_null(srs) {
			if jx.is_string(srs) {
				srs = jx.Value(jx.arr(a, srs))
			}
			ok := jx.is_array(srs)
			for sr in jx.array_items(srs) {
				ok &&= is_sturdy_ref(jx.string_value_of(sr))
			}
			if ok {
				jx.obj_put(&c, "capnp", srs)
			} else {
				tl.append_error(&errs, "format 2: climate.capnp is a sturdy ref (\"capnp://...\") or a list of them")
			}
		}
		files := jx.get(climate, "files")
		if jx.is_string(files) {
			files = jx.Value(jx.arr(a, files))
		}
		if jx.is_array(files) {
			ps := make(jx.Array, 0, a)
			for p in jx.array_items(files) {
				append(&ps, jx.s(relative_to(&f, jx.string_value_of(p)), a))
			}
			jx.obj_put(&c, "files", jx.Value(ps))
		} else if !jx.is_null(files) {
			tl.append_error(&errs, "format 2: climate.files is a path or a list of paths")
		}
		csv := jx.get(climate, "csv")
		csvo := translate(&f, csv, .Csv_Options, "climate.csv", {"columns"})
		if cols := jx.get(csv, "columns"); !jx.is_null(cols) {
			o, _ := csvo.(jx.Object)
			jx.obj_put(&o, "columns", climate_columns(&f, cols))
			csvo = jx.Value(o)
		}
		if !jx.is_null(csvo) {
			jx.obj_put(&c, "csv", csvo)
		}
		for k in ([]string{"data", "text", "annual_average_temperature", "annual_temperature_amplitude"}) {
			if v := jx.get(climate, k); !jx.is_null(v) {
				jx.obj_put(&c, k, v)
			}
		}
		jx.obj_put(&out, "climate", jx.Value(c))
	}

	// site
	site_s := section(&f, doc, "site")
	site := translate(&f, site_s, .Site, "site", {"groundwater_information"})
	if gwi := jx.get(site_s, "groundwater_information"); !jx.is_null(gwi) {
		// {"depths": {"1991-01-01": 1.2, ...}} [m]
		check_keys(&f, gwi, {"depths"}, "site.groundwater_information")
		if !jx.is_object(jx.get(gwi, "depths")) {
			tl.append_error(&errs, "format 2: site.groundwater_information.depths: an object {\"date\": depth [m], ...}")
		}
		o, _ := site.(jx.Object)
		jx.obj_put(&o, "groundwater_information", without_x(&f, gwi))
		site = jx.Value(o)
	}
	jx.obj_put(&out, "site", site)

	// parameters
	params := section(&f, doc, "parameters")
	PARAMS := F2_PARAMS
	{
		known := make([dynamic]string, 0, len(PARAMS), context.temp_allocator)
		for p in PARAMS {
			append(&known, p.key)
		}
		// the crop module's parameters' old name
		if v := jx.get(params, "crop"); !jx.is_null(v) {
			tl.append_warning(&errs, "format 2: parameters: 'crop' is the old name of 'crop_module'")
			if jx.is_null(jx.get(params, "crop_module")) {
				o := make(jx.Object, 0, a)
				for m in jx.object_items(params) {
					append(&o, m.key == "crop" ? jx.Member{"crop_module", m.value} : m)
				}
				params = jx.Value(o)
			}
		}
		append(&known, "crop")
		check_keys(&f, params, known[:], "parameters")
		ps := make(jx.Object, 0, a)
		for p in PARAMS {
			if v := jx.get(params, p.key); !jx.is_null(v) {
				where_ := strings.concatenate({"parameters.", p.key}, a)
				set := param_set(&f, v, p.kind, where_)
				if !jx.is_object(set) && !is_hash_ref(v) {
					tl.append_errorf(&errs, "format 2: %s must be a parameter set (an object)", where_)
				}
				jx.obj_put(&ps, p.key, set)
			}
		}
		jx.obj_put(&out, "parameters", jx.Value(ps))
	}

	// modules
	if mods := section(&f, doc, "modules"); !jx.is_null(mods) {
		jx.obj_put(&out, "modules", translate(&f, mods, .Modules, "modules"))
	}

	// rotation(s)
	rotations_into(&f, &out, doc, "")

	// output
	output_files := make(map[string]string, allocator = context.temp_allocator) // file -> where
	jx.obj_put(&out, "output", output(&f, section(&f, doc, "output"), "output", &output_files))

	// intercrops: the crops grown together with the one above, each with its
	// rotation(s) and its output (docs/intercropping.md)
	if ics := section(&f, doc, "intercrops"); !jx.is_null(ics) {
		if !jx.is_array(ics) {
			tl.append_error(&errs, "format 2: intercrops: a list of {\"rotation\" or \"rotations\", \"output\"}")
		}
		list := make(jx.Array, 0, a)
		for ic, i in jx.array_items(ics) {
			where_ := fmt.aprintf("intercrops[%d]", i, allocator = a)
			check_keys(&f, ic, F2_INTERCROP_KEYS, where_)
			o := make(jx.Object, 0, a)
			rotations_into(&f, &o, ic, strings.concatenate({where_, "."}, a))
			if jx.is_null(jx.get(jx.Value(o), "rotation")) && jx.is_null(jx.get(jx.Value(o), "rotations")) {
				tl.append_errorf(&errs, "format 2: %s: a rotation or rotations", where_)
			}
			jx.obj_put(&o, "output", output(&f, section(&f, ic, "output", strings.concatenate({where_, "."}, a)), strings.concatenate({where_, ".output"}, a), &output_files))
			append(&list, jx.Value(o))
		}
		jx.obj_put(&out, "intercrops", jx.Value(list))
	}

	// the request's own (servers): kept, so a resolved document is a request too
	for k in ([]string{"custom_id", "shared_id"}) {
		if v := jx.get(doc, k); !jx.is_null(v) {
			jx.obj_put(&out, k, v)
		}
	}

	env = jx.Value(out)
	return
}

// The rotation(s) of `from` (the document, an intercrop) into `out`; prefix:
// where `from` is ("" or "intercrops[0].")
@(private = "file")
rotations_into :: proc(f: ^F2, out: ^jx.Object, from: jx.Value, prefix: string) {
	a := f.a
	if rot := section(f, from, "rotation", prefix); !jx.is_null(rot) {
		jx.obj_put(out, "rotation", rotation(f, rot, strings.concatenate({prefix, "rotation"}, a)))
	}
	if rots := section(f, from, "rotations", prefix); !jx.is_null(rots) {
		list := make(jx.Array, 0, a)
		for r, i in jx.array_items(rots) {
			where_ := fmt.aprintf("%srotations[%d]", prefix, i, allocator = a)
			check_keys(f, r, F2_ROTATIONS_KEYS, where_)
			o := make(jx.Object, 0, a)
			for k in ([]string{"start", "end"}) {
				if v := jx.get(r, k); !jx.is_null(v) {
					jx.obj_put(&o, k, v)
				}
			}
			jx.obj_put(&o, "rotation", rotation(f, jx.get(r, "rotation"), where_))
			append(&list, jx.Value(o))
		}
		jx.obj_put(out, "rotations", jx.Value(list))
	}
}

// library.outputs: name -> definition of an output (as a column object:
// "path", "calc", "unit", "round", ...). An object, a file
// ({"include": "my-outputs.jsonc"}, relative to the document), a set built
// into MONICA ({"include": "monica:icasa"}) or a list of them; a later
// definition of a name replaces an earlier one. nil: none. monica3: MONICA 3's
// names are on ({"include": "monica:monica3"}: not copied, a switch).
@(private = "file")
library_outputs :: proc(f: ^F2, library: jx.Value) -> (defs_: jx.Value, monica3: bool) {
	v := jx.get(library, "outputs")
	if inc, is_inc := include_only(v); !is_inc || !strings.has_prefix(inc, mio.BUILTIN_OUTPUT_SET_PREFIX) {
		v = section(f, library, "outputs", "library.") // a file
	}
	if jx.is_null(v) {
		return nil, false
	}
	parts := []jx.Value{v}
	if jx.is_array(v) {
		parts = jx.array_items(v)
	}
	defs := make(jx.Object, 0, f.a)
	for part, i in parts {
		where_ := jx.is_array(v) ? fmt.aprintf("library.outputs[%d]", i, allocator = f.a) : "library.outputs"
		d := part
		if inc, is_inc := include_only(part); is_inc && inc == MONICA3_OUTPUTS {
			monica3 = true
			continue
		} else if is_inc && strings.has_prefix(inc, mio.BUILTIN_OUTPUT_SET_PREFIX) {
			set, found := mio.builtin_output_set(inc[len(mio.BUILTIN_OUTPUT_SET_PREFIX):])
			if !found {
				tl.append_errorf(f.errs, "format 2: %s: no built-in output names '%s' (known: %s)", where_, inc, mio.BUILTIN_OUTPUT_SET_NAMES)
				continue
			}
			d = set
		} else if is_inc {
			path := relative_to(f, inc)
			r := jx.read_and_parse_json_file(path, f.a)
			if tl.failure(r.errs) {
				tl.append_errors(f.errs, r.errs)
				tl.append_errorf(f.errs, "format 2: %s: couldn't read the include '%s'", where_, path)
				continue
			}
			d = r.result
		}
		if !jx.is_object(d) {
			tl.append_errorf(f.errs, "format 2: %s: an object of output definitions (name -> {{\"path\": ..., ...}}), a file ({{\"include\": \"file\"}}) or a list of them", where_)
			continue
		}
		for m in jx.object_items(d) {
			if ignored_key(m.key) {
				continue
			}
			if msg := mio.output_definition_problem(m.value); msg != "" {
				tl.append_errorf(f.errs, "format 2: %s.%s: %s", where_, m.key, msg)
				continue
			}
			jx.obj_set(&defs, m.key, m.value, f.a)
		}
	}
	return len(defs) > 0 || !monica3 ? jx.Value(defs) : nil, monica3
}

MONICA3_OUTPUTS :: mio.BUILTIN_OUTPUT_SET_PREFIX + mio.BUILTIN_MONICA3_SET

monica3_include :: proc(a: Allocator) -> jx.Value {
	return jx.obj(a, {"include", jx.s(MONICA3_OUTPUTS, a)})
}

// A resolved library.outputs (format2_resolve): the definitions (an object)
// and whether MONICA 3's names are on ([{"include": "monica:monica3"}, defs]).
resolved_library_outputs :: proc(v: jx.Value) -> (defs: jx.Value, monica3: bool) {
	if !jx.is_array(v) {
		return v, false
	}
	for part in jx.array_items(v) {
		if inc, is_inc := include_only(part); is_inc && inc == MONICA3_OUTPUTS {
			monica3 = true
		} else if jx.is_object(part) {
			defs = part
		}
	}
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
	path := relative_to(f, inc)
	r := jx.read_and_parse_json_file(path, f.a)
	if tl.failure(r.errs) {
		tl.append_errors(f.errs, r.errs)
		tl.append_errorf(f.errs, "format 2: %s%s: couldn't read the include '%s'", prefix, key, path)
		return nil
	}
	return r.result
}

// a path relative to the document
@(private = "file")
relative_to :: proc(f: ^F2, p: string) -> string {
	if p == "" || tl.is_absolute_path(p) || strings.contains(p, "://") {
		return p
	}
	return strings.concatenate({f.dir, p}, f.a)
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
		} else if !ignored_key(m.key) {
			return "", false
		}
	}
	return
}

// the keys of a structure (not a parameter set): unknown ones are errors
@(private = "file")
check_keys :: proc(f: ^F2, v: jx.Value, known: []string, where_: string) {
	for m in jx.object_items(v) {
		if ignored_key(m.key) || slice_has(known, m.key) {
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

// the object without its x-* keys
@(private = "file")
without_x :: proc(f: ^F2, v: jx.Value) -> jx.Value {
	o, ok := v.(jx.Object)
	if !ok {
		return v
	}
	out := make(jx.Object, 0, len(o), f.a)
	for m in o {
		if !ignored_key(m.key) {
			append(&out, m)
		}
	}
	return jx.Value(out)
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

// The new name of a key of one of `kinds` (the first that has it), the kind
// of its value; an old name gives a warning, an unknown key an error ("").
@(private = "file")
name_of :: proc(
	f: ^F2,
	kinds: []nm.Names_Kind,
	key: string,
	where_: string,
	also: []string = nil,
) -> (
	new: string,
	sub: nm.Names_Kind,
) {
	for k in kinds {
		if n, sk, ok, is_old := nm.name_info(k, key); ok && !is_old {
			return n, sk
		}
	}
	for k in kinds {
		if n, sk, ok, _ := nm.name_info(k, key); ok {
			tl.append_warningf(f.errs, "format 2: %s: '%s' is the old name of '%s'", where_, key, n)
			return n, sk
		}
	}
	news := make([dynamic]string, 0, context.temp_allocator)
	for k in kinds {
		for n in nm.names_of(k) {
			append(&news, n.new)
		}
	}
	append(&news, ..also)
	tl.append_errorf(f.errs, "format 2: %s: unknown key '%s'%s", where_, key, did_you_mean(key, news[:], f.a))
	return "", .None
}

// An object of `kind` written in the document: the new names, nested objects
// of a sub-kind are parameter sets themselves. `skip`: keys the caller
// handles.
@(private = "file")
translate :: proc(f: ^F2, v: jx.Value, kind: nm.Names_Kind, where_: string, skip: []string = nil) -> jx.Value {
	o, ok := v.(jx.Object)
	if !ok {
		if !jx.is_null(v) {
			tl.append_errorf(f.errs, "format 2: %s must be an object", where_)
		}
		return nil
	}
	out := make(jx.Object, 0, len(o), f.a)
	for m in o {
		if ignored_key(m.key) || slice_has(skip, m.key) {
			continue
		}
		new, sub := name_of(f, {kind}, m.key, where_)
		if new == "" {
			continue
		}
		if jx.obj_has(out, new) {
			tl.append_errorf(f.errs, "format 2: %s: '%s' given twice (new and old name)", where_, new)
			continue
		}
		val := nm.old_value(kind, m.key, sub_value(f, m.value, sub, where_, m.key), f.a)
		if sub == .None {
			val = check_value(kind, new, val, where_, f.errs, f.a)
		}
		jx.obj_put(&out, new, val)
	}
	return jx.Value(out)
}

// a value of a key with a sub-kind: a parameter set (a list of them: each)
@(private = "file")
sub_value :: proc(f: ^F2, v: jx.Value, sub: nm.Names_Kind, where_, key: string) -> jx.Value {
	if sub == .None {
		return v
	}
	sub_where := fmt.aprintf("%s.%s", where_, key, allocator = f.a)
	v := v
	if is_hash_ref(v) {
		// a list of sets by hash (a soil profile); a set by hash: param_set
		cached, ok := by_hash(f, v, sub_where)
		if !ok {
			return nil
		}
		if !jx.is_array(cached) {
			return hashed_set(f, cached, jx.get(v, "override"), sub, sub_where)
		}
		if !jx.is_null(jx.get(v, "override")) {
			tl.append_errorf(f.errs, "format 2: %s: \"override\" is for a parameter set, not a list of them", sub_where)
		}
		v = cached
	} else if jx.is_array(v) {
		remember(f, v)
	}
	if arr, is_arr := v.(jx.Array); is_arr {
		items := make(jx.Array, 0, len(arr), f.a)
		for item, i in arr {
			append(&items, param_set(f, item, sub, fmt.aprintf("%s[%d]", sub_where, i, allocator = f.a)))
		}
		return jx.Value(items)
	}
	return param_set(f, v, sub, sub_where)
}

// A parameter set: an object, {"include": p}, {"include": p, "override": {...}},
// {"sha256": h} (with an "override" too: servers), or - for fertilizers - a
// library id. -> the object (new names).
@(private = "file")
param_set :: proc(f: ^F2, v: jx.Value, kind: nm.Names_Kind, where_: string) -> jx.Value {
	#partial switch x in v {
	case jx.String:
		#partial switch kind {
		case .Mineral_Fertilizer:
			return library_entry(f, f.lib_min, "mineral_fertilizers", string(x), kind, where_)
		case .Organic_Fertilizer:
			return library_entry(f, f.lib_org, "organic_fertilizers", string(x), kind, where_)
		}
		return v
	case jx.Object:
		inc := jx.get(v, "include")
		if is_hash_ref(v) {
			cached, ok := by_hash(f, v, where_)
			if !ok {
				return nil
			}
			return hashed_set(f, cached, jx.get(v, "override"), kind, where_)
		}
		if jx.is_null(inc) {
			remember(f, v)
			return translate(f, v, kind, where_)
		}
		for m in x {
			if m.key != "include" && m.key != "override" && !ignored_key(m.key) {
				tl.append_errorf(f.errs, "format 2: %s: next to \"include\" only \"override\", not '%s'", where_, m.key)
			}
		}
		base := include_set(f, jx.string_value_of(inc), kind, where_)
		over := jx.get(v, "override")
		if jx.is_null(over) {
			return base
		}
		return apply_override(kind, base, translate(f, over, kind, fmt.aprintf("%s.override", where_, allocator = f.a)), f.a)
	}
	return v
}

// {"sha256": ...}: a set (or a list of them) by its hash
@(private = "file")
is_hash_ref :: proc(v: jx.Value) -> bool {
	return jx.is_object(v) && !jx.is_null(jx.get(v, "sha256"))
}

// The set (or list of sets) a {"sha256": h} refers to, as it was sent - from
// the server's cache. Not there: an error, and h is one of the request's
// unknown hashes (the reply lists them).
@(private = "file")
by_hash :: proc(f: ^F2, v: jx.Value, where_: string) -> (cached: jx.Value, ok: bool) {
	for m in jx.object_items(v) {
		if m.key != "sha256" && m.key != "override" && !ignored_key(m.key) {
			tl.append_errorf(f.errs, "format 2: %s: next to \"sha256\" only \"override\", not '%s'", where_, m.key)
		}
	}
	h := jx.string_value_of(jx.get(v, "sha256"))
	if !is_set_hash(h) {
		tl.append_errorf(f.errs, "format 2: %s: \"sha256\" must be 64 lower case hex digits, not '%s'", where_, h)
		return nil, false
	}
	if f.sets == nil || f.sets.cache == nil {
		tl.append_errorf(f.errs, "format 2: %s: parameter sets by hash (\"sha256\") are for a server's requests", where_)
		return nil, false
	}
	if cached, ok = set_cache_get(f.sets.cache, h, f.a); ok {
		return
	}
	known := false
	for u in f.sets.unknown {
		known ||= u == h
	}
	if !known {
		append(&f.sets.unknown, strings.clone(h, f.a))
		tl.append_errorf(f.errs, "format 2: %s: this server has no parameter set with the sha256 %s (any more) - send it in full", where_, h)
	}
	return nil, false
}

// a set from the cache (as it was sent), with the request's override
@(private = "file")
hashed_set :: proc(f: ^F2, cached, over: jx.Value, kind: nm.Names_Kind, where_: string) -> jx.Value {
	if !jx.is_object(cached) {
		tl.append_errorf(f.errs, "format 2: %s: the sha256 is of a list of parameter sets, not of one", where_)
		return nil
	}
	base := translate(f, cached, kind, where_)
	if jx.is_null(over) {
		return base
	}
	return apply_override(kind, base, translate(f, over, kind, fmt.aprintf("%s.override", where_, allocator = f.a)), f.a)
}

// a set (or list of sets) sent in full: kept by its hash (servers)
@(private = "file")
remember :: proc(f: ^F2, v: jx.Value) {
	if f.sets == nil || f.sets.cache == nil {
		return
	}
	h, text := set_hash(v, f.a)
	set_cache_put(f.sets.cache, h, text)
}

// a parameter set from a file (relative to include_base_path)
@(private = "file")
include_set :: proc(f: ^F2, path: string, kind: nm.Names_Kind, where_: string) -> jx.Value {
	// ${VAR} first: a path that starts with one is absolute if the variable is
	p := tl.replace_env_vars(path, f.a)
	if !tl.is_absolute_path(p) {
		p = strings.concatenate({f.base_path, "/", p}, f.a)
	}
	p = tl.fix_system_separator(p, f.a)
	r := read_include(p, f.a)
	if tl.failure(r.errs) || jx.is_null(r.result) {
		tl.append_errors(f.errs, r.errs)
		tl.append_errorf(f.errs, "format 2: %s: couldn't include '%s'", where_, p)
		return nil
	}
	return old_set_to_new(r.result, kind, f.base_path, f.errs, f.a, fmt.aprintf("%s ('%s')", where_, p, allocator = f.a))
}

// A parameter set as today's files have it - old names, "=" / "DEFAULT",
// reference functions ("include-from-file", "%", ...) - as format 2 has it:
// the new names, "=" applied, the functions' values. Keys MONICA doesn't read
// are left out - with a warning, if `where_` is given (x-* keys silently).
old_set_to_new :: proc(
	v: jx.Value,
	kind: nm.Names_Kind,
	include_base_path: string,
	errs: ^tl.Errors,
	a: Allocator,
	where_ := "",
) -> jx.Value {
	if !jx.is_object(v) && !jx.is_array(v) {
		return v
	}
	// the reference functions (an include in it is relative to the base path)
	root := jx.Value(jx.obj(a, {"include-file-base-path", jx.s(include_base_path, a)}))
	r := find_and_replace_references(root, v, a)
	if tl.failure(r.errs) {
		tl.append_errors(errs, r.errs)
		return nil
	}
	return fold(r.result, kind, a, where_ == "" ? nil : errs, where_)
}

// "DEFAULT", then "=", then the object's own keys - as the merges read them -
// and the new names, also in nested parameter sets; a key MONICA doesn't read
// is left out (a warning into errs, if given)
@(private = "file")
fold :: proc(v: jx.Value, kind: nm.Names_Kind, a: Allocator, errs: ^tl.Errors = nil, where_ := "") -> jx.Value {
	if arr, is_arr := v.(jx.Array); is_arr {
		// a list of sets (a soil profile)
		items := make(jx.Array, len(arr), a)
		for item, i in arr {
			items[i] = fold(item, kind, a, errs, errs == nil ? "" : fmt.aprintf("%s[%d]", where_, i, allocator = a))
		}
		return jx.Value(items)
	}
	o, ok := v.(jx.Object)
	if !ok {
		return v
	}
	result: jx.Value
	for k in ([]string{"DEFAULT", "="}) {
		if b := jx.get(v, k); jx.is_object(b) {
			fb := fold(b, kind, a, errs, errs == nil ? "" : fmt.aprintf("%s.%s", where_, k, allocator = a))
			result = result == nil ? fb : apply_override(kind, result, fb, a)
		}
	}
	own := make(jx.Object, 0, len(o), a)
	unread := make([dynamic]string, 0, context.temp_allocator)
	renamed := nm.to_new(kind, v, a)
	for m in jx.object_items(renamed) {
		if m.key == "DEFAULT" || m.key == "=" {
			continue
		}
		// a key that isn't a name of the kind: MONICA doesn't read it (a
		// misspelling, a file's "type", explanations) - left out
		_, sub, known, _ := nm.name_info(kind, m.key)
		if !known && kind != .None {
			if errs != nil && !ignored_key(m.key) && !slice_has(NOT_PARAMETER_KEYS, m.key) {
				append(&unread, m.key)
			}
			continue
		}
		val := m.value
		if sub != .None {
			val = fold(val, sub, a, errs, errs == nil ? "" : fmt.aprintf("%s.%s", where_, m.key, allocator = a))
		}
		append(&own, jx.Member{m.key, val})
	}
	if len(unread) > 0 {
		warn_unread(errs, kind, unread[:], where_, a)
	}
	if result == nil {
		return jx.Value(own)
	}
	return apply_override(kind, result, jx.Value(own), a)
}

// The keys of an included set MONICA doesn't read: a warning each (with the
// closest name), many in one - and if most are names of the other crop kind,
// the file is probably that kind (a species file as the cultivar).
@(private = "file")
warn_unread :: proc(errs: ^tl.Errors, kind: nm.Names_Kind, keys: []string, where_: string, a: Allocator) {
	if len(keys) <= 3 {
		news := make([dynamic]string, 0, context.temp_allocator)
		for n in nm.names_of(kind) {
			append(&news, n.new)
		}
		for k in keys {
			tl.append_warningf(errs, "format 2: %s: '%s' isn't read by MONICA - ignored%s", where_, k, did_you_mean(k, news[:], a))
		}
		return
	}
	other: nm.Names_Kind = kind == .Species ? .Cultivar : kind == .Cultivar ? .Species : .None
	hint := ""
	if other != .None {
		of_other := 0
		for k in keys {
			if _, _, ok, _ := nm.name_info(other, k); ok {
				of_other += 1
			}
		}
		if 2 * of_other >= len(keys) {
			hint = fmt.tprintf(" - they are %s parameters: is it a %s file?", other == .Species ? "species" : "cultivar", other == .Species ? "species" : "cultivar")
		}
	}
	shown := strings.join(keys[:min(5, len(keys))], "', '", context.temp_allocator)
	tl.append_warningf(errs, "format 2: %s: %d keys aren't read by MONICA - ignored ('%s'%s)%s", where_, len(keys), shown, len(keys) > 5 ? ", ..." : "", hint)
}

// keys of MONICA 3's parameter files that never were parameters: no warning
@(private = "file")
NOT_PARAMETER_KEYS :: []string{"type", "id", "metadata"}

// base with over's values: a nested parameter set (an object of a sub-kind)
// gets over's keys (as the merges do it), everything else is replaced
apply_override :: proc(kind: nm.Names_Kind, base, over: jx.Value, a: Allocator) -> jx.Value {
	bo, b_ok := base.(jx.Object)
	if !b_ok {
		return over
	}
	out := make(jx.Object, len(bo), a)
	copy(out[:], bo[:])
	for m in jx.object_items(over) {
		val := m.value
		if _, sub, _, _ := nm.name_info(kind, m.key); sub != .None {
			if have := jx.get(jx.Value(out), m.key); jx.is_object(have) && jx.is_object(val) {
				val = apply_override(sub, have, val, a)
			}
		}
		jx.obj_set(&out, m.key, val, a)
	}
	return jx.Value(out)
}

// a library entry, resolved once
@(private = "file")
library_entry :: proc(
	f: ^F2,
	lib: jx.Value,
	lib_name: string,
	id: string,
	kind: nm.Names_Kind,
	where_: string,
) -> jx.Value {
	key := strings.concatenate({lib_name, "/", id}, f.a)
	if v, ok := f.resolved[key]; ok {
		return v
	}
	e := jx.get(lib, id)
	if jx.is_null(e) {
		keys := jx.object_keys_sorted(lib, context.temp_allocator)
		tl.append_errorf(f.errs, "format 2: %s: '%s' isn't in library.%s%s", where_, id, lib_name, did_you_mean(id, keys, f.a))
		return nil
	}
	lw := fmt.aprintf("library.%s.%s", lib_name, id, allocator = f.a)
	v := kind == .None ? crop(f, e, lw) : param_set(f, e, kind, lw)
	f.resolved[key] = v
	return v
}

// ---------------------------------------------------------------------------
// crops, rotations, worksteps

// a crop (library id or inline): {is_winter_crop, is_perennial_crop, species,
// cultivar, residue, perennial_phase: {species, cultivar}}
@(private = "file")
crop :: proc(f: ^F2, v: jx.Value, where_: string) -> jx.Value {
	if id, is_id := v.(jx.String); is_id {
		if jx.is_null(jx.get(f.lib_crops, string(id))) {
			keys := jx.object_keys_sorted(f.lib_crops, context.temp_allocator)
			tl.append_errorf(f.errs, "format 2: %s: crop '%s' isn't in library.crops%s", where_, string(id), did_you_mean(string(id), keys, f.a))
			return nil
		}
		return library_entry(f, f.lib_crops, "crops", string(id), .None, where_)
	}
	if !jx.is_object(v) {
		tl.append_errorf(f.errs, "format 2: %s: a crop is a library id or an object", where_)
		return nil
	}
	{
		known := make([dynamic]string, 0, context.temp_allocator)
		append(&known, ..F2_CROP_KEYS)
		append(&known, "perennial") // the old name of perennial_phase
		check_keys(f, v, known[:], where_)
	}
	o := make(jx.Object, 0, f.a)
	for k in ([]string{"is_winter_crop", "is_perennial_crop"}) {
		if x := jx.get(v, k); !jx.is_null(x) {
			jx.obj_put(&o, k, x)
		}
	}
	jx.obj_put(&o, "species", param_set(f, jx.get(v, "species"), .Species, fmt.aprintf("%s.species", where_, allocator = f.a)))
	jx.obj_put(&o, "cultivar", param_set(f, jx.get(v, "cultivar"), .Cultivar, fmt.aprintf("%s.cultivar", where_, allocator = f.a)))
	if r := jx.get(v, "residue"); !jx.is_null(r) {
		jx.obj_put(&o, "residue", param_set(f, r, .Crop_Residue, fmt.aprintf("%s.residue", where_, allocator = f.a)))
	}
	per := jx.get(v, "perennial_phase")
	if old := jx.get(v, "perennial"); !jx.is_null(old) {
		tl.append_warningf(f.errs, "format 2: %s: 'perennial' is the old name of 'perennial_phase'", where_)
		if jx.is_null(per) {
			per = old
		}
	}
	if !jx.is_null(per) {
		pw := fmt.aprintf("%s.perennial_phase", where_, allocator = f.a)
		check_keys(f, per, {"species", "cultivar"}, pw)
		jx.obj_put(&o, "perennial_phase", jx.Value(jx.obj(f.a,
			{"species", param_set(f, jx.get(per, "species"), .Species, fmt.aprintf("%s.species", pw, allocator = f.a))},
			{"cultivar", param_set(f, jx.get(per, "cultivar"), .Cultivar, fmt.aprintf("%s.cultivar", pw, allocator = f.a))},
		)))
	}
	return jx.Value(o)
}

@(private = "file")
rotation :: proc(f: ^F2, rot: jx.Value, where_: string) -> jx.Value {
	if !jx.is_array(rot) {
		tl.append_errorf(f.errs, "format 2: %s must be a list of cultivation methods", where_)
		return nil
	}
	out := make(jx.Array, 0, f.a)
	for cm, i in jx.array_items(rot) {
		cm_where := fmt.aprintf("%s[%d]", where_, i, allocator = f.a)
		o, _ := translate(f, cm, .Cultivation_Method, cm_where, {"worksteps"}).(jx.Object)
		wss := make(jx.Array, 0, f.a)
		for ws, k in jx.array_items(jx.get(cm, "worksteps")) {
			append(&wss, workstep(f, ws, fmt.aprintf("%s.worksteps[%d]", cm_where, k, allocator = f.a)))
		}
		jx.obj_put(&o, "worksteps", jx.Value(wss))
		append(&out, jx.Value(o))
	}
	return jx.Value(out)
}


// a workstep's "crop" (the other parameter sets - "fertilizer", the
// irrigations' "parameters" - are names with a sub-kind)
workstep_is_crop :: proc(kind: nm.Names_Kind, key: string) -> bool {
	return key == "crop" && (kind == .Sowing || kind == .Transplant || kind == .Automatic_Sowing)
}

@(private = "file")
workstep :: proc(f: ^F2, ws: jx.Value, where_: string) -> jx.Value {
	type, kind, is_old := nm.workstep_type(jx.string_value_of(jx.get(ws, "type")))
	if kind == .None {
		tl.append_errorf(f.errs, "format 2: %s: unknown workstep type '%s'", where_, type)
		return nil
	}
	if is_old {
		tl.append_warningf(f.errs, "format 2: %s: '%s' is the old name of the type '%s'", where_, jx.string_value_of(jx.get(ws, "type")), type)
	}
	out := make(jx.Object, 0, f.a)
	for m in jx.object_items(ws) {
		if ignored_key(m.key) {
			continue
		}
		if m.key == "type" {
			jx.obj_put(&out, "type", jx.s(type, f.a))
			continue
		}
		if kind == .Cutting && m.key == "export" && !jx.is_bool(m.value) {
			tl.append_errorf(f.errs, "format 2: %s: a Cutting's \"export\" is true or false - the shares per organ are \"export_shares\" ({{\"leaf\": 0.8}})", where_)
			continue
		}
		if workstep_is_crop(kind, m.key) {
			jx.obj_put(&out, m.key, crop(f, m.value, fmt.aprintf("%s.%s", where_, m.key, allocator = f.a)))
			continue
		}
		// the workstep's own keys, then the common ones
		new, sub := name_of(f, {kind, .Workstep}, m.key, where_, {"type"})
		if new == "" {
			continue
		}
		val := sub_value(f, m.value, sub, where_, m.key)
		if sub == .None {
			val = check_value_in({kind, .Workstep}, new, val, where_, f.errs, f.a)
		}
		jx.obj_put(&out, new, val)
	}
	return jx.Value(out)
}

// ---------------------------------------------------------------------------
// climate columns, output

// climate.csv.columns, checked (the x-* keys left out)
@(private = "file")
climate_columns :: proc(f: ^F2, cols: jx.Value) -> jx.Value {
	out := make(jx.Object, 0, f.a)
	headers := make(map[string]bool, allocator = context.temp_allocator)
	for m in jx.object_items(cols) {
		if ignored_key(m.key) {
			continue
		}
		where_ := fmt.aprintf("climate.csv.columns.%s", m.key, allocator = f.a)
		header := m.key
		#partial switch v in m.value {
		case jx.String:
			header = string(v)
		case jx.Object:
			check_keys(f, m.value, F2_COLUMN_KEYS, where_)
			if is_new_column(m.value) {
				// a new column: a constant, or a calc with its start value first
				// (["tmin", ["+", "tmax"]])
				for k in ([]string{"from", "unit", "pattern"}) {
					if !jx.is_null(jx.get(m.value, k)) {
						tl.append_errorf(f.errs, "format 2: %s: a new column (\"value\" or a \"calc\" with its start value) has no \"%s\"", where_, k)
					}
				}
				if v := jx.get(m.value, "value"); !jx.is_null(v) {
					if !jx.is_number(v) || !jx.is_null(jx.get(m.value, "calc")) {
						tl.append_errorf(f.errs, "format 2: %s: \"value\" is a number (and no \"calc\")", where_)
					}
				}
				jx.obj_put(&out, m.key, without_x(f, m.value))
				continue
			}
			if from := jx.get(m.value, "from"); jx.is_string(from) {
				header = jx.string_value_of(from)
			}
			if header in headers && (!jx.is_null(jx.get(m.value, "unit")) || !jx.is_null(jx.get(m.value, "pattern"))) {
				tl.append_errorf(f.errs, "format 2: %s: the column '%s' feeds another element too - this one can't have its own \"unit\" or \"pattern\" (a \"calc\" it can)", where_, header)
				continue
			}
		case:
			tl.append_errorf(f.errs, "format 2: %s: a column is the file's header or an object", where_)
			continue
		}
		headers[header] = true
		jx.obj_put(&out, m.key, without_x(f, m.value))
	}
	return jx.Value(out)
}

// {"value": x} or {"calc": [start, steps...]}: an element not in the file
is_new_column :: proc(spec: jx.Value) -> bool {
	calc := jx.array_items(jx.get(spec, "calc"))
	return !jx.is_null(jx.get(spec, "value")) || (len(calc) > 0 && !jx.is_array(calc[0]))
}

// columns (keyed by MONICA's element) -> what the climate CSV reader reads:
// header-to-acd-names (keyed by the file's header) and new_columns (the
// elements not in the file; also an element from a column that feeds
// another one already). A calc's operand naming an element of the columns
// becomes that element's header.
climate_columns_to_reader :: proc(cols: jx.Value, a: Allocator) -> (header_names, new_columns: jx.Value) {
	hn := make(jx.Object, 0, a)
	nc := make(jx.Object, 0, a)
	// element -> the file's header
	header_of := make(map[string]string, allocator = context.temp_allocator)
	for m in jx.object_items(cols) {
		#partial switch v in m.value {
		case jx.String:
			header_of[m.key] = string(v)
		case jx.Object:
			if !is_new_column(m.value) {
				from := jx.get(m.value, "from")
				header_of[m.key] = jx.is_string(from) ? jx.string_value_of(from) : m.key
			}
		}
	}
	for m in jx.object_items(cols) {
		target := m.key
		header := header_of[target] or_else ""
		if header == "" {
			// a new column
			spec := make(jx.Object, 0, a)
			if v := jx.get(m.value, "value"); !jx.is_null(v) {
				jx.obj_put(&spec, "value", v)
			}
			if c := jx.get(m.value, "calc"); !jx.is_null(c) {
				jx.obj_put(&spec, "calc", calc_with_headers(c, header_of, true, a))
			}
			jx.obj_put(&nc, target, jx.Value(spec))
			continue
		}
		if jx.obj_has(hn, header) {
			// the column feeds an element already: this one starts from it
			c := make(jx.Array, 0, a)
			append(&c, jx.s(header, a))
			for step in jx.array_items(calc_with_headers(jx.get(m.value, "calc"), header_of, false, a)) {
				append(&c, step)
			}
			jx.obj_put(&nc, target, jx.obj(a, {"calc", jx.Value(c)}))
			continue
		}
		#partial switch v in m.value {
		case jx.String:
			jx.obj_put(&hn, string(v), jx.s(target, a))
		case jx.Object:
			spec := make(jx.Object, 0, a)
			pattern := jx.get(m.value, "pattern")
			jx.obj_put(&spec, "name", jx.s(jx.is_null(pattern) ? target : "pattern-date", a))
			for k in ([]string{"unit", "calc", "pattern"}) {
				if x := jx.get(m.value, k); !jx.is_null(x) {
					jx.obj_put(&spec, k, k == "calc" ? calc_with_headers(x, header_of, false, a) : x)
				}
			}
			jx.obj_put(&hn, header, jx.Value(spec))
		}
	}
	return jx.Value(hn), jx.Value(nc)
}

// a calc with its operands naming elements as the file's headers; `start`:
// its first item is the start value (a new column's)
@(private = "file")
calc_with_headers :: proc(c: jx.Value, header_of: map[string]string, start: bool, a: Allocator) -> jx.Value {
	operand :: proc(x: jx.Value, header_of: map[string]string, a: Allocator) -> jx.Value {
		#partial switch v in x {
		case jx.String:
			if h, ok := header_of[string(v)]; ok {
				return jx.s(h, a)
			}
		case jx.Object:
			o := make(jx.Object, 0, a)
			for m in v {
				switch m.key {
				case "column":
					append(&o, jx.Member{m.key, operand(m.value, header_of, a)})
				case "calc":
					append(&o, jx.Member{m.key, calc_with_headers(m.value, header_of, false, a)})
				case:
					append(&o, m)
				}
			}
			return jx.Value(o)
		}
		return x
	}
	items := jx.array_items(c)
	if !jx.is_array(c) {
		return c
	}
	if !start && len(items) > 0 && jx.is_string(items[0]) {
		// a single step [op, operand]
		items = []jx.Value{c}
	}
	out := make(jx.Array, 0, len(items), a)
	for x, i in items {
		if start && i == 0 {
			append(&out, operand(x, header_of, a))
			continue
		}
		step := jx.array_items(x)
		if len(step) == 2 {
			append(&out, jx.arr(a, step[0], operand(step[1], header_of, a)))
		} else {
			append(&out, x)
		}
	}
	return jx.Value(out)
}

OUTPUT_CSV_NAMES :: []string{"include_header_row", "include_units_row", "include_aggregation_rows", "separator", "precision"}

// the output section with its defaults: written when there is a file (unless
// "write_file": false), the CSV "," with a header and a units row
@(private = "file")
// where_: "output", "intercrops[0].output"; files: the output files so far
// (file -> where), none written twice
output :: proc(f: ^F2, out: jx.Value, where_: string, files: ^map[string]string) -> jx.Value {
	at := where_
	check_keys(
		f,
		out,
		{"write_file", "file", "file_per_event", "rows_as_objects", "obj_outputs", "csv", "events"}, // F2_OUTPUT_KEYS and an old name
		at,
	)
	o := make(jx.Object, 0, f.a)
	file := jx.get(out, "file")
	write_file := jx.get(out, "write_file")
	// written when there is a file: output's or an event's
	has_file := jx.is_string(file)
	// the shortcuts ("monica:water-balance", {"include": ...}) as events
	events := make([dynamic]jx.Value, 0, f.a)
	for e, i in jx.array_items(jx.get(out, "events")) {
		append(&events, output_event(f, e, fmt.aprintf("%s.events[%d]", at, i, allocator = f.a)))
	}
	for e in events {
		has_file ||= jx.is_string(jx.get(e, "file"))
	}
	jx.obj_put(&o, "write_file", jx.is_null(write_file) ? jx.b(has_file) : write_file)
	if jx.is_string(file) {
		jx.obj_put(&o, "file", jx.s(relative_to(f, jx.string_value_of(file)), f.a))
	}
	file_per_event := jx.bool_value_of(jx.get(out, "file_per_event"))
	if file_per_event {
		if !jx.is_string(file) {
			tl.append_errorf(f.errs, "format 2: %s.file_per_event: the events' files are named after %s.file - give it", at, at)
		}
		jx.obj_put(&o, "file_per_event", jx.b(true))
	}
	rows := jx.get(out, "rows_as_objects")
	if old := jx.get(out, "obj_outputs"); !jx.is_null(old) {
		tl.append_warningf(f.errs, "format 2: %s: 'obj_outputs' is the old name of 'rows_as_objects'", at)
		if jx.is_null(rows) {
			rows = old
		}
	}
	jx.obj_put(&o, "rows_as_objects", jx.b(jx.bool_value_of(rows)))
	{
		csv := jx.get(out, "csv")
		check_keys(f, csv, OUTPUT_CSV_NAMES, strings.concatenate({at, ".csv"}, context.temp_allocator))
		c := make(jx.Object, 0, f.a)
		jx.obj_put(&c, "include_header_row", jx.b(true))
		jx.obj_put(&c, "include_units_row", jx.b(true))
		jx.obj_put(&c, "include_aggregation_rows", jx.b(false))
		jx.obj_put(&c, "separator", jx.s(",", f.a))
		for n in OUTPUT_CSV_NAMES {
			if v := jx.get(csv, n); !jx.is_null(v) {
				jx.obj_set(&c, n, v, f.a)
			}
		}
		jx.obj_put(&o, "csv", jx.Value(c))
	}
	evs := make(jx.Array, 0, f.a)
	if jx.is_string(file) {
		path := jx.string_value(o, "file")
		if other, dup := files[path]; dup {
			tl.append_errorf(f.errs, "format 2: %s.file: '%s' is %s's file too", at, path, other)
		}
		files[path] = strings.concatenate({at, ".file"}, f.a)
	}
	names := make(map[string]string, allocator = f.a) // section name -> where
	for e, i in events {
		if jx.is_null(e) {
			continue // a shortcut that failed (reported)
		}
		where_ := fmt.aprintf("%s.events[%d]", at, i, allocator = f.a)
		ev := jx.get(e, "event")
		if !jx.is_string(ev) && !jx.is_array(ev) && !jx.is_object(ev) {
			tl.append_errorf(f.errs, "format 2: %s.event: an event (a name, a date pattern, [\"while\" ...], an object), not %s", where_, jx.dump(ev, context.temp_allocator))
		}
		eo := jx.obj(f.a, {"event", ev}, {"columns", jx.get(e, "columns")}).(jx.Object)
		if name := jx.get(e, "name"); !jx.is_null(name) {
			if !jx.is_string(name) || jx.string_value_of(name) == "" {
				tl.append_errorf(f.errs, "format 2: %s.name: the section's name, a text, not %s", where_, jx.dump(name, context.temp_allocator))
			} else {
				n := jx.string_value_of(name)
				if other, dup := names[n]; dup {
					tl.append_errorf(f.errs, "format 2: %s: named '%s' like %s - give one another \"name\"", where_, n, other)
				}
				names[n] = where_
				jx.obj_put(&eo, "name", name)
			}
		}
		if ef := jx.get(e, "file"); !jx.is_null(ef) {
			if !jx.is_string(ef) || jx.string_value_of(ef) == "" {
				tl.append_errorf(f.errs, "format 2: %s.file: a path, not %s", where_, jx.dump(ef, context.temp_allocator))
			} else {
				path := relative_to(f, jx.string_value_of(ef))
				if other, dup := files[path]; dup {
					tl.append_errorf(f.errs, "format 2: %s.file: '%s' is %s's file too", where_, jx.string_value_of(ef), other)
				}
				files[path] = where_
				jx.obj_put(&eo, "file", jx.s(path, f.a))
			}
		}
		append(&evs, jx.Value(eo))
	}
	jx.obj_put(&o, "events", jx.Value(evs))
	return jx.Value(o)
}

// An entry of output.events as an event: {"event", "columns", ...} as it is;
// a shortcut - "monica:<name>" (output-events.jsonc) or {"include":
// "monica:<name>" or "file.jsonc", "event"/"file"/"name": replacing the
// shortcut's} - as the event it stands for, named after the shortcut.
@(private = "file")
output_event :: proc(f: ^F2, e: jx.Value, where_: string) -> jx.Value {
	inc: string
	if jx.is_string(e) {
		inc = jx.string_value_of(e)
		if !strings.has_prefix(inc, mio.BUILTIN_OUTPUT_SET_PREFIX) {
			tl.append_errorf(f.errs, "format 2: %s: an event object, a shortcut (%s) or %s, not '%s'", where_, mio.builtin_output_event_names(context.temp_allocator), `{"include": "file"}`, inc)
			return nil
		}
	} else if v := jx.get(e, "include"); !jx.is_null(v) {
		check_keys(f, e, F2_EVENT_INCLUDE_KEYS, where_)
		if !jx.is_string(v) {
			tl.append_errorf(f.errs, "format 2: %s.include: a shortcut (monica:...) or a file, not %s", where_, jx.dump(v, context.temp_allocator))
			return nil
		}
		inc = jx.string_value_of(v)
	} else {
		check_keys(f, e, F2_EVENT_KEYS, where_)
		return e
	}

	base: jx.Value
	name: string
	if strings.has_prefix(inc, mio.BUILTIN_OUTPUT_SET_PREFIX) {
		name = inc[len(mio.BUILTIN_OUTPUT_SET_PREFIX):]
		found: bool
		base, found = mio.builtin_output_event(name, f.a)
		if !found {
			tl.append_errorf(f.errs, "format 2: %s: no shortcut '%s' (known: %s)", where_, inc, mio.builtin_output_event_names(context.temp_allocator))
			return nil
		}
	} else {
		path := relative_to(f, inc)
		r := jx.read_and_parse_json_file(path, f.a)
		if tl.failure(r.errs) {
			tl.append_errors(f.errs, r.errs)
			tl.append_errorf(f.errs, "format 2: %s: couldn't read the include '%s'", where_, path)
			return nil
		}
		base = r.result
		// the file's name without its directory and extension
		name = inc
		if slash := strings.last_index_any(name, "/\\"); slash >= 0 {
			name = name[slash + 1:]
		}
		if dot := strings.index_byte(name, '.'); dot > 0 {
			name = name[:dot]
		}
		if !jx.is_object(base) {
			tl.append_errorf(f.errs, "format 2: %s: '%s' holds an event: %s", where_, path, `{"event": ..., "columns": [...]}`)
			return nil
		}
		check_keys(f, base, {"event", "columns", "file", "name", "description"}, fmt.tprintf("%s (%s)", where_, path))
	}
	out := make(jx.Object, 0, f.a)
	jx.obj_put(&out, "name", jx.s(name, f.a))
	for k in ([]string{"event", "columns", "file", "name"}) {
		if v := jx.get(base, k); !jx.is_null(v) {
			jx.obj_set(&out, k, v, f.a)
		}
		if jx.is_object(e) {
			if v := jx.get(e, k); !jx.is_null(v) {
				jx.obj_set(&out, k, v, f.a)
			}
		}
	}
	return jx.Value(out)
}

// x-* keys: for scripts; "//": a comment the converter keeps (in memory)
@(private = "file")
ignored_key :: proc(key: string) -> bool {
	return strings.has_prefix(key, "x-") || key == jx.COMMENT_KEY || key == "$schema"
}
