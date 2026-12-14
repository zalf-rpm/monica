// %g number formatting without arbitrary-precision decimals (docs/performance.md):
// the string assembly shared by the CSV's %.6g (monica/io/number_format.odin)
// and the JSON's %.17g (support/jsonx, json11's dump), and an exact %.17g for
// most doubles.
//
// %.<P>g (C printf): the value rounded to P significant digits, d1..dP with
// decimal exponent X; written plain if -4 <= X < P, else as d.ddd e±XX
// (exponent at least two digits); trailing zeros (and a trailing '.') removed.
package tools

// Writes the %g text for `digits` (the P significant digits, '0'..'9') with
// decimal exponent `x` into buf (at least P + 10 bytes). `neg`: a leading '-'.
format_g_digits :: proc(buf: []byte, neg: bool, digits: []byte, x: int) -> string {
	p := len(digits)
	nd := p
	for nd > 1 && digits[nd - 1] == '0' {
		nd -= 1
	}

	i := 0
	if neg {
		buf[i] = '-'
		i += 1
	}
	if x >= -4 && x < p {
		if x >= 0 {
			for j in 0 ..= x {
				buf[i] = digits[j]
				i += 1
			}
			if nd > x + 1 {
				buf[i] = '.'
				i += 1
				for j in x + 1 ..< nd {
					buf[i] = digits[j]
					i += 1
				}
			}
		} else {
			buf[i] = '0'
			buf[i + 1] = '.'
			i += 2
			for _ in 0 ..< -x - 1 {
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
		buf[i + 1] = x < 0 ? '-' : '+'
		i += 2
		ax := abs(x)
		if ax >= 100 {
			buf[i] = byte('0' + ax / 100)
			i += 1
		}
		buf[i] = byte('0' + ax / 10 % 10)
		buf[i + 1] = byte('0' + ax % 10)
		i += 2
	}
	return string(buf[:i])
}

// %.17g of x, exactly (correctly rounded, ties to even, as libc's printf and
// strconv), with integer arithmetic only; ok = false where it doesn't apply -
// then the caller uses its exact general path. Covers 0, and the finite
// normal doubles from ~1e-6 up to ~1e38:
//
// x = m * 2^e (m < 2^53). For e >= 0, x is the integer m << e (< 2^127):
// its digits, rounded to 17 by one division. For e < 0, the 17 digits are
// round(m * 10^k / 2^-e) with k = 16 - X in [1, 22]: m * 10^k < 2^53 * 10^22
// < 2^127, so the product, the quotient and the remainder (which decides the
// rounding) are exact u128s.
format_g17_fast :: proc(buf: []byte, x: f64) -> (string, bool) {
	bits := transmute(u64)x
	neg := bits >> 63 != 0
	bexp := int((bits >> 52) & 0x7ff)
	frac := bits & (1 << 52 - 1)
	if bexp == 0 {
		if frac == 0 { 	// +-0
			return neg ? "-0" : "0", true
		}
		return "", false // subnormal
	}
	if bexp == 0x7ff {
		return "", false // inf, NaN
	}
	m := u128(frac | 1 << 52)
	e := bexp - 1075

	n: u128 // the 17 digits as an integer in [1e16, 1e17)
	dx: int // decimal exponent of the first digit
	if e >= 0 {
		if e > 73 { 	// m << e would not fit (m < 2^53)
			return "", false
		}
		v := m << uint(e)
		digits := 1
		for digits < len(POW10_U128) && v >= POW10_U128[digits] {
			digits += 1
		}
		dx = digits - 1
		if digits <= 17 {
			n = v * POW10_U128[17 - digits]
		} else {
			d := POW10_U128[digits - 17]
			q, r := v / d, v % d
			n = round_half_even(q, r, d - r)
		}
	} else {
		s := uint(-e)
		// floor(log10(x)) estimate from the binary exponent, then corrected
		dx = ((52 + e) * 78913) >> 18
		ok := false
		for _ in 0 ..< 3 {
			k := 16 - dx
			if k < 1 || k > 22 || s >= 127 {
				return "", false
			}
			prod := m * POW10_U128[k]
			q := prod >> s
			r := prod & (u128(1) << s - 1)
			if q >= POW10_U128[17] {
				dx += 1
				continue
			}
			if q < POW10_U128[16] {
				dx -= 1
				continue
			}
			n = round_half_even(q, r, (u128(1) << s) - r)
			ok = true
			break
		}
		if !ok {
			return "", false
		}
	}
	if n == POW10_U128[17] { 	// rounded up to the next decade
		n = POW10_U128[16]
		dx += 1
	}

	ds: [17]byte
	n64 := u64(n) // < 1e17: the digits with 64-bit divisions, not u128 ones
	for i := 16; i >= 0; i -= 1 {
		ds[i] = byte('0' + n64 % 10)
		n64 /= 10
	}
	return format_g_digits(buf, neg, ds[:], dx), true
}

// q rounded by a remainder r, where `rest` is (divisor - r): up if r > rest,
// on a tie (r == rest) to even.
@(private = "file")
round_half_even :: #force_inline proc(q, r, rest: u128) -> u128 {
	if r > rest || (r == rest && q & 1 == 1) {
		return q + 1
	}
	return q
}

@(private = "file", rodata)
POW10_U128 := [39]u128 {
	1,
	10,
	100,
	1_000,
	10_000,
	100_000,
	1_000_000,
	10_000_000,
	100_000_000,
	1_000_000_000,
	10_000_000_000,
	100_000_000_000,
	1_000_000_000_000,
	10_000_000_000_000,
	100_000_000_000_000,
	1_000_000_000_000_000,
	10_000_000_000_000_000,
	100_000_000_000_000_000,
	1_000_000_000_000_000_000,
	10_000_000_000_000_000_000,
	100_000_000_000_000_000_000,
	1_000_000_000_000_000_000_000,
	10_000_000_000_000_000_000_000,
	100_000_000_000_000_000_000_000,
	1_000_000_000_000_000_000_000_000,
	10_000_000_000_000_000_000_000_000,
	100_000_000_000_000_000_000_000_000,
	1_000_000_000_000_000_000_000_000_000,
	10_000_000_000_000_000_000_000_000_000,
	100_000_000_000_000_000_000_000_000_000,
	1_000_000_000_000_000_000_000_000_000_000,
	10_000_000_000_000_000_000_000_000_000_000,
	100_000_000_000_000_000_000_000_000_000_000,
	1_000_000_000_000_000_000_000_000_000_000_000,
	10_000_000_000_000_000_000_000_000_000_000_000,
	100_000_000_000_000_000_000_000_000_000_000_000,
	1_000_000_000_000_000_000_000_000_000_000_000_000,
	10_000_000_000_000_000_000_000_000_000_000_000_000,
	100_000_000_000_000_000_000_000_000_000_000_000_000,
}
