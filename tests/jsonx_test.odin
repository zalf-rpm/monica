package tests

import "core:os"
import "core:strings"
import "core:testing"
import d "../src/support/date"
import jx "../src/support/jsonx"
import tl "../src/support/tools"

// Parsed values go into the temp allocator: in real use they live in a jsonx
// arena and are never individually freed (CONVENTIONS §3), so freeing them
// per-value here would be misleading - and leaving them on context.allocator
// would fill the leak report and mask genuine leaks.
@(private = "file")
parse :: proc(t: ^testing.T, s: string) -> jx.Value {
	r := jx.parse_json_string(s, context.temp_allocator)
	testing.expect(t, tl.success(r.errs))
	return r.result
}

// The forgiving indexing that MONICA's whole merge() codebase depends on:
// j["a"]["b"] on a missing or mismatched value must yield null, never fault.
@(test)
test_jsonx_forgiving_access :: proc(t: ^testing.T) {
	v := parse(t, `{"a": {"b": 42}, "arr": [1, 2, 3], "s": "x"}`)

	testing.expect_value(t, jx.int_value_of(jx.get(jx.get(v, "a"), "b")), 42)
	testing.expect(t, jx.is_null(jx.get(v, "missing")))
	// chains through missing keys
	testing.expect(t, jx.is_null(jx.get(jx.get(v, "missing"), "alsoMissing")))
	// indexing a non-object
	testing.expect(t, jx.is_null(jx.get(jx.get(v, "s"), "b")))
	testing.expect(t, jx.is_null(jx.get(jx.get(v, "arr"), "b")))
	// get_path convenience
	testing.expect_value(t, jx.int_value_of(jx.get_path(v, "a", "b")), 42)
	testing.expect(t, jx.is_null(jx.get_path(v, "a", "nope", "deeper")))

	// array indexing, incl. out of range and non-arrays
	testing.expect_value(t, jx.int_value_of(jx.at(jx.get(v, "arr"), 1)), 2)
	testing.expect(t, jx.is_null(jx.at(jx.get(v, "arr"), 99)))
	testing.expect(t, jx.is_null(jx.at(jx.get(v, "arr"), -1)))
	testing.expect(t, jx.is_null(jx.at(jx.get(v, "s"), 0)))

	// a zero-valued Value is null, like a default-constructed json11::Json
	zero: jx.Value
	testing.expect(t, jx.is_null(zero))
	testing.expect(t, jx.is_null(jx.get(zero, "anything")))
}

// The single biggest silent-regression risk in the port: json11 reads Integer
// and Float transparently, so every accessor must accept both.
@(test)
test_jsonx_integer_float_transparency :: proc(t: ^testing.T) {
	v := parse(t, `{"i": 2, "f": 2.0, "fr": 3.7, "neg": -3.7, "big": 1234567890}`)

	// written as an int, read as a double
	testing.expect_value(t, jx.number_value(jx.get(v, "i")), 2.0)
	testing.expect_value(t, jx.double_value(v, "i"), 2.0)
	// written as a double, read as an int
	testing.expect_value(t, jx.int_value_of(jx.get(v, "f")), 2)
	testing.expect_value(t, jx.int_value(v, "f"), 2)
	// both are "numbers"
	testing.expect(t, jx.is_number(jx.get(v, "i")))
	testing.expect(t, jx.is_number(jx.get(v, "f")))

	// int_value truncates toward zero, matching static_cast<int>
	testing.expect_value(t, jx.int_value_of(jx.get(v, "fr")), 3)
	testing.expect_value(t, jx.int_value_of(jx.get(v, "neg")), -3)

	testing.expect_value(t, jx.number_value(jx.get(v, "big")), 1234567890.0)
}

// MONICA's parameter files carry [value, "unit"] pairs everywhere; scalar
// accessors take element 0, and also unwrap {"value": ...}.
@(test)
test_jsonx_value_unit_pairs :: proc(t: ^testing.T) {
	v := parse(
		t,
		`{"amount": [17, "mm"], "plain": 5, "obj": {"value": 9},
		  "flag": [true, "-"], "name": ["wheat", "-"], "objs": {"value": "deep"}}`,
	)

	testing.expect_value(t, jx.double_value(v, "amount"), 17.0)
	testing.expect_value(t, jx.int_value(v, "amount"), 17)
	testing.expect_value(t, jx.double_value(v, "plain"), 5.0)
	testing.expect_value(t, jx.int_value(v, "obj"), 9)
	testing.expect_value(t, jx.bool_value(v, "flag"), true)
	testing.expect_value(t, jx.string_value(v, "name"), "wheat")
	testing.expect_value(t, jx.string_value(v, "objs"), "deep")

	// absent key -> default
	testing.expect_value(t, jx.double_value_key_d(v, "nope", 1.25), 1.25)
	testing.expect_value(t, jx.int_value_key_d(v, "nope", 7), 7)
	testing.expect_value(t, jx.string_value_key_d(v, "nope", "def"), "def")
	testing.expect_value(t, jx.bool_value_key_d(v, "nope", true), true)
}

// set_*_value (no D suffix) passes useDefault=false, so an absent key must leave
// the target untouched rather than resetting it.
@(test)
test_jsonx_set_value_leaves_untouched :: proc(t: ^testing.T) {
	v := parse(t, `{"present": 3}`)

	dv := 99.0
	jx.set_double_value(&dv, v, "absent")
	testing.expect_value(t, dv, 99.0)
	jx.set_double_value(&dv, v, "present")
	testing.expect_value(t, dv, 3.0)

	iv := 99
	jx.set_int_value(&iv, v, "absent")
	testing.expect_value(t, iv, 99)

	sv := "keep"
	jx.set_string_value(&sv, v, "absent")
	testing.expect_value(t, sv, "keep")

	bv := true
	jx.set_bool_value(&bv, v, "absent")
	testing.expect_value(t, bv, true)

	// ... whereas the D form with useDefault=true does reset
	dv2 := 99.0
	jx.set_double_value_d(&dv2, v, "absent", 1.5)
	testing.expect_value(t, dv2, 1.5)
}

// NOTE(c++-quirk): a string that is not exactly TRUE/FALSE leaves the target
// untouched in set_bool_valueD, and falls through to `def` in bool_valueD.
@(test)
test_jsonx_bool_string_quirk :: proc(t: ^testing.T) {
	v := parse(t, `{"yes": "true", "no": "FALSE", "junk": "maybe"}`)

	testing.expect_value(t, jx.bool_value(v, "yes"), true)
	testing.expect_value(t, jx.bool_value(v, "no"), false)

	bv := true
	jx.set_bool_value_d(&bv, v, "junk", false)
	testing.expect_value(t, bv, true) // untouched, NOT set to the default

	testing.expect_value(t, jx.bool_value_key_d(v, "junk", true), true)
	testing.expect_value(t, jx.bool_value_d(jx.get(v, "junk"), false), false)
}

@(test)
test_jsonx_unit_transforms :: proc(t: ^testing.T) {
	v := parse(t, `{"pct": [90, "%"], "mm": [300, "mm"], "cm": [30, "cm"],
	                "dm": [3, "dm"], "m": [0.3, "m"], "bare": 5}`)

	testing.expect_value(t, jx.transform_if_percent(v, "pct"), jx.Transform.PERCENT)
	testing.expect_value(t, jx.transform_if_percent(v, "mm"), jx.Transform.IDENTITY)
	testing.expect_value(t, jx.transform_if_not_meters(v, "mm"), jx.Transform.MM)
	testing.expect_value(t, jx.transform_if_not_meters(v, "cm"), jx.Transform.CM)
	testing.expect_value(t, jx.transform_if_not_meters(v, "dm"), jx.Transform.DM)
	testing.expect_value(t, jx.transform_if_not_meters(v, "m"), jx.Transform.IDENTITY)
	testing.expect_value(t, jx.transform_if_not_meters(v, "bare"), jx.Transform.IDENTITY)

	// applied through set_double_value
	pv: f64
	jx.set_double_value(&pv, v, "pct", jx.transform_if_percent(v, "pct"))
	testing.expect_value(t, pv, 0.9)

	mv: f64
	jx.set_double_value(&mv, v, "mm", jx.transform_if_not_meters(v, "mm"))
	testing.expect_value(t, mv, 0.3)
}

@(test)
test_jsonx_vectors :: proc(t: ^testing.T) {
	v := parse(
		t,
		`{"ds": [1, 2.5, 3], "withUnit": [[1, 2, 3], "kg ha-1"],
		  "is": [1, 2, 3], "bs": [true, false], "ss": ["a", "b"],
		  "obj": {"value": [4, 5]}}`,
	)

	ds := jx.double_vector_d(jx.get(v, "ds"), nil)
	defer delete(ds)
	testing.expect_value(t, len(ds), 3)
	testing.expect_value(t, ds[1], 2.5)

	// [[values], "unit"] unwraps to the inner array
	wu := jx.double_vector_d(jx.get(v, "withUnit"), nil)
	defer delete(wu)
	testing.expect_value(t, len(wu), 3)
	testing.expect_value(t, wu[2], 3.0)

	// {"value": [...]} unwraps too
	ov := jx.double_vector_d(jx.get(v, "obj"), nil)
	defer delete(ov)
	testing.expect_value(t, len(ov), 2)

	is := jx.int_vector_d(jx.get(v, "is"), nil)
	defer delete(is)
	testing.expect_value(t, len(is), 3)

	bs := jx.bool_vector_d(jx.get(v, "bs"), nil)
	defer delete(bs)
	testing.expect_value(t, len(bs), 2)
	testing.expect_value(t, bs[0], true)

	ss := jx.string_vector_d(jx.get(v, "ss"), nil)
	defer delete(ss)
	testing.expect_value(t, len(ss), 2)
	testing.expect_value(t, ss[1], "b")

	// a non-array falls back to the supplied default
	def := []f64{9, 9}
	fb := jx.double_vector_d(jx.get(v, "missing"), def)
	defer delete(fb)
	testing.expect_value(t, len(fb), 2)
	testing.expect_value(t, fb[0], 9.0)
}

@(test)
test_jsonx_iso_date_value :: proc(t: ^testing.T) {
	v := parse(t, `{"seedDate": "1991-09-22", "rel": "0000-09-23"}`)

	sd := jx.iso_date_value(v, "seedDate")
	testing.expect(t, d.is_valid(sd))
	testing.expect_value(t, d.year(sd), 1991)
	testing.expect(t, d.is_absolute_date(sd))

	rel := jx.iso_date_value(v, "rel")
	testing.expect(t, d.is_relative_date(rel))

	// an absent key must leave the target untouched (the __DEFAULT__USED__ marker)
	keep := d.make_date(1, 1, 2000)
	jx.set_iso_date_value(&keep, v, "absent")
	testing.expect(t, d.eq(keep, d.make_date(1, 1, 2000)))
}

// dump must match json11 byte for byte - this is what makes the phase 1
// env_to_json oracle work. The heavy verification is run_json.sh over 455 real
// parameter files; these are the shape-level checks.
@(test)
test_jsonx_dump :: proc(t: ^testing.T) {
	// keys sorted (json11's object is a std::map), ", " and ": " separators
	v := parse(t, `{"b": 1, "a": 2, "c": [1, 2]}`)
	s := jx.dump(v)
	defer delete(s)
	testing.expect_value(t, s, `{"a": 2, "b": 1, "c": [1, 2]}`)

	// %.17g for doubles: 2.0 prints as "2", 0.1 keeps all 17 digits
	v2 := parse(t, `{"x": 2.0, "y": 0.1, "z": 6950.8}`)
	s2 := jx.dump(v2)
	defer delete(s2)
	testing.expect_value(t, s2, `{"x": 2, "y": 0.10000000000000001, "z": 6950.8000000000002}`)

	// escaping
	v3 := parse(t, `{"s": "a\"b\\c\nd\te"}`)
	s3 := jx.dump(v3)
	defer delete(s3)
	testing.expect_value(t, s3, `{"s": "a\"b\\c\nd\te"}`)

	// null / bool
	v4 := parse(t, `{"n": null, "t": true, "f": false}`)
	s4 := jx.dump(v4)
	defer delete(s4)
	testing.expect_value(t, s4, `{"f": false, "n": null, "t": true}`)
}

// Documented divergence from json11: an empty key "" is dropped (as
// core:encoding/json, the parser before jsonx's own, did). MONICA never looks
// up "", so this is accepted; pinned here.
@(test)
test_jsonx_empty_key_is_dropped :: proc(t: ^testing.T) {
	v := parse(t, `{"VCMAX25": 140.0, "": 13.1, "a": 1}`)
	testing.expect_value(t, len(jx.object_items(v)), 2)
	testing.expect(t, jx.is_null(jx.get(v, "")))
	testing.expect_value(t, jx.number_value(jx.get(v, "VCMAX25")), 140.0)
}

@(test)
test_jsonx_object_keys_sorted :: proc(t: ^testing.T) {
	v := parse(t, `{"zeta": 1, "alpha": 2, "Mid": 3}`)
	keys := jx.object_keys_sorted(v)
	defer delete(keys)
	testing.expect_value(t, len(keys), 3)
	// byte-wise ordering, matching std::less<std::string>: uppercase first
	testing.expect_value(t, keys[0], "Mid")
	testing.expect_value(t, keys[1], "alpha")
	testing.expect_value(t, keys[2], "zeta")
}

@(test)
test_jsonx_has_object_shape :: proc(t: ^testing.T) {
	v := parse(t, `{"cropParams": {"species": {}}, "notObj": 5}`)
	testing.expect(t, jx.has_object_shape(v, "cropParams"))
	testing.expect(t, !jx.has_object_shape(v, "notObj"))
	testing.expect(t, !jx.has_object_shape(v, "absent"))
	testing.expect(t, jx.has_object_shape(jx.get(v, "cropParams"), "species"))
}

// Temp allocator here too: a failed parse leaves what it built allocated,
// which is harmless under the arena but would show up as a leak on
// context.allocator.
@(test)
test_jsonx_parse_failure :: proc(t: ^testing.T) {
	r := jx.parse_json_string(`{"a": `, context.temp_allocator)
	testing.expect(t, tl.failure(r.errs))
}

@(private = "file")
parse_error :: proc(t: ^testing.T, s: string, parts: ..string, loc := #caller_location) {
	r := jx.parse_json_string(s, context.temp_allocator)
	testing.expectf(t, tl.failure(r.errs), "expected an error for %q", s, loc = loc)
	if tl.failure(r.errs) {
		for p in parts {
			testing.expectf(t, strings.contains(r.errors[0], p), "%q not in %q", p, r.errors[0], loc = loc)
		}
	}
}

// The members stay in the file's order; only dump sorts.
@(test)
test_jsonx_order_kept :: proc(t: ^testing.T) {
	v := parse(t, `{"zeta": 1, "alpha": {"y": 1, "x": 2}, "Mid": 3}`)
	o := jx.object_items(v)
	testing.expect_value(t, len(o), 3)
	testing.expect_value(t, o[0].key, "zeta")
	testing.expect_value(t, o[1].key, "alpha")
	testing.expect_value(t, o[2].key, "Mid")
	testing.expect_value(t, jx.object_items(o[1].value)[0].key, "y")

	m := jx.object_items(v)
	jx.obj_set(&m, "alpha", jx.i(7), context.temp_allocator) // in its place
	jx.obj_set(&m, "new", jx.i(8), context.temp_allocator) // at the end
	testing.expect_value(t, m[1].key, "alpha")
	testing.expect_value(t, jx.int_value_of(m[1].value), 7)
	testing.expect_value(t, m[3].key, "new")
	testing.expect(t, jx.obj_remove(&m, "zeta"))
	testing.expect_value(t, m[0].key, "alpha")
}

// JSONC (comments, trailing commas) and the JSON5 parts read before.
@(test)
test_jsonx_jsonc :: proc(t: ^testing.T) {
	v := parse(t, "\xEF\xBB\xBF" + `// a site
{
  /* the start
     of the simulation */
  "start": "1991-01-01", // inline
  "layers": [1, 2, 3,],
  unquoted: 'single "quoted"',
  "hex": 0x1F, "plus": +2, "lead": .5, "trail": 5., "exp": 1e-3,
  "inf": -Infinity, "esc": "a\u00e4\ud83d\ude00\/b",
  "url": "http://x//y/*z*/",
}`)
	testing.expect_value(t, jx.string_value_of(jx.get(v, "start")), "1991-01-01")
	testing.expect_value(t, len(jx.array_items(jx.get(v, "layers"))), 3)
	testing.expect_value(t, jx.string_value_of(jx.get(v, "unquoted")), `single "quoted"`)
	testing.expect_value(t, jx.get(v, "hex").(jx.Integer), 31)
	testing.expect_value(t, jx.get(v, "plus").(jx.Integer), 2)
	testing.expect_value(t, jx.get(v, "lead").(jx.Float), 0.5)
	testing.expect_value(t, jx.get(v, "trail").(jx.Float), 5)
	testing.expect_value(t, jx.get(v, "exp").(jx.Float), 0.001)
	testing.expect(t, jx.number_value(jx.get(v, "inf")) < -1e308)
	testing.expect_value(t, jx.string_value_of(jx.get(v, "esc")), "a\u00e4\U0001F600/b")
	testing.expect_value(t, jx.string_value_of(jx.get(v, "url")), "http://x//y/*z*/")

	// integers stay integers (json11's JsonInt), beyond i64 a double
	n := parse(t, `[12, -3, 12.0, 1e2, 123456789012345678901234]`)
	testing.expect(t, jx.at(n, 0).(jx.Integer) == 12)
	testing.expect(t, jx.at(n, 1).(jx.Integer) == -3)
	_, f1 := jx.at(n, 2).(jx.Float)
	_, f2 := jx.at(n, 3).(jx.Float)
	_, f3 := jx.at(n, 4).(jx.Float)
	testing.expect(t, f1 && f2 && f3)
}

// The messages say where.
@(test)
test_jsonx_parse_errors :: proc(t: ^testing.T) {
	parse_error(t, "{\n  \"a\": 1\n  \"b\": 2\n}", "line 3, column 3", "expected ',' or '}' after the value of \"a\"")
	parse_error(t, `{"a": 1, "a": 2}`, "the key \"a\" is twice")
	parse_error(t, `{"a": [1, 2}`, "expected ',' or ']'")
	parse_error(t, `{"a": tru}`, "expected a value, found 'tru}'")
	parse_error(t, `{"a": "x}`, "without its closing")
	parse_error(t, `{"a": 1} x`, "after the end of the document")
	parse_error(t, `{"a": 1 /* open`, "/* comment without its */")
	parse_error(t, `{"a": 12abc}`, "can't read the number")
	parse_error(t, `{"a": "\q"}`, "unknown escape")
	parse_error(t, ``, "a value is missing")
}

// dump_pretty: the members' order, floats as the shortest exact text (and
// still floats), reads back as the same values; long arrays of short items
// fill lines.
@(test)
test_jsonx_dump_pretty :: proc(t: ^testing.T) {
	a := context.temp_allocator
	src := `{"z": 52.809398651123047, "a": [1, 2.0, 0.30000001192092896, 1e-7, "s\"q"], "o": {}, "e": [],
	"n": null, "b": true, "obj": {"k": [{"x": 1}]}}`
	v := jx.parse_json_string(src, a).result
	text := jx.dump_pretty(v, a)
	testing.expect(t, strings.has_prefix(text, "{\n  \"z\": 52.80939865112305,\n  \"a\": [1, 2.0, 0.30000001192092896, 1e-07, \"s\\\"q\"],\n"), text)
	back := jx.parse_json_string(text, a)
	testing.expect(t, tl.success(back.errs))
	testing.expect_value(t, jx.dump(back.result, a), jx.dump(v, a))
	_, is_float := jx.get(back.result, "a").(jx.Array)[1].(jx.Float)
	testing.expect(t, is_float)

	// 60 columns: several lines, each at most 120 wide, nothing lost
	cols := make(jx.Array, 0, 60, a)
	for i in 0 ..< 60 {
		append(&cols, jx.s(i % 2 == 0 ? "Column" : "Col", a))
	}
	text2 := jx.dump_pretty(jx.Value(cols), a)
	lines := strings.split_lines(strings.trim_space(text2), a)
	testing.expect(t, len(lines) > 3 && len(lines) < 10, text2)
	for l in lines {
		testing.expect(t, len(l) <= 120, l)
	}
	back2 := jx.parse_json_string(text2, a)
	testing.expect_value(t, len(jx.array_items(back2.result)), 60)
}

// strict: only JSON (a .json file) - every extra is an error that says to
// name the file .jsonc; read_and_parse_json_file decides by the extension
@(test)
test_jsonx_strict :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	not_json := []string {
		`{"a": 1 // comment
		}`,
		`{"a": /* c */ 1}`,
		`{"a": [1, 2,]}`,
		`{"a": 1,}`,
		`{'a': 1}`,
		`{a: 1}`,
		`{"a": 'x'}`,
		`{"a": 0x10}`,
		`{"a": +1}`,
		`{"a": .5}`,
		`{"a": 5.}`,
		`{"a": NaN}`,
		`{"a": -Infinity}`,
		`{"a": "\x41"}`,
		`{"a": "\v"}`,
	}
	for text in not_json {
		lenient := jx.parse(text, "x.jsonc")
		testing.expectf(t, tl.success(lenient.errs), "lenient: %s: %v", text, lenient.errors)
		strict := jx.parse(text, "x.json", strict = true)
		testing.expectf(t, tl.failure(strict.errs), "strict accepted %s", text)
		if tl.failure(strict.errs) {
			testing.expectf(t, strings.contains(strict.errors[0], "name it .jsonc"), "%s: %s", text, strict.errors[0])
		}
	}
	ok := jx.parse(`{"a": [1, -2.5e3, 0.5, "ä\n", true, null, {}], "b": []}`, "x.json", strict = true)
	testing.expectf(t, tl.success(ok.errs), "%v", ok.errors)

	// the extension decides
	dir := "build/jsonx_strict_test"
	os.make_directory(dir)
	text := "{\"a\": 1, // comment\n}"
	for name in ([]string{"x.json", "x.jsonc", "x.JSON"}) {
		path := strings.concatenate({dir, "/", name})
		_ = os.write_entire_file(path, transmute([]byte)text)
		r := jx.read_and_parse_json_file(path)
		testing.expectf(t, tl.success(r.errs) == strings.has_suffix(name, "jsonc"), "%s: %v", name, r.errors)
	}
}
