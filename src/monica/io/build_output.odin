// Port of io/build-output.{h,cpp} of the C++ MONICA 3: the output ids - how a name, a path or a
// column object becomes an OId (parse_output_ids), and the layer and time
// aggregation of their values.
//
// The C++ had a table of ~181 output ids, each a lambda. Here every name is a
// definition in outputs.jsonc (a column object: a path, rounding, unit, ...);
// what a path can't reach because it is computed is a derived value
// (derived.odin, "derived.*"). A name, a path and a derived value are read
// the same way (output_paths.odin); no output has code of its own. Verified
// against the C++ over its test suites (66 simulations, byte-identical).
//
// Dropped: the getCompareOp/applyCompareOp/buildExpression/
// buildCompareExpression machinery, AND its sibling getPrimitiveCalcOp/
// applyPrimitiveCalcOp/buildPrimitiveCalcExpression (the SetValue-only
// `["=", a, op, b]` arithmetic-expression array syntax) - see
// run/worksteps.odin's set_value_merge for why the latter stays deferred
// even though SetValue itself is now ported. Grepped sim-min.json's entire
// output.events/_events section: every spec is either a shortcut string
// ("daily"/"crop"/"yearly"/"run"), a workstep-event-name string
// ("OrganicFertilization"), or a plain output-id array - never the
// `["while"|"at", [oid, "op", value]]` comparison-expression array syntax
// buildCompareExpression exists for. "Port on demand" if a future fixture
// needs either.
//
package monica_io

import jx "../../support/jsonx"
import rp "../../support/reflectpath"
import tl "../../support/tools"
import un "../../support/units"
import core "../core"
import "core:fmt"
import "core:log"
import "core:strings"
import "core:sync"

// C++: double monica::applyOIdOP(OId::OP, const vector<double>&)
//
// NOTE(c++-quirk): the MEDIAN case calls Tools::median(vs) directly on vs in
// whatever order the caller built it - median's own doc comment says it
// "expects an ordered vector", but applyOIdOP never sorts vs first. Not
// exercised by any of this port's 21 ids (none use MEDIAN), reproduced
// as-is rather than "fixed" with an unrequested sort.
apply_oid_op :: proc(op: OId_Op, vs: []f64) -> f64 {
	v := 0.0
	if len(vs) > 0 {
		v = vs[len(vs) - 1]
		switch op {
		case .AVG:
			sum := 0.0
			for x in vs {
				sum += x
			}
			v = sum / f64(len(vs))
		case .MEDIAN:
			v = tl.median(vs)
		case .SUM, .INT: // INT: the values already times the thickness
			sum := 0.0
			for x in vs {
				sum += x
			}
			v = sum
		case .MIN:
			mn, _ := tl.min_max(vs)
			v = mn
		case .MAX:
			_, mx := tl.min_max(vs)
			v = mx
		case .FIRST:
			v = vs[0]
		case .LAST, .NONE, .UNDEFINED_OP:
		}
	}
	return v
}

// C++: Json monica::applyOIdOP(OId::OP, const vector<Json>&)
//
// Time aggregation of whatever an output produced each day: a scalar per
// day aggregates to a scalar; an array per day - a layer range without its
// own layer op, e.g. ["N", [1, 3]] in a yearly section - aggregates element
// by element (per layer) to an array.
//
// NOTE(c++-quirk): the element count comes from the first day's array; a
// later, longer one would index past it in the C++ (undefined behaviour) -
// its extra elements are ignored here instead.
apply_oid_op_json :: proc(op: OId_Op, js: []jx.Value, allocator := context.allocator) -> jx.Value {
	if len(js) > 0 && jx.is_array(js[0]) {
		dss := make([][dynamic]f64, len(jx.array_items(js[0])), context.temp_allocator)
		for &ds in dss {
			ds = make([dynamic]f64, 0, len(js), context.temp_allocator) // not the heap
		}
		for j in js {
			for j2, i in jx.array_items(j) {
				// not in the C++: a missing value ("missing": null) is left out
				if i < len(dss) && !jx.is_null(j2) {
					append(&dss[i], jx.number_value(j2))
				}
			}
		}
		r := make(jx.Array, 0, len(dss), allocator)
		for ds in dss {
			append(&r, len(ds) > 0 || len(js) == 0 ? jx.f(apply_oid_op(op, ds[:])) : nil)
		}
		return jx.Value(r)
	}
	ds := make([dynamic]f64, 0, len(js), context.temp_allocator)
	for j in js {
		if !jx.is_null(j) {
			append(&ds, jx.number_value(j))
		}
	}
	if len(ds) == 0 && len(js) > 0 {
		return nil // every day missing
	}
	return jx.f(apply_oid_op(op, ds[:]))
}

// C++: template<typename T> Json getComplexValues(OId, function<T(int)>, int)
//
// get_value takes `model` as an explicit parameter instead of capturing it -
// Odin `proc` values can't close over anything, the same capture-workaround
// shape used throughout this port.
get_complex_values :: proc(
	model: ^core.Monica_Model,
	oid_in: OId,
	get_value: proc(_: ^core.Monica_Model, _: int) -> f64,
	round_to_digits: int = 0,
	allocator := context.allocator,
) -> jx.Value {
	oid := oid_in
	if oid_is_organ(&oid) {
		oid.to_layer = int(oid.organ)
		oid.from_layer = int(oid.organ)
	}

	// Not in the C++: with a "missing" other than 0 (or in a calc) a layer
	// or organ that isn't there is written as that, and left out of a layer
	// aggregate; with 0 (MONICA 3) it is a 0, also in the aggregate.
	marks_missing := oid.missing != .ZERO || oid.missing_as_null

	if oid_is_depth_range(&oid) {
		v, found := get_depth_range_value(model, oid, get_value)
		if !found && marks_missing {
			if oid.missing == .LAST && !oid.missing_as_null {
				return jx.f(last_layer_value(model, oid, get_value, len(model.soil_column.layers)))
			}
			return missing_value(oid)
		}
		return jx.f(v)
	}

	multiple_values := make([dynamic]jx.Value, 0, allocator)
	vs := make([dynamic]f64, 0, allocator)
	for i := oid.from_layer; i <= oid.to_layer; i += 1 {
		v := 0.0
		ok := i >= 0
		if i >= 0 {
			// A reflection-backed oid reuses this loop instead of forking the
			// layer-range and aggregation semantics into a second copy - the
			// open (unindexed) dimension of its path IS `i`. get_value is nil
			// for those oids (output_paths.odin: resolve_oid_value).
			if oid.plan != nil {
				v, ok = rp.resolve_f64(oid.plan, model_root(model), i)
			} else if oid.derived != nil {
				v, ok = oid.derived.at(model, i)
			} else {
				v = get_value(model, i)
			}
		}
		if !ok && marks_missing {
			if oid.layer_agg_op == .NONE {
				if oid.missing == .LAST && !oid.missing_as_null {
					append(&multiple_values, jx.f(round_or_not(last_layer_value(model, oid, get_value, i), round_to_digits)))
				} else {
					append(&multiple_values, missing_value(oid))
				}
			}
			continue
		}
		if oid.layer_agg_op == .NONE {
			append(&multiple_values, jx.f(round_or_not(v, round_to_digits)))
		} else if oid.layer_agg_op == .INT { 	// not in the C++
			layers := model.soil_column.layers[:]
			append(&vs, 0 <= i && i < len(layers) ? v * layers[i].thickness : 0.0)
		} else {
			append(&vs, v)
		}
	}

	if oid.layer_agg_op == .NONE {
		return jx.Value(jx.Array(multiple_values))
	}
	if len(vs) == 0 && marks_missing {
		if oid.missing == .LAST && !oid.missing_as_null {
			return jx.f(last_layer_value(model, oid, get_value, oid.from_layer))
		}
		return missing_value(oid)
	}
	return jx.f(apply_oid_op(oid.layer_agg_op, vs[:]))
}

// Not in the C++ ("missing": "last"): the value of the last layer before
// `before` that has one, 0 if none has. MONICA 3 cut a range of its organic
// outputs at the last organic layer: a layer past it gave that layer's value.
@(private)
last_layer_value :: proc(
	model: ^core.Monica_Model,
	oid: OId,
	get_value: proc(_: ^core.Monica_Model, _: int) -> f64,
	before: int,
) -> f64 {
	for j := min(before, len(model.soil_column.layers)) - 1; j >= 0; j -= 1 {
		v, ok := 0.0, true
		if oid.plan != nil {
			v, ok = rp.resolve_f64(oid.plan, model_root(model), j)
		} else if oid.derived != nil {
			v, ok = oid.derived.at(model, j)
		} else {
			v = get_value(model, j)
		}
		if ok {
			return v
		}
	}
	return 0
}

// Not in the C++: a depth range's value (oid_is_depth_range) - each layer
// counts with its part inside [from_depth, to_depth): AVG averages by that
// part's thickness (a state such as Mois), SUM adds the layer's share (an
// amount per layer such as Nmin [kgN ha-1]), INT adds value x the part's
// thickness (a value per volume such as NO3 [kgN m-3]); MIN, MAX, ... take the layers that
// reach into the range. Only the soil column's layers (and those up to
// to_layer, the organic outputs' clamp) count; nothing in the range gives 0
// (found: false). A layer whose value isn't there counts as 0, or with
// oid.missing other than 0 not at all.
@(private)
get_depth_range_value :: proc(
	model: ^core.Monica_Model,
	oid: OId,
	get_value: proc(_: ^core.Monica_Model, _: int) -> f64,
) -> (
	value: f64,
	found: bool,
) {
	marks_missing := oid.missing != .ZERO || oid.missing_as_null
	EPS :: 1e-9 // [m] the layers' summed depths aren't exact (3 x 0.1 > 0.3)
	layers := model.soil_column.layers[:]
	vs := make([dynamic]f64, 0, len(layers), context.temp_allocator)
	weighted_sum, covered := 0.0, 0.0
	top := 0.0
	for i := 0; i < len(layers) && i <= oid.to_layer; i += 1 {
		thickness := layers[i].thickness
		bottom := top + thickness
		inside := min(bottom, oid.to_depth) - max(top, oid.from_depth) // [m]
		top = bottom
		if inside <= EPS {
			if bottom >= oid.to_depth {
				break
			}
			continue
		}
		v := 0.0
		ok := true
		if oid.plan != nil {
			v, ok = rp.resolve_f64(oid.plan, model_root(model), i)
		} else if oid.derived != nil {
			v, ok = oid.derived.at(model, i)
		} else {
			v = get_value(model, i)
		}
		if !ok && marks_missing {
			continue
		}
		append(&vs, v)
		#partial switch oid.layer_agg_op {
		case .AVG:
			weighted_sum += v * inside
			covered += inside
		case .SUM:
			weighted_sum += v * inside / thickness
		case .INT:
			weighted_sum += v * inside
		}
	}
	found = len(vs) > 0
	#partial switch oid.layer_agg_op {
	case .AVG:
		return covered > 0 ? weighted_sum / covered : 0.0, found
	case .SUM, .INT:
		return weighted_sum, found
	}
	return apply_oid_op(oid.layer_agg_op, vs[:]), found
}

// C++: void setComplexValues(OId, function<void(int, Json)>, Json) - the
// setfs-side counterpart to get_complex_values, used by the SetValue
// workstep. set_value takes `model` as an explicit parameter for the same
// no-capture reason get_value does above.
set_complex_values :: proc(
	model: ^core.Monica_Model,
	oid_in: OId,
	set_value: proc(_: ^core.Monica_Model, _: int, _: jx.Value),
	value: jx.Value,
	allocator := context.allocator,
) {
	oid := oid_in
	if oid_is_organ(&oid) {
		oid.to_layer = int(oid.organ)
		oid.from_layer = int(oid.organ)
	}

	if jx.is_object(value) || jx.is_null(value) {
		return
	}
	if oid_is_depth_range(&oid) { 	// one value for parts of layers: nothing to set
		log.warnf("SetValue: %s - a depth range can't be set, give layers", oid.json_input)
		return
	}

	values: []jx.Value
	if jx.is_array(value) {
		values = jx.array_items(value)
	} else {
		n := oid.to_layer - oid.from_layer + 1
		fill := make([]jx.Value, max(n, 0), allocator)
		for i in 0 ..< len(fill) {
			fill[i] = value
		}
		values = fill
	}

	k := 0
	for i := oid.from_layer; i <= oid.to_layer && k < len(values); i, k = i + 1, k + 1 {
		if i >= 0 {
			// mirrors get_complex_values: a path-backed oid drives the same
			// range/organ loop, writing through its open dimension instead of
			// calling a registered setter. set_value is nil for those.
			if oid.plan != nil {
				set_plan_value_at(model, oid, i, values[k])
			} else {
				set_value(model, i, values[k])
			}
		}
	}
}

// The definitions of output names a document gives (format 2's
// library.outputs: name -> definition), for the outputs parsed on this thread
// (a run's setup: its worksteps' SetValue, its events' columns). Set by
// whoever starts parsing a run's outputs (set_output_definitions), nil:
// none.
@(thread_local, private)
tl_output_definitions: jx.Value

// the document definitions being resolved (a definition may use its own name
// for the built-in one: {"Mois": {"path": "Mois", "round": 4}}), and the depth
@(thread_local, private)
tl_definitions_in_progress: [32]string
@(thread_local, private)
tl_definitions_depth: int

// MONICA 3's names (outputs.jsonc) off: a format 2 document that doesn't
// include "monica:monica3". On by default (format 1, the tests, ...).
@(thread_local, private)
tl_without_monica3_names: bool

set_output_definitions :: proc(definitions: jx.Value, monica3_names := true) {
	tl_output_definitions = jx.is_object(definitions) ? definitions : nil
	tl_definitions_depth = 0
	tl_without_monica3_names = !monica3_names
}

// A name's definition: the document's (if it isn't being resolved already),
// else the built-in one: MONICA 3's (if they're on), the readable ones.
// from_document: whose.
@(private)
output_definition :: proc(name: string) -> (def: jx.Value, from_document, found: bool) {
	if d := jx.get(tl_output_definitions, name); jx.is_object(d) {
		in_progress := false
		for n in tl_definitions_in_progress[:tl_definitions_depth] {
			in_progress ||= n == name
		}
		if !in_progress {
			return d, true, true
		}
	}
	if d := jx.get(builtin_output_definitions(), name); jx.is_object(d) && !tl_without_monica3_names {
		return d, false, true
	}
	if d := jx.get(builtin_named_output_definitions(), name); jx.is_object(d) {
		return d, false, true
	}
	return nil, false, false
}

// The keys of a definition (and of a column object, which may also have
// "name"): output_definition_problem checks them.
OUTPUT_DEFINITION_KEYS :: []string{"path", "name", "unit", "round", "cast", "layers", "organ", "agg", "calc", "missing", "description"}

// What's wrong with a definition of library.outputs ("" if nothing): the
// shape only - whether its path and calc work is known when it is used.
output_definition_problem :: proc(def: jx.Value) -> string {
	if !jx.is_object(def) {
		return "a definition is an object, e.g. {\"path\": \"soil_moisture.actual_evaporation\", \"round\": 2}"
	}
	if !jx.is_string(jx.get(def, "path")) {
		return "a definition needs \"path\": a path into the model or an output's name"
	}
	outer: for m in jx.object_items(def) {
		if strings.has_prefix(m.key, "x-") || m.key == "//" {
			continue
		}
		for k in OUTPUT_DEFINITION_KEYS {
			if k == m.key {
				continue outer
			}
		}
		return fmt.tprintf("unknown key '%s' (known: %v)", m.key, OUTPUT_DEFINITION_KEYS)
	}
	return ""
}

// An output by name - also what a column object's "path" may be:
//
//   1. a definition of the document (library.outputs)
//   2. a built-in definition (outputs.jsonc: MONICA 3's names;
//      outputs-named.jsonc: the readable names)
//   3. a path into the model (also derived.*: derived.odin)
//   4. otherwise skipped WITH A WARNING
//
// All of this happens at SETUP. Nothing here runs per day.
@(private)
resolve_oid_name :: proc(
	n0: string,
	allocator: jx.Allocator,
) -> (
	oid: OId,
	ok: bool,
) {
	oid = make_default_oid()

	// An empty name is not a typo to report: it is what an output spec whose
	// first element is not a string (a SetValue "value" that is a plain
	// per-layer number array, say) reduces to, and parse_output_ids is called
	// on those speculatively. Nothing was named, so there is nothing to warn
	// about - just no oid.
	if n0 == "" {
		return oid, false
	}

	{
		if def, from_document, found := output_definition(n0); found {
			if from_document {
				if tl_definitions_depth == len(tl_definitions_in_progress) {
					log.warnf("ignoring output %q - definitions nested too deeply", n0)
					return oid, false
				}
				tl_definitions_in_progress[tl_definitions_depth] = n0
				tl_definitions_depth += 1
			}
			oid, ok = oid_from_object(def, allocator, n0)
			if from_document {
				tl_definitions_depth -= 1
			} else {
				// MONICA 3's: an aggregated value isn't rounded
				oid.round_aggregate = false
			}
			return oid, ok
		}
	}

	err := oid_bind_path(&oid, n0, allocator)
	if !rp.failed(err) {
		oid.name = n0
		return oid, true
	}

	// MONICA 3's name in a document that doesn't include them
	if tl_without_monica3_names && jx.is_object(jx.get(builtin_output_definitions(), n0)) {
		include :: `"library": {"outputs": {"include": "monica:monica3"}}`
		if readable := readable_name_of(n0); readable != "" {
			log.warnf("ignoring output %q - a MONICA 3 name: use %q, or include MONICA 3's names: %s", n0, readable, include)
		} else {
			log.warnf("ignoring output %q - a MONICA 3 name: include MONICA 3's names: %s", n0, include)
		}
		return oid, false
	}

	// a definition that (through others) comes back to its own name
	for n, i in tl_definitions_in_progress[:tl_definitions_depth] {
		if n == n0 {
			chain := strings.join(tl_definitions_in_progress[i:tl_definitions_depth], " -> ", context.temp_allocator)
			log.warnf("ignoring output %q - its definition refers to itself: %s -> %s", n0, chain, n0)
			return oid, false
		}
	}

	// Before this, an unknown name was a silent skip - a typo cost you a
	// column and no message.
	warn_bad_path(n0, err)
	return oid, false
}

// The readable name of MONICA 3's `name` ("" if none): outputs-named.jsonc's
// descriptions end with "(MONICA 3: X)", a stress's with "(1 - X)".
readable_name_of :: proc(name: string) -> string {
	for m in jx.object_items(builtin_named_output_definitions()) {
		desc := jx.string_value_of(jx.get(m.value, "description"))
		for marker in ([]string{"(MONICA 3: ", "(1 - "}) {
			rest := desc
			for {
				i := strings.index(rest, marker)
				if i < 0 {
					break
				}
				rest = rest[i + len(marker):]
				end := strings.index_byte(rest, ')')
				if end < 0 {
					break
				}
				names := rest[:end]
				for part in strings.split_iterator(&names, ", ") {
					if strings.trim_space(part) == name {
						return m.key
					}
				}
			}
		}
	}
	return ""
}

// C++: the `getAggregationOp` lambda inside parseOutputIds. Lifted to file
// scope so the object form (below) can share the exact same parsing rather
// than reimplementing it slightly differently.
@(private)
oid_aggregation_op :: proc(arr: []jx.Value, index: int, def: OId_Op = .UNDEFINED_OP) -> OId_Op {
	if len(arr) > index && jx.is_string(arr[index]) {
		ops := strings.to_upper(jx.string_value_of(arr[index]), context.temp_allocator)
		switch ops {
		case "SUM":
			return .SUM
		case "AVG":
			return .AVG
		case "MEDIAN":
			return .MEDIAN
		case "MIN":
			return .MIN
		case "MAX":
			return .MAX
		case "FIRST":
			return .FIRST
		case "LAST":
			return .LAST
		case "NONE":
			return .NONE
		case "INT":
			return .INT
		}
	}
	return def
}

// C++: the `getOrgan` lambda inside parseOutputIds.
@(private)
oid_organ_of :: proc(arr: []jx.Value, index: int, def: OId_Organ = .UNDEFINED_ORGAN) -> OId_Organ {
	if len(arr) > index && jx.is_string(arr[index]) {
		ops := strings.to_upper(jx.string_value_of(arr[index]), context.temp_allocator)
		switch ops {
		case "ROOT":
			return .ROOT
		case "LEAF":
			return .LEAF
		case "SHOOT":
			return .SHOOT
		case "FRUIT":
			return .FRUIT
		case "STRUCT":
			return .STRUCT
		case "SUGAR":
			return .SUGAR
		}
	}
	return def
}

// C++: the body of parseOutputIds' `if(arr.size() >= 2)` block - slot 1 of
// the array form, which is a layer number, a layer range, an organ name or a
// time-aggregation op depending on its JSON type. Lifted verbatim so the
// object form's "layers" key means exactly what the array form's slot 1
// means.
//
// Not in the C++: an object, {"depth": [from, to, op]} - a depth range
// (oid_apply_depth); msg says what's wrong with it.
@(private)
oid_apply_slot1 :: proc(oid: ^OId, val1: jx.Value) -> (msg: string) {
	if jx.is_object(val1) {
		depthj := jx.get(val1, "depth")
		if jx.is_null(depthj) || len(jx.object_items(val1)) != 1 {
			return "the layers' object takes only \"depth\": [from, to, op]"
		}
		return oid_apply_depth(oid, depthj)
	}
	if jx.is_number(val1) {
		oid.from_layer = jx.int_value_of(val1) - 1
		oid.to_layer = oid.from_layer
	} else if jx.is_string(val1) {
		one := []jx.Value{val1}
		op := oid_aggregation_op(one, 0)
		if op != .UNDEFINED_OP {
			oid.time_agg_op = op
		} else {
			oid.organ = oid_organ_of(one, 0, .UNDEFINED_ORGAN)
		}
	} else if jx.is_array(val1) {
		arr2 := jx.array_items(val1)
		if len(arr2) >= 1 {
			val1_0 := arr2[0]
			if jx.is_number(val1_0) {
				oid.from_layer = jx.int_value_of(val1_0) - 1
				// [n] is layer n alone, like n and [n, n] (issue #10: it set
				// nothing and gave an empty column)
				oid.to_layer = oid.from_layer
			} else if jx.is_string(val1_0) {
				oid.organ = oid_organ_of(arr2, 0, .UNDEFINED_ORGAN)
			}
		}
		if len(arr2) >= 2 {
			val1_1 := arr2[1]
			if jx.is_number(val1_1) {
				oid.to_layer = jx.int_value_of(val1_1) - 1
			} else if jx.is_string(val1_1) {
				oid.to_layer = oid.from_layer
				oid.layer_agg_op = oid_aggregation_op(arr2, 1, .AVG)
			}
		}
		if len(arr2) >= 3 {
			oid.layer_agg_op = oid_aggregation_op(arr2, 2, .AVG)
		}
	}
	return ""
}

// Not in the C++: a depth range, [from, to] or [from, to, op] - from and to
// in m, or [v, "cm"] (any length unit); op: how the layers in it make one
// value, AVG (the default), SUM, INT, MIN, MAX, MEDIAN, FIRST, LAST - not NONE.
@(private)
oid_apply_depth :: proc(oid: ^OId, depthj: jx.Value) -> (msg: string) {
	USAGE :: "\"depth\" is [from, to] or [from, to, op] (m, or [v, \"cm\"])"
	arr := jx.array_items(depthj)
	if !jx.is_array(depthj) || len(arr) < 2 || len(arr) > 3 {
		return USAGE
	}
	depths: [2]f64
	for k in 0 ..< 2 {
		dj := arr[k]
		if jx.is_number(dj) {
			depths[k] = jx.number_value(dj)
			continue
		}
		vu := jx.array_items(dj)
		if !jx.is_array(dj) || len(vu) != 2 || !jx.is_number(vu[0]) || !jx.is_string(vu[1]) {
			return USAGE
		}
		c, err := un.conversion(jx.string_value_of(vu[1]), "m")
		if err != "" {
			return err
		}
		depths[k] = un.apply(c, jx.number_value(vu[0]))
	}
	if !(0 <= depths[0] && depths[0] < depths[1]) {
		return "\"depth\" needs 0 <= from < to"
	}
	op := OId_Op.AVG
	if len(arr) == 3 {
		op = oid_aggregation_op(arr, 2)
		if op == .UNDEFINED_OP || op == .NONE {
			return "a depth range's op is AVG, SUM, INT, MIN, MAX, MEDIAN, FIRST or LAST"
		}
	}
	oid.from_depth, oid.to_depth = depths[0], depths[1]
	oid.layer_agg_op = op
	oid.from_layer, oid.to_layer = 0, DEPTH_RANGE_TO_LAYER
	return ""
}

// Not in the C++: checks the ops once the spec is read (INT only over layers
// or depth), gives INT's column unit x m and warns where an op likely isn't
// what was meant - the user decides, the warning points at it. msg: refused.
@(private)
oid_check_ops :: proc(oid: ^OId, allocator: jx.Allocator) -> (msg: string) {
	if oid.time_agg_op == .INT {
		return "INT integrates over depth, not over time (SUM adds the days)"
	}
	if oid.unit_integrated {
		// checked already (a name's definition)
		return ""
	}
	if oid.layer_agg_op != .INT {
		if oid.layer_agg_op == .SUM && oid_is_depth_range(oid) && unit_is_per_volume(oid.unit) {
			log.warnf(
				"output %s: SUM of a value per volume [%s] gives more with thinner layers - INT integrates it",
				oid.json_input,
				oid.unit,
			)
		}
		return ""
	}
	if oid_is_organ(oid) || !oid_is_range(oid) {
		return "INT integrates over layers or a depth, e.g. [1, 3, \"INT\"]"
	}
	if !unit_is_per_volume(oid.unit) {
		log.warnf(
			"output %s: INT multiplies by the layers' thickness - [%s] isn't per volume (SUM adds the layers)",
			oid.json_input,
			oid.unit,
		)
	}
	if !oid.unit_integrated {
		// once: a name's definition may have integrated it already
		oid.unit = integrated_unit(oid.unit, allocator)
		oid.unit_integrated = true
	}
	return ""
}

// whether a unit is per volume (m-3, e.g. kgN m-3, m3 m-3)
@(private)
unit_is_per_volume :: proc(unit: string) -> bool {
	for w in strings.fields(unit, context.temp_allocator) {
		if w == "m-3" {
			return true
		}
	}
	return false
}

// the unit x m: kgN m-3 -> kgN m-2, m3 m-3 -> m, mm -> mm m
@(private)
integrated_unit :: proc(unit: string, allocator: jx.Allocator) -> string {
	if unit == "m3 m-3" {
		return "m"
	}
	words := strings.fields(unit, context.temp_allocator)
	for &w in words {
		if w == "m-3" {
			w = "m-2"
			return strings.join(words, " ", allocator)
		}
	}
	return unit == "" ? "m" : strings.concatenate({unit, " m"}, allocator)
}

@(private)
oid_split2 :: proc(name: string, allocator: jx.Allocator) -> (n0: string, n1: string) {
	parts := strings.split(name, "|", allocator)
	n0 = len(parts) > 0 ? parts[0] : ""
	n1 = len(parts) > 1 ? parts[1] : ""
	return
}

// Not in the C++: the object form of an output spec - and a definition of an
// output name (outputs.jsonc, library.outputs), which is the same thing.
//
// A raw path carries no display name, and the positional slots of the array
// form ([name, layers, timeAgg]) are all taken - so metadata needs somewhere
// to live:
//
//   { "path": "soil_moisture.actual_evaporation", "name": "ActEvap",
//     "unit": "mm", "round": 3 }
//   { "path": "soil_column.layers.nh4", "unit": "kgN m-3", "round": 6,
//     "layers": [1, 6, "AVG"], "agg": "SUM" }
//   { "path": "soil_moisture.actual_evapotranspiration", "name": "ETa_m",
//     "unit": "m", "calc": ["/", 1000] }
//   { "path": "Yield", "name": "Yield_t", "unit": "t ha-1", "calc": ["/", 1000] }
//
// "path" is a path into the model or an output's name (resolve_oid_name);
// a name brings its definition along (path, rounding, unit, layers, calc),
// which the object's keys then change.
//
// "unit" defaults to the unit of the path's field (its `unit` tag, see
// reflectpath) or the name's, except with a "calc" (output_calc.odin), which
// may change it: then the column has no unit unless "unit" gives one. A
// "calc" also reads the value unrounded and rounds only the result, as
// "round" says (not as the name's definition does); a name's own "calc"
// comes first.
//
// A raw path is NOT rounded unless it says so - roundToDigits stays -1 and
// the CSV writer's %.6g decides. Only the built-in names carry digits, which
// is what keeps them byte-identical to MONICA 3.
//
// def_name: the name this object defines ("" for a column object): the
// column's name unless "name" gives one.
@(private)
oid_from_object :: proc(idj: jx.Value, allocator: jx.Allocator, def_name := "") -> (oid: OId, ok: bool) {
	pathj := jx.get(idj, "path")
	if !jx.is_string(pathj) {
		if def_name != "" {
			log.warnf("ignoring output %q - its definition has no \"path\"", def_name)
		}
		return oid, false
	}
	path := jx.string_value_of(pathj)
	what := def_name != "" ? def_name : path

	oid, ok = resolve_oid_name(path, allocator)
	if !ok {
		return
	}
	ok = false

	if namej := jx.get(idj, "name"); jx.is_string(namej) {
		oid.name = jx.string_value_of(namej)
	} else if def_name != "" {
		oid.name = def_name
	}
	oid.display_name = ""
	if roundj := jx.get(idj, "round"); jx.is_number(roundj) {
		oid.round_to_digits = jx.int_value_of(roundj)
		oid.round_aggregate = true
	}
	if strings.to_upper(jx.string_value_of(jx.get(idj, "cast")), context.temp_allocator) == "INT" {
		oid.cast_to = .INT
	}
	if layersj := jx.get(idj, "layers"); !jx.is_null(layersj) {
		if msg := oid_apply_slot1(&oid, layersj); msg != "" {
			log.warnf("ignoring output %q - %s", what, msg)
			return
		}
	}
	if o, is_obj := idj.(jx.Object); is_obj && jx.obj_has(o, "missing") {
		if msg := oid_apply_missing(&oid, jx.get(idj, "missing")); msg != "" {
			log.warnf("ignoring output %q - %s", what, msg)
			return
		}
	}
	if organj := jx.get(idj, "organ"); jx.is_string(organj) {
		oid.organ = oid_organ_of([]jx.Value{organj}, 0, .UNDEFINED_ORGAN)
	}
	if op := oid_aggregation_op([]jx.Value{jx.get(idj, "agg")}, 0); op != .UNDEFINED_OP {
		oid.time_agg_op = op
	}
	oid.json_input = jx.dump(idj, allocator)
	if msg := oid_check_ops(&oid, allocator); msg != "" {
		log.warnf("ignoring output %q - %s", what, msg)
		return
	}
	if calcj := jx.get(idj, "calc"); !jx.is_null(calcj) {
		if msg := oid_parse_calc(&oid, calcj, allocator); msg != "" {
			log.warnf("ignoring output %q - %s", what, msg)
			return
		}
		oid.unit = ""
		if !jx.is_number(jx.get(idj, "round")) {
			oid.round_to_digits = -1
		}
		if jx.is_null(jx.get(idj, "cast")) {
			oid.cast_to = .NONE
		}
	}
	if unitj := jx.get(idj, "unit"); jx.is_string(unitj) {
		oid.unit = jx.string_value_of(unitj)
	}
	oid.json_input = jx.dump(idj, allocator)
	return oid, true
}

// Not in the C++: "missing" - what a value that isn't there is written as:
// a number (0: MONICA 3's), "NaN", or null (an empty cell; aggregates skip it).
@(private)
oid_apply_missing :: proc(oid: ^OId, j: jx.Value) -> (msg: string) {
	switch {
	case jx.is_null(j):
		oid.missing = .NULL
	case jx.is_number(j):
		x := jx.number_value(j)
		oid.missing = x == 0 ? .ZERO : .NUMBER
		oid.missing_number = x
	case jx.is_string(j) && strings.to_lower(jx.string_value_of(j), context.temp_allocator) == "nan":
		oid.missing = .NAN
	case jx.is_string(j) && jx.string_value_of(j) == "last":
		oid.missing = .LAST
	case:
		return "\"missing\" is a number (e.g. 0, -9999), \"NaN\", null or \"last\""
	}
	return ""
}

// C++: vector<OId> monica::parseOutputIds(const Tools::J11Array&)
parse_output_ids :: proc(
	oid_array: []jx.Value,
	allocator := context.allocator,
) -> [dynamic]OId {
	output_ids := make([dynamic]OId, 0, allocator)

	for idj in oid_array {
		if jx.is_string(idj) {
			name := jx.string_value_of(idj)
			n0, n1 := oid_split2(name, allocator)
			oid, ok := resolve_oid_name(n0, allocator)
			if !ok {
				continue
			}
			oid.display_name = n1
			oid.json_input = name
			append(&output_ids, oid)
		} else if jx.is_array(idj) {
			arr := jx.array_items(idj)
			if len(arr) < 1 {
				continue
			}
			name := jx.string_value_of(arr[0])
			n0, n1 := oid_split2(name, allocator)
			oid, ok := resolve_oid_name(n0, allocator)
			if !ok {
				continue
			}
			oid.display_name = n1
			oid.json_input = jx.dump(idj, allocator)

			if len(arr) >= 2 {
				if msg := oid_apply_slot1(&oid, arr[1]); msg != "" {
					log.warnf("ignoring output %s - %s", oid.json_input, msg)
					continue
				}
			}
			if len(arr) >= 3 {
				oid.time_agg_op = oid_aggregation_op(arr, 2, .AVG)
			}
			if msg := oid_check_ops(&oid, allocator); msg != "" {
				log.warnf("ignoring output %s - %s", oid.json_input, msg)
				continue
			}

			append(&output_ids, oid)
		} else if jx.is_object(idj) {
			if oid, ok := oid_from_object(idj, allocator); ok {
				append(&output_ids, oid)
			}
		}
	}

	// a value per soil layer (or per organ) without saying which ones is
	// written as 0 (as in the C++) - say so
	for &oid in output_ids {
		if oid.derived != nil && oid.derived.kind == .PER_ORGAN && !oid_is_organ(&oid) {
			log.warnf("output %s has a value per organ, but no organ - it is written as 0. Give it, e.g. %s or %s", oid.json_input, `["OrgBiom", "Leaf"]`, `"organ": "leaf"`)
			continue
		}
		per_layer := oid.plan != nil && oid.plan.open_step >= 0 || oid.derived != nil && oid.derived.kind == .PER_LAYER
		if per_layer && oid.from_layer < 0 && oid.from_depth < 0 &&
		   oid.organ == .UNDEFINED_ORGAN && oid.layer_agg_op == .NONE {
			if oid_is_organ(&oid) {
				log.warnf("output %s has a value per organ, but no \"organ\" - it is written as 0", oid.json_input)
			} else {
				log.warnf(
					"output %s has a value per soil layer, but no layers - it is written as 0. Give them, e.g. %s or %s (a path: %s)",
					oid.json_input, `["Mois", [1, 3]]`, `["Mois", {"depth": [0, 0.3]}]`, `"layers": [1, 3]`,
				)
			}
		}
	}

	return output_ids
}

// ---------------------------------------------------------------------------
// the primitive-calc expression: ["=", a, op, b] in a SetValue's "value"
// ---------------------------------------------------------------------------
//
// C++: getPrimitiveCalcOp / applyPrimitiveCalcOp / buildPrimitiveCalcExpression
// (build-output.{h,cpp}), i.e. buildExpression<double, Json> - the arithmetic
// half of the same template buildCompareExpression uses.
//
// Data + an eval proc rather than a std::function, for the usual reason: Odin
// proc values cannot capture. The C++ closes over `lf`/`rf`/`loid`/`roid`/`op`;
// Calc_Expr just stores them.

// C++: the operand slots of buildExpression - `leftj`/`rightj`, each either a
// literal number or an output id resolved per day.
Calc_Operand_Kind :: enum {
	NONE,
	CONSTANT,
	OID,
}

Calc_Operand :: struct {
	kind:  Calc_Operand_Kind,
	value: jx.Value, // CONSTANT
	oid:   OId, // OID
}

// C++: getPrimitiveCalcOp's four recognised operator strings, plus the
// fall-through it returns for anything else.
//
// NOTE(c++-quirk): an unrecognised operator is NOT an error there - the
// default `[](double, double) { return 0.0; }` is returned, and since
// buildExpression only tests `if (op)` (always true for a non-empty
// std::function) the expression builds fine and evaluates to 0.0 forever.
// ZERO reproduces that.
Calc_Op :: enum {
	ADD,
	SUB,
	MUL,
	DIV,
	ZERO,
}

// C++: the std::function buildPrimitiveCalcExpression returns. `set = false`
// is the empty std::function.
Calc_Expr :: struct {
	set:   bool,
	op:    Calc_Op,
	left:  Calc_Operand,
	right: Calc_Operand,
}

// C++: function<double(double,double)> monica::getPrimitiveCalcOp(string)
get_primitive_calc_op :: proc(ops: string) -> Calc_Op {
	switch ops {
	case "+":
		return .ADD
	case "-":
		return .SUB
	case "*":
		return .MUL
	case "/":
		return .DIV
	}
	return .ZERO
}

@(private)
calc_op_apply :: proc(op: Calc_Op, l, r: f64) -> f64 {
	switch op {
	case .ADD:
		return l + r
	case .SUB:
		return l - r
	case .MUL:
		return l * r
	case .DIV:
		return l / r
	case .ZERO:
	}
	return 0.0
}

// C++: Json monica::applyPrimitiveCalcOp(op, Json lj, Json rj)
//
// Four shapes, because either side can be the array a layer-range oid
// produces: scalar/scalar, array/scalar, scalar/array and array/array.
apply_primitive_calc_op :: proc(
	op: Calc_Op,
	lj, rj: jx.Value,
	allocator := context.allocator,
) -> jx.Value {
	if jx.is_number(lj) && jx.is_number(rj) {
		return jx.f(calc_op_apply(op, jx.number_value(lj), jx.number_value(rj)))
	}

	if jx.is_array(lj) && jx.is_number(rj) {
		rn := jx.number_value(rj)
		lja := jx.array_items(lj)
		res := make(jx.Array, 0, len(lja), allocator)
		for left in lja {
			append(
				&res,
				jx.f(jx.is_number(left) ? calc_op_apply(op, jx.number_value(left), rn) : 0.0),
			)
		}
		return jx.Value(res)
	}

	if jx.is_number(lj) && jx.is_array(rj) {
		ln := jx.number_value(lj)
		rja := jx.array_items(rj)
		res := make(jx.Array, 0, len(rja), allocator)
		for right in rja {
			append(
				&res,
				jx.f(jx.is_number(right) ? calc_op_apply(op, ln, jx.number_value(right)) : 0.0),
			)
		}
		return jx.Value(res)
	}

	if jx.is_array(lj) && jx.is_array(rj) {
		lja := jx.array_items(lj)
		rja := jx.array_items(rj)

		// NOTE(c++-quirk): the C++ array/array branch collects into a
		// `vector<bool>`, not a `vector<double>` - a copy-paste slip from its
		// applyCompareOp sibling directly above it. Every arithmetic result is
		// therefore narrowed to a boolean before toPrimJsonArray turns it into
		// JSON, so `[[1,2],"+",[10,20]]` yields [true, true] rather than
		// [11, 22], and any pair summing to exactly 0 yields false.
		// Reproduced, not fixed.
		//
		// NOTE(c++-quirk, NOT reproduced): the C++ transform() walks lja's full
		// length while reading rja through an unchecked iterator, so a shorter
		// right operand reads past the end of the vector - undefined behaviour,
		// not a value this port could match. Clamped to the shorter of the two.
		n := min(len(lja), len(rja))
		res := make(jx.Array, 0, n, allocator)
		for k in 0 ..< n {
			left, right := lja[k], rja[k]
			v :=
				jx.is_number(left) && jx.is_number(right) ? calc_op_apply(op, jx.number_value(left), jx.number_value(right)) : 0.0
			append(&res, jx.b(v != 0))
		}
		return jx.Value(res)
	}

	return jx.f(0.0)
}

// C++: buildExpression<double, Json>(a, getPrimitiveCalcOp, applyPrimitiveCalcOp)
//
// `a` is the ["=", a, op, b] array with the "=" already stripped, so exactly
// [left, op, right].
//
// The three accepted combinations are the C++'s, verbatim: oid/oid,
// oid/number, number/oid. Two literal numbers do NOT build - the C++ has no
// branch for it - and neither does an operand that names something with no
// getter.
build_primitive_calc_expression :: proc(
	a: []jx.Value,
	allocator := context.allocator,
) -> Calc_Expr {
	operand_ok :: proc(v: jx.Value) -> bool {
		return jx.is_number(v) || jx.is_string(v) || jx.is_array(v)
	}

	if len(a) != 3 || !operand_ok(a[0]) || !jx.is_string(a[1]) || !operand_ok(a[2]) {
		return Calc_Expr{}
	}

	op := get_primitive_calc_op(jx.string_value_of(a[1]))

	// A non-number operand is an output id spec - the same string/array forms
	// parse_output_ids takes everywhere else, so it reaches the path tier too:
	// ["=", "soilMoisture.actual_evaporation", "*", 2] works with no table
	// entry for either side.
	loid, roid: OId
	lf, rf: bool
	if !jx.is_number(a[0]) {
		if loids := parse_output_ids([]jx.Value{a[0]}, allocator = allocator); len(loids) > 0 {
			loid = loids[0]
			lf = oid_has_getter(loid)
		}
	}
	if !jx.is_number(a[2]) {
		if roids := parse_output_ids([]jx.Value{a[2]}, allocator = allocator); len(roids) > 0 {
			roid = roids[0]
			rf = oid_has_getter(roid)
		}
	}

	if lf && rf {
		return Calc_Expr {
			set = true,
			op = op,
			left = {kind = .OID, oid = loid},
			right = {kind = .OID, oid = roid},
		}
	}
	if lf && jx.is_number(a[2]) {
		return Calc_Expr {
			set = true,
			op = op,
			left = {kind = .OID, oid = loid},
			right = {kind = .CONSTANT, value = a[2]},
		}
	}
	if jx.is_number(a[0]) && rf {
		return Calc_Expr {
			set = true,
			op = op,
			left = {kind = .CONSTANT, value = a[0]},
			right = {kind = .OID, oid = roid},
		}
	}
	return Calc_Expr{}
}

@(private)
calc_operand_eval :: proc(
	o: Calc_Operand,
	model: ^core.Monica_Model,
	allocator: jx.Allocator,
) -> jx.Value {
	switch o.kind {
	case .CONSTANT:
		return o.value
	case .OID:
		if v, ok := oid_get_value(model, o.oid, allocator); ok {
			return v
		}
	case .NONE:
	}
	return jx.Value{}
}

// C++: the lambda buildExpression returns - `applyOp(op, lf(m, loid), rf(m, roid))`.
calc_expr_eval :: proc(
	e: Calc_Expr,
	model: ^core.Monica_Model,
	allocator := context.allocator,
) -> jx.Value {
	return apply_primitive_calc_op(
		e.op,
		calc_operand_eval(e.left, model, allocator),
		calc_operand_eval(e.right, model, allocator),
		allocator,
	)
}

// builtin_output_definitions parses outputs.jsonc on first use, from
// whichever thread comes first (a server's workers): one at a time
@(private)
g_output_tables_lock: sync.Mutex
