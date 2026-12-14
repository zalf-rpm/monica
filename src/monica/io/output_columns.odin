// Output values stored as columns (docs/performance.md O4): one Column per output
// id and section, instead of one jx.Value (a 48-byte union, plus an array
// allocated per day for layer outputs) per value.
//
// An output's values have one kind in practice, so a column takes the kind of
// its first value and keeps it:
//
//   .Number   a number per row (jx Integer or Float)      -> nums
//   .Numbers  the same count of numbers per row (layers) -> nums, `width` per row
//   .String   a string per row (Date, Crop)               -> strs
//   .Generic  anything else, or a value of another kind later -> vals (jx.Values)
//
// A column turns .Generic (converting its rows) as soon as a value doesn't fit
// - e.g. bools, which aggregate as 0 through jx.number_value - so every value
// keeps exactly the meaning it had as a jx.Value. Integers become f64: the
// CSV writes both through %.6g, and jx.dump writes an Integer as %d and a
// Float as %.17g - the same text for whole numbers below 1e17.
//
// Values are copied in (column_append), so they may come from a scratch
// allocator; the column's own memory comes from the allocator passed then.
package monica_io

import "base:runtime"
import jx "../../support/jsonx"

Column_Kind :: enum u8 {
	Empty,
	Number,
	Numbers,
	String,
	Generic,
}

Column :: struct {
	kind:  Column_Kind,
	rows:  int,
	width: int, // .Numbers: numbers per row
	nums:  [dynamic]f64,
	strs:  [dynamic]string,
	vals:  [dynamic]jx.Value,
}

// Appends a copy of v as the column's next row.
column_append :: proc(c: ^Column, v: jx.Value, allocator := context.allocator) {
	switch {
	case jx.is_number(v):
		if column_take_kind(c, .Number, 0, allocator) {
			append(&c.nums, jx.number_value(v))
			c.rows += 1
			return
		}
	case jx.is_array(v):
		items := jx.array_items(v)
		if all_numbers(items) && column_take_kind(c, .Numbers, len(items), allocator) {
			for it in items {
				append(&c.nums, jx.number_value(it))
			}
			c.rows += 1
			return
		}
	case jx.is_string(v):
		if column_take_kind(c, .String, 0, allocator) {
			s := jx.string_value_of(v)
			append(&c.strs, clone_string(s, allocator))
			c.rows += 1
			return
		}
	}
	column_to_generic(c, allocator)
	append(&c.vals, jx.clone(v, allocator))
	c.rows += 1
}

// Appends a number row.
column_append_number :: proc(c: ^Column, x: f64, allocator := context.allocator) {
	if column_take_kind(c, .Number, 0, allocator) {
		append(&c.nums, x)
		c.rows += 1
		return
	}
	column_append(c, jx.f(x), allocator)
}

// Appends a row of len(xs) numbers.
column_append_numbers :: proc(c: ^Column, xs: []f64, allocator := context.allocator) {
	if column_take_kind(c, .Numbers, len(xs), allocator) {
		append(&c.nums, ..xs)
		c.rows += 1
		return
	}
	arr := make(jx.Array, 0, len(xs), context.temp_allocator)
	for x in xs {
		append(&arr, jx.f(x))
	}
	column_append(c, jx.Value(arr), allocator)
}

// Row `row` as a jx.Value - for .Numbers an array made with `allocator`;
// strings and .Generic values are the column's own (not copied).
column_value :: proc(c: ^Column, row: int, allocator := context.allocator) -> jx.Value {
	switch c.kind {
	case .Number:
		return jx.f(c.nums[row])
	case .Numbers:
		arr := make(jx.Array, 0, c.width, allocator)
		for x in c.nums[row * c.width:][:c.width] {
			append(&arr, jx.f(x))
		}
		return jx.Value(arr)
	case .String:
		return jx.Value(jx.String(c.strs[row]))
	case .Generic:
		return c.vals[row]
	case .Empty:
	}
	panic("column_value: row out of range")
}

// Removes all rows; the column keeps its kind and memory.
column_clear :: proc(c: ^Column) {
	c.rows = 0
	clear(&c.nums)
	clear(&c.strs)
	clear(&c.vals)
}

// Time aggregation of the column's rows into one row of `dst`, as
// store_data_aggregate_results did on the jx.Values: strings by FIRST/LAST
// (anything else: the first), numbers by apply_oid_op, layer rows layer by
// layer. `buf` is scratch space. Nothing happens for an empty column.
column_aggregate_into :: proc(
	dst: ^Column,
	src: ^Column,
	op: OId_Op,
	buf: ^[dynamic]f64,
	allocator := context.allocator,
) {
	if src.rows == 0 {
		return
	}
	switch src.kind {
	case .Number:
		column_append_number(dst, apply_oid_op(op, src.nums[:src.rows]), allocator)
	case .Numbers:
		res := make([]f64, src.width, context.temp_allocator)
		for l in 0 ..< src.width {
			clear(buf)
			for r in 0 ..< src.rows {
				append(buf, src.nums[r * src.width + l])
			}
			res[l] = apply_oid_op(op, buf[:])
		}
		column_append_numbers(dst, res, allocator)
	case .String:
		#partial switch op {
		case .LAST:
			column_append(dst, jx.Value(jx.String(src.strs[src.rows - 1])), allocator)
		case:
			column_append(dst, jx.Value(jx.String(src.strs[0])), allocator)
		}
	case .Generic:
		column_append(dst, aggregate_values(op, src.vals[:src.rows], allocator), allocator)
	case .Empty:
	}
}

// The jx.Value form of the aggregation above (also the obj-outputs path's).
aggregate_values :: proc(op: OId_Op, ivs: []jx.Value, allocator := context.allocator) -> jx.Value {
	if jx.is_string(ivs[0]) {
		#partial switch op {
		case .LAST:
			return ivs[len(ivs) - 1]
		case:
			return ivs[0]
		}
	}
	return apply_oid_op_json(op, ivs, allocator)
}

// Aggregates the column's rows to one jx.Value (obj-outputs), or false when
// it is empty.
column_aggregate_value :: proc(src: ^Column, op: OId_Op, allocator := context.allocator) -> (jx.Value, bool) {
	if src.rows == 0 {
		return {}, false
	}
	tmp: Column
	buf := make([dynamic]f64, 0, src.rows, context.temp_allocator)
	column_aggregate_into(&tmp, src, op, &buf, allocator)
	return column_value(&tmp, 0, allocator), true
}

@(private = "file")
all_numbers :: proc(items: []jx.Value) -> bool {
	for it in items {
		if !jx.is_number(it) {
			return false
		}
	}
	return true
}

@(private = "file")
clone_string :: proc(s: string, allocator: runtime.Allocator) -> string {
	if len(s) == 0 {
		return ""
	}
	b := make([]byte, len(s), allocator)
	copy(b, s)
	return string(b)
}

// Can a value of `kind` (with `width` numbers) go into the column? Sets the
// kind of an empty column.
@(private = "file")
column_take_kind :: proc(c: ^Column, kind: Column_Kind, width: int, allocator: runtime.Allocator) -> bool {
	if c.kind == .Empty {
		c.kind = kind
		c.width = width
		switch kind {
		case .Number, .Numbers:
			c.nums = make([dynamic]f64, 0, 64 * max(width, 1), allocator)
		case .String:
			c.strs = make([dynamic]string, 0, 64, allocator)
		case .Generic, .Empty:
		}
		return true
	}
	return c.kind == kind && (kind != .Numbers || c.width == width)
}

// Turns the column into .Generic, converting the rows it has.
@(private = "file")
column_to_generic :: proc(c: ^Column, allocator: runtime.Allocator) {
	if c.kind == .Generic {
		return
	}
	vals := make([dynamic]jx.Value, 0, max(c.rows, 16), allocator)
	for r in 0 ..< c.rows {
		append(&vals, column_value(c, r, allocator))
	}
	delete(c.nums)
	c.nums = nil
	c.kind = .Generic
	c.vals = vals
}
