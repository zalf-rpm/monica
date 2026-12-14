// Numbers in the CSV as C's printf("%.6g") writes them (C++'s default ostream
// formatting), via strconv instead of fmt (docs/performance.md O4). The fuzz check
// against libc and fmt on 14 million values was a one-off; this pins the cases
// that differ easily: exponent form and digits, trailing zeros, ties at the
// 7th digit, -0, +Inf as fmt wrote it, and another precision.
package tests

import "core:math"
import "core:strings"
import "core:testing"
import mio "../src/monica/io"
import jx "../src/support/jsonx"

@(private = "file")
csv_row :: proc(precision: int, xs: ..f64) -> string {
	ta := context.temp_allocator
	col: mio.Column
	arr := make(jx.Array, 0, len(xs), ta)
	for x in xs {
		append(&arr, jx.f(x))
	}
	mio.column_append(&col, jx.Value(arr), ta)
	b := strings.builder_make(ta)
	oids := []mio.OId{{name = "x", organ = .UNDEFINED_ORGAN}}
	mio.write_output(strings.to_writer(&b), oids, []mio.Column{col}, ",", precision)
	return strings.to_string(b)
}

@(test)
test_csv_number_format_g6 :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	got := csv_row(
		6,
		0, -0.0, 1, -1, 0.1, 349, 3548.93, 0.005206, 123456, 999999, 1234567, 999999.5,
		1e-4, 0.0001234565, 1e-5, -2.5e-7, 1e21, 1e100, 5e-324, 0.000527, 1.5e6, 2.5,
		math.inf_f64(1), math.inf_f64(-1),
	)
	want :=
		"0,-0,1,-1,0.1,349,3548.93,0.005206,123456,999999,1.23457e+06,1e+06," +
		"0.0001,0.000123457,1e-05,-2.5e-07,1e+21,1e+100,4.94066e-324,0.000527,1.5e+06,2.5," +
		"+Inf,-Inf\r\n"
	testing.expect_value(t, got, want)
}

@(test)
test_csv_number_format_other_precision :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect_value(t, csv_row(17, 0.1, 1, -0.0, math.inf_f64(1)), "0.10000000000000001,1,-0,Inf\r\n")
	testing.expect_value(t, csv_row(3, 3548.93, 0.005206), "3.55e+03,0.00521\r\n")
}

// The fast %.6g path (number_format.odin) against the exact one, at its
// boundaries: range ends, decade changes, rounding up to the next decade,
// ties at the 7th digit and their neighbours.
@(test)
test_csv_number_format_fast_path :: proc(t: ^testing.T) {
	xs := [?]f64 {
		1e-17, 9.99999e-18, 1e22, 9.9999995e21, 999999.5, 9999995, 1234565, 0.0001, 0.000099999995,
		0.00009999995, 99999.95, 1e5, 1e6, 999999.4999999, 999999.5000001, 0.1, 0.7, 2.675, 1.0000005,
		3548.93, -0.005206, 4.35, 1.5e300, 123456.5,
	}
	for x in xs {
		for y in ([3]f64{x, math.nextafter(x, math.inf_f64(1)), math.nextafter(x, math.inf_f64(-1))}) {
			b1, b2: [64]byte
			fast := mio.format_number(b1[:], y, 6)
			exact := mio.format_number_exact(b2[:], y, 6)
			testing.expectf(t, fast == exact, "%v: fast %s, exact %s", y, fast, exact)
		}
	}
}
