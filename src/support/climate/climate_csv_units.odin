// Not in the C++: units of climate CSV columns, converted into the units
// MONICA reads (ACD_UNITS) - written in the sim.json's "header-to-acd-names"
// object form ({"name": "globrad", "unit": "J/cm2"}) or read from a units row
// of the file ("line-no-of-units-line").
//
// A unit is a factor (num / den, both exact in an f64) to its dimension's
// base unit, and an offset added before (for temperatures only). The
// conversion of a value into the element's unit is one operation: none for
// the same unit; a division where the ratio's inverse is a whole number (so
// "J/cm2" divides by 100, exactly as the older ["globrad", "/", 100]); a
// multiplication otherwise.
package climate

import "core:strings"

Unit_Dimension :: enum u8 {
	NONE,
	TEMPERATURE, // °C
	ENERGY_PER_AREA, // J m-2
	WATER, // mm
	SPEED, // m s-1
	DURATION, // h
	FRACTION, // %
	PRESSURE, // Pa
	CONCENTRATION, // ppm
}

@(private)
Unit_Def :: struct {
	dim:    Unit_Dimension,
	num:    f64,
	den:    f64,
	offset: f64, // added before the factor: (v + offset) * num / den
}

// A conversion into an element's unit: (v + offset), then op with value.
Unit_Convert :: struct {
	offset: f64,
	op:     Convert_Op, // .NONE, .MUL or .DIV
	value:  f64,
}

apply_unit_convert :: proc(c: Unit_Convert, v: f64) -> f64 {
	x := v
	if c.offset != 0 {
		x += c.offset
	}
	#partial switch c.op {
	case .MUL:
		x *= c.value
	case .DIV:
		x /= c.value
	}
	return x
}

// The units known, by normalized name (see normalize_unit): lower case,
// without blanks, '_', '^', '*', '.', '·' and '°', a trailing per-day
// ("/d", "/day", "d-1", "day-1") removed. Both "J/cm2" and "J cm-2" are
// listed.
@(private, rodata)
UNITS := [?]struct {
	name: string,
	def:  Unit_Def,
}{
	// temperature, base °C
	{"c", {.TEMPERATURE, 1, 1, 0}},
	{"degc", {.TEMPERATURE, 1, 1, 0}},
	{"cdeg", {.TEMPERATURE, 1, 1, 0}},
	{"celsius", {.TEMPERATURE, 1, 1, 0}},
	{"degreec", {.TEMPERATURE, 1, 1, 0}},
	{"degreesc", {.TEMPERATURE, 1, 1, 0}},
	{"k", {.TEMPERATURE, 1, 1, -273.15}},
	{"kelvin", {.TEMPERATURE, 1, 1, -273.15}},
	{"f", {.TEMPERATURE, 5, 9, -32}},
	{"degf", {.TEMPERATURE, 5, 9, -32}},
	{"fdeg", {.TEMPERATURE, 5, 9, -32}},
	{"fahrenheit", {.TEMPERATURE, 5, 9, -32}},
	// radiation (per day), base J m-2
	{"mj/m2", {.ENERGY_PER_AREA, 1e6, 1, 0}},
	{"mjm-2", {.ENERGY_PER_AREA, 1e6, 1, 0}},
	{"kj/m2", {.ENERGY_PER_AREA, 1e3, 1, 0}},
	{"kjm-2", {.ENERGY_PER_AREA, 1e3, 1, 0}},
	{"j/m2", {.ENERGY_PER_AREA, 1, 1, 0}},
	{"jm-2", {.ENERGY_PER_AREA, 1, 1, 0}},
	{"j/cm2", {.ENERGY_PER_AREA, 1e4, 1, 0}},
	{"jcm-2", {.ENERGY_PER_AREA, 1e4, 1, 0}},
	{"wh/m2", {.ENERGY_PER_AREA, 3600, 1, 0}},
	{"whm-2", {.ENERGY_PER_AREA, 3600, 1, 0}},
	{"kwh/m2", {.ENERGY_PER_AREA, 3.6e6, 1, 0}},
	{"kwhm-2", {.ENERGY_PER_AREA, 3.6e6, 1, 0}},
	// a daily mean irradiance: * 86400 s
	{"w/m2", {.ENERGY_PER_AREA, 86400, 1, 0}},
	{"wm-2", {.ENERGY_PER_AREA, 86400, 1, 0}},
	{"cal/cm2", {.ENERGY_PER_AREA, 41868, 1, 0}},
	{"calcm-2", {.ENERGY_PER_AREA, 41868, 1, 0}},
	{"langley", {.ENERGY_PER_AREA, 41868, 1, 0}},
	{"ly", {.ENERGY_PER_AREA, 41868, 1, 0}},
	// precipitation, evapotranspiration, base mm
	{"mm", {.WATER, 1, 1, 0}},
	{"kg/m2", {.WATER, 1, 1, 0}},
	{"kgm-2", {.WATER, 1, 1, 0}},
	{"l/m2", {.WATER, 1, 1, 0}},
	{"lm-2", {.WATER, 1, 1, 0}},
	{"cm", {.WATER, 10, 1, 0}},
	{"m", {.WATER, 1000, 1, 0}},
	{"in", {.WATER, 25.4, 1, 0}},
	{"inch", {.WATER, 25.4, 1, 0}},
	{"inches", {.WATER, 25.4, 1, 0}},
	// wind speed, base m s-1
	{"m/s", {.SPEED, 1, 1, 0}},
	{"ms-1", {.SPEED, 1, 1, 0}},
	{"mps", {.SPEED, 1, 1, 0}},
	{"km/h", {.SPEED, 1000, 3600, 0}},
	{"kmh-1", {.SPEED, 1000, 3600, 0}},
	{"kmh", {.SPEED, 1000, 3600, 0}},
	{"kph", {.SPEED, 1000, 3600, 0}},
	{"kn", {.SPEED, 1852, 3600, 0}},
	{"kt", {.SPEED, 1852, 3600, 0}},
	{"knot", {.SPEED, 1852, 3600, 0}},
	{"knots", {.SPEED, 1852, 3600, 0}},
	{"mph", {.SPEED, 1609.344, 3600, 0}},
	{"mi/h", {.SPEED, 1609.344, 3600, 0}},
	// sunshine duration, day length, base h
	{"h", {.DURATION, 1, 1, 0}},
	{"hr", {.DURATION, 1, 1, 0}},
	{"hrs", {.DURATION, 1, 1, 0}},
	{"hour", {.DURATION, 1, 1, 0}},
	{"hours", {.DURATION, 1, 1, 0}},
	{"min", {.DURATION, 1, 60, 0}},
	{"minutes", {.DURATION, 1, 60, 0}},
	{"s", {.DURATION, 1, 3600, 0}},
	{"sec", {.DURATION, 1, 3600, 0}},
	{"seconds", {.DURATION, 1, 3600, 0}},
	// relative humidity, cloud cover, base %
	{"%", {.FRACTION, 1, 1, 0}},
	{"percent", {.FRACTION, 1, 1, 0}},
	{"pct", {.FRACTION, 1, 1, 0}},
	{"1", {.FRACTION, 100, 1, 0}},
	{"-", {.FRACTION, 100, 1, 0}},
	{"fraction", {.FRACTION, 100, 1, 0}},
	{"0-1", {.FRACTION, 100, 1, 0}},
	{"okta", {.FRACTION, 100, 8, 0}},
	{"oktas", {.FRACTION, 100, 8, 0}},
	{"octa", {.FRACTION, 100, 8, 0}},
	{"octas", {.FRACTION, 100, 8, 0}},
	// air and vapour pressure, base Pa
	{"pa", {.PRESSURE, 1, 1, 0}},
	{"hpa", {.PRESSURE, 100, 1, 0}},
	{"mbar", {.PRESSURE, 100, 1, 0}},
	{"mb", {.PRESSURE, 100, 1, 0}},
	{"kpa", {.PRESSURE, 1000, 1, 0}},
	{"bar", {.PRESSURE, 1e5, 1, 0}},
	{"mmhg", {.PRESSURE, 133322387415, 1e9, 0}},
	{"torr", {.PRESSURE, 133322368421, 1e9, 0}},
	// CO2, O3, base ppm
	{"ppm", {.CONCENTRATION, 1, 1, 0}},
	{"umol/mol", {.CONCENTRATION, 1, 1, 0}},
	{"µmol/mol", {.CONCENTRATION, 1, 1, 0}},
	{"ppb", {.CONCENTRATION, 1, 1000, 0}},
	{"nmol/mol", {.CONCENTRATION, 1, 1000, 0}},
}

// The unit MONICA reads an element in (ACD_UNITS) as a Unit_Def; dim NONE
// for elements without one (dates, x1..x10, skip).
@(private)
acd_unit_def :: proc(acd: ACD) -> Unit_Def {
	#partial switch acd {
	case .tmin, .tavg, .tmax:
		return {.TEMPERATURE, 1, 1, 0}
	case .precip, .precipOrig, .et0:
		return {.WATER, 1, 1, 0}
	case .globrad:
		return {.ENERGY_PER_AREA, 1e6, 1, 0}
	case .wind:
		return {.SPEED, 1, 1, 0}
	case .sunhours, .daylength:
		return {.DURATION, 1, 1, 0}
	case .cloudamount, .relhumid:
		return {.FRACTION, 1, 1, 0}
	case .airpress:
		return {.PRESSURE, 100, 1, 0}
	case .vaporpress:
		return {.PRESSURE, 1000, 1, 0}
	case .co2:
		return {.CONCENTRATION, 1, 1, 0}
	case .o3:
		return {.CONCENTRATION, 1, 1000, 0}
	}
	return {}
}

// Lower case, without blanks, '_', '^', '*', '.', '·', '°', and without a
// trailing per-day.
normalize_unit :: proc(unit: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(0, len(unit), allocator)
	for r in unit {
		switch r {
		case ' ', '\t', '\r', '\n', '_', '^', '*', '.', '·', '°':
			continue
		case 'A' ..= 'Z':
			strings.write_rune(&b, r + ('a' - 'A'))
		case:
			strings.write_rune(&b, r)
		}
	}
	s := strings.to_string(b)
	for suffix in ([]string{"/day", "day-1", "/d", "d-1"}) {
		if len(s) > len(suffix) && strings.has_suffix(s, suffix) {
			s = s[:len(s) - len(suffix)]
			break
		}
	}
	return s
}

// The conversion of values in `unit` into acd's unit; "" (ok) if there is
// nothing to convert; else an error message.
unit_convert_for :: proc(unit: string, acd: ACD) -> (c: Unit_Convert, err: string) {
	if len(strings.trim_space(unit)) == 0 {
		return {}, ""
	}
	to := acd_unit_def(acd)
	if to.dim == .NONE {
		return {}, strings.concatenate(
			{"climate element '", acd_csv_name(acd), "' has no unit to convert '", unit, "' into"},
			context.temp_allocator,
		)
	}
	n := normalize_unit(unit)
	from: Unit_Def
	found := false
	for u in UNITS {
		if u.name == n {
			from = u.def
			found = true
			break
		}
	}
	if !found {
		return {}, strings.concatenate(
			{"unknown unit '", unit, "' (for ", acd_csv_name(acd), " in ", ACD_UNITS[acd], ")"},
			context.temp_allocator,
		)
	}
	if from.dim != to.dim {
		return {}, strings.concatenate(
			{"unit '", unit, "' doesn't fit ", acd_csv_name(acd), " (", ACD_UNITS[acd], ")"},
			context.temp_allocator,
		)
	}
	c.offset = from.offset
	// v * (from.num / from.den) / (to.num / to.den) = v * N / D
	N := from.num * to.den
	D := from.den * to.num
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
