// Phase 7 checkpoint 1: src/io/output.h/.cpp - the OId/Output data model.
//
// oid::merge/to_json, Output::merge/to_json, and every makeOId(...) factory
// overload are not ported: their only callers are RPC/env-round-trip paths
// (Cap'n Proto bridging, env_to_json debug dumps) this port drops - the CSV
// write path this phase targets builds OId values directly via
// parseOutputIds (build_output.odin) and never serializes them back to
// JSON. "Port on demand" if a later feature needs them.
package monica_io

import "core:fmt"
import "core:strings"
import jx "../../support/jsonx"
import rp "../../support/reflectpath"

// C++: enum OId::OP
OId_Op :: enum {
	AVG,
	MEDIAN,
	SUM,
	MIN,
	MAX,
	FIRST,
	LAST,
	NONE,
	UNDEFINED_OP,
	INT, // not in the C++: integrate over depth (value x thickness, summed)
}

// C++: enum OId::ORGAN
OId_Organ :: enum {
	ROOT,
	LEAF,
	SHOOT,
	FRUIT,
	STRUCT,
	SUGAR,
	UNDEFINED_ORGAN,
}

// How a reflection-backed oid's leaf is turned into the JSON the CSV writer
// prints. A handful of legacy entries truncate (RootDep is
// `int(vc_RootingDepth)`); without CAST_INT those columns would gain decimals.
OId_Cast :: enum {
	NONE,
	INT,
}

// C++: struct monica::OId
//
// path/plan/derived/roundToDigits/castTo/calc/missing are this port's
// extension, not in the C++: an oid reads a field by *path* (plan) or a
// derived value (derived.odin) - the C++'s lambda per id is gone
// (plan-reflective-outputs.md §2.3, outputs.jsonc). `id` is -1, kept for the
// structure's sake.
OId :: struct {
	id:              int, // C++ default: -1
	name:            string,
	display_name:    string,
	unit:            string,
	json_input:      string,
	layer_agg_op:    OId_Op, // C++ default: NONE
	time_agg_op:     OId_Op, // C++ default: AVG
	organ:           OId_Organ, // C++ default: UNDEFINED_ORGAN
	from_layer:      int, // C++ default: -1
	to_layer:        int, // C++ default: -1
	// Not in the C++: a depth range [m], e.g. ["Mois", {"depth": [0, 0.3]}] -
	// one value aggregated over the layers' parts inside it, whatever the
	// layers (oid_is_depth_range). from_layer/to_layer then span all the
	// layers (0, DEPTH_RANGE_TO_LAYER), so the organic outputs' clamp still
	// applies.
	from_depth:      f64, // -1 = no depth range
	to_depth:        f64,

	path:           string, // the path ("derived.*" too)
	// OId is copied by value all over this port (`oid := oid_in`), so the
	// plan MUST be a pointer into a setup-time allocation and never an owned
	// value - see the risk register in plan-reflective-outputs.md §8.
	plan:            ^rp.Path_Plan, // nil for a derived value
	// a derived value (derived.odin: "derived.<name>"); then plan is nil
	derived:         ^Derived_Value,
	round_to_digits: int, // -1 = do not round
	cast_to:         OId_Cast,
	// the object form's "calc" (output_calc.odin), applied per day before
	// roundToDigits/castTo; empty for a plain read
	calc:            []Calc_Step,
	// INT's unit (x m) is set (oid_check_ops)
	unit_integrated: bool,
	// a "round" of a column object or a document's definition: also rounds a
	// value aggregated over layers or a depth range (MONICA 3's names don't)
	round_aggregate: bool,
	// what a value that isn't there is written as (no crop, a layer or organ
	// that isn't there): 0 by default, as in MONICA 3 (Missing_Kind)
	missing:         Missing_Kind,
	missing_number:  f64, // .NUMBER's
	// internal: a missing value is read as null whatever `missing` says (a
	// calc's operands: the column's `missing` applies to the result)
	missing_as_null: bool,
}

// Not in the C++: a column's "missing".
Missing_Kind :: enum u8 {
	ZERO, // 0 (MONICA 3); in a layer aggregate it counts as 0
	NUMBER, // a number, e.g. -9999
	NAN, // NaN
	NULL, // nothing: an empty CSV cell, null in JSON; aggregates skip it
	// a layer: the last layer's value there is (MONICA 3's organic outputs);
	// aggregates skip it; otherwise 0
	LAST,
}

// C++ in-class defaults: id{-1}, layerAggOp{NONE}, timeAggOp{AVG},
// organ{_UNDEFINED_ORGAN_}, fromLayer{-1}, toLayer{-1}
make_default_oid :: proc() -> OId {
	return OId {
		id = -1,
		layer_agg_op = .NONE,
		time_agg_op = .AVG,
		organ = .UNDEFINED_ORGAN,
		from_layer = -1,
		to_layer = -1,
		from_depth = -1,
		to_depth = -1,
		round_to_digits = -1,
		cast_to = .NONE,
	}
}

// C++: inline bool oid::isRange(const OId*)
oid_is_range :: proc(oid: ^OId) -> bool {
	return oid.from_layer >= 0 && oid.to_layer >= 0
}

// a depth range's to_layer: all the layers (get_complex_values stops at the
// column's last one)
DEPTH_RANGE_TO_LAYER :: 1 << 30

// Not in the C++: whether the oid is a depth range (from_depth/to_depth).
oid_is_depth_range :: proc(oid: ^OId) -> bool {
	return oid.from_depth >= 0 && oid.to_depth > oid.from_depth
}

// C++: inline bool oid::isOrgan(const OId*)
oid_is_organ :: proc(oid: ^OId) -> bool {
	return oid.organ != .UNDEFINED_ORGAN
}

// C++: string oid::toString(const OId*, OId::OP)
oid_op_to_string :: proc(op: OId_Op) -> string {
	switch op {
	case .AVG:
		return "AVG"
	case .MEDIAN:
		return "MEDIAN"
	case .SUM:
		return "SUM"
	case .MIN:
		return "MIN"
	case .MAX:
		return "MAX"
	case .FIRST:
		return "FIRST"
	case .LAST:
		return "LAST"
	case .NONE:
		return "NONE"
	case .INT:
		return "INT"
	case .UNDEFINED_OP:
	}
	return "undef"
}

// C++: string oid::toString(const OId*, OId::ORGAN)
oid_organ_to_string :: proc(organ: OId_Organ) -> string {
	switch organ {
	case .ROOT:
		return "Root"
	case .LEAF:
		return "Leaf"
	case .SHOOT:
		return "Shoot"
	case .FRUIT:
		return "Fruit"
	case .STRUCT:
		return "Struct"
	case .SUGAR:
		return "Sugar"
	case .UNDEFINED_ORGAN:
	}
	return "undef"
}

// C++: string oid::toString(const OId*, bool)
oid_to_string :: proc(
	oid: ^OId,
	include_time_agg: bool = false,
	allocator := context.allocator,
) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, "[")
	strings.write_string(&b, oid.name)
	if oid_is_organ(oid) {
		strings.write_string(&b, ", ")
		strings.write_string(&b, oid_organ_to_string(oid.organ))
	} else if oid_is_depth_range(oid) {
		fmt.sbprintf(&b, ", {{depth: [%g, %g, ", oid.from_depth, oid.to_depth)
		strings.write_string(&b, oid_op_to_string(oid.layer_agg_op))
		strings.write_string(&b, "]}")
	} else if oid_is_range(oid) {
		fmt.sbprintf(&b, ", [%d, %d", oid.from_layer + 1, oid.to_layer + 1)
		if oid.layer_agg_op != .NONE {
			strings.write_string(&b, ", ")
			strings.write_string(&b, oid_op_to_string(oid.layer_agg_op))
		}
		strings.write_string(&b, "]")
	} else if oid.from_layer >= 0 {
		fmt.sbprintf(&b, ", %d", oid.from_layer + 1)
	}
	if include_time_agg {
		strings.write_string(&b, ", ")
		strings.write_string(&b, oid_op_to_string(oid.time_agg_op))
	}
	strings.write_string(&b, "]")
	return strings.to_string(b)
}

// C++: string oid::outputName(const OId*)
oid_output_name :: proc(oid: ^OId, allocator := context.allocator) -> string {
	out_name := oid.name
	if oid_is_organ(oid) {
		out_name = strings.concatenate({out_name, "/", oid_organ_to_string(oid.organ)}, allocator)
	}
	if oid.display_name != "" {
		out_name = oid.display_name
	}
	return out_name
}

// C++: struct Output::Data
//
// Exactly one of results / resultsObj is filled, depending on the env's
// "obj-outputs?" (see run.env_return_obj_outputs): results is one column per
// output id (output_columns.odin; the C++ has a JSON array each), resultsObj
// one JSON object per row, keyed by oid_output_name.
Output_Data :: struct {
	orig_spec:   string,
	output_ids:  [dynamic]OId,
	results:     [dynamic]Column,
	results_obj: [dynamic]jx.Value,
}

// C++: struct monica::Output
//
// customId/errors/warnings were dropped by phase 7 ("nothing in the CSV
// write path reads them" - "port on demand"); the ZMQ server phase is that
// demand, since serve-monica-zmq.cpp round-trips customId and reports
// env-merge/climate-read errors back over the wire via output::to_json.
Output :: struct {
	data:      [dynamic]Output_Data,
	custom_id: jx.Value,
	errors:    [dynamic]string,
	warnings:  [dynamic]string,
	// Not in the C++: a server request's parameter sets by hash the server
	// didn't have (run/set_cache.odin) - the client sends them in full
	unknown_hashes: [dynamic]string,
}

// C++: Output monica::makeOutput(std::string error)
//
// The makeOutput(json11::Json) overload alongside it in src/io/output.cpp is
// not ported - nothing calls it here (it needs output::merge, itself unported).
make_output :: proc(error: string, allocator := context.allocator) -> Output {
	output: Output
	output.errors = make([dynamic]string, allocator)
	append(&output.errors, error)
	return output
}

// C++: json11::Json oid::to_json(const OId*)
oid_to_json :: proc(oid: ^OId, allocator := context.allocator) -> jx.Value {
	j := jx.obj(
		allocator,
		{"type", jx.sl("OId")},
		{"id", jx.i(oid.id)},
		{"name", jx.s(oid.name, allocator)},
		{"displayName", jx.s(oid.display_name, allocator)},
		{"unit", jx.s(oid.unit, allocator)},
		{"jsonInput", jx.s(oid.json_input, allocator)},
		{"path", jx.s(oid.path, allocator)},
		{"layerAggOp", jx.i(int(oid.layer_agg_op))},
		{"timeAggOp", jx.i(int(oid.time_agg_op))},
		{"organ", jx.i(int(oid.organ))},
		{"fromLayer", jx.i(oid.from_layer)},
		{"toLayer", jx.i(oid.to_layer)},
	)
	if oid_is_depth_range(oid) { 	// not in the C++
		o := j.(jx.Object)
		jx.obj_put(&o, "fromDepth", jx.f(oid.from_depth))
		jx.obj_put(&o, "toDepth", jx.f(oid.to_depth))
		j = jx.Value(o)
	}
	return j
}

// C++: json11::Json output::to_json(const Output*)
output_to_json :: proc(out: ^Output, allocator := context.allocator) -> jx.Value {
	ds := make(jx.Array, 0, len(out.data), allocator)
	for &dd in out.data {
		rs := make(jx.Array, 0, max(len(dd.results), len(dd.results_obj)), allocator)
		if len(dd.results) > 0 {
			for &r in dd.results {
				row := make(jx.Array, 0, r.rows, allocator)
				for k in 0 ..< r.rows {
					append(&row, column_value(&r, k, allocator))
				}
				append(&rs, jx.Value(row))
			}
		} else {
			append(&rs, ..dd.results_obj[:])
		}
		output_ids := make(jx.Array, 0, len(dd.output_ids), allocator)
		for &o in dd.output_ids {
			append(&output_ids, oid_to_json(&o, allocator))
		}
		append(
			&ds,
			jx.obj(
				allocator,
				{"origSpec", jx.s(dd.orig_spec, allocator)},
				{"outputIds", jx.Value(output_ids)},
				{"results", jx.Value(rs)},
			),
		)
	}

	errs := make(jx.Array, 0, len(out.errors), allocator)
	for e in out.errors {
		append(&errs, jx.s(e, allocator))
	}
	warns := make(jx.Array, 0, len(out.warnings), allocator)
	for w in out.warnings {
		append(&warns, jx.s(w, allocator))
	}

	j := jx.obj(
		allocator,
		{"type", jx.sl("Output")},
		{"customId", out.custom_id},
		{"data", jx.Value(ds)},
		{"errors", jx.Value(errs)},
		{"warnings", jx.Value(warns)},
	)
	if len(out.unknown_hashes) > 0 {
		hs := make(jx.Array, 0, len(out.unknown_hashes), allocator)
		for h in out.unknown_hashes {
			append(&hs, jx.s(h, allocator))
		}
		o := j.(jx.Object)
		jx.obj_put(&o, "unknown_hashes", jx.Value(hs))
		j = jx.Value(o)
	}
	return j
}
