// Output names defined in JSON: the built-in ones (monica/io/outputs.jsonc)
// and a document's (format 2's library.outputs).
package tests

import "core:fmt"
import "core:math"
import "core:testing"
import mio "../monica/io"
import mcore "../monica/core"
import run "../monica/run"
import jx "../support/jsonx"
import tl "../support/tools"

@(private = "file")
defs_model :: proc() -> ^mcore.Monica_Model {
	m := new(mcore.Monica_Model)
	m.soil_moisture.actual_evapotranspiration = 2
	m.soil_moisture.reference_evapotranspiration = 4
	for temp in ([]f64{10, 12, 15}) {
		append(&m.soil_column.layers, mcore.Soil_Layer{temperature = temp})
	}
	return m
}

@(private = "file")
oids_of :: proc(t: ^testing.T, defs: string, columns: string) -> []mio.OId {
	d := jx.parse_json_string(defs, context.temp_allocator)
	c := jx.parse_json_string(columns, context.temp_allocator)
	testing.expectf(t, tl.success(d.errs) && tl.success(c.errs), "bad JSON in test")
	mio.set_output_definitions(d.result)
	defer mio.set_output_definitions(nil)
	return mio.parse_output_ids(jx.array_items(c.result), allocator = context.temp_allocator)[:]
}

@(private = "file")
json_of :: proc(t: ^testing.T, s: string) -> jx.Value {
	r := jx.parse_json_string(s, context.temp_allocator)
	testing.expectf(t, tl.success(r.errs), "bad JSON in test: %v", r.errs.errors)
	return r.result
}

@(private = "file")
numbers :: proc(v: jx.Value) -> []f64 {
	out := make([dynamic]f64, context.temp_allocator)
	if jx.is_array(v) {
		for x in jx.array_items(v) {
			append(&out, jx.number_value(x))
		}
	} else {
		append(&out, jx.number_value(v))
	}
	return out[:]
}

// A built-in name is its definition in outputs.jsonc: path, rounding, unit.
@(test)
test_builtin_output_names :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	lock_output_tables()
	defer unlock_output_tables()
	oids := oids_of(t, `{}`, `["Act_ET", ["STemp", [1, 3, "AVG"]], "Yield"]`)
	if !testing.expect(t, len(oids) == 3) {
		return
	}
	testing.expect(t, oids[0].path == "soil_moisture.actual_evapotranspiration")
	testing.expect(t, oids[0].round_to_digits == 1 && oids[0].unit == "mm" && oids[0].name == "Act_ET")
	// MONICA 3's: the average over layers isn't rounded
	m := defs_model()
	v, _ := mio.oid_get_value(m, oids[1])
	testing.expectf(t, math.abs(jx.number_value(v) - 37.0 / 3) < 1e-12, "%v", v)
	// computed (a procedure)
	testing.expect(t, oids[2].plan == nil && oids[2].id >= 0)
}

@(test)
test_document_output_definitions :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	lock_output_tables()
	defer unlock_output_tables()
	m := defs_model()
	defs := `{
		"ETratio": {"path": "Act_ET", "calc": ["/", "ET0"], "unit": "1"},
		"Twarm": {"path": "soil_column.layers.temperature", "calc": ["-", 10]},
		"Tavg03": {"path": "STemp", "layers": [1, 3, "AVG"], "round": 0},
		"Act_ET": {"path": "Act_ET", "round": 0, "name": "ETa"},
		"A": {"path": "B"}, "B": {"path": "A"}
	}`
	cases := []struct {
		spec: string,
		name: string,
		unit: string,
		want: []f64,
	} {
		{`"ETratio"`, "ETratio", "1", {0.5}},
		// a definition in the array form: its layers from there
		{`["Twarm", [1, 3]]`, "Twarm", "", {0, 2, 5}},
		// an explicit "round" also rounds an aggregate
		{`"Tavg03"`, "Tavg03", "°C", {12}},
		// a definition of a built-in name, using the built-in one
		{`"Act_ET"`, "ETa", "mm", {2}},
		// a column object on a name: the name's calc first, then its own;
		// rounding only as the object says
		{`{"path": "ETratio", "calc": ["*", 3], "name": "x"}`, "x", "", {1.5}},
		{`{"path": "Tavg03", "unit": "K", "calc": ["+", 273.15]}`, "Tavg03", "K", {37.0 / 3 + 273.15}},
		// a display name as with any name
		{`"ETratio|ratio"`, "ETratio", "1", {0.5}},
	}
	for c in cases {
		oids := oids_of(t, defs, fmt.tprintf("[%s]", c.spec))
		if !testing.expectf(t, len(oids) == 1, "rejected: %s", c.spec) {
			continue
		}
		testing.expectf(t, oids[0].name == c.name, "%s: name %q, want %q", c.spec, oids[0].name, c.name)
		testing.expectf(t, oids[0].unit == c.unit, "%s: unit %q, want %q", c.spec, oids[0].unit, c.unit)
		v, ok := mio.oid_get_value(m, oids[0])
		got := numbers(v)
		same := ok && len(got) == len(c.want)
		for x, i in got {
			same &&= same && math.abs(x - c.want[i]) < 1e-9
		}
		testing.expectf(t, same, "%s: %v, want %v", c.spec, got, c.want)
	}
	// a definition that comes back to itself is dropped (with a message)
	testing.expect(t, len(oids_of(t, defs, `["A"]`)) == 0)
	// without the document's definitions: the built-in Act_ET again
	oids := mio.parse_output_ids(jx.array_items(jx.parse_json_string(`["Act_ET", "ETratio"]`, context.temp_allocator).result), allocator = context.temp_allocator)
	testing.expect(t, len(oids) == 1 && oids[0].round_to_digits == 1)
}

// library.outputs in a format 2 document: an object, a file, or a list of
// them; checked when read, kept as one object in the resolved document.
@(test)
test_library_outputs :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	doc := json_of(t, `{"format": "monica/2", "include_base_path": "format2_params/",
		"library": {"outputs": [
			{"Yield_t": {"path": "Yield", "calc": ["/", 1000], "unit": "t ha-1"}, "x-note": "not a definition"},
			{"include": "output_definitions.jsonc"},
			{"Yield_t": {"path": "Yield", "calc": ["/", 1000], "unit": "t ha-1", "round": 2}}
		]},
		"output": {"events": [{"event": "crop", "columns": ["Yield_t", "TwiceLAI"]}]}}`)
	env, errs := run.format2_resolve(doc, "odin/tests/")
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	defs := jx.get_path(env, "library", "outputs")
	testing.expectf(t, len(jx.object_items(defs)) == 2, "%s", jx.dump(defs, context.temp_allocator))
	testing.expect(t, jx.number_value(jx.get_path(defs, "Yield_t", "round")) == 2) // the later one
	testing.expect(t, jx.is_object(jx.get(defs, "TwiceLAI")))

	bad := json_of(t, `{"format": "monica/2", "library": {"outputs": {
		"a": {"calc": ["*", 2]}, "b": {"path": "LAI", "rnd": 2}, "c": "LAI"}}}`)
	_, errs2 := run.format2_resolve(bad, "odin/tests/")
	testing.expectf(t, len(errs2.errors) == 3, "%v", errs2.errors)
}
