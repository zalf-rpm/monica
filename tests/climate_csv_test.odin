// The climate CSV reader (support/climate/climate_file_io.odin): the C++'s
// options, and what's not in the C++ - units, calc, the units row,
// whitespace separation, decimal comma, missing values, doy, the messages.
package tests

import "core:strings"
import "core:testing"
import clim "../src/support/climate"
import d "../src/support/date"
import jx "../src/support/jsonx"
import tl "../src/support/tools"
import run "../src/monica/run"

// Reads `csv` with the options given as JSON.
@(private = "file")
read :: proc(t: ^testing.T, options_json: string, csv: string, loc := #caller_location) -> tl.EResult(clim.Data_Accessor) {
	jr := jx.parse_json_string(options_json, context.temp_allocator)
	testing.expectf(t, tl.success(jr.errs), "options JSON: %v", jr.errors, loc = loc)
	j := jr.result
	o := clim.make_csv_via_header_options()
	_ = clim.csv_via_header_options_merge(&o, j, context.temp_allocator)
	return clim.read_climate_data_from_csv_string_via_headers(csv, o, context.temp_allocator)
}

@(private = "file")
values :: proc(da: ^clim.Data_Accessor, acd: clim.ACD) -> []f64 {
	return clim.data_accessor_data_as_vector(da, acd, context.temp_allocator)[:]
}

@(private = "file")
errors_text :: proc(r: tl.EResult(clim.Data_Accessor)) -> string {
	return strings.join(r.errors[:], "\n", context.temp_allocator)
}

@(private = "file")
expect_ok :: proc(t: ^testing.T, r: tl.EResult(clim.Data_Accessor), loc := #caller_location) -> bool {
	testing.expectf(t, tl.success(r.errs), "errors: %s", errors_text(r), loc = loc)
	return tl.success(r.errs)
}

@(private = "file")
expect_error_with :: proc(t: ^testing.T, r: tl.EResult(clim.Data_Accessor), parts: ..string, loc := #caller_location) {
	text := errors_text(r)
	testing.expectf(t, tl.failure(r.errs), "expected an error", loc = loc)
	for p in parts {
		testing.expectf(t, strings.contains(text, p), "%q not in the error: %s", p, text, loc = loc)
	}
}

@(private = "file")
HOHENFINOW_LIKE :: "DE-date;tavg;tmin;tmax;globrad;precip;Julian-day\n" +
	";C_deg;C_deg;C_deg;J cm-2;mm;jday\n" +
	"01.01.1991;-0.6;-1.5;1;52;0;1\n" +
	"02.01.1991;2.8;0;6;307.6;0.3;2\r\n" +
	"03.01.1991;4.5;2.1;7;123.4;1.7;3\n"

@(test)
test_climate_csv_legacy_arithmetic :: proc(t: ^testing.T) {
	r := read(t, `{"no-of-climate-file-header-lines": 2, "csv-separator": ";",
		"header-to-acd-names": {"DE-date": "de-date", "globrad": ["globrad", "/", 100]}}`, HOHENFINOW_LIKE)
	if !expect_ok(t, r) {return}
	testing.expect_value(t, clim.data_accessor_no_of_steps_possible(&r.result), 3)
	testing.expect(t, d.eq(r.result.start_date, d.make_date(1, 1, 1991)))
	g := values(&r.result, .globrad)
	testing.expect_value(t, g[0], 52.0 / 100)
	testing.expect_value(t, g[1], 307.6 / 100)
	testing.expect_value(t, values(&r.result, .tmax)[1], 6)
}

// "J/cm2" divides by 100 - the same doubles as ["globrad", "/", 100]; from
// the sim.json or the file's units row.
@(test)
test_climate_csv_units :: proc(t: ^testing.T) {
	legacy := read(t, `{"no-of-climate-file-header-lines": 2, "csv-separator": ";",
		"header-to-acd-names": {"DE-date": "de-date", "globrad": ["globrad", "/", 100]}}`, HOHENFINOW_LIKE)
	by_name := read(t, `{"no-of-climate-file-header-lines": 2, "csv-separator": ";",
		"header-to-acd-names": {"DE-date": "de-date", "globrad": {"name": "globrad", "unit": "J/cm2"}}}`, HOHENFINOW_LIKE)
	by_row := read(t, `{"no-of-climate-file-header-lines": 2, "csv-separator": ";", "line-no-of-units-line": 2,
		"header-to-acd-names": {"DE-date": "de-date"}}`, HOHENFINOW_LIKE)
	if !expect_ok(t, legacy) || !expect_ok(t, by_name) || !expect_ok(t, by_row) {return}
	for acd in ([]clim.ACD{.globrad, .tmin, .tavg, .tmax, .precip}) {
		testing.expect_value(t, len(values(&by_name.result, acd)), 3)
		for v, i in values(&legacy.result, acd) {
			testing.expectf(t, values(&by_name.result, acd)[i] == v, "%v[%d]: unit %v, legacy %v", acd, i, values(&by_name.result, acd)[i], v)
			testing.expectf(t, values(&by_row.result, acd)[i] == v, "%v[%d]: units row %v, legacy %v", acd, i, values(&by_row.result, acd)[i], v)
		}
	}
}

@(test)
test_climate_csv_unit_conversions :: proc(t: ^testing.T) {
	Case :: struct {
		unit:  string,
		acd:   clim.ACD,
		v:     f64,
		want:  f64,
	}
	cases := []Case {
		{"K", .tmax, 300, f64(300) - 273.15},
		{"°F", .tmin, 212, (212 - 32) * (5.0 / 9)},
		{"degC", .tavg, 3.5, 3.5},
		{"MJ m-2 d-1", .globrad, 12, 12},
		{"kJ/m2", .globrad, 12000, 12},
		{"W m-2", .globrad, 100, 8.64},
		{"cm", .precip, 1.5, 15},
		{"km/h", .wind, 36, 36 * (1000.0 / 3600)},
		{"min", .sunhours, 90, 90.0 / 60},
		{"fraction", .relhumid, 0.5, 50},
		{"kPa", .airpress, 101.3, 1013},
		{"hPa", .vaporpress, 12, 1.2},
		{"mmHg", .vaporpress, 10, 10 * (133322387415.0 / 1e12)},
		{"ppm", .o3, 0.04, 40},
	}
	for c in cases {
		uc, err := clim.unit_convert_for(c.unit, c.acd)
		testing.expectf(t, err == "", "%s: %s", c.unit, err)
		got := clim.apply_unit_convert(uc, c.v)
		testing.expectf(t, abs(got - c.want) <= 1e-12 * max(abs(c.want), 1), "%s for %v: %v, want %v", c.unit, c.acd, got, c.want)
	}
	_, e1 := clim.unit_convert_for("furlong", .precip)
	testing.expect(t, strings.contains(e1, "unknown unit"))
	_, e2 := clim.unit_convert_for("mm", .tmax)
	testing.expect(t, strings.contains(e2, "doesn't fit"))
}

// calc with numbers, another column, brackets ({"column": ..., "calc": ...})
@(test)
test_climate_csv_calc :: proc(t: ^testing.T) {
	csv := "date,tn,tx,rain,snow,rad\n" +
		"2000-01-01,1,5,1,2,10\n" +
		"2000-01-02,2,8,0,0.5,11\n"
	r := read(t, `{"header-to-acd-names": {
		"date": "iso-date", "tn": "tmin", "tx": "tmax",
		"rain": {"name": "precip", "calc": ["+", "snow"]},
		"rad": {"name": "globrad", "unit": "MJ/m2", "calc": [["*", 2], ["-", {"column": "tn", "calc": ["*", 0.5]}]]}}}`, csv)
	if !expect_ok(t, r) {return}
	testing.expect_value(t, values(&r.result, .precip)[0], 3)
	testing.expect_value(t, values(&r.result, .precip)[1], 0.5)
	testing.expect_value(t, values(&r.result, .globrad)[0], 20 - 0.5)
	testing.expect_value(t, values(&r.result, .globrad)[1], 22 - 1)
	testing.expect_value(t, values(&r.result, .tavg)[1], 5)

	bad := read(t, `{"header-to-acd-names": {"date": "iso-date", "tn": "tmin", "tx": "tmax",
		"rain": {"name": "precip", "calc": ["+", "sleet"]}, "rad": "globrad"}}`, csv)
	expect_error_with(t, bad, "column 'rain'", "'sleet' is not a column")
	bad_op := read(t, `{"header-to-acd-names": {"rain": {"name": "precip", "calc": ["**", 2]}}}`, csv)
	expect_error_with(t, bad_op, "unknown operator")
}

@(test)
test_climate_csv_formats :: proc(t: ^testing.T) {
	// whitespace, year + doy, decimal comma, missing values
	ws := "year  doy   tmin  tmax  prec   rad\n" +
		"2001  365   -1,5  2,5   NA     3,25\n" +
		"2002    1   -2    1     0      4\n" +
		"\t2002 2 -3 0 -9999 5   \n"
	r := read(t, `{"csv-separator": "whitespace", "decimal-separator": ",", "missing-values": ["NA", -9999],
		"header-to-acd-names": {"prec": "precip", "rad": "globrad"}}`, ws)
	// the missing precip drops 2001-12-31 and 2002-01-02 (required): one day left
	if !expect_ok(t, r) {return}
	testing.expect_value(t, clim.data_accessor_no_of_steps_possible(&r.result), 1)
	testing.expect(t, d.eq(r.result.start_date, d.make_date(1, 1, 2002)))

	sup := "date;co2\n2002-01-01;NA\n2002-01-02;400,5\n"
	o := `{"csv-separator": ";", "decimal-separator": ",", "missing-values": "NA", "header-to-acd-names": {"date": "iso-date"}}`
	j := jx.parse_json_string(o, context.temp_allocator).result
	opts := clim.make_csv_via_header_options()
	_ = clim.csv_via_header_options_merge(&opts, j, context.temp_allocator)
	opts.supplementary = true
	rs := clim.read_climate_data_from_csv_text_via_headers(sup, opts, false, context.temp_allocator)
	if !expect_ok(t, rs) {return}
	testing.expect_value(t, values(&rs.result, .co2)[0], 400.5)
}

// out of order, a date twice (the last wins), and the messages
@(test)
test_climate_csv_order_and_messages :: proc(t: ^testing.T) {
	csv := "iso-date,tmin,tmax,precip,globrad\n" +
		"2000-01-03,3,13,0,1\n" +
		"2000-01-01,1,11,0,1\n" +
		"2000-01-02,2,12,0,1\n" +
		"2000-01-01,5,15,0,1\n"
	r := read(t, `{}`, csv)
	if !expect_ok(t, r) {return}
	testing.expect_value(t, len(values(&r.result, .tmin)), 3)
	testing.expect_value(t, values(&r.result, .tmin)[0], 5)
	testing.expect_value(t, values(&r.result, .tmin)[2], 3)

	gap := read(t, `{"start-date": "2000-01-01", "end-date": "2000-01-05"}`, csv)
	expect_error_with(t, gap, "incomplete", "The first missing day is 2000-01-04")

	no_tmax := read(t, `{}`, "iso-date,tmin,Tmax,precip,globrad\n2000-01-01,1,2,0,1\n")
	expect_error_with(t, no_tmax, "no column for tmax", "Tmax -> (skipped)", "header-to-acd-names")

	typo := read(t, `{"header-to-acd-names": {"Tmax": "t-max"}}`, "iso-date,tmin,Tmax,precip,globrad\n2000-01-01,1,2,0,1\n")
	expect_error_with(t, typo, "unknown climate elements", "\"Tmax\": \"t-max\"")

	bad_value := read(t, `{}`, "iso-date,tmin,tmax,precip,globrad\n2000-01-01,1,2,0,1\n2000-01-02,1,x,0,1\n")
	expect_error_with(t, bad_value, "line 3, column 'tmax': can't read 'x'")

	warn := read(t, `{}`, "iso-date,tmin,tmax,precip,globrad\n2000-01-01,3,2,0,1\n2000-01-02,1,2,0,1\n")
	if !expect_ok(t, warn) {return}
	testing.expect_value(t, len(warn.warnings), 1)
	testing.expect(t, strings.contains(warn.warnings[0], "tmin > tmax on 1 day(s), the first on 2000-01-01"))
}

// "new_columns": elements not in the file - a constant, or a calc from a
// start value (a column, in MONICA's unit) - and the errors
@(test)
test_csv_new_columns :: proc(t: ^testing.T) {
	csv := "iso-date,tmin,tmax,precip,globrad\n1991-01-01,-2,4,1,3\n1991-01-02,0,6,0,4\n"
	r := read(t, `{"new_columns": {
		"co2": {"value": 400},
		"wind": {"calc": ["tmax", ["-", "tmin"], ["/", 2]]},
		"relhumid": {"calc": [70]}}}`, csv)
	if expect_ok(t, r) {
		da := r.result
		testing.expect_value(t, values(&da, .co2)[1], 400)
		testing.expect_value(t, values(&da, .wind)[0], 3)
		testing.expect_value(t, values(&da, .wind)[1], 3)
		testing.expect_value(t, values(&da, .relhumid)[0], 70)
	}
	// a start column in MONICA's unit: globrad J/cm2 -> MJ/m2
	r = read(t, `{"header-to-acd-names": {"globrad": {"name": "globrad", "unit": "J/cm2"}},
		"new_columns": {"x1": {"calc": ["globrad"]}}}`, "iso-date,tmin,tmax,precip,globrad\n1991-01-01,-2,4,1,300\n")
	if expect_ok(t, r) {
		da := r.result
		testing.expect_value(t, values(&da, .x1)[0], 3)
	}
	for c in ([]struct {
			options, msg: string,
		} {
			{`{"new_columns": {"tmax": {"value": 1}}}`, "the file's column 'tmax' is tmax too"},
			{`{"new_columns": {"rain": {"value": 1}}}`, "new column 'rain': not a climate element"},
			{`{"new_columns": {"iso-date": {"value": 1}}}`, "new column 'iso-date': not a climate element"},
			{`{"new_columns": {"wind": {"calc": ["speed"]}}}`, "operand 'speed' is not a column of the file"},
			{`{"new_columns": {"wind": {"calc": [["*", 2]]}}}`, "{\"calc\": [start, steps...]}"},
		}) {
		r = read(t, c.options, csv)
		testing.expectf(t, strings.contains(errors_text(r), c.msg), "%s: %s", c.msg, errors_text(r))
	}
}

// format 2's climate.csv.columns: new columns, operands by element, one
// column feeding two elements
@(test)
test_csv_format2_columns :: proc(t: ^testing.T) {
	doc := jx.parse_json_string(`{"climate": {"csv": {"separator": ";", "columns": {
		"iso-date": "Datum", "tmin": "Tn", "tmax": "Tx", "precip": "RR", "globrad": "G",
		"x1": "Tx",
		"x2": {"from": "Tx", "calc": [["*", 2]]},
		"co2": {"value": 400},
		"wind": {"calc": ["tmax", ["-", "tmin"]]}}}}, "site": {"latitude": 52}}`, context.temp_allocator).result
	o := run.climate_csv_options(doc, context.temp_allocator)
	r := clim.read_climate_data_from_csv_string_via_headers("Datum;Tn;Tx;RR;G\n1991-01-01;-2;4;1;3\n", o, context.temp_allocator)
	if expect_ok(t, r) {
		da := r.result
		testing.expect_value(t, values(&da, .tmax)[0], 4)
		testing.expect_value(t, values(&da, .x1)[0], 4)
		testing.expect_value(t, values(&da, .x2)[0], 8)
		testing.expect_value(t, values(&da, .co2)[0], 400)
		testing.expect_value(t, values(&da, .wind)[0], 6)
	}
}
