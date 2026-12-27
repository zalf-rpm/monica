// Output names defined in JSON: the built-in ones (monica/io/outputs.jsonc)
// and a document's (format 2's library.outputs).
package tests

import "core:fmt"
import "core:math"
import "core:testing"
import mio "../src/monica/io"
import mcore "../src/monica/core"
import mcrop "../src/monica/core/crop"
import mshared "../src/monica/core/shared"
import run "../src/monica/run"
import jx "../src/support/jsonx"
import tl "../src/support/tools"

@(private = "file")
defs_model :: proc() -> ^mcore.Monica_Model {
	m := new(mcore.Monica_Model)
	m.soil_moisture.actual_evapotranspiration = 2
	m.soil_moisture.reference_evapotranspiration = 4
	for temp in ([]f64{10, 12, 15}) {
		append(&m.soil_column.layers, mshared.Soil_Layer{temperature = temp})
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
	oids := oids_of(t, `{}`, `["Act_ET", ["STemp", [1, 3, "AVG"]], "Yield", ["Co", [1, 2]]]`)
	if !testing.expect(t, len(oids) == 4) {
		return
	}
	testing.expect(t, oids[0].path == "soil_moisture.actual_evapotranspiration")
	testing.expect(t, oids[0].round_to_digits == 1 && oids[0].unit == "mm" && oids[0].name == "Act_ET")
	// MONICA 3's: the average over layers isn't rounded
	m := defs_model()
	v, _ := mio.oid_get_value(m, oids[1])
	testing.expectf(t, math.abs(jx.number_value(v) - 37.0 / 3) < 1e-12, "%v", v)
	// a derived value
	testing.expect(t, oids[2].derived != nil && oids[2].path == "derived.crop.primary_yield" && oids[2].round_to_digits == 1)
	// a derived value of the organic layers, MONICA 3's "last"
	testing.expect(t, oids[3].derived != nil && oids[3].missing == .LAST)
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
		{`{"path": "Tavg03", "unit": "K", "calc": ["+", 273.15]}`, "Tavg03", "K", {f64(37.0) / 3 + 273.15}},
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
	env, errs := run.format2_resolve(doc, "tests/")
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	defs := jx.get_path(env, "library", "outputs")
	testing.expectf(t, len(jx.object_items(defs)) == 2, "%s", jx.dump(defs, context.temp_allocator))
	testing.expect(t, jx.number_value(jx.get_path(defs, "Yield_t", "round")) == 2) // the later one
	testing.expect(t, jx.is_object(jx.get(defs, "TwiceLAI")))

	bad := json_of(t, `{"format": "monica/2", "library": {"outputs": {
		"a": {"calc": ["*", 2]}, "b": {"path": "LAI", "rnd": 2}, "c": "LAI"}}}`)
	_, errs2 := run.format2_resolve(bad, "tests/")
	testing.expectf(t, len(errs2.errors) == 3, "%v", errs2.errors)
}

// ["?", then, else] and "missing": what a value that isn't there is written
// as, and that it stays missing through a calc.
@(test)
test_calc_cond_and_missing :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	lock_output_tables()
	defer unlock_output_tables()
	m := defs_model() // 3 layers (10, 12, 15 °C), ETa 2, ET0 4, no crop
	NAN :: -12345.0 // stands for NaN in `want`
	NULL :: -54321.0 // stands for null
	cases := []struct {
		spec: string,
		want: []f64,
	} {
		// the conditional step: a guard against a division by 0
		{`{"path": "ET0", "calc": [[">", 0], ["?", {"path": "Act_ET", "calc": ["/", "ET0"]}, 0]]}`, {0.5}},
		{`{"path": "ET0", "calc": [[">", 5], ["?", 1, -1]]}`, {-1}},
		// per layer
		{`{"path": "soil_column.layers.temperature", "layers": [1, 3], "calc": [[">=", 12], ["?", 1, ["soil_column.layers.temperature", [1, 3]]]]}`, {10, 1, 1}},
		// no crop: missing, written as 0 (the default), a number, NaN, null
		{`{"path": "current_crop_module.leaf_area_index"}`, {0}},
		{`{"path": "current_crop_module.leaf_area_index", "missing": -9999}`, {-9999}},
		{`{"path": "current_crop_module.leaf_area_index", "missing": "NaN"}`, {NAN}},
		{`{"path": "current_crop_module.leaf_area_index", "missing": null}`, {NULL}},
		// stays missing through a calc, also through the branch the "?" takes
		{`{"path": "current_crop_module.leaf_area_index", "calc": ["+", 1], "missing": -1}`, {-1}},
		{`{"path": "ET0", "calc": [[">", 0], ["?", "current_crop_module.leaf_area_index", 0]], "missing": null}`, {NULL}},
		// ... but not through the one it doesn't
		{`{"path": "ET0", "calc": [[">", 0], ["?", 7, "current_crop_module.leaf_area_index"]], "missing": null}`, {7}},
		// layers that aren't there (the profile has 3)
		{`{"path": "soil_column.layers.temperature", "layers": [2, 5]}`, {12, 15, 0, 0}},
		{`{"path": "soil_column.layers.temperature", "layers": [2, 5], "missing": null}`, {12, 15, NULL, NULL}},
		// in a layer aggregate: counted as 0 (MONICA 3), or left out
		{`{"path": "soil_column.layers.temperature", "layers": [2, 5, "AVG"]}`, {27.0 / 4}},
		{`{"path": "soil_column.layers.temperature", "layers": [2, 5, "AVG"], "missing": null}`, {13.5}},
		{`{"path": "soil_column.layers.temperature", "layers": [5, 6, "AVG"], "missing": "NaN"}`, {NAN}},
	}
	for c in cases {
		oids := oids_of(t, `{}`, fmt.tprintf("[%s]", c.spec))
		if !testing.expectf(t, len(oids) == 1, "rejected: %s", c.spec) {
			continue
		}
		v, ok := mio.oid_get_value(m, oids[0])
		vs := []jx.Value{v}
		if jx.is_array(v) {
			vs = jx.array_items(v)
		}
		same := ok && len(vs) == len(c.want)
		for x, i in vs {
			if !same {
				break
			}
			switch c.want[i] {
			case NAN:
				same = jx.is_number(x) && math.is_nan(jx.number_value(x))
			case NULL:
				same = jx.is_null(x)
			case:
				same = jx.is_number(x) && math.abs(jx.number_value(x) - c.want[i]) < 1e-9
			}
		}
		testing.expectf(t, same, "%s: %s, want %v", c.spec, jx.dump(v, context.temp_allocator), c.want)
	}
	// errors
	testing.expect(t, len(oids_of(t, `{}`, `[{"path": "ET0", "calc": ["?", 1]}]`)) == 0)
	testing.expect(t, len(oids_of(t, `{}`, `[{"path": "ET0", "missing": "NA"}]`)) == 0)

	// time aggregation leaves a missing value out; all missing: missing
	testing.expect(t, jx.number_value(mio.apply_oid_op_json(.AVG, {jx.f(1), nil, jx.f(3)})) == 2)
	testing.expect(t, jx.is_null(mio.apply_oid_op_json(.AVG, {nil, nil})))
}

// Organs by name: in a path (the field's `index` tag), and the per-organ
// derived values (only the organs the species has).
@(test)
test_organs_by_name :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	lock_output_tables()
	defer unlock_output_tables()
	m := defs_model()
	cm := new(mcrop.Crop_Module)
	append(&cm.organ_biomass, 100, 200, 300, 400)
	append(&cm.crop_params.species_params.organ_growth_respiration, 1, 1, 1) // 3 organs
	m.current_crop_module = cm

	value_of :: proc(t: ^testing.T, m: ^mcore.Monica_Model, spec: string) -> (f64, bool) {
		oids := oids_of(t, `{}`, spec)
		if len(oids) != 1 {
			return 0, false
		}
		v, ok := mio.oid_get_value(m, oids[0])
		if items := jx.array_items(v); jx.is_array(v) && len(items) == 1 {
			v = items[0] // a path's organ: a list of one
		}
		return jx.number_value(v), ok && jx.is_number(v)
	}
	v, ok := value_of(t, m, `["current_crop_module.organ_biomass.leaf"]`)
	testing.expectf(t, ok && v == 200, "%v", v)
	v, ok = value_of(t, m, `[{"path": "current_crop_module.organ_biomass", "organ": "shoot"}]`)
	testing.expectf(t, ok && v == 300, "%v", v)
	v, ok = value_of(t, m, `[["OrgBiom", "Leaf"]]`)
	testing.expectf(t, ok && v == 200, "%v", v)
	// the fruit is in the array, but not an organ of the species: 0
	v, ok = value_of(t, m, `[["OrgBiom", "Fruit"]]`)
	testing.expectf(t, ok && v == 0, "%v", v)
	v, ok = value_of(t, m, `[{"path": "derived.crop.organ_biomass", "organ": "fruit", "missing": -1}]`)
	testing.expectf(t, ok && v == -1, "%v", v)
	// not an organ's name
	testing.expect(t, len(oids_of(t, `{}`, `["current_crop_module.organ_biomass.stem"]`)) == 0)
}

// MONICA 3's names (outputs.jsonc) in format 2: only with
// {"include": "monica:monica3"}, kept as that include in the resolved
// document (which resolves again the same); MONICA 3's files converted take it.
@(test)
test_monica3_names_opt_in :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	lock_output_tables()
	defer unlock_output_tables()

	doc := json_of(t, `{"format": "monica/2", "library": {"outputs": [
		{"include": "monica:monica3"}, {"Yield_t": {"path": "Yield", "calc": ["/", 1000]}}]}}`)
	env, errs := run.format2_resolve(doc, "tests/")
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	defs, monica3 := run.resolved_library_outputs(jx.get_path(env, "library", "outputs"))
	testing.expect(t, monica3 && jx.is_object(jx.get(defs, "Yield_t")))
	again, errs2 := run.format2_resolve(env, "tests/")
	testing.expectf(t, tl.success(errs2), "%v", errs2.errors)
	defs2, monica3_2 := run.resolved_library_outputs(jx.get_path(again, "library", "outputs"))
	testing.expect(t, monica3_2 && jx.is_object(jx.get(defs2, "Yield_t")))

	// without it: an object, the switch off
	plain := json_of(t, `{"format": "monica/2", "library": {"outputs": {"include": "monica:icasa"}}}`)
	env3, errs3 := run.format2_resolve(plain, "tests/")
	testing.expectf(t, tl.success(errs3), "%v", errs3.errors)
	defs3, monica3_3 := run.resolved_library_outputs(jx.get_path(env3, "library", "outputs"))
	testing.expect(t, !monica3_3 && jx.is_object(jx.get(defs3, "LAID")))

	columns := json_of(t, `["Mois", "soil.moisture", "LAI"]`)
	mio.set_output_definitions(nil, false)
	off := mio.parse_output_ids(jx.array_items(columns), allocator = context.temp_allocator)
	mio.set_output_definitions(nil)
	on := mio.parse_output_ids(jx.array_items(columns), allocator = context.temp_allocator)
	testing.expectf(t, len(off) == 1 && len(on) == 3, "%d %d", len(off), len(on))
	testing.expect(t, mio.readable_name_of("Mois") == "soil.moisture")
	testing.expect(t, mio.readable_name_of("TraDef") == "crop.water_stress")

	// a converted MONICA 3 file
	f2, _ := run.old_to_format2(json_of(t, `{}`), json_of(t, `{}`), json_of(t, `{}`))
	inc := jx.get_path(f2, "library", "outputs", "include")
	testing.expectf(t, jx.string_value_of(inc) == "monica:monica3", "%s", jx.dump(f2, context.temp_allocator))
}

// output.events: shortcuts ("monica:water-balance", {"include": ...} with
// event/file/name replaced, a file of one's own) resolve to events named
// after them; an unknown one, a string that isn't one, are errors.
@(test)
test_output_shortcuts :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	doc := json_of(t, `{"format": "monica/2", "output": {"events": [
		"monica:water-balance",
		{"include": "monica:water-balance", "event": "daily", "name": "wb"},
		{"include": "format2_params/my-event.jsonc"},
		{"event": "daily", "columns": ["date"], "name": "mine"}
	]}}`)
	env, errs := run.format2_resolve(doc, "tests/")
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	evs := jx.array_items(jx.get_path(env, "output", "events"))
	if !testing.expectf(t, len(evs) == 4, "%s", jx.dump(jx.get(env, "output"), context.temp_allocator)) {
		return
	}
	testing.expect(t, jx.string_value(evs[0], "name") == "water-balance" && jx.string_value(evs[0], "event") == "yearly")
	testing.expect(t, len(jx.array_items(jx.get(evs[0], "columns"))) > 10)
	testing.expect(t, jx.string_value(evs[1], "name") == "wb" && jx.string_value(evs[1], "event") == "daily")
	testing.expect(t, jx.string_value(evs[2], "name") == "my-event" && jx.string_value(evs[2], "event") == "yearly")
	testing.expect(t, jx.string_value(evs[3], "name") == "mine")

	bad := json_of(t, `{"format": "monica/2", "output": {"events": [
		"monica:no-such", "water-balance", {"include": "monica:weather", "columns": ["date"]},
		"monica:weather", {"include": "monica:water-balance", "name": "weather"}]}}`)
	_, errs2 := run.format2_resolve(bad, "tests/")
	testing.expectf(t, len(errs2.errors) == 5, "%v", errs2.errors) // the last two: a second and third "weather"
}
