// Format 2 (monica/run/format2.odin, format2_convert.odin): old -> new ->
// old gives the same documents; the reader's messages. The whole suite runs
// through both in tests/format2_suite.sh.
package tests

import "core:strings"
import "core:testing"
import p "../monica/params"
import run "../monica/run"
import jx "../support/jsonx"
import tl "../support/tools"

@(private = "file")
parse :: proc(t: ^testing.T, text: string) -> jx.Value {
	r := jx.parse_json_string(text, context.temp_allocator)
	testing.expectf(t, tl.success(r.errs), "%v", r.errors)
	return r.result
}

@(private = "file")
has_message :: proc(msgs: [dynamic]string, part: string) -> bool {
	for m in msgs {
		if strings.contains(m, part) {
			return true
		}
	}
	return false
}

@(test)
test_format2_round_trip :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	a := context.temp_allocator
	sim := parse(t, `{
		"__the sim": "",
		"climate.csv": "climate.csv",
		"climate.csv-options": {"start-date": "1991-01-01", "end-date": "1991-12-31",
			"csv-separator": ";", "header-to-acd-names": {"DE-date": "de-date", "Strahlung": ["globrad", "/", 100]}},
		"include-file-base-path": "odin/tests/format2_params/",
		"UseSecondaryYields": true,
		"NMinFertiliserPartition": ["include-from-file", "mineral-fertilisers/AN.json"],
		"LayerThickness": 0.05,
		"output": {"write-file?": true, "path-to-output": "./", "file-name": "out.csv",
			"csv-options": {"csv-separator": ",", "include-header-row": true},
			"events": ["daily", ["Date", "Yield"], "crop", [["Yield", "LAST"]]]},
		"something": 1
	}`)
	crop := parse(t, `{
		"crops": {"WW": {"is-winter-crop": true,
			"cropParams": {"species": ["include-from-file", "crops/wheat.json"],
				"cultivar": {"=": ["include-from-file", "crops/wheat/winter-wheat.json"], "BeginSensitivePhaseHeatStress": 600}},
			"residueParams": ["include-from-file", "crop-residues/wheat.json"]}},
		"fert-params": {"AN": ["include-from-file", "mineral-fertilisers/AN.json"]},
		"cropRotation": [{"worksteps": [
			{"date": "1991-03-01", "type": "Sowing", "crop": ["ref", "crops", "WW"]},
			{"date": "1991-04-01", "type": "MineralFertilization", "amount": [40, "kg N"], "partition": ["ref", "fert-params", "AN"]},
			{"date": "1991-08-01", "type": "Harvest"}]}],
		"CropParameters": {"__enable_vernalisation_factor_fix__": true}
	}`)
	site := parse(t, `{
		"SiteParameters": {"Latitude": 52.8, "SoilProfileParameters": [{"Thickness": 2, "KA5TextureClass": "Sl2", "Sand": ["%", 40]}]},
		"EnvironmentParameters": {"=": ["include-from-file", "general/environment.json"], "LeachingDepth": 2}
	}`)

	doc, cerrs := run.old_to_format2(sim, crop, site)
	testing.expectf(t, tl.success(cerrs), "%v", cerrs.errors)
	testing.expect(t, has_message(cerrs.warnings, "'something' isn't read by MONICA"))
	text := jx.dump_pretty(doc, a)

	// the new names, the library, comments, the reference functions' values
	for part in ([]string {
			`"format": "monica/2"`,
			`// the sim`,
			`"latitude": 52.8`,
			`"ka5_texture_class": "Sl2"`,
			`"sand": 0.4`,
			`"layer_thickness": 0.05`,
			`"crop": "WW"`,
			`"partition": "AN"`,
			`"mineral_fertilizers": {"AN": {"include": "mineral-fertilisers/AN.json"}}`,
			`"override": {"begin_sensitive_phase_heat_stress": 600}`,
			`"override": {"leaching_depth": 2}`,
			`"enable_vernalisation_factor_fix": true`,
			`"globrad": {"from": "Strahlung", "calc": [["/", 100]]}`,
			`"file": "./out.csv"`,
			`{"event": "crop", "columns": [["Yield", "LAST"]]}`,
			`"x-something": 1`,
		}) {
		testing.expectf(t, strings.contains(text, part), "missing %s in\n%s", part, text)
	}

	// resolved: the env MONICA runs - the includes read, overrides applied,
	// library ids replaced, in the new names
	reparsed := parse(t, text)
	env, rerrs := run.format2_resolve(reparsed, "dir/")
	testing.expectf(t, tl.success(rerrs), "%v", rerrs.errors)
	testing.expect_value(t, len(rerrs.warnings), 0)
	env_site := jx.get(env, "site")
	testing.expect_value(t, jx.double_value(env_site, "latitude"), 52.8)
	testing.expect_value(t, jx.double_value(env_site, "layer_thickness"), 0.05)
	layer := jx.array_items(jx.get(env_site, "soil_profile"))[0]
	testing.expect_value(t, jx.string_value(layer, "ka5_texture_class"), "Sl2")
	testing.expect_value(t, jx.double_value(layer, "sand"), 0.4)
	climate := jx.get(env, "climate")
	testing.expect_value(t, jx.string_value_of(jx.array_items(jx.get(climate, "files"))[0]), "dir/climate.csv")
	testing.expect_value(t, jx.string_value(jx.get(climate, "csv"), "separator"), ";")
	h2a := run.climate_columns_to_header_names(jx.get_path(climate, "csv", "columns"), context.temp_allocator)
	testing.expect_value(t, jx.string_value(h2a, "DE-date"), "de-date")
	testing.expect_value(t, jx.string_value(jx.get(h2a, "Strahlung"), "name"), "globrad")
	testing.expect_value(t, jx.string_value(jx.get(env, "run"), "start"), "1991-01-01")
	out := jx.get(env, "output")
	testing.expect_value(t, jx.string_value(out, "file"), "dir/./out.csv")
	testing.expect(t, jx.bool_value_of(jx.get(out, "write_file")))
	testing.expect_value(t, jx.string_value(jx.get(out, "csv"), "separator"), ",")
	testing.expect_value(t, len(jx.array_items(jx.get(out, "events"))), 2)
	ws := jx.array_items(jx.get(jx.array_items(jx.get(env, "rotation"))[0], "worksteps"))
	sowing_crop := jx.get(ws[0], "crop")
	testing.expect(t, jx.bool_value_of(jx.get(sowing_crop, "is_winter_crop")))
	cultivar := jx.get(sowing_crop, "cultivar")
	// winter-wheat.json (old names) renamed, the override applied on top
	testing.expect_value(t, jx.int_value_of(jx.get(cultivar, "begin_sensitive_phase_heat_stress")), 600)
	testing.expect(t, jx.is_null(jx.get(cultivar, "BeginSensitivePhaseHeatStress")))
	testing.expect_value(t, jx.string_value(cultivar, "cultivar_name"), "winter wheat")
	// its "=" (base.json): applied
	testing.expect_value(t, jx.double_value(cultivar, "crop_specific_max_rooting_depth"), 1.3)
	testing.expect_value(t, jx.string_value(jx.get(sowing_crop, "species"), "species_name"), "wheat")
	testing.expect(t, jx.is_object(jx.get(sowing_crop, "residue")))
	testing.expect(t, jx.is_object(jx.get(ws[1], "partition"))) // AN.json, from the library
	testing.expect(t, jx.bool_value_of(jx.get_path(env, "parameters", "crop", "enable_vernalisation_factor_fix")))
	env_params := jx.get_path(env, "parameters", "environment")
	testing.expect_value(t, jx.int_value_of(jx.get(env_params, "leaching_depth")), 2)
	testing.expect_value(t, jx.double_value(env_params, "albedo"), 0.23) // from general/environment.json
}

@(test)
test_format2_messages :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	doc := parse(t, `{
		"format": "monica/2",
		"site": {"latitud": 52, "Slope": 0, "x-mine": "anything"},
		"library": {"crops": {"WW": {"is_winter_crop": true, "species": {}, "cultivar": {}}}},
		"rotation": [{"worksteps": [
			{"date": "1991-03-01", "type": "Sowing", "crop": "WX"},
			{"date": "1991-04-01", "type": "MineralFertilization", "partition": "AN", "amount": 1},
			{"type": "Plough"}]}],
		"outptu": {}
	}`)
	_, errs := run.format2_resolve(doc, "")
	testing.expect(t, has_message(errs.errors, "site: unknown key 'latitud' - did you mean 'latitude'?"))
	testing.expect(t, has_message(errs.warnings, "site: 'Slope' is the old name of 'slope'"))
	testing.expect(t, has_message(errs.errors, "crop 'WX' isn't in library.crops - did you mean 'WW'?"))
	testing.expect(t, has_message(errs.errors, "'AN' isn't in library.mineral_fertilizers"))
	testing.expect(t, has_message(errs.errors, "unknown workstep type 'Plough'"))
	testing.expect(t, has_message(errs.errors, "the document: unknown key 'outptu' - did you mean 'output'?"))
	testing.expect(t, !has_message(errs.errors, "x-mine"))

	_, errs2 := run.format2_resolve(parse(t, `{"format": "monica/3"}`), "")
	testing.expect(t, has_message(errs2.errors, `"format" must be "monica/2"`))
}

// The merges read the new names; old ones (today's files and requests) are
// renamed - also in nested objects and through "=".
@(test)
test_merges_read_old_and_new_names :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	a := context.temp_allocator
	for text in ([]string {
			`{"UseSecondaryYields": false, "NitrogenResponseOn": false,
			  "serializedMonicaState": {"save": {"atEnd": true, "noOfPreviousDaysSerializedClimateData": 3}}}`,
			`{"use_secondary_yields": false, "nitrogen_response_on": false,
			  "serialized_monica_state": {"save": {"at_end": true, "no_of_previous_days_serialized_climate_data": 3}}}`,
			`{"=": {"UseSecondaryYields": false, "nitrogen_response_on": false},
			  "serializedMonicaState": {"save": {"at_end": true, "noOfPreviousDaysSerializedClimateData": 3}}}`,
		}) {
		sp := p.make_simulation_parameters()
		errs := p.simulation_parameters_merge(&sp, parse(t, text))
		testing.expectf(t, tl.success(errs), "%v", errs.errors)
		testing.expectf(t, !sp.use_secondary_yields, "%s", text)
		testing.expectf(t, !sp.nitrogen_response_on, "%s", text)
		testing.expectf(t, sp.serialize_monica_state_at_end, "%s", text)
		testing.expect_value(t, sp.no_of_previous_days_serialized_climate_data, 3)
	}

	ep := p.make_environment_parameters()
	_ = p.environment_parameters_merge(&ep, parse(t, `{"LeachingDepth": 2, "AtmosphericCO2": 400}`), a)
	testing.expect_value(t, ep.leaching_depth, 2)
	testing.expect_value(t, ep.atmospheric_co2, 400)
	// both names: the new one's value
	_ = p.environment_parameters_merge(&ep, parse(t, `{"LeachingDepth": 3, "leaching_depth": 4}`), a)
	testing.expect_value(t, ep.leaching_depth, 4)
}

// Nested objects with names of their own (intercropping, a Harvest's organs):
// read in old and new names, directly and through the converter and the
// resolver (a bug of 3c0dd383 ignored their old keys)
@(test)
test_nested_names :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for text in ([]string {
			`{"intercropping": {"is_intercropping": true, "k_s": 0.5, "PHredux": 0.3, "DVS_PHr": 1.2}}`,
			`{"intercropping": {"is_intercropping": true, "k_s": 0.5, "ph_redux": 0.3, "dvs_ph_redux": 1.2}}`,
		}) {
		cmp := p.make_crop_module_parameters(context.temp_allocator)
		_ = p.crop_module_parameters_merge(&cmp, parse(t, text))
		testing.expectf(t, cmp.is_intercropping, "%s", text)
		testing.expect_value(t, cmp.intercropping_k_s, 0.5)
		testing.expect_value(t, cmp.intercropping_ph_redux, 0.3)
		testing.expect_value(t, cmp.intercropping_dvs_phr, 1.2)
	}
	for text in ([]string{`{"Leaf": {"export": 80}}`, `{"leaf": {"export_percentage": 80}}`}) {
		h: run.Harvest_Data
		_ = run.harvest_merge(&h, parse(t, text))
		testing.expectf(t, len(h.spec.organ_to_spec_val) == 1, "%s", text)
		for _, sv in h.spec.organ_to_spec_val {
			testing.expect_value(t, sv.export_percentage, 80)
		}
	}

	// converted and resolved: the new names
	sim := parse(t, `{"include-file-base-path": "odin/tests/format2_params/"}`)
	crop := parse(t, `{
		"CropParameters": {"intercropping": {"k_s": 0.5, "PHredux": 0.3}},
		"cropRotation": [{"worksteps": [{"date": "1991-08-01", "type": "Harvest", "Leaf": {"export": 80}}]}]
	}`)
	doc, cerrs := run.old_to_format2(sim, crop, parse(t, `{}`))
	testing.expectf(t, tl.success(cerrs), "%v", cerrs.errors)
	testing.expectf(t, len(cerrs.warnings) == 0, "%v", cerrs.warnings)
	env, rerrs := run.format2_resolve(doc, "")
	testing.expectf(t, tl.success(rerrs), "%v", rerrs.errors)
	ic := jx.get_path(env, "parameters", "crop", "intercropping")
	testing.expect_value(t, jx.double_value(ic, "k_s"), 0.5)
	testing.expect_value(t, jx.double_value(ic, "ph_redux"), 0.3)
	harvest := jx.array_items(jx.get(jx.array_items(jx.get(env, "rotation"))[0], "worksteps"))[0]
	testing.expect_value(t, jx.double_value(jx.get(harvest, "leaf"), "export_percentage"), 80)
}
