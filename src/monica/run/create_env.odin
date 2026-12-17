// Port of src/run/create-env-from-json-config.{h,cpp}.
//
// Two pieces:
//   - find_and_replace_references: the recursive machinery that expands the
//     ["include-from-file", ...] / ["ref", ...] / ["%", ...] / KA5 patterns that
//     MONICA's crop/site/sim JSON is written in.
//   - create_env_json_from_json_objects: assembles the Env JSON from the three
//     resolved documents.
//
// The C++ supportedPatterns() is a map<string, std::function<...>>; none of its
// lambdas capture anything, so this is a map of plain procedure values rather
// than a closure table.
package run

import "core:log"
import "core:strings"
import "base:runtime"
import "core:mem/virtual"
import "core:os"
import "core:sync"
import "core:time"
import "../soil_params"
import jx "../../support/jsonx"
import tl "../../support/tools"

// C++: function<EResult<Json>(const Json&, const Json&)>
Pattern_Proc :: proc(root: jx.Value, j: jx.Value, allocator: Allocator) -> tl.EResult(jx.Value)

Allocator :: runtime.Allocator

// ---------------------------------------------------------------------------
// the patterns
// ---------------------------------------------------------------------------

// C++: auto ref = [](const Json& root, const Json& j) -> EResult<Json>
//
// NOTE(c++-quirk): the cache is a function-local `static` keyed only on the two
// key strings, NOT on `root`. Resolving two different configs in one process
// would therefore serve stale entries. monica-run only ever handles one config,
// so this is reproduced as-is rather than fixed; everything that runs several
// (the ZeroMQ and Cap'n Proto servers, the FBP component) calls reset_caches
// before each run.
@(private)
ref_cache: map[[2]string]jx.Value

@(private)
ref_cache_valid: map[[2]string]bool

@(private)
pattern_ref :: proc(root: jx.Value, j: jx.Value, allocator: Allocator) -> tl.EResult(jx.Value) {
	res: tl.EResult(jx.Value)
	res.allocator = allocator

	items := jx.array_items(j)
	if len(items) == 3 && jx.is_string(jx.at(j, 1)) && jx.is_string(jx.at(j, 2)) {
		key1 := jx.string_value_of(jx.at(j, 1))
		key2 := jx.string_value_of(jx.at(j, 2))
		ck := [2]string{key1, key2}

		if cached, ok := ref_cache[ck]; ok {
			res.result = cached
			return res
		}

		r := find_and_replace_references(root, jx.get(jx.get(root, key1), key2), allocator)
		ref_cache[ck] = r.result
		ref_cache_valid[ck] = tl.success(r.errs)
		res.result = r.result
		tl.append_errors(&res, r.errs)
		return res
	}

	res.result = j
	d := jx.dump(j, allocator)
	tl.append_errorf(&res, "Couldn't resolve reference: %s!", d)
	return res
}

// C++: auto fromFile = [](const Json& root, const Json& j) -> EResult<Json>
@(private)
pattern_from_file :: proc(
	root: jx.Value,
	j: jx.Value,
	allocator: Allocator,
) -> tl.EResult(jx.Value) {
	res: tl.EResult(jx.Value)
	res.allocator = allocator

	items := jx.array_items(j)
	if len(items) == 2 && jx.is_string(jx.at(j, 1)) {
		base_path := jx.string_value_key_d(root, "include-file-base-path", ".")
		path_to_file := jx.string_value_of(jx.at(j, 1))
		if !tl.is_absolute_path(path_to_file) {
			path_to_file = strings.concatenate({base_path, "/", path_to_file}, allocator)
		}
		path_to_file = tl.replace_env_vars(path_to_file, allocator)
		path_to_file = tl.fix_system_separator(path_to_file, allocator)

		jo := read_include(path_to_file, allocator)
		if tl.success(jo.errs) && !jx.is_null(jo.result) {
			res.result = jo.result
			return res
		}

		res.result = j
		tl.append_errorf(&res, "Couldn't include file with path: '%s'!", path_to_file)
		// not in the C++: why (missing, or where the JSON is broken)
		tl.append_errors(&res, jo.errs)
		return res
	}

	res.result = j
	d := jx.dump(j, allocator)
	tl.append_errorf(&res, "Couldn't include file with function: %s!", d)
	return res
}

// The parsed include files, for the process: a file is read and parsed once
// and again only if its time or size changed (servers, batch runs). The
// values are never changed after parsing (find_and_replace_references
// copies on write), so every run can share them. They live in their own
// arena; a file's older versions stay there - files of a parameter library
// are few and rarely change while a server runs.
@(private)
Include_Entry :: struct {
	mtime: time.Time,
	size:  i64,
	value: jx.Value,
}

@(private)
include_cache: map[string]Include_Entry

@(private)
include_arena: virtual.Arena

@(private)
include_lock: sync.Mutex

// monica-parameters' fertilizer directories had the British names until
// MONICA 4 (format2 branch): an include of one name finds the other.
@(rodata)
RENAMED_PARAMETER_DIRS := [?][2]string {
	{"mineral-fertilisers", "mineral-fertilizers"},
	{"organic-fertilisers", "organic-fertilizers"},
}

// the path with the other name of a renamed directory; is_old: the path has
// the old name
renamed_parameter_path :: proc(path: string, allocator: Allocator) -> (alt: string, is_old, ok: bool) {
	for d in RENAMED_PARAMETER_DIRS {
		if strings.contains(path, d[0]) {
			alt, _ = strings.replace(path, d[0], d[1], 1, allocator)
			return alt, true, true
		}
		if strings.contains(path, d[1]) {
			alt, _ = strings.replace(path, d[1], d[0], 1, allocator)
			return alt, false, true
		}
	}
	return
}

// the old directory names already warned about (once per path)
@(private)
renamed_warned: map[string]bool

@(private)
read_include :: proc(path_: string, allocator: Allocator) -> tl.EResult(jx.Value) {
	path := path_
	fi, serr := os.stat(path, context.temp_allocator)
	if serr != nil {
		if alt, is_old, ok := renamed_parameter_path(path, context.temp_allocator); ok {
			if afi, aerr := os.stat(alt, context.temp_allocator); aerr == nil {
				if is_old {
					sync.guard(&include_lock)
					if renamed_warned == nil {
						renamed_warned = make(map[string]bool, 8, tl.process_cache_allocator())
					}
					if path not_in renamed_warned {
						renamed_warned[strings.clone(path, tl.process_cache_allocator())] = true
						log.warnf("'%s' doesn't exist, read '%s' (monica-parameters' fertilizer directories are spelled with z since MONICA 4)", path, alt)
					}
				}
				path, fi, serr = alt, afi, nil
			}
		}
	}
	log.debugf("include %s", path)
	if serr != nil {
		// not there: the reader's message
		return jx.read_and_parse_json_file(path, allocator)
	}
	sync.guard(&include_lock)
	if e, ok := include_cache[path]; ok && e.mtime == fi.modification_time && e.size == fi.size {
		res: tl.EResult(jx.Value)
		res.allocator = allocator
		res.result = e.value
		return res
	}
	ca := virtual.arena_allocator(&include_arena)
	r := jx.read_and_parse_json_file(path, ca)
	if !tl.success(r.errs) {
		return r
	}
	if include_cache == nil {
		include_cache = make(map[string]Include_Entry, 64, tl.process_cache_allocator())
	}
	entry := Include_Entry{fi.modification_time, fi.size, r.result}
	if path in include_cache {
		include_cache[path] = entry
	} else {
		include_cache[strings.clone(path, ca)] = entry
	}
	return r
}

// C++: auto humus2corg = [](const Json&, const Json& j) -> EResult<Json>
@(private)
pattern_humus2corg :: proc(
	root: jx.Value,
	j: jx.Value,
	allocator: Allocator,
) -> tl.EResult(jx.Value) {
	res: tl.EResult(jx.Value)
	res.allocator = allocator

	if len(jx.array_items(j)) == 2 && jx.is_number(jx.at(j, 1)) {
		ecorg := soil_params.humus_class_2_corg(jx.int_value_of(jx.at(j, 1)), allocator)
		if tl.success(ecorg.errs) {
			res.result = jx.Value(jx.Float(ecorg.result))
			return res
		}
		res.result = j
		tl.append_errors(&res, ecorg.errs)
		return res
	}

	res.result = j
	d := jx.dump(j, allocator)
	tl.append_errorf(&res, "Couldn't convert humus level to corg: %s!", d)
	return res
}

// C++: auto bdc2rd = [](const Json&, const Json& j) -> EResult<Json>
@(private)
pattern_bdc2rd :: proc(root: jx.Value, j: jx.Value, allocator: Allocator) -> tl.EResult(jx.Value) {
	res: tl.EResult(jx.Value)
	res.allocator = allocator

	if len(jx.array_items(j)) == 3 && jx.is_number(jx.at(j, 1)) && jx.is_number(jx.at(j, 2)) {
		erd := soil_params.bulk_density_class_2_raw_density(
			jx.int_value_of(jx.at(j, 1)),
			jx.number_value(jx.at(j, 2)),
			allocator,
		)
		if tl.success(erd.errs) {
			res.result = jx.Value(jx.Float(erd.result))
			return res
		}
		res.result = j
		tl.append_errors(&res, erd.errs)
		return res
	}

	res.result = j
	d := jx.dump(j, allocator)
	tl.append_errorf(&res, "Couldn't convert bulk density class to raw density using function: %s!", d)
	return res
}

// C++: auto KA52clay = [](const Json&, const Json& j) -> EResult<Json>
@(private)
pattern_ka5_2_clay :: proc(
	root: jx.Value,
	j: jx.Value,
	allocator: Allocator,
) -> tl.EResult(jx.Value) {
	res: tl.EResult(jx.Value)
	res.allocator = allocator

	if len(jx.array_items(j)) == 2 && jx.is_string(jx.at(j, 1)) {
		ec := soil_params.ka5_texture_2_clay(jx.string_value_of(jx.at(j, 1)), allocator)
		if tl.success(ec.errs) {
			res.result = jx.Value(jx.Float(ec.result))
			return res
		}
		res.result = j
		tl.append_errors(&res, ec.errs)
		return res
	}

	res.result = j
	d := jx.dump(j, allocator)
	tl.append_errorf(&res, "Couldn't get soil clay content from KA5 soil class: %s!", d)
	return res
}

// C++: auto KA52sand = [](const Json&, const Json& j) -> EResult<Json>
@(private)
pattern_ka5_2_sand :: proc(
	root: jx.Value,
	j: jx.Value,
	allocator: Allocator,
) -> tl.EResult(jx.Value) {
	res: tl.EResult(jx.Value)
	res.allocator = allocator

	if len(jx.array_items(j)) == 2 && jx.is_string(jx.at(j, 1)) {
		es := soil_params.ka5_texture_2_sand(jx.string_value_of(jx.at(j, 1)), allocator)
		if tl.success(es.errs) {
			res.result = jx.Value(jx.Float(es.result))
			return res
		}
		res.result = j
		tl.append_errors(&res, es.errs)
		return res
	}

	res.result = j
	d := jx.dump(j, allocator)
	tl.append_errorf(&res, "Couldn't get soil sand content from KA5 soil class: %s!", d)
	return res
}

// C++: auto sandClay2lambda = [](const Json&, const Json& j) -> EResult<Json>
@(private)
pattern_sand_clay_2_lambda :: proc(
	root: jx.Value,
	j: jx.Value,
	allocator: Allocator,
) -> tl.EResult(jx.Value) {
	res: tl.EResult(jx.Value)
	res.allocator = allocator

	if len(jx.array_items(j)) == 3 && jx.is_number(jx.at(j, 1)) && jx.is_number(jx.at(j, 2)) {
		res.result = jx.Value(
			jx.Float(
				soil_params.sand_and_clay_2_lambda(
					jx.number_value(jx.at(j, 1)),
					jx.number_value(jx.at(j, 2)),
				),
			),
		)
		return res
	}

	res.result = j
	d := jx.dump(j, allocator)
	tl.append_errorf(&res, "Couldn't get lambda value from soil sand and clay content: %s!", d)
	return res
}

// C++: auto percent = [](const Json&, const Json& j) -> EResult<Json>
@(private)
pattern_percent :: proc(root: jx.Value, j: jx.Value, allocator: Allocator) -> tl.EResult(jx.Value) {
	res: tl.EResult(jx.Value)
	res.allocator = allocator

	if len(jx.array_items(j)) == 2 && jx.is_number(jx.at(j, 1)) {
		res.result = jx.Value(jx.Float(jx.number_value(jx.at(j, 1)) / 100.0))
		return res
	}

	res.result = j
	d := jx.dump(j, allocator)
	tl.append_errorf(&res, "Couldn't convert percent to decimal percent value: %s!", d)
	return res
}

// C++: const map<string, function<EResult<Json>(const Json&, const Json&)>>& supportedPatterns()
//
// The commented-out "include-from-db" entry is not ported.
@(private)
supported_patterns :: proc() -> map[string]Pattern_Proc {
	@(static) m: map[string]Pattern_Proc
	@(static) built: bool
	if !built {
		// built once for the process: not from the first caller's allocator
		// (a request's arena in a server)
		m = make(map[string]Pattern_Proc, 16, tl.process_cache_allocator())
		m["include-from-file"] = pattern_from_file
		m["ref"] = pattern_ref
		m["humus_st2corg"] = pattern_humus2corg
		m["humus-class->corg"] = pattern_humus2corg
		m["ld_eff2trd"] = pattern_bdc2rd
		m["bulk-density-class->raw-density"] = pattern_bdc2rd
		m["KA5TextureClass2clay"] = pattern_ka5_2_clay
		m["KA5-texture-class->clay"] = pattern_ka5_2_clay
		m["KA5TextureClass2sand"] = pattern_ka5_2_sand
		m["KA5-texture-class->sand"] = pattern_ka5_2_sand
		m["sandAndClay2lambda"] = pattern_sand_clay_2_lambda
		m["sand-and-clay->lambda"] = pattern_sand_clay_2_lambda
		m["%"] = pattern_percent
		built = true
	}
	return m
}

// Resets the module-level state between independent runs. No C++ counterpart -
// there the caches are function-local statics that live for the process.
//
// Assigns nil rather than clear()ing: the cached values (and the maps' own
// backing storage) were allocated with whatever allocator the previous run
// passed in. For monica-run that is the one process-wide arena and either would
// do, but a server hands each request its own arena and destroys it afterwards,
// so clear() would leave both maps pointing at freed memory for the next
// request to write into. Nothing leaks - the arena owned it and is already gone.
//
// The other module-level caches (soil tables, the output table, the legacy
// alias map) are NOT reset here: they hold no per-run data, so they are built
// from tools.process_cache_allocator instead and simply live for the process,
// exactly like their C++ statics.
reset_caches :: proc() {
	ref_cache = nil
	ref_cache_valid = nil
}

// ---------------------------------------------------------------------------
// the recursive walk
// ---------------------------------------------------------------------------

// C++: EResult<Json> monica::findAndReplaceReferences(const Json& root, const Json& j)
//
// Copy on write: an array or object without a pattern somewhere below it is
// returned as it is, not rebuilt, and the members stay in their order (the
// C++ rebuilds everything, json11's std::map sorts the keys).
find_and_replace_references :: proc(
	root: jx.Value,
	j: jx.Value,
	allocator := context.allocator,
) -> tl.EResult(jx.Value) {
	res: tl.EResult(jx.Value)
	res.allocator = allocator
	res.result, _ = resolve_refs(root, j, supported_patterns(), &res, allocator)
	return res
}

// The value with the patterns replaced, and whether anything was.
@(private)
resolve_refs :: proc(
	root: jx.Value,
	j: jx.Value,
	sp: map[string]Pattern_Proc,
	res: ^tl.EResult(jx.Value),
	allocator: Allocator,
) -> (
	jx.Value,
	bool,
) {
	#partial switch x in j {
	case jx.Array:
		if len(x) == 0 {
			return j, false
		}
		if name, is_str := x[0].(jx.String); is_str {
			if p, found := sp[string(name)]; found {
				// check for nested function invocations in the arguments
				func_arr := make(jx.Array, len(x), len(x), allocator)
				for item, i in x {
					func_arr[i], _ = resolve_refs(root, item, sp, res, allocator)
				}

				// invoke function
				jaes := p(root, jx.Value(func_arr), allocator)
				tl.append_errors(res, jaes.errs)

				// if successful try to recurse into the result for functions in it
				if tl.success(jaes.errs) {
					v, _ := resolve_refs(root, jaes.result, sp, res, allocator)
					return v, true
				}
				// C++ returns an empty J11Object here, not the original value
				return jx.Value(jx.make_object(0, allocator)), true
			}
		}
		arr: jx.Array
		for item, i in x {
			v, changed := resolve_refs(root, item, sp, res, allocator)
			if changed && arr == nil {
				arr = make(jx.Array, len(x), len(x), allocator)
				copy(arr[:i], x[:i])
			}
			if arr != nil {
				arr[i] = v
			}
		}
		return arr != nil ? jx.Value(arr) : j, arr != nil
	case jx.Object:
		obj: jx.Object
		for m, i in x {
			v, changed := resolve_refs(root, m.value, sp, res, allocator)
			if changed && obj == nil {
				obj = make(jx.Object, len(x), len(x), allocator)
				copy(obj[:i], x[:i])
			}
			if obj != nil {
				obj[i] = jx.Member{m.key, v}
			}
		}
		return obj != nil ? jx.Value(obj) : j, obj != nil
	}
	return j, false
}

// Whether `name` is a reference function (["name", args...] is replaced by
// its result when the documents are resolved).
is_reference_function :: proc(name: string) -> bool {
	return name in supported_patterns()
}
