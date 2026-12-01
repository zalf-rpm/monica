// Numbers for the CSV: C's printf("%.<precision>g"), which is what the C++'s
// `ostream << double` writes by default (6 significant digits, plain from 1e-4
// to below 1e6, otherwise d.ddddde±XX, trailing zeros removed).
//
// Exact path: strconv.write_float(.., 'g', precision, 64) - correctly rounded
// via an arbitrary-precision decimal, but slow (~half of monica-run's
// instructions for Hohenfinow2's sim.json, PERFORMANCE.md O4).
//
// Fast path for precision 6 (all of the C++-compatible output): scale |x| into
// [1e5, 1e6) with ONE multiplication or division by an exact power of ten
// (10^0..10^22). The result p is correctly rounded, so it is within half an
// ulp (< 1.2e-10 below 1e6) of the exact |x| * 10^k. Rounding p to an integer
// therefore gives the correctly rounded 6 digits unless p's fraction is close
// to .5 - then (and for anything outside the table's range, 0, inf, NaN) the
// exact path decides. Checked byte for byte against the exact path and libc's
// printf on tens of millions of values (tests/csv_number_format_test.odin pins
// the cases).
package monica_io

import "core:io"
import "core:strconv"
import tl "../../support/tools"

// Writes x as %.<precision>g.
@(private)
write_number :: proc(w: io.Writer, x: f64, precision: int) {
	buf: [64]byte
	io.write_string(w, format_number(buf[:], x, precision))
}

// x as %.<precision>g in buf (64 bytes are enough).
format_number :: proc(buf: []byte, x: f64, precision: int) -> string {
	if precision == 6 {
		if s, ok := format_g6_fast(buf, x); ok {
			return s
		}
	}
	return format_number_exact(buf, x, precision)
}

// The exact path (strconv), with the leading '+' dropped - except +Inf at
// precision 6, which fmt's %.6g (used before) wrote as "+Inf".
format_number_exact :: proc(buf: []byte, x: f64, precision: int) -> string {
	s := strconv.write_float(buf, x, 'g', precision, 64)
	if s[0] == '+' && (precision != 6 || s != "+Inf") {
		s = s[1:]
	}
	return s
}

// %.6g for finite non-zero |x| in about [1e-17, 1e22); ok = false when it
// can't be sure (see the top of the file).
@(private)
format_g6_fast :: proc(buf: []byte, x: f64) -> (string, bool) {
	v := abs(x)
	if !(v >= 1e-17 && v < 1e22) { 	// also 0, inf, NaN
		return "", false
	}

	// decimal exponent e (10^e <= v < 10^(e+1)): estimate from the binary
	// exponent, then correct by the scaled value
	bexp := int((transmute(u64)v >> 52) & 0x7ff) - 1023
	e := (bexp * 78913) >> 18 	// floor(bexp * log10(2))
	p: f64
	for _ in 0 ..< 3 {
		k := 5 - e
		if k < -22 || k > 22 {
			return "", false
		}
		p = k >= 0 ? v * tl.pow10(k) : v / tl.pow10(-k)
		if p >= 1e6 {
			e += 1
		} else if p < 1e5 {
			e -= 1
		} else {
			break
		}
	}
	if p < 1e5 || p >= 1e6 {
		return "", false
	}

	fl := f64(i64(p)) // p > 0: truncation = floor
	frac := p - fl // exact
	if abs(frac - 0.5) < 1e-6 {
		return "", false
	}
	n := i64(fl) + (frac > 0.5 ? 1 : 0)
	if n == 1_000_000 {
		n = 100_000
		e += 1
	}

	// the 6 digits, and how many are left without trailing zeros
	digits: [6]byte
	for i := 5; i >= 0; i -= 1 {
		digits[i] = byte('0' + n % 10)
		n /= 10
	}
	nd := 6
	for nd > 1 && digits[nd - 1] == '0' {
		nd -= 1
	}

	i := 0
	if x < 0 {
		buf[i] = '-'
		i += 1
	}
	if e >= -4 && e < 6 {
		if e >= 0 {
			for j in 0 ..= e {
				buf[i] = digits[j]
				i += 1
			}
			if nd > e + 1 {
				buf[i] = '.'
				i += 1
				for j in e + 1 ..< nd {
					buf[i] = digits[j]
					i += 1
				}
			}
		} else {
			buf[i] = '0'
			buf[i + 1] = '.'
			i += 2
			for _ in 0 ..< -e - 1 {
				buf[i] = '0'
				i += 1
			}
			for j in 0 ..< nd {
				buf[i] = digits[j]
				i += 1
			}
		}
	} else {
		buf[i] = digits[0]
		i += 1
		if nd > 1 {
			buf[i] = '.'
			i += 1
			for j in 1 ..< nd {
				buf[i] = digits[j]
				i += 1
			}
		}
		buf[i] = 'e'
		buf[i + 1] = e < 0 ? '-' : '+'
		i += 2
		ae := abs(e)
		if ae >= 100 {
			buf[i] = byte('0' + ae / 100)
			i += 1
		}
		buf[i] = byte('0' + ae / 10 % 10)
		buf[i + 1] = byte('0' + ae % 10)
		i += 2
	}
	return string(buf[:i]), true
}
