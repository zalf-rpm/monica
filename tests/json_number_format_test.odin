// %.17g in the JSON (json11's dump): the exact integer path
// (tools.format_g17_fast) against strconv's exact one, at its boundaries -
// range ends, decade changes, ties at the 17th digit and their neighbours,
// whole numbers, the u128 limit. The fuzz check against libc on 38 million
// values was a one-off (docs/performance.md).
package tests

import "core:math"
import "core:testing"
import jx "../src/support/jsonx"
import tl "../src/support/tools"

@(test)
test_json_number_format_g17_fast :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	xs := [?]f64 {
		0, 1, 0.1, 0.5, 2.5, 1e-6, 9.99999e-7, 1e-5, 1e-4, 3548.93, 1991, 0.005206, 1e16, 1e17,
		99999999999999999.0, 9007199254740993.0, 123456789012345678.0, 1e22, 1e38, 1.7e38,
		0.30000000000000004, 1.0 / 3.0, 2.0 / 3.0, 9.9999999999999995e-08, 1e300, 5e-324,
	}
	for x in xs {
		for y in ([4]f64{x, -x, math.nextafter(x, math.inf_f64(1)), math.nextafter(x, math.inf_f64(-1))}) {
			b1, b2: [64]byte
			fast, ok := tl.format_g17_fast(b1[:], y)
			if !ok {
				continue // outside the fast path's range: strconv writes it
			}
			exact := jx.format_double_g17_exact(b2[:], y)
			testing.expectf(t, fast == exact, "%v: fast %s, exact %s", y, fast, exact)
		}
	}
	// the dump writes both paths' results the same way
	testing.expect_value(t, jx.dump(jx.f(1991), context.temp_allocator), "1991")
	testing.expect_value(t, jx.dump(jx.f(0.1), context.temp_allocator), "0.10000000000000001")
	testing.expect_value(t, jx.dump(jx.f(-0.0), context.temp_allocator), "-0")
	testing.expect_value(t, jx.dump(jx.f(1e-7), context.temp_allocator), "9.9999999999999995e-08")
}

// Objects with the same keys reuse their sorted order (jsonx's key-order
// cache); different key sets of the same size must not.
@(test)
test_json_dump_key_order_cache :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	a := context.temp_allocator
	rows := make(jx.Array, 0, 4, a)
	append(&rows, jx.obj(a, {"b", jx.i(1)}, {"a", jx.i(2)}))
	append(&rows, jx.obj(a, {"a", jx.i(3)}, {"b", jx.i(4)}))
	append(&rows, jx.obj(a, {"d", jx.i(5)}, {"c", jx.i(6)}))
	append(&rows, jx.obj(a, {"b", jx.i(7)}, {"c", jx.i(8)}))
	testing.expect_value(
		t,
		jx.dump(jx.Value(rows), a),
		`[{"a": 2, "b": 1}, {"a": 3, "b": 4}, {"c": 6, "d": 5}, {"b": 7, "c": 8}]`,
	)
}
