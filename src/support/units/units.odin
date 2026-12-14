// Units as MONICA's `unit` tags write them ("kgN ha-1", "°C d", "m3 m-3",
// "0-1") and as a user may write them in a [value, "unit"] pair ("kg N/ha",
// "%", "cm", "t ha-1"): parsed, compared, converted (docs/format2/README.md, Rules:
// "a unit that doesn't fit the parameter is an error, a convertible one is
// converted").
//
// A unit is a product of atoms (a symbol with an SI prefix and an exponent:
// "ha-1", "m3", "kgN") and a factor to the atoms' base units, kept as an exact
// fraction num/den. Notation: atoms separated by blanks ("kg m-3"), or with
// '/' ("kg/m3", "J/(kg*K)": everything after a '/' is in the denominator).
//
// What a mass is of is part of the atom: "kgN" (also "kg N", the label as its
// own word, "kg DM-1" is (kg DM)^-1). Two units fit if their atoms are the
// same; one without any label fits the other with its labels left out ("kg
// ha-1" fits "kgN ha-1").
//
// Ratios of the same atom ("kg kg-1", "m3 m-3") are dimensionless but remember
// what they are a ratio of: "kg kg-1" doesn't fit "m3 m-3". "%", "1", "0-1",
// "-" and "" (no unit) fit any dimensionless unit.
//
// A conversion is one operation where possible (as the climate CSV units):
// none, a division by a whole number ("%" -> "0-1" divides by 100, as
// MONICA's transform_if_percent always did) or a multiplication; a
// temperature (only "°C" or "K" alone) also an offset.
package units

import "core:strings"
import "core:strconv"

Atom :: struct {
	sym:   string, // base symbol: "m", "g", "s", "K", "mol", "J", "Pa", ...
	label: string, // what a mass/amount is of: "N", "DM", "C", ... ("" none)
	exp:   int,
}

Unit :: struct {
	atoms:   [dynamic]Atom, // combined, sorted; exp 0: a ratio of the same atom
	num:     f64, // factor to the base units: num / den
	den:     f64,
	is_temp: bool, // a temperature alone ("°C", "K"): converted with an offset
	offset:  f64, // added before the factor (°C -> K: +273.15)
}

@(private)
Sym :: struct {
	name:     string, // as written
	base:     string, // the atom
	num, den: f64, // the factor to the base, for exponent 1
	prefix:   bool, // SI prefixes allowed
	labeled:  bool, // may have a label (a mass, an amount of substance)
	offset:   f64,
}

@(private, rodata)
SYMS := [?]Sym {
	{"m", "m", 1, 1, true, false, 0},
	{"g", "g", 1, 1, true, true, 0},
	{"t", "g", 1e6, 1, false, true, 0},
	{"mol", "mol", 1, 1, true, true, 0},
	{"s", "s", 1, 1, false, false, 0},
	{"min", "s", 60, 1, false, false, 0},
	{"h", "s", 3600, 1, false, false, 0},
	{"d", "s", 86400, 1, false, false, 0},
	{"day", "s", 86400, 1, false, false, 0},
	{"y", "y", 1, 1, false, false, 0},
	{"yr", "y", 1, 1, false, false, 0},
	{"a", "y", 1, 1, false, false, 0},
	{"ha", "m", 1e4, 1, false, false, 0}, // exponent 2: see area
	{"L", "m", 1, 1000, true, false, 0}, // exponent 3: see volume
	{"l", "m", 1, 1000, true, false, 0},
	{"J", "J", 1, 1, true, false, 0},
	{"W", "W", 1, 1, true, false, 0},
	{"Pa", "Pa", 1, 1, true, false, 0},
	{"bar", "Pa", 1e5, 1, true, false, 0},
	{"K", "K", 1, 1, false, false, 0},
	{"°C", "K", 1, 1, false, false, 273.15},
	{"degC", "K", 1, 1, false, false, 273.15},
	{"°", "°", 1, 1, false, false, 0},
	{"deg", "°", 1, 1, false, false, 0},
	{"ppm", "", 1, 1e6, false, false, 0},
	{"ppb", "", 1, 1e9, false, false, 0},
	{"%", "", 1, 100, false, false, 0},
	{"plants", "plants", 1, 1, false, false, 0},
	{"layer#", "layer#", 1, 1, false, false, 0},
	{"Heq", "Heq", 1, 1, false, false, 0},
}

// atoms whose exponent counts more than once: ha is m2, L is m3
@(private)
sym_power :: proc(name: string) -> int {
	switch name {
	case "ha":
		return 2
	case "L", "l":
		return 3
	}
	return 1
}

@(private, rodata)
PREFIXES := [?]struct {
	p:        string,
	num, den: f64,
}{{"k", 1e3, 1}, {"M", 1e6, 1}, {"G", 1e9, 1}, {"h", 100, 1}, {"c", 1, 100}, {"d", 1, 10}, {"m", 1, 1e3}, {"µ", 1, 1e6}, {"u", 1, 1e6}, {"n", 1, 1e9}}

// what a mass (or an amount) is of, longest first
@(private, rodata)
LABELS := [?]string{"CH2O", "NH4-N", "NO3-N", "CO2", "NH4", "NO3", "DM", "FM", "DW", "N", "C"}

// The dimensionless ones: no atoms
@(private)
is_plain_dimensionless :: proc(s: string) -> bool {
	switch s {
	case "", "1", "0-1", "-", "fraction":
		return true
	}
	return false
}

// Parse a unit; ok false with a message if a part isn't known.
parse :: proc(unit: string, allocator := context.allocator) -> (u: Unit, err: string) {
	u.atoms = make([dynamic]Atom, 0, 4, allocator)
	u.num, u.den = 1, 1
	s := strings.trim_space(unit)
	// mojibake of '°' (UTF-8 read as Latin-1)
	s, _ = strings.replace_all(s, "Â°", "°", context.temp_allocator)
	if is_plain_dimensionless(s) {
		return u, ""
	}
	n_temp := 0
	parts := strings.split(s, "/", context.temp_allocator)
	for part, pi in parts {
		sign := pi == 0 ? 1 : -1
		p := strings.trim_space(part)
		p = strings.trim_prefix(p, "(")
		p = strings.trim_suffix(p, ")")
		words := strings.fields(strings_map_separators(p), context.temp_allocator)
		if pi == 0 && len(words) == 1 && words[0] == "1" {
			continue // "1/d"
		}
		for wi := 0; wi < len(words); wi += 1 {
			w := words[wi]
			if _, _, is_lbl := label_word(w); is_lbl {
				return u, strings.concatenate({"'", w, "' (what a mass is of) needs a mass before it ('kg N')"}, allocator)
			}
			a, num, den, off, is_temp, ok := atom(w)
			if !ok {
				return u, strings.concatenate({"unknown unit '", w, "' in '", unit, "'"}, allocator)
			}
			// a label as its own word: this mass's ("kg N", "kg DM-1")
			if wi + 1 < len(words) {
				if lbl, e, is_lbl := label_word(words[wi + 1]); is_lbl {
					if !sym_labeled(a.sym) || a.label != "" {
						return u, strings.concatenate({"'", words[wi + 1], "' (what a mass is of) needs a mass before it ('kg N')"}, allocator)
					}
					a.label = lbl
					if e != 1 {
						a.exp = e
					}
					wi += 1
				}
			}
			a.exp *= sign
			if is_temp {
				n_temp += 1
				u.offset = off
			}
			mul_factor(&u, num, den, a.exp)
			if a.sym != "" {
				append(&u.atoms, a)
			}
		}
	}
	// a temperature alone gets its offset; in a compound unit ("°C d") it's a
	// difference
	u.is_temp = n_temp == 1 && len(u.atoms) == 1 && u.atoms[0].sym == "K" && u.atoms[0].exp == 1
	if !u.is_temp {
		u.offset = 0
	}
	combine(&u)
	return u, ""
}

@(private)
strings_map_separators :: proc(s: string) -> string {
	b := strings.builder_make(0, len(s), context.temp_allocator)
	for r in s {
		switch r {
		case '*', '·', '\t':
			strings.write_rune(&b, ' ')
		case '^':
			// m^3
		case:
			strings.write_rune(&b, r)
		}
	}
	return strings.to_string(b)
}

@(private)
sym_labeled :: proc(base: string) -> bool {
	return base == "g" || base == "mol"
}

// "DM-1" -> ("DM", -1)
@(private)
label_word :: proc(w: string) -> (label: string, exp: int, ok: bool) {
	for l in LABELS {
		if strings.has_prefix(w, l) {
			rest := w[len(l):]
			if rest == "" {
				return l, 1, true
			}
			if e, eok := parse_exp(rest); eok {
				return l, e, true
			}
		}
	}
	return "", 0, false
}

@(private)
parse_exp :: proc(s: string) -> (int, bool) {
	if s == "" {
		return 1, true
	}
	for ch, i in s {
		if !(ch >= '0' && ch <= '9') && !(i == 0 && (ch == '-' || ch == '+')) {
			return 0, false
		}
	}
	if s == "-" || s == "+" {
		return 0, false
	}
	return strconv.parse_int(s)
}

// One word: [prefix]symbol[label][exponent] ("kgN", "ha-1", "m3", "kgDM-1",
// "°C-1").
@(private)
atom :: proc(w: string) -> (a: Atom, num, den, offset: f64, is_temp: bool, ok: bool) {
	if is_plain_dimensionless(w) {
		return {}, 1, 1, 0, false, true
	}
	// the symbol without a prefix first ("min", "ha", "d"), then with one
	for with_prefix in ([]bool{false, true}) {
		for pre in PREFIXES {
			p := with_prefix ? pre.p : ""
			if with_prefix && !strings.has_prefix(w, p) {
				continue
			}
			rest := w[len(p):]
			for s in SYMS {
				if with_prefix && !s.prefix {
					continue
				}
				if !strings.has_prefix(rest, s.name) {
					continue
				}
				tail := rest[len(s.name):]
				label := ""
				if s.labeled {
					for l in LABELS {
						if strings.has_prefix(tail, l) {
							label = l
							tail = tail[len(l):]
							break
						}
					}
				}
				e, eok := parse_exp(tail)
				if !eok {
					continue
				}
				pn, pd := 1.0, 1.0
				if with_prefix {
					pn, pd = pre.num, pre.den
				}
				power := sym_power(s.name)
				a = Atom{s.base, label, e * power}
				// the factor for exponent 1 of the written atom; ha and L are
				// m^2 and m^3 with their own factor
				num, den = s.num * pn, s.den * pd
				if power != 1 {
					// mul_factor raises to a.exp: give it the per-base-exponent factor
					// only when exact: 1e4 = (1e2)^2, 1/1000 = (1/10)^3
					switch s.name {
					case "ha":
						num, den = 100 * pn, pd
					case "L", "l":
						// 1 L = (0.1 m)^3; mL = (0.01 m)^3, uL = (0.001 m)^3
						switch {
						case pn == 1 && pd == 1:
							num, den = 1, 10
						case pd == 1e3:
							num, den = 1, 100
						case pd == 1e6:
							num, den = 1, 1000
						case pd == 10:
							num, den = 1, 10 * 2.154434690031884 // dL: not exact
						case pn == 1e3:
							num, den = 1, 1
						case:
							return {}, 0, 0, 0, false, false
						}
					}
				}
				return a, num, den, s.offset, s.base == "K" && s.offset != 0 || s.name == "K", true
			}
			if !with_prefix {
				break
			}
		}
	}
	return {}, 0, 0, 0, false, false
}

@(private)
mul_factor :: proc(u: ^Unit, num, den: f64, exp: int) {
	e := exp
	n, d := num, den
	if e < 0 {
		n, d = d, n
		e = -e
	}
	for _ in 0 ..< e {
		u.num *= n
		u.den *= d
	}
}

// the same atoms added up, sorted
@(private)
combine :: proc(u: ^Unit) {
	out := make([dynamic]Atom, 0, len(u.atoms), allocator = u.atoms.allocator)
	outer: for a in u.atoms {
		for &o in out {
			if o.sym == a.sym && o.label == a.label {
				o.exp += a.exp
				continue outer
			}
		}
		append(&out, a)
	}
	// insertion sort by (sym, label)
	for i in 1 ..< len(out) {
		for j := i; j > 0 && less(out[j], out[j - 1]); j -= 1 {
			out[j], out[j - 1] = out[j - 1], out[j]
		}
	}
	delete(u.atoms)
	u.atoms = out
}

@(private)
less :: proc(a, b: Atom) -> bool {
	return a.sym < b.sym || (a.sym == b.sym && a.label < b.label)
}

@(private)
has_labels :: proc(u: Unit) -> bool {
	for a in u.atoms {
		if a.label != "" {
			return true
		}
	}
	return false
}

@(private)
without_labels :: proc(u: Unit) -> Unit {
	v := u
	v.atoms = make([dynamic]Atom, 0, len(u.atoms), context.temp_allocator)
	for a in u.atoms {
		append(&v.atoms, Atom{a.sym, "", a.exp})
	}
	combine(&v)
	return v
}

// the atoms with an exponent (not the ratios)
@(private)
dims_equal :: proc(a, b: Unit) -> bool {
	na, nb := 0, 0
	for x in a.atoms {
		if x.exp != 0 {
			na += 1
		}
	}
	for y in b.atoms {
		if y.exp != 0 {
			nb += 1
		}
	}
	if na != nb {
		return false
	}
	for x in a.atoms {
		if x.exp == 0 {
			continue
		}
		found := false
		for y in b.atoms {
			if y.sym == x.sym && y.label == x.label && y.exp == x.exp {
				found = true
				break
			}
		}
		if !found {
			return false
		}
	}
	// ratios: both given -> the same ones
	ra, rb := ratios(a), ratios(b)
	if len(ra) > 0 && len(rb) > 0 {
		if len(ra) != len(rb) {
			return false
		}
		for x in ra {
			found := false
			for y in rb {
				if x == y {
					found = true
				}
			}
			if !found {
				return false
			}
		}
	}
	return true
}

@(private)
ratios :: proc(u: Unit) -> [dynamic]string {
	r := make([dynamic]string, 0, context.temp_allocator)
	for x in u.atoms {
		if x.exp == 0 {
			append(&r, strings.concatenate({x.sym, x.label}, context.temp_allocator))
		}
	}
	return r
}

Convert_Op :: enum u8 {
	NONE,
	MUL,
	DIV,
}

// value_in_to = op((value_in_from + offset_from) ...) - offset_to
Conversion :: struct {
	op:          Convert_Op,
	value:       f64,
	offset_from: f64,
	offset_to:   f64,
}

apply :: proc(c: Conversion, v: f64) -> f64 {
	x := v
	if c.offset_from != 0 {
		x += c.offset_from
	}
	switch c.op {
	case .NONE:
	case .MUL:
		x *= c.value
	case .DIV:
		x /= c.value
	}
	if c.offset_to != 0 {
		x -= c.offset_to
	}
	return x
}

// Whether `from` (as given) fits `to` (the parameter's unit) and how a value
// is converted; err: why not.
conversion :: proc(from, to: string) -> (c: Conversion, err: string) {
	fu, ferr := parse(from, context.temp_allocator)
	if ferr != "" {
		return {}, ferr
	}
	tu, terr := parse(to, context.temp_allocator)
	if terr != "" {
		return {}, terr
	}
	a, b := fu, tu
	if !has_labels(a) || !has_labels(b) {
		a, b = without_labels(a), without_labels(b)
	}
	if !dims_equal(a, b) {
		return {}, strings.concatenate({"'", from, "' doesn't fit '", to, "'"}, context.temp_allocator)
	}
	if fu.is_temp && tu.is_temp && fu.offset != tu.offset {
		c.offset_from, c.offset_to = fu.offset, tu.offset
	}
	// v * (fu.num / fu.den) / (tu.num / tu.den) = v * N / D
	N := fu.num * tu.den
	D := fu.den * tu.num
	switch {
	case N == D:
		c.op = .NONE
	case D > N && D / N == f64(i64(D / N)) && D == (D / N) * N:
		c.op = .DIV
		c.value = D / N
	case:
		c.op = .MUL
		c.value = N / D
	}
	return c, ""
}

// Whether a unit is known (for messages).
is_known :: proc(unit: string) -> bool {
	_, err := parse(unit, context.temp_allocator)
	return err == ""
}
