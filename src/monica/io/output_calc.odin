// Not in the C++: arithmetic on an output column, the object form's "calc".
//
//   {"path": "soil_moisture.actual_evapotranspiration", "name": "ETa/ET0",
//    "unit": "1", "calc": [["/", "soil_moisture.reference_evapotranspiration"]]}
//   {"path": "climate_data.#last.tmax", "name": "hot days", "unit": "d",
//    "calc": [">=", 30], "agg": "SUM"}
//
// "calc" is a list of steps applied left to right, without precedence: a step
// is [op, operand] or, for a function, [op]. A single step may be written
// without the outer list. An operand is a number or another output, in any
// form an output column takes (a name, a path, the array form, the object
// form - which may have a "calc" of its own, the way to write brackets:
// (a + b) / (c + d) is "a" with [["+", "b"], ["/", {"path": "c", "calc":
// ["+", "d"]}]]).
//
// The conditional step ["?", then, else]: where the value so far isn't 0
// (a comparison gives 1 or 0), then, else else - each a number or an output.
// ETa/ETc without a division by 0: "ETc" with
// [[">", 0], ["?", {"path": "Act_ET", "calc": ["/", "ETc"]}, 0]].
//
// Per day, in this order: each output (the column's and every operand) is
// read with its own layers and layer aggregation, unrounded; the steps are applied;
// the column's "round"/"cast" are applied; time aggregation ("agg") then
// works on the results like on any other column. A layered value and a
// number combine per layer, two layered values layer by layer; they must
// have the same number of layers (checked at setup where the paths say how
// many, otherwise a mismatch gives NaN).
//
// Arithmetic is IEEE: x / 0 is ±Inf, ln of a negative number is NaN, and
// the CSV shows them as such rather than hiding them. A missing value (no
// crop yet, a layer that isn't there) stays missing through the steps - also
// where the conditional step takes the other branch only - and the result is
// written as the column's "missing" says (0 by default).
//
// Unrelated to the ["=", a, op, b] expression of a SetValue workstep
// (build_output.odin), which reproduces the C++'s quirks; this is checked
// at setup instead.
package monica_io

import "../../support/calc"
import jx "../../support/jsonx"
import core "../core"
import "core:fmt"
import "core:math"

// The operators, their names and their arithmetic: support/calc, shared
// with the climate CSV reader's "calc". "?" (Calc_Step.is_cond) is the
// output's own.
Output_Calc_Op :: calc.Op
output_calc_op_names := calc.OP_NAMES
output_calc_op_is_unary :: calc.op_is_unary
calc_apply :: calc.apply

CALC_COND :: "?"

// An operand: another output, read on the same day, or a number.
Output_Calc_Operand :: struct {
	output: ^OId, // nil: the number
	number: f64,
}

Calc_Step :: struct {
	op:      Output_Calc_Op,
	operand: Output_Calc_Operand, // a function's: none
	// ["?", then, else]: operand is then, other is else
	is_cond: bool,
	other:   Output_Calc_Operand,
}

// Parses a "calc" value onto `oid`, whose path, layers and aggregation are
// already set. Returns a message on error, "" otherwise.
@(private)
oid_parse_calc :: proc(oid: ^OId, j: jx.Value, allocator: jx.Allocator) -> string {
	if !jx.is_array(j) {
		return "calc: expected a list of steps like [[\"*\", 2], [\"+\", 1]]"
	}
	items := jx.array_items(j)
	step_specs := items
	if len(items) > 0 && jx.is_string(items[0]) {
		step_specs = []jx.Value{j}
	}

	// after the steps it has already (a name's definition with a "calc")
	steps := make([dynamic]Calc_Step, 0, len(oid.calc) + len(step_specs), allocator)
	append(&steps, ..oid.calc)
	shape := oid_shape(oid^)
	for sj in step_specs {
		a := jx.array_items(sj)
		if !jx.is_array(sj) || len(a) == 0 || !jx.is_string(a[0]) {
			return fmt.tprintf("calc: a step is [op], [op, operand] or [\"?\", then, else], not %s", jx.dump(sj, context.temp_allocator))
		}
		name := jx.string_value_of(a[0])
		step: Calc_Step
		msg: string
		if name == CALC_COND {
			if len(a) != 3 {
				return "calc: \"?\" needs two operands: [\"?\", then, else]"
			}
			step.is_cond = true
			if step.operand, shape, msg = parse_operand(a[1], shape, allocator); msg != "" {
				return msg
			}
			if step.other, shape, msg = parse_operand(a[2], shape, allocator); msg != "" {
				return msg
			}
			append(&steps, step)
			continue
		}
		op, known := output_calc_op_by_name(name)
		if !known {
			return fmt.tprintf("calc: unknown operator %q (known: %v and \"?\")", name, output_calc_op_names)
		}
		step.op = op
		if output_calc_op_is_unary(op) {
			if len(a) != 1 {
				return fmt.tprintf("calc: %q takes no operand", name)
			}
		} else {
			if len(a) != 2 {
				return fmt.tprintf("calc: %q needs one operand", name)
			}
			if step.operand, shape, msg = parse_operand(a[1], shape, allocator); msg != "" {
				return msg
			}
		}
		append(&steps, step)
	}
	oid.calc = steps[:]
	return ""
}

// a number or an output; shape: the values' so far, combined with it
@(private = "file")
parse_operand :: proc(j: jx.Value, shape_in: int, allocator: jx.Allocator) -> (o: Output_Calc_Operand, shape: int, msg: string) {
	shape = shape_in
	if jx.is_number(j) {
		o.number = jx.number_value(j)
		return
	}
	oids := parse_output_ids([]jx.Value{j}, allocator = allocator)
	if len(oids) == 0 || !oid_has_getter(oids[0]) {
		msg = fmt.tprintf("calc: operand %s is neither a number nor an output", jx.dump(j, context.temp_allocator))
		return
	}
	o.output = new_clone(oids[0], allocator)
	ok: bool
	if shape, ok = combine_shapes(shape_in, oid_shape(o.output^)); !ok {
		msg = fmt.tprintf(
			"calc: operand %s has %d layers, the value before it %d",
			jx.dump(j, context.temp_allocator),
			oid_shape(o.output^),
			shape_in,
		)
	}
	return
}

output_calc_op_by_name :: calc.op_by_name

// How many values an output gives per day: 0 for a number, n for n layers
// (or organs), -1 if only the day will tell (a lambda-backed name).
@(private)
oid_shape :: proc(oid: OId) -> int {
	shape := -1
	if oid.derived != nil {
		o := oid
		shape = oid.derived.kind != .PER_LAYER || o.layer_agg_op != .NONE ? 0 : max(o.to_layer - o.from_layer + 1, 0)
	} else if oid.plan != nil {
		o := oid
		switch {
		case o.plan.open_step < 0 || o.layer_agg_op != .NONE:
			shape = 0
		case oid_is_organ(&o):
			shape = 1
		case:
			shape = max(o.to_layer - o.from_layer + 1, 0)
		}
	}
	for s in oid.calc {
		for o in ([]Output_Calc_Operand{s.operand, s.other}) {
			if o.output != nil {
				shape, _ = combine_shapes(shape, oid_shape(o.output^))
			}
		}
	}
	return shape
}

// A number combines with anything; two layered values need the same count.
@(private)
combine_shapes :: proc(a, b: int) -> (int, bool) {
	switch {
	case a == 0:
		return b, true
	case b == 0:
		return a, true
	case a < 0 || b < 0:
		return -1, true
	case a == b:
		return a, true
	}
	return a, false
}

// The daily read of a column with a "calc" (oid_get_value's): the column's
// own value unrounded, the steps, then the column's rounding and cast; a
// missing value (null inside) as the column's "missing" says.
@(private)
calc_oid_value :: proc(model: ^core.Monica_Model, oid: OId, allocator := context.allocator) -> (jx.Value, bool) {
	base := oid
	base.calc = nil
	base.round_to_digits = -1
	base.cast_to = .NONE
	base.missing_as_null = true
	v, ok := oid_get_value(model, base, allocator)
	if !ok {
		return v, false
	}
	for s in oid.calc {
		r := operand_value(model, s.operand, allocator)
		if s.is_cond {
			v = calc_cond_json(v, r, operand_value(model, s.other, allocator), allocator)
		} else {
			v = calc_apply_json(s.op, v, r, allocator)
		}
	}
	return calc_finish(v, oid, allocator), true
}

@(private = "file")
operand_value :: proc(model: ^core.Monica_Model, o: Output_Calc_Operand, allocator: jx.Allocator) -> jx.Value {
	if o.output == nil {
		return jx.f(o.number)
	}
	out := o.output^
	out.missing_as_null = true
	// unrounded, as the column's own value: only the result is rounded
	out.round_to_digits = -1
	out.round_aggregate = false
	v, _ := oid_get_value(model, out, allocator)
	return v
}

// x's i-th value (a number for every i)
@(private = "file")
elem :: proc(x: jx.Value, i: int, n: int) -> jx.Value {
	if !jx.is_array(x) {
		return x
	}
	xs := jx.array_items(x)
	return len(xs) == n ? xs[i] : jx.f(math.nan_f64())
}

// how many values the result has: an array's count, -1 for a number
@(private = "file")
width :: proc(xs: ..jx.Value) -> int {
	for x in xs {
		if jx.is_array(x) {
			return len(jx.array_items(x))
		}
	}
	return -1
}

@(private)
calc_apply_json :: proc(op: Output_Calc_Op, l, r: jx.Value, allocator: jx.Allocator) -> jx.Value {
	one :: proc(op: Output_Calc_Op, l, r: jx.Value) -> jx.Value {
		if jx.is_null(l) || (jx.is_null(r) && !output_calc_op_is_unary(op)) {
			return nil // missing stays missing
		}
		return jx.f(calc_apply(op, calc_number(l), calc_number(r)))
	}
	n := width(l, r)
	if n < 0 {
		return one(op, l, r)
	}
	out := make(jx.Array, n, allocator)
	for i in 0 ..< n {
		out[i] = one(op, elem(l, i, n), elem(r, i, n))
	}
	return jx.Value(out)
}

// ["?", then, else], per value
@(private = "file")
calc_cond_json :: proc(c, t, e: jx.Value, allocator: jx.Allocator) -> jx.Value {
	one :: proc(c, t, e: jx.Value) -> jx.Value {
		if jx.is_null(c) {
			return nil
		}
		x := calc_number(c) != 0 ? t : e
		if jx.is_null(x) {
			return nil
		}
		return jx.f(calc_number(x))
	}
	n := width(c, t, e)
	if n < 0 {
		return one(c, t, e)
	}
	out := make(jx.Array, n, allocator)
	for i in 0 ..< n {
		out[i] = one(elem(c, i, n), elem(t, i, n), elem(e, i, n))
	}
	return jx.Value(out)
}

// Bools as 1/0; a string (Date, Crop) is not a number.
@(private)
calc_number :: proc(v: jx.Value) -> f64 {
	if jx.is_number(v) {
		return jx.number_value(v)
	}
	if jx.is_bool(v) {
		return jx.bool_value_of(v) ? 1 : 0
	}
	return math.nan_f64()
}

// the column's rounding and cast; a missing value as its "missing" says
@(private)
calc_finish :: proc(v: jx.Value, oid: OId, allocator: jx.Allocator) -> jx.Value {
	one :: proc(x: jx.Value, oid: OId) -> jx.Value {
		if jx.is_null(x) {
			return missing_value(oid)
		}
		f := jx.number_value(x)
		if oid.cast_to == .INT && !math.is_nan(f) && !math.is_inf(f) {
			return jx.i(int(f))
		}
		return jx.f(round_or_not(f, oid.round_to_digits))
	}
	if jx.is_array(v) {
		vs := jx.array_items(v)
		out := make(jx.Array, len(vs), allocator)
		for x, i in vs {
			out[i] = one(x, oid)
			// "last": the layer before's result
			if jx.is_null(x) && oid.missing == .LAST && !oid.missing_as_null && i > 0 {
				out[i] = out[i - 1]
			}
		}
		return jx.Value(out)
	}
	return one(v, oid)
}
