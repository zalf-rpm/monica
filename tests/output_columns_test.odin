// Output columns (monica/io/output_columns.odin) against the jx.Value form
// they replace: each row reads back as the same JSON text, and aggregating a
// column gives what aggregating the jx.Values gave - for numbers, integers,
// layer rows, strings, and the cases that turn a column generic (bools, a
// value of another kind, another layer count).
package tests

import "core:math/rand"
import "core:testing"
import mio "../src/monica/io"
import jx "../src/support/jsonx"

@(private = "file")
arr :: proc(xs: ..f64) -> jx.Value {
	a := make(jx.Array, 0, len(xs), context.temp_allocator)
	for x in xs {
		append(&a, jx.f(x))
	}
	return jx.Value(a)
}

@(private = "file")
check_column :: proc(t: ^testing.T, name: string, vs: []jx.Value, loc := #caller_location) {
	ta := context.temp_allocator
	c: mio.Column
	for v in vs {
		mio.column_append(&c, v, ta)
	}
	testing.expect_value(t, c.rows, len(vs), loc = loc)
	for v, k in vs {
		testing.expectf(t, jx.dump(mio.column_value(&c, k, ta), ta) == jx.dump(v, ta), "%s row %d", name, k, loc = loc)
	}
	for op in mio.OId_Op {
		want := jx.dump(mio.aggregate_values(op, vs, ta), ta)
		got_v, ok := mio.column_aggregate_value(&c, op, ta)
		testing.expectf(t, ok && jx.dump(got_v, ta) == want, "%s %v: %s, want %s", name, op, jx.dump(got_v, ta), want, loc = loc)
		dst: mio.Column
		buf: [dynamic]f64
		buf.allocator = ta
		mio.column_aggregate_into(&dst, &c, op, &buf, ta)
		testing.expectf(t, dst.rows == 1 && jx.dump(mio.column_value(&dst, 0, ta), ta) == want, "%s %v (into)", name, op, loc = loc)
	}
}

@(test)
test_output_columns_kinds :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	check_column(t, "numbers", {jx.f(1.5), jx.f(-0.0), jx.f(3), jx.f(2.25)})
	check_column(t, "integers", {jx.i(1991), jx.i(1992), jx.i(7)})
	check_column(t, "layers", {arr(0.1, 0.2, 0.3), arr(0.4, 0.5, 0.6), arr(1, 2, 3)})
	check_column(t, "strings", {jx.sl("1991-01-01"), jx.sl("1991-01-02"), jx.sl("")})
	check_column(t, "bools", {jx.b(true), jx.b(false)})
	check_column(t, "number then string", {jx.f(1), jx.sl("x"), jx.f(2)})
	check_column(t, "string then number", {jx.sl("x"), jx.f(1)})
	check_column(t, "layer counts differ", {arr(1, 2), arr(3, 4, 5), arr(6, 7)})
	check_column(t, "number then layers", {jx.f(1), arr(2, 3)})
	check_column(t, "empty layer rows", {arr(), arr()})
}

@(test)
test_output_columns_random :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	r := rand.create(3)
	context.random_generator = rand.default_random_generator(&r)
	for _ in 0 ..< 50 {
		n := 1 + rand.int_max(40)
		vs := make([]jx.Value, n, context.temp_allocator)
		w := rand.int_max(5)
		for &v in vs {
			xs := make([]f64, w, context.temp_allocator)
			for &x in xs {
				x = rand.float64_range(-1e3, 1e3)
			}
			v = arr(..xs)
		}
		check_column(t, "random layers", vs)
		for &v in vs {
			v = jx.f(rand.float64_range(-1e6, 1e6) * rand.float64())
		}
		check_column(t, "random numbers", vs)
	}
}
