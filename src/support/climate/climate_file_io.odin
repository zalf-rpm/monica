// Port of mas_cpp_misc/climate/climate-file-io.{h,cpp}.
//
// The reader goes once over the file's bytes (docs/performance.md): the header
// becomes a plan per column (what it is, which element it fills, how its
// values are converted), and each data line is cut into fields in place -
// slices of the file, nothing allocated per line - which are parsed with the
// same strconv calls as before. The days are collected as rows (date, values,
// which values) and sorted by date only if the file isn't in order; a date
// given twice keeps its last line, like the C++'s std::map.
//
// Line numbers are 1-based, as CSVViaHeaderOptions.lineNoOf{HeaderLine,
// DataStart,DataEnd}; a trailing '\r' (Windows line ends) is removed.
//
// NOT in the C++ (all optional, so a C++ sim.json reads the same):
// - "header-to-acd-names" values also as an object: {"name": "globrad",
//   "unit": "J/cm2", "calc": [["*", 1.1]]}, or {"name": "pattern-date",
//   "pattern": "YYYY-MM-DD"}; "unit" converts into MONICA's unit (see
//   climate_csv_units.odin), "calc" is the output columns' calc (support/calc),
//   with numbers or other columns (by header name) as operands.
// - "line-no-of-units-line": a row of the file with each column's unit, for
//   the columns without a conversion in the sim.json.
// - "csv-separator": "whitespace" - runs of blanks and tabs separate.
// - "decimal-separator": "," - 1,5 instead of 1.5.
// - "missing-values": ["NA", "", -9999] - such a field is no value: the day
//   lacks the element (and a required one drops the day).
// - "new_columns": elements not in the file, {"co2": {"value": 400}} (a
//   constant) or {"tavg": {"calc": ["tmin", ["+", "tmax"], ["/", 2]]}} (a
//   start value - a column of the file by its header, or a number - and calc
//   steps). A column's value is in MONICA's unit if it is an element (its
//   unit converted, not its calc). Also how one column feeds two elements.
// - a "doy" column (day of year), with a "year" column.
// - errors that say what is wrong (which column, line, value, missing date)
//   and warnings about implausible values (tmin > tmax, ...).
//
// Dropped: gzip (.gz) support (needs kj::GzipInputStream; no .gz fixture is in
// scope) and the two `extern "C"` DLL exports (Climate_readClimateDataFrom...,
// Climate_freeCString - confirmed zero references anywhere under src/).
package climate

import "../calc"
import d "../date"
import jx "../jsonx"
import tl "../tools"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

// C++: std::map<Climate::ACD, std::function<double(double)>> CSVViaHeaderOptions::convertFn
//
// std::function is not ported: the same enum+apply treatment jsonx.Transform
// uses.
Convert_Op :: enum {
	NONE,
	MUL,
	DIV,
	ADD,
	SUB,
}

apply_csv_convert :: proc(c: Csv_Convert, v: f64) -> f64 {
	switch c.op {
	case .NONE:
		return v
	case .MUL:
		return v * c.value
	case .DIV:
		return v / c.value
	case .ADD:
		return v + c.value
	case .SUB:
		return v - c.value
	}
	return v
}

Csv_Convert :: struct {
	op:    Convert_Op,
	value: f64,
}

// C++: std::map<std::string, std::pair<std::string, double>> CSVViaHeaderOptions::convert
//
// Keyed by header column name: the array form ["globrad", "/", 100].
Header_Convert_Spec :: struct {
	op:    string,
	value: f64,
}

// Not in the C++: a step of a column's "calc" - [op, operand] or [op]. The
// operand is a number, or another column (by header name), optionally with
// a calc of its own ({"column": "x", "calc": [...]}, the way to write
// brackets).
Csv_Calc_Step :: struct {
	op:      calc.Op,
	number:  f64,
	column:  string, // "" = the number (or no operand)
	sub:     []Csv_Calc_Step, // the operand column's own calc
}

// Not in the C++: an element not in the file ("new_columns"): the start value
// (a column by its header, or a number) and the steps on it.
Csv_New_Column :: struct {
	name:         string, // the element
	start_column: string, // "" = start_number
	start_number: f64,
	steps:        []Csv_Calc_Step,
}

// Not in the C++: the object form of a "header-to-acd-names" value.
Csv_Column_Spec :: struct {
	unit:  string,
	steps: []Csv_Calc_Step,
}

// C++: struct Climate::CSVViaHeaderOptions : public Tools::Json11Serializable
Csv_Via_Header_Options :: struct {
	separator:               string,
	start_date:              d.Date,
	end_date:                d.Date,
	no_of_header_lines:      int,
	line_no_of_header_line:  int,
	line_no_of_data_start:   int,
	line_no_of_data_end:     int,
	latitude:                f64,
	column_names:            [dynamic]string,
	header_name_to_acd_name: map[string]string,
	convert:                 map[string]Header_Convert_Spec,
	date_pattern:            string,
	// NOT in the C++: the climate's annual average temperature and the amplitude of its monthly
	// averages [°C], -9999 = not given. Set on the read Data_Accessor (its tav/tamp), so
	// data_accessor_get_tamp_and_tav returns them instead of calculating them from the data,
	// which can't work for less than a year of data (a season's soil temperature modules).
	tav:  f64,
	tamp: f64,
	// not part of the JSON: the file only supplements data it is merged into
	// (all but the first file in read_climate_data_from_csv_files_via_headers),
	// so it doesn't need the otherwise required tmin, tmax, precip and
	// globrad/sunhours
	supplementary: bool,
	// NOT in the C++ (see the top of the file)
	column_specs:          map[string]Csv_Column_Spec,
	new_columns:           [dynamic]Csv_New_Column,
	line_no_of_units_line: int, // -1 = none
	whitespace_separated:  bool,
	decimal_comma:         bool,
	missing_strings:       [dynamic]string,
	missing_numbers:       [dynamic]f64,
	// errors in the options, reported by the reader (merge's own result is
	// ignored by its callers, as in the C++)
	errors: [dynamic]string,
}

// C++ in-class initialisers: separator(","), noOfHeaderLines{1},
// lineNoOfHeaderLine{-1}, lineNoOfDataStart{-2}, lineNoOfDataEnd{-1}, latitude{0}
make_csv_via_header_options :: proc() -> Csv_Via_Header_Options {
	return Csv_Via_Header_Options {
		separator = ",",
		no_of_header_lines = 1,
		line_no_of_header_line = -1,
		line_no_of_data_start = -2,
		line_no_of_data_end = -1,
		tav = -9999,
		tamp = -9999,
		line_no_of_units_line = -1,
	}
}

// C++: Tools::Errors CSVViaHeaderOptions::merge(json11::Json j)
//
// NOTE(c++-quirk): the C++ accumulates a warning into a local `errors` (for the
// lineNoOfDataEnd check below) but always `return {};` at the end, discarding
// it. Reproduced: this always returns a fresh empty Errors too; errors in the
// new parts go to o.errors, which the reader reports.
// The old names of the options (sim.json's "climate.csv-options"), read until
// every input is format 2 (docs/format2/README.md); monica/names has MONICA's others.
@(private = "file")
CSV_OPTIONS_OLD_NAMES := [?][2]string {
	{"csv-separator", "separator"},
	{"line-no-of-data-start", "data_start_line"},
	{"no-of-climate-file-header-lines", "header_lines"},
	{"line-no-of-header-line", "header_line"},
	{"line-no-of-data-end", "data_end_line"},
	{"line-no-of-units-line", "units_line"},
	{"decimal-separator", "decimal_separator"},
	{"missing-values", "missing_values"},
	{"header", "column_names"},
}

@(private = "file")
csv_options_to_new :: proc(j: jx.Value, allocator: Allocator) -> jx.Value {
	o, is_obj := j.(jx.Object)
	if !is_obj {
		return j
	}
	out: jx.Object
	for m, i in o {
		for on in CSV_OPTIONS_OLD_NAMES {
			if m.key == on[0] && jx.get(j, on[1]) == nil {
				if out == nil {
					out = make(jx.Object, len(o), allocator)
					copy(out[:], o[:])
				}
				out[i].key = on[1]
			}
		}
	}
	return out == nil ? j : out
}

csv_via_header_options_merge :: proc(
	o: ^Csv_Via_Header_Options,
	j: jx.Value,
	allocator := context.allocator,
) -> tl.Errors {
	j := csv_options_to_new(j, allocator)
	err :: proc(o: ^Csv_Via_Header_Options, allocator: Allocator, format: string, args: ..any) {
		if o.errors == nil {
			o.errors = make([dynamic]string, allocator)
		}
		append(&o.errors, fmt.aprintf(format, ..args, allocator = allocator))
	}

	header_names := make(map[string]string, allocator)
	for _m in jx.object_items(jx.get(j, "header-to-acd-names")) {
		k, v := _m.key, _m.value
		if jx.is_array(v) && len(jx.array_items(v)) == 3 {
			items := jx.array_items(v)
			header_names[k] = jx.string_value_of(items[0])
			if o.convert == nil {
				o.convert = make(map[string]Header_Convert_Spec, allocator)
			}
			op := jx.string_value_of(items[1])
			if op != "*" && op != "/" && op != "+" && op != "-" {
				err(o, allocator, "climate.csv-options: header-to-acd-names: \"%s\": unknown operator %q (one of * / + -; for more use the object form with \"calc\")", k, op)
			}
			o.convert[k] = Header_Convert_Spec{op, jx.number_value(items[2])}
		} else if jx.is_array(v) && len(jx.array_items(v)) == 2 {
			items := jx.array_items(v)
			if jx.string_value_of(items[0]) == "pattern-date" {
				header_names[k] = jx.string_value_of(items[0])
				o.date_pattern = jx.string_value_of(items[1])
			}
		} else if jx.is_object(v) {
			name := jx.string_value_of(jx.get(v, "name"))
			if name == "" {
				err(o, allocator, "climate.csv-options: header-to-acd-names: \"%s\": the object needs a \"name\" (the climate element, e.g. \"tmax\")", k)
				continue
			}
			header_names[k] = name
			if name == "pattern-date" {
				o.date_pattern = jx.string_value_of(jx.get(v, "pattern"))
			}
			spec := Csv_Column_Spec {
				unit = jx.string_value_of(jx.get(v, "unit")),
			}
			if cj := jx.get(v, "calc"); cj != nil {
				steps, msg := parse_csv_calc(cj, allocator)
				if msg != "" {
					err(o, allocator, "climate.csv-options: header-to-acd-names: \"%s\": %s", k, msg)
				}
				spec.steps = steps
			}
			if o.column_specs == nil {
				o.column_specs = make(map[string]Csv_Column_Spec, allocator)
			}
			o.column_specs[k] = spec
		} else {
			header_names[k] = jx.string_value_of(v)
		}
	}
	o.header_name_to_acd_name = header_names

	for m in jx.object_items(jx.get(j, "new_columns")) {
		nc := Csv_New_Column {
			name = strings.clone(m.key, allocator),
		}
		if v := jx.get(m.value, "value"); jx.is_number(v) {
			nc.start_number = jx.number_value(v)
		} else if c := jx.array_items(jx.get(m.value, "calc")); len(c) > 0 && !jx.is_array(c[0]) {
			switch {
			case jx.is_number(c[0]):
				nc.start_number = jx.number_value(c[0])
			case jx.is_string(c[0]):
				nc.start_column = strings.clone(jx.string_value_of(c[0]), allocator)
			case:
				err(o, allocator, "climate.csv-options: new_columns: \"%s\": the calc starts with a column or a number, not %s", m.key, jx.dump(c[0], context.temp_allocator))
				continue
			}
			if len(c) > 1 {
				steps, msg := parse_csv_calc(jx.arr(context.temp_allocator, ..c[1:]), allocator)
				if msg != "" {
					err(o, allocator, "climate.csv-options: new_columns: \"%s\": %s", m.key, msg)
					continue
				}
				nc.steps = steps
			}
		} else {
			err(o, allocator, "climate.csv-options: new_columns: \"%s\": %s", m.key, `{"value": number} or {"calc": [start, steps...]}`)
			continue
		}
		if o.new_columns == nil {
			o.new_columns = make([dynamic]Csv_New_Column, allocator)
		}
		append(&o.new_columns, nc)
	}
	jx.set_string_value_d(&o.separator, j, "separator", ",")
	o.whitespace_separated = o.separator == "whitespace"

	jx.set_iso_date_value(&o.start_date, j, "start-date")
	jx.set_iso_date_value(&o.end_date, j, "end-date")

	jx.set_double_value(&o.latitude, j, "latitude")
	jx.set_double_value(&o.tav, j, "tav")
	jx.set_double_value(&o.tamp, j, "tamp")

	o.line_no_of_data_start = jx.int_value_key_d(
		j,
		"data_start_line",
		o.line_no_of_data_start,
	)

	jx.set_string_vector(&o.column_names, j, "column_names")
	if len(o.column_names) == 0 {
		o.no_of_header_lines = jx.int_value_key_d(
			j,
			"header_lines",
			o.no_of_header_lines,
		)
		o.line_no_of_header_line = jx.int_value_key_d(
			j,
			"header_line",
			o.line_no_of_header_line,
		)
		if o.line_no_of_header_line < 0 {
			o.line_no_of_header_line = 1
		}
		if o.line_no_of_data_start < 0 {
			o.line_no_of_data_start = o.line_no_of_header_line + o.no_of_header_lines
		}
	} else {
		o.line_no_of_header_line = -1
		if o.line_no_of_data_start < 0 {
			o.line_no_of_data_start = 1
		}
	}

	o.line_no_of_data_end = jx.int_value_key_d(j, "data_end_line", o.line_no_of_data_end)
	if o.line_no_of_data_end > 0 && o.line_no_of_data_end < o.line_no_of_data_start {
		o.line_no_of_data_end = -1
	}

	o.line_no_of_units_line = jx.int_value_key_d(j, "units_line", o.line_no_of_units_line)

	if ds := jx.get(j, "decimal_separator"); ds != nil {
		switch jx.string_value_of(ds) {
		case ".":
			o.decimal_comma = false
		case ",":
			o.decimal_comma = true
			if strings.index_byte(o.separator, ',') >= 0 {
				err(o, allocator, "climate.csv-options: \"decimal-separator\": \",\" needs another \"csv-separator\" than \"%s\"", o.separator)
			}
		case:
			err(o, allocator, "climate.csv-options: \"decimal-separator\" is \".\" or \",\", not %s", jx.dump(ds, context.temp_allocator))
		}
	}

	if mv := jx.get(j, "missing_values"); mv != nil {
		items := jx.is_array(mv) ? jx.array_items(mv) : []jx.Value{mv}
		for m in items {
			switch {
			case jx.is_string(m):
				if o.missing_strings == nil {
					o.missing_strings = make([dynamic]string, allocator)
				}
				append(&o.missing_strings, strings.trim_space(jx.string_value_of(m)))
			case jx.is_number(m):
				if o.missing_numbers == nil {
					o.missing_numbers = make([dynamic]f64, allocator)
				}
				append(&o.missing_numbers, jx.number_value(m))
			case:
				err(o, allocator, "climate.csv-options: \"missing-values\": %s is neither a string nor a number", jx.dump(m, context.temp_allocator))
			}
		}
	}

	return tl.Errors{}
}

// A "calc" value: a list of steps, or a single step.
@(private)
parse_csv_calc :: proc(j: jx.Value, allocator: Allocator) -> ([]Csv_Calc_Step, string) {
	if !jx.is_array(j) {
		return nil, "calc: expected a list of steps like [[\"*\", 2], [\"+\", 1]]"
	}
	specs := jx.array_items(j)
	if len(specs) > 0 && jx.is_string(specs[0]) {
		specs = []jx.Value{j}
	}
	steps := make([]Csv_Calc_Step, len(specs), allocator)
	for sj, i in specs {
		a := jx.array_items(sj)
		if !jx.is_array(sj) || len(a) == 0 || !jx.is_string(a[0]) {
			return nil, fmt.tprintf("calc: a step is [op] or [op, operand], not %s", jx.dump(sj, context.temp_allocator))
		}
		name := jx.string_value_of(a[0])
		op, known := calc.op_by_name(name)
		if !known {
			return nil, fmt.tprintf("calc: unknown operator %q (known: %v)", name, calc.OP_NAMES)
		}
		step := Csv_Calc_Step {
			op = op,
		}
		if calc.op_is_unary(op) {
			if len(a) != 1 {
				return nil, fmt.tprintf("calc: %q takes no operand", name)
			}
		} else {
			if len(a) != 2 {
				return nil, fmt.tprintf("calc: %q needs one operand", name)
			}
			switch {
			case jx.is_number(a[1]):
				step.number = jx.number_value(a[1])
			case jx.is_string(a[1]):
				step.column = strings.clone(jx.string_value_of(a[1]), allocator)
			case jx.is_object(a[1]) && jx.is_string(jx.get(a[1], "column")):
				step.column = strings.clone(jx.string_value_of(jx.get(a[1], "column")), allocator)
				if cj := jx.get(a[1], "calc"); cj != nil {
					sub, msg := parse_csv_calc(cj, allocator)
					if msg != "" {
						return nil, msg
					}
					step.sub = sub
				}
			case:
				return nil, fmt.tprintf(
					"calc: operand %s is neither a number, a column name nor {\"column\": ..., \"calc\": ...}",
					jx.dump(a[1], context.temp_allocator),
				)
			}
		}
		steps[i] = step
	}
	return steps, ""
}

// C++: json11::Json CSVViaHeaderOptions::to_json() const
//
// NOTE(c++-quirk): the C++ builds a local `convert_` J11Object from `convert`
// but never puts it in the returned object - dead code. Not reproduced (there
// is nothing to reproduce: the "convert" key is simply never emitted). The
// object form of header-to-acd-names (not in the C++) is written as its name.
csv_via_header_options_to_json :: proc(o: ^Csv_Via_Header_Options, a: Allocator) -> jx.Value {
	header_names := make(jx.Object, 0, a)
	for k, v in o.header_name_to_acd_name {
		if spec, ok := o.convert[k]; ok {
			jx.obj_set(&header_names, k, jx.arr(
				a,
				jx.s(v, a),
				jx.s(spec.op, a),
				jx.f(spec.value),
			), a)
		} else {
			jx.obj_set(&header_names, k, jx.s(v, a), a)
		}
	}

	start_iso := d.to_iso_date_string(o.start_date, "", a)
	end_iso := d.to_iso_date_string(o.end_date, "", a)

	j := jx.obj(
		a,
		{"type", jx.sl("CSVViaHeaderOptions")},
		{"csv-separator", jx.s(o.separator, a)},
		{"start-date", jx.s(start_iso, a)},
		{"end-date", jx.s(end_iso, a)},
		{"no-of-climate-file-header-lines", jx.i(o.no_of_header_lines)},
		{"line-no-of-header-line", jx.i(o.line_no_of_header_line)},
		{"line-no-of-data-start", jx.i(o.line_no_of_data_start)},
		{"line-no-of-data-end", jx.i(o.line_no_of_data_end)},
		{"header-to-acd-names", jx.Value(header_names)},
		{"latitude", jx.f(o.latitude)},
		{"header", prim_arr_string(o.column_names[:], a)},
	)
	// only if given, so that the JSON stays the C++'s otherwise
	obj := j.(jx.Object)
	if int(o.tav) != -9999 {
		jx.obj_set(&obj, "tav", jx.f(o.tav), a)
	}
	if int(o.tamp) != -9999 {
		jx.obj_set(&obj, "tamp", jx.f(o.tamp), a)
	}
	return jx.Value(obj)
}

// NOT in the C++: the options' tav/tamp, if given, onto the read climate data.
@(private)
apply_tav_tamp :: proc(res: ^tl.EResult(Data_Accessor), options: Csv_Via_Header_Options) {
	if int(options.tav) != -9999 {
		res.result.tav = options.tav
	}
	if int(options.tamp) != -9999 {
		res.result.tamp = options.tamp
	}
}

// ACD.last + 1, as a compile-time constant - the size of the per-line scratch
// arrays.
ACD_SIZE :: int(ACD.last) + 1

// C++: Date::operator==(other) compares only year()/month()/day()/isRelativeDate()
// - NOT the leap-year-table-selection flag. Two Dates built through different
// paths (date arithmetic vs field-by-field parsing) can carry different flag
// bits while representing the same logical date, so dates are compared by
// this normalised tuple, which reproduces the C++ map<Date,...> equivalence
// exactly.
@(private)
Date_Key :: struct {
	y:           u16,
	m:           u8,
	dy:          u8,
	is_relative: bool,
}

@(private)
date_key :: proc(dt: d.Date) -> Date_Key {
	return Date_Key {
		y = u16(d.year(dt)),
		m = d.month(dt),
		dy = d.day(dt),
		is_relative = d.is_relative_date(dt),
	}
}

@(private)
date_key_less :: proc(a, b: Date_Key) -> bool {
	if a.is_relative != b.is_relative {
		return !a.is_relative
	}
	if a.y != b.y {
		return a.y < b.y
	}
	if a.m != b.m {
		return a.m < b.m
	}
	return a.dy < b.dy
}

// What a column of the file is.
@(private)
Column_Kind :: enum u8 {
	SKIP,
	DAY,
	MONTH,
	YEAR,
	DOY,
	ISO_DATE,
	DE_DATE,
	PATTERN_DATE,
	VALUE,
}

// A calc step with its operand column resolved to an index.
@(private)
Calc_Step_Plan :: struct {
	op:     calc.Op,
	number: f64,
	column: int, // -1 = the number
	sub:    []Calc_Step_Plan,
}

@(private)
Column_Plan :: struct {
	name:   string, // as in the header, for messages
	kind:   Column_Kind,
	acd:    ACD, // for VALUE
	// read as a number: VALUE, or an operand of another column's calc
	needed: bool,
	unit:   Unit_Convert,
	legacy: Csv_Convert, // the array form's arithmetic, per element (C++'s convertFn)
	steps:  []Calc_Step_Plan,
}

// An element not in the file: the start value (a column, or the number) and
// the steps on it.
@(private)
New_Column_Plan :: struct {
	acd:          ACD,
	start_column: int, // -1 = start_number
	start_number: f64,
	steps:        []Calc_Step_Plan,
}

// A day as read.
@(private)
Row :: struct {
	key:     Date_Key,
	date:    d.Date,
	vals:    [ACD]f64,
	present: bit_set[ACD],
}

// The lines of `text`, as split_string(text, "\n", false) gives them: the
// part after a last '\n' is a line too (empty for a file ending with '\n').
@(private)
Line_Iter :: struct {
	text:    string,
	pos:     int,
	line_no: int,
}

@(private)
next_line :: proc(it: ^Line_Iter) -> (line: string, ok: bool) {
	if it.pos > len(it.text) {
		return "", false
	}
	rest := it.text[it.pos:]
	nl := strings.index_byte(rest, '\n')
	if nl < 0 {
		line = rest
		it.pos = len(it.text) + 1
	} else {
		line = rest[:nl]
		it.pos += nl + 1
	}
	it.line_no += 1
	return line, true
}

// The line with 1-based number n, "" if there is none.
@(private)
line_at :: proc(text: string, n: int) -> string {
	if n < 1 {
		return ""
	}
	it := Line_Iter {
		text = text,
	}
	for line in next_line(&it) {
		if it.line_no == n {
			return line
		}
	}
	return ""
}

// Not in the C++: a string of the C++'s getline/split - a field list for a
// header or units line.
@(private)
split_fields :: proc(
	s: string,
	options: ^Csv_Via_Header_Options,
	remove_empty: bool,
	allocator: Allocator,
) -> [dynamic]string {
	if options.whitespace_separated {
		return tl.split_string(s, " \t\r", true, allocator)
	}
	return tl.split_string(s, options.separator, remove_empty, allocator)
}

// C++: Tools::EResult<Climate::DataAccessor> Climate::readClimateDataFromCSVInputStreamViaHeaders(
//        istream&, CSVViaHeaderOptions, bool)
// and readClimateDataFromCSVInputStream(istream&, vector<ACD>, ...), in one:
// `text` is the whole file.
read_climate_data_from_csv_text_via_headers :: proc(
	text: string,
	options_in: Csv_Via_Header_Options,
	strict_date_checking := true,
	allocator := context.allocator,
) -> tl.EResult(Data_Accessor) {
	options := options_in
	res: tl.EResult(Data_Accessor)
	res.allocator = allocator
	fail :: proc(res: ^tl.EResult(Data_Accessor), allocator: Allocator) -> tl.EResult(Data_Accessor) {
		res.result = make_data_accessor(allocator)
		return res^
	}

	for e in options.errors {
		tl.append_error(&res, e)
	}
	if len(options.errors) > 0 {
		return fail(&res, allocator)
	}

	// --- the header: one plan per column
	cols := make([dynamic]Column_Plan, 0, 16, allocator)
	defer delete(cols)
	new_cols := make([dynamic]New_Column_Plan, 0, len(options.new_columns), allocator)
	defer delete(new_cols)
	header_line := ""
	if options.no_of_header_lines > 0 || len(options.column_names) > 0 {
		header_line = line_at(text, options.line_no_of_header_line)

		r: [dynamic]string
		if len(options.column_names) == 0 {
			r = split_fields(header_line, &options, true, allocator)
		} else {
			r = make([dynamic]string, 0, len(options.column_names), allocator)
			append(&r, ..options.column_names[:])
		}

		// C++: if (r.back().empty()) r.pop_back(); - guarded here against an
		// empty `r` (undefined behaviour in the C++, unreachable for any real
		// header line).
		if len(r) > 0 && len(r[len(r) - 1]) == 0 {
			pop(&r)
		}
		if len(r) > 0 {
			last := r[len(r) - 1]
			if len(last) > 0 && last[len(last) - 1] == '\r' {
				r[len(r) - 1] = last[:len(last) - 1]
			}
		}

		n2acd := name2acd(allocator)
		defer delete(n2acd)
		unknown_targets := make([dynamic]string, context.temp_allocator)
		for col_name in r {
			tcn := tl.trim(col_name, " \t\f\v\n\r", allocator)
			repl_col_name :=
				tcn in options.header_name_to_acd_name ? options.header_name_to_acd_name[tcn] : ""
			lookup_name := len(repl_col_name) == 0 ? tcn : repl_col_name
			acd, found := n2acd[lookup_name]
			col := Column_Plan {
				name = tcn,
			}
			switch {
			case lookup_name == "doy":
				col.kind = .DOY
			case !found:
				col.kind = .SKIP
				if len(repl_col_name) > 0 {
					append(&unknown_targets, fmt.tprintf("\"%s\": \"%s\"", tcn, repl_col_name))
				}
			case:
				#partial switch acd {
				case .day:
					col.kind = .DAY
				case .month:
					col.kind = .MONTH
				case .year:
					col.kind = .YEAR
				case .isoDate:
					col.kind = .ISO_DATE
				case .deDate:
					col.kind = .DE_DATE
				case .patternDate:
					col.kind = .PATTERN_DATE
				case .skip:
					col.kind = .SKIP
				case:
					col.kind = .VALUE
					col.acd = acd
					col.needed = true
				}
			}
			append(&cols, col)
		}
		if len(unknown_targets) > 0 {
			tl.append_errorf(
				&res,
				"Climate data error: header-to-acd-names maps to unknown climate elements: %s. Known are: %s",
				strings.join(unknown_targets[:], ", ", context.temp_allocator),
				known_element_names(),
			)
			return fail(&res, allocator)
		}

		// the array form's arithmetic: per element (the C++'s convertFn[acd]),
		// so it applies to every column of that element
		legacy: [ACD]Csv_Convert
		for &col in cols {
			spec, ok := options.convert[col.name]
			if !ok || col.kind != .VALUE {
				continue
			}
			switch spec.op {
			case "*":
				legacy[col.acd] = Csv_Convert{.MUL, spec.value}
			case "/":
				legacy[col.acd] = Csv_Convert{.DIV, spec.value}
			case "+":
				legacy[col.acd] = Csv_Convert{.ADD, spec.value}
			case "-":
				legacy[col.acd] = Csv_Convert{.SUB, spec.value}
			}
		}

		// units: the sim.json's, else the units row's (not for a column with
		// the array form's arithmetic)
		units_row: [dynamic]string
		if options.line_no_of_units_line > 0 {
			units_row = split_fields(line_at(text, options.line_no_of_units_line), &options, false, allocator)
		}
		for &col, i in cols {
			if col.kind != .VALUE {
				continue
			}
			col.legacy = legacy[col.acd]
			unit := ""
			spec, has_spec := options.column_specs[col.name]
			if has_spec && spec.unit != "" {
				unit = spec.unit
			} else if !has_spec && col.legacy.op == .NONE && i < len(units_row) {
				unit = strings.trim_space(units_row[i])
				if acd_unit_def(col.acd).dim == .NONE {
					unit = "" // x1..x10: no unit of MONICA's to convert into
				}
			}
			uc, msg := unit_convert_for(unit, col.acd)
			if msg != "" {
				tl.append_errorf(&res, "Climate data error: column '%s': %s", col.name, msg)
				continue
			}
			col.unit = uc
		}

		// calcs, with their operand columns
		for &col in cols {
			spec, ok := options.column_specs[col.name]
			if !ok || len(spec.steps) == 0 {
				continue
			}
			if col.kind != .VALUE {
				tl.append_errorf(&res, "Climate data error: column '%s': a calc needs a climate element, not a date or skipped column", col.name)
				continue
			}
			steps, msg := plan_calc(spec.steps, cols[:], allocator)
			if msg != "" {
				tl.append_errorf(&res, "Climate data error: column '%s': %s", col.name, msg)
				continue
			}
			col.steps = steps
		}

		// the elements not in the file
		for nc in options.new_columns {
			NOT_ELEMENTS :: bit_set[ACD]{.day, .month, .year, .isoDate, .deDate, .skip, .patternDate}
			acd, found := n2acd[nc.name]
			if !found || acd in NOT_ELEMENTS {
				tl.append_errorf(&res, "Climate data error: new column '%s': not a climate element (known: %s)", nc.name, known_element_names())
				continue
			}
			from_file := ""
			for c in cols {
				if c.kind == .VALUE && c.acd == acd {
					from_file = c.name
				}
			}
			if from_file != "" {
				tl.append_errorf(&res, "Climate data error: new column '%s': the file's column '%s' is %s too", nc.name, from_file, nc.name)
				continue
			}
			plan := New_Column_Plan {
				acd          = acd,
				start_column = -1,
				start_number = nc.start_number,
			}
			if nc.start_column != "" {
				start, msg := plan_calc([]Csv_Calc_Step{{op = .ADD, column = nc.start_column}}, cols[:], allocator)
				if msg != "" {
					tl.append_errorf(&res, "Climate data error: new column '%s': %s", nc.name, msg)
					continue
				}
				plan.start_column = start[0].column
			}
			steps, msg := plan_calc(nc.steps, cols[:], allocator)
			if msg != "" {
				tl.append_errorf(&res, "Climate data error: new column '%s': %s", nc.name, msg)
				continue
			}
			plan.steps = steps
			append(&new_cols, plan)
		}
		if tl.failure(res.errs) {
			return fail(&res, allocator)
		}
	}

	if len(cols) == 0 {
		tl.append_errorf(
			&res,
			"Couldn't match any column names to internally used names. Read CSV header line was: %s",
			header_line,
		)
		return fail(&res, allocator)
	}

	// the required columns: a date, and (unless supplementary) tmin, tmax,
	// precip and globrad or sunhours - without them no day would be read
	{
		has: bit_set[Column_Kind]
		elems: bit_set[ACD]
		for c in cols {
			has += {c.kind}
			if c.kind == .VALUE {
				elems += {c.acd}
			}
		}
		for nc in new_cols {
			elems += {nc.acd}
		}
		missing := make([dynamic]string, context.temp_allocator)
		has_date :=
			has & {.ISO_DATE, .DE_DATE, .PATTERN_DATE} != {} ||
			has >= {.DAY, .MONTH, .YEAR} ||
			has >= {.YEAR, .DOY}
		if !has_date {
			append(&missing, "a date (iso-date, de-date, pattern-date, day + month + year or year + doy)")
		}
		if !options.supplementary {
			for e in ([]ACD{.tmin, .tmax, .precip}) {
				if e not_in elems {
					append(&missing, acd_csv_name(e))
				}
			}
			if .globrad not_in elems && .sunhours not_in elems {
				append(&missing, "globrad or sunhours")
			}
		}
		if len(missing) > 0 {
			tl.append_errorf(
				&res,
				"Climate data error: no column for %s. %s",
				strings.join(missing[:], ", ", context.temp_allocator),
				describe_columns(cols[:], header_line),
			)
			return fail(&res, allocator)
		}
	}

	return read_rows(text, cols[:], new_cols[:], options, strict_date_checking, allocator)
}

// The names a header (or header-to-acd-names) can use.
@(private)
known_element_names :: proc() -> string {
	names := make([dynamic]string, context.temp_allocator)
	for name in name2acd(context.temp_allocator) {
		append(&names, name)
	}
	append(&names, "doy")
	slice.sort(names[:])
	return strings.join(names[:], ", ", context.temp_allocator)
}

// "Read header: ... Columns: a -> tmin, b -> (skipped), ..." for messages.
@(private)
describe_columns :: proc(cols: []Column_Plan, header_line: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	if header_line != "" {
		fmt.sbprintf(&b, "Read header line: %s. ", strings.trim_right(header_line, "\r"))
	}
	strings.write_string(&b, "Columns: ")
	for c, i in cols {
		if i > 0 {
			strings.write_string(&b, ", ")
		}
		what := ""
		switch c.kind {
		case .SKIP:
			what = "(skipped)"
		case .DAY:
			what = "day"
		case .MONTH:
			what = "month"
		case .YEAR:
			what = "year"
		case .DOY:
			what = "doy"
		case .ISO_DATE:
			what = "iso-date"
		case .DE_DATE:
			what = "de-date"
		case .PATTERN_DATE:
			what = "pattern-date"
		case .VALUE:
			what = acd_csv_name(c.acd)
		}
		fmt.sbprintf(&b, "%s -> %s", c.name, what)
	}
	strings.write_string(&b, ". Map column names with \"header-to-acd-names\" in \"climate.csv-options\".")
	return strings.to_string(b)
}

// Resolves the operand columns of a calc; marks them as needed.
@(private)
plan_calc :: proc(steps: []Csv_Calc_Step, cols: []Column_Plan, allocator: Allocator) -> ([]Calc_Step_Plan, string) {
	out := make([]Calc_Step_Plan, len(steps), allocator)
	for s, i in steps {
		p := Calc_Step_Plan {
			op     = s.op,
			number = s.number,
			column = -1,
		}
		if s.column != "" {
			for c, ci in cols {
				if c.name == s.column {
					p.column = ci
					break
				}
			}
			if p.column < 0 {
				names := make([dynamic]string, context.temp_allocator)
				for c in cols {
					append(&names, c.name)
				}
				return nil, fmt.tprintf(
					"calc: operand '%s' is not a column of the file (columns: %s)",
					s.column,
					strings.join(names[:], ", ", context.temp_allocator),
				)
			}
			cols[p.column].needed = true
			if len(s.sub) > 0 {
				sub, msg := plan_calc(s.sub, cols, allocator)
				if msg != "" {
					return nil, msg
				}
				p.sub = sub
			}
		}
		out[i] = p
	}
	return out, ""
}

// The steps on v; false if an operand column has no value that day.
@(private)
eval_calc :: proc(v: f64, steps: []Calc_Step_Plan, base: []f64, have: []bool) -> (f64, bool) {
	x := v
	for s in steps {
		r := s.number
		if s.column >= 0 {
			if !have[s.column] {
				return 0, false
			}
			ok: bool
			if r, ok = eval_calc(base[s.column], s.sub, base, have); !ok {
				return 0, false
			}
		}
		x = calc.apply(s.op, x, r)
	}
	return x, true
}

// A field as a number, with a decimal comma if so configured.
@(private)
parse_number :: proc(field: string, decimal_comma: bool) -> (f64, bool) {
	if !decimal_comma || strings.index_byte(field, ',') < 0 {
		return strconv.parse_f64(field)
	}
	buf: [64]byte
	if len(field) > len(buf) {
		return 0, false
	}
	for i in 0 ..< len(field) {
		buf[i] = field[i] == ',' ? '.' : field[i]
	}
	return strconv.parse_f64(string(buf[:len(field)]))
}

@(private)
is_missing :: proc(field: string, options: ^Csv_Via_Header_Options) -> bool {
	if len(options.missing_strings) > 0 {
		f := strings.trim_space(field)
		for m in options.missing_strings {
			if f == m {
				return true
			}
		}
	}
	if len(options.missing_numbers) > 0 {
		if v, ok := parse_number(strings.trim_space(field), options.decimal_comma); ok {
			for m in options.missing_numbers {
				if v == m {
					return true
				}
			}
		}
	}
	return false
}

// The data lines into a Data_Accessor (C++: readClimateDataFromCSVInputStream).
@(private)
read_rows :: proc(
	text: string,
	cols: []Column_Plan,
	new_cols: []New_Column_Plan,
	options_in: Csv_Via_Header_Options,
	strict_date_checking: bool,
	allocator: Allocator,
) -> tl.EResult(Data_Accessor) {
	options := options_in
	res: tl.EResult(Data_Accessor)
	res.allocator = allocator

	start_date := options.start_date
	end_date := options.end_date
	is_start_date_valid := d.is_valid(start_date)
	is_end_date_valid := d.is_valid(end_date)

	is_sep: [256]bool
	if options.whitespace_separated {
		is_sep[' '] = true
		is_sep['\t'] = true
		is_sep['\r'] = true
	} else {
		for i in 0 ..< len(options.separator) {
			is_sep[options.separator[i]] = true
		}
	}

	rows := make([dynamic]Row, 0, 400, allocator)
	defer delete(rows)
	fields := make([dynamic]string, 0, len(cols) + 8, allocator)
	defer delete(fields)
	base := make([]f64, len(cols), allocator)
	defer delete(base, allocator)
	have := make([]bool, len(cols), allocator)
	defer delete(have, allocator)

	have_min_max := false
	min_date, max_date: d.Date
	sorted := true

	it := Line_Iter {
		text = text,
	}
	for s in next_line(&it) {
		line_no := it.line_no
		if line_no < options.line_no_of_data_start {
			continue
		}
		if options.line_no_of_data_end > 0 && line_no > options.line_no_of_data_end {
			break
		}

		// the fields: slices of the line
		clear(&fields)
		if options.whitespace_separated {
			start := -1
			for i in 0 ..< len(s) {
				if is_sep[s[i]] {
					if start >= 0 {
						append(&fields, s[start:i])
						start = -1
					}
				} else if start < 0 {
					start = i
				}
			}
			if start >= 0 {
				append(&fields, s[start:])
			}
		} else {
			start := 0
			for i in 0 ..< len(s) {
				if is_sep[s[i]] {
					append(&fields, s[start:i])
					start = i + 1
				}
			}
			append(&fields, s[start:])
			// remove a possible trailing \r, when reading Windows-line-ended files
			last := fields[len(fields) - 1]
			if len(last) > 0 && last[len(last) - 1] == '\r' {
				fields[len(fields) - 1] = last[:len(last) - 1]
			}
		}
		if len(fields) == 0 || len(fields) < len(cols) {
			// "Skipping line ... because of less elements than expected" - a
			// debug/warning message only in the C++; the line is skipped.
			continue
		}

		date: d.Date
		doy := -1
		for &h in have {
			h = false
		}
		for col, i in cols {
			field := fields[i]
			bad := false
			switch col.kind {
			case .SKIP, .VALUE:
				if col.needed {
					if is_missing(field, &options) {
						continue
					}
					v, ok := parse_number(field, options.decimal_comma)
					if !ok {
						bad = true
						break
					}
					base[i] = col.kind == .VALUE ? apply_unit_convert(col.unit, v) : v
					have[i] = true
				}
			case .DAY:
				v, ok := strconv.parse_int(field)
				if !ok {
					bad = true
					break
				}
				d.set_day(&date, u8(v))
			case .MONTH:
				v, ok := strconv.parse_int(field)
				if !ok {
					bad = true
					break
				}
				d.set_month(&date, u8(v))
			case .YEAR:
				v, ok := strconv.parse_int(field)
				if !ok {
					bad = true
					break
				}
				d.set_year(&date, u16(v))
			case .DOY:
				v, ok := strconv.parse_int(field)
				if !ok {
					bad = true
					break
				}
				doy = v
			case .ISO_DATE:
				date = d.from_iso_date_string(field)
			case .PATTERN_DATE:
				date = d.from_pattern_date_string(field, options.date_pattern, allocator = allocator)
			case .DE_DATE:
				// C++: splitString(field, ".") with empty parts removed; a date
				// only from exactly 3 parts
				parts: [3]string
				n := 0
				start := 0
				for j in 0 ..= len(field) {
					if j == len(field) || field[j] == '.' {
						if j > start {
							if n < 3 {
								parts[n] = field[start:j]
							}
							n += 1
						}
						start = j + 1
					}
				}
				if n == 3 {
					dv, dok := strconv.parse_int(parts[0])
					mv, mok := strconv.parse_int(parts[1])
					yv, yok := strconv.parse_int(parts[2])
					if !dok || !mok || !yok {
						bad = true
						break
					}
					d.set_day(&date, u8(dv))
					d.set_month(&date, u8(mv))
					d.set_year(&date, u16(yv))
				}
			}
			if bad {
				tl.append_errorf(
					&res,
					"Climate data error: line %d, column '%s': can't read '%s'%s. The line:\n%s",
					line_no,
					col.name,
					field,
					col.kind == .VALUE || col.kind == .SKIP ? " as a number (add it to \"missing-values\" if it marks a missing value)" : "",
					strings.trim_right(s, "\r"),
				)
				res.result = make_data_accessor(allocator)
				return res
			}
		}
		if doy >= 0 {
			date = d.julian_date(u16(doy), u16(d.year(date)))
		}

		// the elements: unit-converted value, the array form's arithmetic, calc
		row: Row
		for col, i in cols {
			if col.kind != .VALUE || !have[i] {
				continue
			}
			v := base[i]
			if col.legacy.op != .NONE {
				v = apply_csv_convert(col.legacy, v)
			}
			if len(col.steps) > 0 {
				ok: bool
				if v, ok = eval_calc(v, col.steps, base, have); !ok {
					continue
				}
			}
			row.vals[col.acd] = v
			row.present += {col.acd}
		}
		new_col: for nc in new_cols {
			v := nc.start_number
			if nc.start_column >= 0 {
				if !have[nc.start_column] {
					continue new_col
				}
				v = base[nc.start_column]
			}
			ok: bool
			if v, ok = eval_calc(v, nc.steps, base, have); ok {
				row.vals[nc.acd] = v
				row.present += {nc.acd}
			}
		}

		if is_start_date_valid && d.lt(date, start_date) {
			continue
		}
		if is_end_date_valid && d.gt(date, end_date) {
			continue
		}
		if !d.is_valid(date) {
			continue
		}
		if !options.supplementary && !(row.present >= {.tmin, .tmax, .precip}) {
			continue
		}

		// if we miss the average air temperature but have min/max, average them
		if .tavg not_in row.present && row.present >= {.tmin, .tmax} {
			row.vals[.tavg] = (row.vals[.tmin] + row.vals[.tmax]) / 2.0
			row.present += {.tavg}
		}

		if .globrad not_in row.present && .sunhours in row.present {
			row.vals[.globrad] = tl.sunshine2global_radiation(
				int(d.julian_day(date)),
				row.vals[.sunhours],
				options.latitude,
			)
			row.present += {.globrad}
		} else if .globrad not_in row.present && !options.supplementary {
			continue
		}

		row.date = date
		row.key = date_key(date)
		if len(rows) > 0 && !date_key_less(rows[len(rows) - 1].key, row.key) {
			sorted = false
		}
		append(&rows, row)

		if !have_min_max {
			min_date = date
			max_date = date
			have_min_max = true
		} else {
			if d.lt(date, min_date) {
				min_date = date
			}
			if d.gt(date, max_date) {
				max_date = date
			}
		}
	}

	// in date order, a date given twice with its last line (std::map's
	// operator[] assignment in the C++)
	if !sorted {
		slice.stable_sort_by(rows[:], proc(a, b: Row) -> bool {return date_key_less(a.key, b.key)})
		n := 0
		for i in 0 ..< len(rows) {
			if n > 0 && rows[n - 1].key == rows[i].key {
				rows[n - 1] = rows[i]
			} else {
				rows[n] = rows[i]
				n += 1
			}
		}
		resize(&rows, n)
	}

	if len(rows) == 0 {
		tl.append_error(&res, NO_CLIMATE_DATA_ERROR)
		res.result = make_data_accessor(allocator)
		return res
	}

	// if we have no dates or don't do strict date checking, set start/end from data
	if !is_start_date_valid || !strict_date_checking {
		start_date = min_date
	}
	if !is_end_date_valid || !strict_date_checking {
		end_date = max_date
	}

	no_of_days := d.diff(end_date, start_date) + 1
	if strict_date_checking && len(rows) < no_of_days {
		// the first date without a row
		first_missing := start_date
		ri := 0
		for dt := start_date; d.le(dt, end_date); dt = d.add(dt, 1) {
			k := date_key(dt)
			for ri < len(rows) && date_key_less(rows[ri].key, k) {
				ri += 1
			}
			if ri >= len(rows) || rows[ri].key != k {
				first_missing = dt
				break
			}
		}
		tl.append_errorf(
			&res,
			"Climate data error: Read timeseries data between %s and %s (%d days) is incomplete. There are just %d days in read dataset! The first missing day is %s.",
			d.to_iso_date_string(start_date, "", allocator),
			d.to_iso_date_string(end_date, "", allocator),
			no_of_days,
			len(rows),
			d.to_iso_date_string(first_missing, "", allocator),
		)
		res.result = make_data_accessor(allocator)
		return res
	}

	// the days between start and end (the C++ walks the dates and looks each
	// up in its map), as one vector per element
	from_key := date_key(start_date)
	to_key := date_key(end_date)
	counts: [ACD]int
	for &r in rows {
		if date_key_less(r.key, from_key) || date_key_less(to_key, r.key) {
			r.present = {} // not walked
			continue
		}
		for acd in r.present {
			counts[acd] += 1
		}
	}

	// check if all vectors have the same length
	n_elems, sizes := 0, 0
	for c in counts {
		if c > 0 {
			n_elems += 1
			sizes += c
		}
	}
	if n_elems > 0 && sizes % n_elems != 0 {
		tl.append_error(
			&res,
			"Climate data error: At least one of the climate elements has less elements than the others!",
		)
		res.result = make_data_accessor(allocator)
		return res
	}

	da := make_data_accessor_range(start_date, end_date, allocator)
	for acd in ACD {
		if counts[acd] == 0 {
			continue
		}
		v := make([dynamic]f64, 0, counts[acd], allocator)
		for r in rows {
			if acd in r.present {
				append(&v, r.vals[acd])
			}
		}
		append(&da.data, v)
		da.acd_to_data_index[int(acd)] = i16(len(da.data) - 1)
		da.number_of_steps = len(da.data[0])
	}

	plausibility_warnings(&res, rows[:])

	res.result = da
	return res
}

// Not in the C++: warnings about values that are hardly meant like that -
// a wrong column or unit, typically.
@(private)
plausibility_warnings :: proc(res: ^tl.EResult(Data_Accessor), rows: []Row) {
	Check :: struct {
		what:  string,
		count: int,
		first: d.Date,
	}
	checks := [?]Check{{what = "tmin > tmax"}, {what = "precip < 0"}, {what = "globrad < 0 or > 50 MJ m-2"}, {what = "relhumid < 0 or > 100 %"}}
	for r in rows {
		bad := [len(checks)]bool {
			r.present >= {.tmin, .tmax} && r.vals[.tmin] > r.vals[.tmax],
			.precip in r.present && r.vals[.precip] < 0,
			.globrad in r.present && (r.vals[.globrad] < 0 || r.vals[.globrad] > 50),
			.relhumid in r.present && (r.vals[.relhumid] < 0 || r.vals[.relhumid] > 100),
		}
		for b, i in bad {
			if b {
				if checks[i].count == 0 {
					checks[i].first = r.date
				}
				checks[i].count += 1
			}
		}
	}
	for c in checks {
		if c.count > 0 {
			tl.append_warningf(
				res,
				"Climate data warning: %s on %d day(s), the first on %s - check the column mapping and units.",
				c.what,
				c.count,
				d.to_iso_date_string(c.first, "", context.temp_allocator),
			)
		}
	}
}

// C++: Tools::EResult<Climate::DataAccessor> Climate::readClimateDataFromCSVFileViaHeaders(
//        std::string, const CSVViaHeaderOptions&, bool)
//
// NOTE: gzip (.gz) support is dropped - it needs kj::GzipInputStream, and no
// gzip'd climate file is part of this port's scope. A .gz path fails with an
// explicit error instead of silently mis-reading it as plain text.
read_climate_data_from_csv_file_via_headers :: proc(
	path_to_file: string,
	options: Csv_Via_Header_Options,
	strict_date_checking := true,
	allocator := context.allocator,
) -> tl.EResult(Data_Accessor) {
	res: tl.EResult(Data_Accessor)
	res.allocator = allocator

	fixed := tl.fix_system_separator(path_to_file, allocator)
	if strings.has_suffix(fixed, ".gz") {
		tl.append_errorf(
			&res,
			"Could not open climate file %s. (gzip climate files are not supported by this port.)",
			fixed,
		)
		res.result = make_data_accessor(allocator)
		return res
	}

	raw, rerr := os.read_entire_file(fixed, allocator)
	if rerr != nil {
		tl.append_errorf(&res, "Could not open climate file %s.", fixed)
		res.result = make_data_accessor(allocator)
		return res
	}
	defer delete(raw, allocator)

	res = read_climate_data_from_csv_text_via_headers(
		string(raw),
		options,
		strict_date_checking,
		allocator,
	)
	if tl.failure(res.errs) && len(res.errors) > 0 {
		res.errors[0] = fmt.aprintf("%s (climate file %s)", res.errors[0], fixed, allocator = allocator)
	}
	apply_tav_tamp(&res, options)
	return res
}

NO_CLIMATE_DATA_ERROR :: "Climate data error: No data could be read from file!"

// The errors of a file are just that it has no data (in the period).
@(private)
only_no_data_error :: proc(es: tl.Errors) -> bool {
	return len(es.errors) == 1 && strings.has_prefix(es.errors[0], NO_CLIMATE_DATA_ERROR)
}

// C++: Tools::EResult<Climate::DataAccessor> Climate::readClimateDataFromCSVFilesViaHeaders(
//        const vector<string>&, const CSVViaHeaderOptions&)
read_climate_data_from_csv_files_via_headers :: proc(
	paths_to_files: []string,
	options: Csv_Via_Header_Options,
	allocator := context.allocator,
) -> tl.EResult(Data_Accessor) {
	res: tl.EResult(Data_Accessor)
	res.allocator = allocator
	final_da := make_data_accessor(allocator)
	// the first file has to be complete, the others may just replace or add
	// some climate elements (see data_accessor_merge_climate_data)
	supplementary_options := options
	supplementary_options.supplementary = true
	skipped_empty := false

	for path_to_file in paths_to_files {
		if strings.has_prefix(path_to_file, "capnp") {
			continue // skip capnproto sturdy refs
		}

		eda := read_climate_data_from_csv_file_via_headers(
			path_to_file,
			data_accessor_is_valid(&final_da) ? supplementary_options : options,
			false,
			allocator,
		)

		// a file without data in the period (e.g. the historical file of a
		// historical + future pair) is no error as long as another one has
		// data (issue #27)
		if len(paths_to_files) > 1 && only_no_data_error(eda.errs) {
			skipped_empty = true
			for w in eda.warnings {
				tl.append_warning(&res, w)
			}
			continue
		}

		if !data_accessor_is_valid(&final_da) {
			final_da = eda.result
		} else {
			data_accessor_merge_climate_data(&final_da, eda.result, true, allocator)
		}
		tl.append_errors(&res, eda.errs)
	}

	if skipped_empty && !data_accessor_is_valid(&final_da) {
		tl.append_error(&res, "Climate data error: No data could be read from any of the climate files!")
		res.result = make_data_accessor(allocator)
		return res
	}

	if d.is_valid(options.start_date) && d.is_valid(options.end_date) {
		no_of_days := d.diff(options.end_date, options.start_date) + 1
		if data_accessor_no_of_steps_possible(&final_da) < no_of_days {
			tl.append_errorf(
				&res,
				"Read time-series data between %s and %s (%d days) is incomplete. There are just %d days in read dataset.",
				d.to_iso_date_string(options.start_date, "", allocator),
				d.to_iso_date_string(options.end_date, "", allocator),
				no_of_days,
				data_accessor_no_of_steps_possible(&final_da),
			)
			res.result = make_data_accessor(allocator)
			return res
		}
	}

	res.result = final_da
	return res
}

// C++: Tools::EResult<Climate::DataAccessor> Climate::readClimateDataFromCSVStringViaHeaders(
//        const std::string&, CSVViaHeaderOptions)
read_climate_data_from_csv_string_via_headers :: proc(
	csv_string: string,
	options: Csv_Via_Header_Options,
	allocator := context.allocator,
) -> tl.EResult(Data_Accessor) {
	res := read_climate_data_from_csv_text_via_headers(csv_string, options, true, allocator)
	apply_tav_tamp(&res, options)
	return res
}

// C++: template<class Collection> J11Array Tools::toPrimJsonArray(const Collection&)
@(private)
prim_arr_string :: proc(vals: []string, a: Allocator) -> jx.Value {
	out := make(jx.Array, 0, len(vals), a)
	for v in vals {
		append(&out, jx.s(v, a))
	}
	return jx.Value(out)
}
