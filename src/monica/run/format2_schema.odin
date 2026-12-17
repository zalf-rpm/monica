// A JSON Schema of format 2 (docs/format2/README.md, Rules; step 4), for editors:
// completion, the units, checks while typing. Written from what the reader
// knows - the structure's keys (F2_*), the names of every kind (monica/names)
// and their fields' types and units (format2_check.odin) - so it can't say
// something else than MONICA reads. `monica-run schema FILE` writes it;
// docs/format2/monica-format2.schema.json is that file (a test checks that
// it is current).
//
// Old names are in it too, marked deprecated (MONICA reads them, with a
// warning). The checks the schema can't do (a unit that doesn't fit, a
// library id that isn't there) MONICA does.
package run

import "core:fmt"
import "core:slice"
import "core:strings"
import nm "../names"
import jx "../../support/jsonx"

SCHEMA_ID :: "https://raw.githubusercontent.com/zalf-rpm/monica/main/docs/format2/monica-format2.schema.json"

@(private = "file")
Sch :: struct {
	a: Allocator,
}

format2_schema :: proc(allocator := context.allocator) -> jx.Value {
	s := Sch{allocator}
	a := allocator
	defs := make(jx.Object, 0, a)

	// shared pieces
	jx.obj_put(&defs, "value_with_unit", obj(&s,
		{"description", str(&s, "[value, \"unit\"]: converted into the parameter's unit if it fits")},
		{"type", str(&s, "array")},
		{"items", arr(&s, obj(&s, {"type", str(&s, "number")}), obj(&s, {"type", str(&s, "string")}))},
		{"minItems", jx.f(2)},
		{"maxItems", jx.f(2)},
	))
	jx.obj_put(&defs, "numbers_with_unit", obj(&s,
		{"description", str(&s, "[[values], \"unit\"]")},
		{"type", str(&s, "array")},
		{"items", arr(&s, obj(&s, {"type", str(&s, "array")}), obj(&s, {"type", str(&s, "string")}))},
		{"minItems", jx.f(2)},
		{"maxItems", jx.f(2)},
	))
	jx.obj_put(&defs, "date", obj(&s,
		{"type", str(&s, "string")},
		{"pattern", str(&s, `^-?\d{4}-\d{2}-\d{2}$`)},
		{"description", str(&s, "a date YYYY-MM-DD (0000-, 0001-: relative to the year)")},
	))
	jx.obj_put(&defs, "section_include", obj(&s,
		{"description", str(&s, "the section from a file (relative to this document); the file holds exactly what would stand here")},
		{"type", str(&s, "object")},
		{"properties", obj(&s, {"include", obj(&s, {"type", str(&s, "string")})})},
		{"required", arr(&s, str(&s, "include"))},
		{"additionalProperties", jx.b(false)},
		{"patternProperties", x_keys(&s)},
	))
	jx.obj_put(&defs, "sha256", obj(&s,
		{"description", str(&s, "a parameter set (or a list of them) by the sha256 of its canonical dump - a server's requests only; the server answers \"unknown_hashes\" for those it doesn't have. Optionally with values changed")},
		{"type", str(&s, "object")},
		{"properties", obj(&s, {"sha256", obj(&s, {"type", str(&s, "string")}, {"pattern", str(&s, "^[0-9a-f]{64}$")})}, {"override", obj(&s, {"type", str(&s, "object")})})},
		{"required", arr(&s, str(&s, "sha256"))},
		{"additionalProperties", jx.b(false)},
		{"patternProperties", x_keys(&s)},
	))
	jx.obj_put(&defs, "include", obj(&s,
		{"description", str(&s, "a parameter set from a file (relative to include_base_path), optionally with values changed")},
		{"type", str(&s, "object")},
		{"properties", obj(&s, {"include", obj(&s, {"type", str(&s, "string")})}, {"override", obj(&s, {"type", str(&s, "object")})})},
		{"required", arr(&s, str(&s, "include"))},
		{"additionalProperties", jx.b(false)},
		{"patternProperties", x_keys(&s)},
	))

	// every kind: its parameters
	for kind in nm.Names_Kind {
		if kind == .None || len(nm.names_of(kind)) == 0 {
			continue
		}
		jx.obj_put(&defs, kind_def(&s, kind), kind_schema(&s, kind))
	}

	// the structure
	jx.obj_put(&defs, "crop", crop_schema(&s))
	jx.obj_put(&defs, "workstep", workstep_schema(&s))
	cm := kind_schema(&s, .Cultivation_Method)
	{
		o := cm.(jx.Object)
		props := jx.get(cm, "properties").(jx.Object)
		jx.obj_put(&props, "worksteps", obj(&s, {"type", str(&s, "array")}, {"items", ref(&s, "workstep")}))
		jx.obj_set(&o, "properties", jx.Value(props), a)
		cm = jx.Value(o)
	}
	jx.obj_set(&defs, "Cultivation_Method", cm, a)
	jx.obj_put(&defs, "rotation", obj(&s, {"type", str(&s, "array")}, {"items", ref(&s, "Cultivation_Method")}))

	top := make(jx.Object, 0, a)
	jx.obj_put(&top, "$schema", str(&s, "http://json-schema.org/draft-07/schema#"))
	jx.obj_put(&top, "$id", str(&s, SCHEMA_ID))
	jx.obj_put(&top, "title", str(&s, "MONICA format 2"))
	jx.obj_put(&top, "description", str(&s, "One MONICA simulation (docs/how-to-use.md, docs/format2/README.md). Written by monica-run schema."))
	jx.obj_put(&top, "type", str(&s, "object"))
	jx.obj_put(&top, "required", arr(&s, str(&s, "format")))

	props := make(jx.Object, 0, a)
	jx.obj_put(&props, "$schema", obj(&s, {"type", str(&s, "string")}))
	for k in F2_TOP_KEYS {
		ks := top_key_schema(&s, k)
		if k != "format" && k != "include_base_path" && k != "custom_id" && k != "shared_id" {
			// a section may be {"include": "file.jsonc"}
			ks = obj(&s, {"anyOf", arr(&s, ks, ref(&s, "section_include"))})
		}
		jx.obj_put(&props, k, ks)
	}
	jx.obj_put(&top, "properties", jx.Value(props))
	jx.obj_put(&top, "additionalProperties", jx.b(false))
	jx.obj_put(&top, "patternProperties", x_keys(&s))
	jx.obj_put(&top, "definitions", jx.Value(defs))
	return jx.Value(top)
}

// ---------------------------------------------------------------------------

@(private = "file")
str :: proc(s: ^Sch, v: string) -> jx.Value {
	return jx.s(v, s.a)
}

@(private = "file")
obj :: proc(s: ^Sch, pairs: ..jx.Pair) -> jx.Value {
	return jx.obj(s.a, ..pairs)
}

@(private = "file")
arr :: proc(s: ^Sch, items: ..jx.Value) -> jx.Value {
	return jx.arr(s.a, ..items)
}

@(private = "file")
ref :: proc(s: ^Sch, def: string) -> jx.Value {
	return obj(s, {"$ref", jx.s(strings.concatenate({"#/definitions/", def}, s.a), s.a)})
}

@(private = "file")
x_keys :: proc(s: ^Sch) -> jx.Value {
	return obj(s, {"^x-", obj(s, {"description", str(s, "for scripts: MONICA doesn't read it")})})
}

// an object with these properties and nothing else (but x-* keys)
@(private = "file")
closed :: proc(s: ^Sch, props: jx.Object, description := "") -> jx.Value {
	o := make(jx.Object, 0, s.a)
	if description != "" {
		jx.obj_put(&o, "description", str(s, description))
	}
	jx.obj_put(&o, "type", str(s, "object"))
	jx.obj_put(&o, "properties", jx.Value(props))
	jx.obj_put(&o, "additionalProperties", jx.b(false))
	jx.obj_put(&o, "patternProperties", x_keys(s))
	return jx.Value(o)
}

@(private = "file")
kind_def :: proc(s: ^Sch, kind: nm.Names_Kind) -> string {
	return fmt.aprintf("%v", kind, allocator = s.a)
}

@(private = "file")
is_fertilizer :: proc(kind: nm.Names_Kind) -> bool {
	return kind == .Mineral_Fertilizer || kind == .Organic_Fertilizer
}

// a parameter set of a kind: the object, an include, a library id
// (fertilizers); a list of them where a kind is a list (a soil profile)
@(private = "file")
param_set_schema :: proc(s: ^Sch, kind: nm.Names_Kind) -> jx.Value {
	alts := make(jx.Array, 0, s.a)
	append(&alts, ref(s, kind_def(s, kind)))
	append(&alts, ref(s, "include"))
	append(&alts, ref(s, "sha256"))
	if is_fertilizer(kind) {
		lib := kind == .Mineral_Fertilizer ? "library.mineral_fertilizers" : "library.organic_fertilizers"
		append(&alts, obj(s, {"type", str(s, "string")}, {"description", jx.s(strings.concatenate({"an id in ", lib}, s.a), s.a)}))
	}
	if kind == .Soil_Layer {
		append(&alts, obj(s, {"type", str(s, "string")}, {"pattern", str(s, "^capnp://")}, {"description", str(s, "a soil profile from a Cap'n Proto Profile service (a sturdy ref) - read by the servers")}))
	}
	if kind == .Soil_Layer || kind == .Yield_Component {
		append(&alts, obj(s, {"type", str(s, "array")}, {"items", obj(s, {"anyOf", arr(s, ref(s, kind_def(s, kind)), ref(s, "include"), ref(s, "sha256"))})}))
	}
	return obj(s, {"anyOf", jx.Value(alts)})
}

// the parameters of a kind: every name (old ones deprecated)
@(private = "file")
kind_schema :: proc(s: ^Sch, kind: nm.Names_Kind) -> jx.Value {
	props := make(jx.Object, 0, s.a)
	names := nm.names_of(kind)
	// new names first, sorted; then the old ones
	news := make([dynamic]string, 0, len(names), context.temp_allocator)
	for n in names {
		if !slice.contains(news[:], n.new) {
			append(&news, n.new)
		}
	}
	slice.sort(news[:])
	for new in news {
		jx.obj_put(&props, new, key_schema(s, kind, new, ""))
	}
	for n in names {
		if n.old != n.new && !jx.obj_has(props, n.old) {
			jx.obj_put(&props, n.old, key_schema(s, kind, n.new, n.old))
		}
	}
	if kind == .Workstep {
		jx.obj_put(&props, "type", obj(s, {"type", str(s, "string")}))
	}
	return closed(s, props)
}

// a key's value: a nested parameter set, or by its field
@(private = "file")
key_schema :: proc(s: ^Sch, kind: nm.Names_Kind, new, old: string) -> jx.Value {
	sub := nm.Names_Kind.None
	for n in nm.names_of(kind) {
		if n.new == new {
			sub = n.sub
			break
		}
	}
	o := make(jx.Object, 0, s.a)
	if sub != .None {
		for m in param_set_schema(s, sub).(jx.Object) {
			append(&o, m)
		}
	} else {
		value_schema(s, &o, kind, new)
	}
	if old != "" {
		msg := fmt.aprintf("the old name of '%s'", new, allocator = s.a)
		jx.obj_put(&o, "deprecated", jx.b(true))
		jx.obj_put(&o, "deprecationMessage", jx.s(msg, s.a))
	}
	return jx.Value(o)
}

// type and unit from the field of the key
@(private = "file")
value_schema :: proc(s: ^Sch, o: ^jx.Object, kind: nm.Names_Kind, key: string) {
	fs, ok := field_spec(kind, key)
	if !ok {
		return
	}
	desc := ""
	if fs.has_unit && fs.unit != "" {
		desc = fmt.aprintf("unit: %s%s", fs.unit, fs.sure ? "" : " (a guess)", allocator = s.a)
	}
	switch shape_of(fs.type) {
	case .Other:
	case .Number:
		jx.obj_put(o, "anyOf", arr(s, obj(s, {"type", str(s, "number")}), ref(s, "value_with_unit")))
	case .Integer:
		jx.obj_put(o, "anyOf", arr(s, obj(s, {"type", str(s, "integer")}), ref(s, "value_with_unit")))
	case .Bool:
		jx.obj_put(o, "type", str(s, "boolean"))
	case .Text:
		jx.obj_put(o, "type", str(s, "string"))
	case .Date:
		for m in ref(s, "date").(jx.Object) {
			append(o, m)
		}
	case .Numbers:
		jx.obj_put(o, "anyOf", arr(s, obj(s, {"type", str(s, "array")}), ref(s, "numbers_with_unit")))
	case .Texts:
		jx.obj_put(o, "type", str(s, "array"))
		jx.obj_put(o, "items", obj(s, {"type", str(s, "string")}))
	case .Bools:
		jx.obj_put(o, "type", str(s, "array"))
		jx.obj_put(o, "items", obj(s, {"type", str(s, "boolean")}))
	}
	if desc != "" {
		jx.obj_put(o, "description", jx.s(desc, s.a))
	}
}

@(private = "file")
crop_schema :: proc(s: ^Sch) -> jx.Value {
	props := make(jx.Object, 0, s.a)
	jx.obj_put(&props, "is_winter_crop", obj(s, {"type", str(s, "boolean")}))
	jx.obj_put(&props, "is_perennial_crop", obj(s, {"type", str(s, "boolean")}))
	jx.obj_put(&props, "species", param_set_schema(s, .Species))
	jx.obj_put(&props, "cultivar", param_set_schema(s, .Cultivar))
	jx.obj_put(&props, "residue", param_set_schema(s, .Crop_Residue))
	phase := make(jx.Object, 0, s.a)
	jx.obj_put(&phase, "species", param_set_schema(s, .Species))
	jx.obj_put(&phase, "cultivar", param_set_schema(s, .Cultivar))
	jx.obj_put(&props, "perennial_phase", closed(s, phase, "a perennial crop's parameters after the first year"))
	assert(len(props) == len(F2_CROP_KEYS))
	return obj(s, {"anyOf", arr(s,
		obj(s, {"type", str(s, "string")}, {"description", str(s, "an id in library.crops")}),
		closed(s, props),
	)})
}

// a workstep: "type" says which kind; its keys and the common ones
@(private = "file")
workstep_schema :: proc(s: ^Sch) -> jx.Value {
	types := make(jx.Array, 0, s.a)
	all_of := make(jx.Array, 0, s.a)
	common := kind_schema(s, .Workstep)
	for t in nm.WORKSTEP_TYPES {
		append(&types, str(s, t.type))
		own := kind_schema(s, t.kind)
		props := make(jx.Object, 0, s.a)
		for m in jx.object_items(jx.get(common, "properties")) {
			jx.obj_put(&props, m.key, m.value)
		}
		for m in jx.object_items(jx.get(own, "properties")) {
			jx.obj_set(&props, m.key, m.value, s.a)
		}
		if t.kind == .Sowing || t.kind == .Transplant || t.kind == .Automatic_Sowing {
			jx.obj_set(&props, "crop", ref(s, "crop"), s.a)
		}
		jx.obj_set(&props, "type", obj(s, {"const", str(s, t.type)}), s.a)
		append(&all_of, obj(s,
			{"if", obj(s, {"properties", obj(s, {"type", obj(s, {"const", str(s, t.type)})})})},
			{"then", closed(s, props)},
		))
	}
	for o in nm.OLD_WORKSTEP_TYPES {
		append(&types, str(s, o.old))
	}
	return obj(s,
		{"type", str(s, "object")},
		{"required", arr(s, str(s, "type"))},
		{"properties", obj(s, {"type", obj(s, {"enum", jx.Value(types)})})},
		{"allOf", jx.Value(all_of)},
	)
}

@(private = "file")
top_key_schema :: proc(s: ^Sch, key: string) -> jx.Value {
	switch key {
	case "format":
		return obj(s, {"const", str(s, FORMAT2)})
	case "include_base_path":
		return obj(s, {"type", str(s, "string")}, {"description", str(s, "where parameter set includes are read from (default ${MONICA_PARAMETERS}/)")})
	case "run":
		p := make(jx.Object, 0, s.a)
		jx.obj_put(&p, "start", ref(s, "date"))
		jx.obj_put(&p, "end", ref(s, "date"))
		assert(len(p) == len(F2_RUN_KEYS))
		return closed(s, p)
	case "climate":
		p := make(jx.Object, 0, s.a)
		jx.obj_put(&p, "files", obj(s, {"anyOf", arr(s, obj(s, {"type", str(s, "string")}), obj(s, {"type", str(s, "array")}, {"items", obj(s, {"type", str(s, "string")})}))}))
		csv := kind_schema(s, .Csv_Options)
		{
			co := csv.(jx.Object)
			cp := jx.get(csv, "properties").(jx.Object)
			col := make(jx.Object, 0, s.a)
			jx.obj_put(&col, "from", obj(s, {"type", str(s, "string")}, {"description", str(s, "the file's column (default: the element's name)")}))
			jx.obj_put(&col, "unit", obj(s, {"type", str(s, "string")}))
			jx.obj_put(&col, "calc", obj(s, {"type", str(s, "array")}))
			jx.obj_put(&col, "pattern", obj(s, {"type", str(s, "string")}))
			jx.obj_put(&col, "value", obj(s, {"type", str(s, "number")}))
			assert(len(col) == len(F2_COLUMN_KEYS))
			jx.obj_put(&cp, "columns", obj(s,
				{"description", str(s, "by MONICA's climate element: the file's header, or {from, unit, calc, pattern}")},
				{"type", str(s, "object")},
				{"additionalProperties", obj(s, {"anyOf", arr(s, obj(s, {"type", str(s, "string")}), closed(s, col))})},
			))
			jx.obj_set(&co, "properties", jx.Value(cp), s.a)
			csv = jx.Value(co)
		}
		jx.obj_put(&p, "csv", csv)
		jx.obj_put(&p, "data", obj(s, {"type", str(s, "object")}))
		jx.obj_put(&p, "text", obj(s, {"type", str(s, "string")}))
		{
			sr := obj(s, {"type", str(s, "string")}, {"pattern", str(s, "^capnp://")})
			jx.obj_put(&p, "capnp", obj(s,
				{"anyOf", arr(s, sr, obj(s, {"type", str(s, "array")}, {"items", sr}))},
				{"description", str(s, "climate data from Cap'n Proto TimeSeries services (sturdy refs), merged with the files' - read by the servers")},
			))
		}
		jx.obj_put(&p, "annual_average_temperature", obj(s, {"anyOf", arr(s, obj(s, {"type", str(s, "number")}), ref(s, "value_with_unit"))}, {"description", str(s, "unit: °C")}))
		jx.obj_put(&p, "annual_temperature_amplitude", obj(s, {"anyOf", arr(s, obj(s, {"type", str(s, "number")}), ref(s, "value_with_unit"))}, {"description", str(s, "unit: °C")}))
		assert(len(p) == len(F2_CLIMATE_KEYS))
		return closed(s, p)
	case "site":
		site := kind_schema(s, .Site)
		so := site.(jx.Object)
		sp := jx.get(site, "properties").(jx.Object)
		jx.obj_put(&sp, "groundwater_information", closed(s, obj_of(s, {"depths", obj(s, {"type", str(s, "object")}, {"description", str(s, "{\"date\": depth [m], ...}")})})))
		jx.obj_set(&so, "properties", jx.Value(sp), s.a)
		return jx.Value(so)
	case "parameters":
		p := make(jx.Object, 0, s.a)
		for ps in F2_PARAMS {
			jx.obj_put(&p, ps.key, param_set_schema(s, ps.kind))
		}
		return closed(s, p)
	case "library":
		p := make(jx.Object, 0, s.a)
		jx.obj_put(&p, "crops", obj(s, {"type", str(s, "object")}, {"additionalProperties", ref(s, "crop")}))
		jx.obj_put(&p, "mineral_fertilizers", obj(s, {"type", str(s, "object")}, {"additionalProperties", param_set_schema(s, .Mineral_Fertilizer)}))
		jx.obj_put(&p, "organic_fertilizers", obj(s, {"type", str(s, "object")}, {"additionalProperties", param_set_schema(s, .Organic_Fertilizer)}))
		{
			// an output definition (a column object; mio.OUTPUT_DEFINITION_KEYS)
			dp := make(jx.Object, 0, s.a)
			jx.obj_put(&dp, "path", obj(s, {"type", str(s, "string")}, {"description", str(s, "a path into the model or an output's name")}))
			jx.obj_put(&dp, "name", obj(s, {"type", str(s, "string")}, {"description", str(s, "the column's name (default: the definition's)")}))
			jx.obj_put(&dp, "unit", obj(s, {"type", str(s, "string")}))
			jx.obj_put(&dp, "round", obj(s, {"type", str(s, "integer")}))
			jx.obj_put(&dp, "cast", obj(s, {"enum", jx.Value(jx.arr(s.a, jx.sl("INT")))}))
			jx.obj_put(&dp, "layers", obj(s))
			jx.obj_put(&dp, "organ", obj(s, {"type", str(s, "string")}))
			jx.obj_put(&dp, "agg", obj(s, {"type", str(s, "string")}))
			jx.obj_put(&dp, "calc", obj(s, {"type", str(s, "array")}))
			jx.obj_put(&dp, "missing", obj(s,
				{"description", str(s, "what a value that isn't there is written as: a number (default 0), \"NaN\", null (an empty cell) or \"last\" (a layer: the last layer's value there is)")},
				{"anyOf", arr(s, obj(s, {"type", str(s, "number")}), obj(s, {"enum", arr(s, str(s, "NaN"), str(s, "last"))}), obj(s, {"type", str(s, "null")}))},
			))
			jx.obj_put(&dp, "description", obj(s, {"type", str(s, "string")}))
			def := obj(s,
				{"description", str(s, "an output's definition, as a column object")},
				{"type", str(s, "object")},
				{"required", arr(s, str(s, "path"))},
				{"properties", jx.Value(dp)},
				{"additionalProperties", jx.b(false)},
				{"patternProperties", x_keys(s)},
			)
			defs := obj(s, {"type", str(s, "object")}, {"additionalProperties", def}, {"patternProperties", x_keys(s)})
			one := obj(s, {"anyOf", arr(s, ref(s, "section_include"), defs)})
			jx.obj_put(&p, "outputs", obj(s,
				{"description", str(s, "output names: name -> definition; an object, a file ({\"include\": ...}) or a list of them")},
				{"anyOf", arr(s, one, obj(s, {"type", str(s, "array")}, {"items", one}))},
			))
		}
		assert(len(p) == len(F2_LIBRARY_KEYS))
		return closed(s, p)
	case "rotation":
		return ref(s, "rotation")
	case "rotations":
		p := make(jx.Object, 0, s.a)
		jx.obj_put(&p, "start", ref(s, "date"))
		jx.obj_put(&p, "end", ref(s, "date"))
		jx.obj_put(&p, "rotation", ref(s, "rotation"))
		assert(len(p) == len(F2_ROTATIONS_KEYS))
		return obj(s, {"type", str(s, "array")}, {"items", closed(s, p)})
	case "modules":
		return ref(s, kind_def(s, .Modules))
	case "output":
		p := make(jx.Object, 0, s.a)
		jx.obj_put(&p, "write_file", obj(s, {"type", str(s, "boolean")}))
		jx.obj_put(&p, "file", obj(s, {"type", str(s, "string")}, {"description", str(s, "relative to the document")}))
		jx.obj_put(&p, "file_per_event", obj(s, {"type", str(s, "boolean")}))
		jx.obj_put(&p, "rows_as_objects", obj(s, {"type", str(s, "boolean")}))
		csv := make(jx.Object, 0, s.a)
		jx.obj_put(&csv, "include_header_row", obj(s, {"type", str(s, "boolean")}))
		jx.obj_put(&csv, "include_units_row", obj(s, {"type", str(s, "boolean")}))
		jx.obj_put(&csv, "include_aggregation_rows", obj(s, {"type", str(s, "boolean")}))
		jx.obj_put(&csv, "separator", obj(s, {"type", str(s, "string")}))
		jx.obj_put(&csv, "precision", obj(s, {"type", str(s, "integer")}))
		assert(len(csv) == len(OUTPUT_CSV_NAMES))
		jx.obj_put(&p, "csv", closed(s, csv))
		ev := make(jx.Object, 0, s.a)
		jx.obj_put(&ev, "event", obj(s))
		jx.obj_put(&ev, "columns", obj(s, {"type", str(s, "array")}))
		jx.obj_put(&ev, "file", obj(s, {"type", str(s, "string")}))
		jx.obj_put(&ev, "name", obj(s, {"type", str(s, "string")}, {"description", str(s, "the section's name (and with file_per_event the file's)")}))
		assert(len(ev) == len(F2_EVENT_KEYS))
		// a shortcut: "monica:water-balance", {"include": ..., "event"/"file"/"name": ...}
		inc := make(jx.Object, 0, s.a)
		jx.obj_put(&inc, "include", obj(s, {"type", str(s, "string")}, {"description", str(s, "a shortcut (monica:weather, monica:crop-daily, monica:crop-summary, monica:water-balance) or a file holding an event")}))
		jx.obj_put(&inc, "event", obj(s))
		jx.obj_put(&inc, "file", obj(s, {"type", str(s, "string")}))
		jx.obj_put(&inc, "name", obj(s, {"type", str(s, "string")}))
		assert(len(inc) == len(F2_EVENT_INCLUDE_KEYS))
		with_columns := closed(s, ev).(jx.Object)
		jx.obj_put(&with_columns, "required", jx.arr(s.a, str(s, "event"), str(s, "columns")))
		with_include := closed(s, inc).(jx.Object)
		jx.obj_put(&with_include, "required", jx.arr(s.a, str(s, "include")))
		item := obj(s, {"anyOf", jx.arr(s.a,
			obj(s, {"type", str(s, "string")}, {"pattern", str(s, "^monica:")}),
			jx.Value(with_columns),
			jx.Value(with_include),
		)})
		jx.obj_put(&p, "events", obj(s, {"type", str(s, "array")}, {"items", item}))
		assert(len(p) == len(F2_OUTPUT_KEYS))
		jx.obj_put(&p, "obj_outputs", obj(s, {"type", str(s, "boolean")}, {"deprecated", jx.b(true)}, {"deprecationMessage", str(s, "the old name of 'rows_as_objects'")}))
		return closed(s, p)
	case "custom_id":
		return obj(s, {"description", str(s, "servers: any value, returned in the reply (customId)")})
	case "shared_id":
		return obj(s, {"type", str(s, "string")}, {"description", str(s, "servers (ZeroMQ): sent ahead of the reply")})
	case "intercrops":
		p := make(jx.Object, 0, s.a)
		for k in F2_INTERCROP_KEYS {
			jx.obj_put(&p, k, top_key_schema(s, k))
		}
		return obj(s,
			{"description", str(s, "crops grown together with the one of rotation/rotations (intercropping): each its rotation(s) and output")},
			{"type", str(s, "array")},
			{"items", closed(s, p)},
		)
	}
	panic(fmt.tprintf("format2_schema: no schema for the key '%s'", key))
}

@(private = "file")
obj_of :: proc(s: ^Sch, pairs: ..jx.Pair) -> jx.Object {
	return jx.obj(s.a, ..pairs).(jx.Object)
}
