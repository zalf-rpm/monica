// Format 2 (monica/run/format2.odin, format2_convert.odin): old -> new ->
// old gives the same documents; the reader's messages. The whole suite runs
// through both in tests/format2_suite.sh.
package tests

import "core:os"
import "core:strings"
import "core:testing"
import p "../src/monica/params"
import nm "../src/monica/names"
import run "../src/monica/run"
import jx "../src/support/jsonx"
import tl "../src/support/tools"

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
		"include-file-base-path": "tests/format2_params/",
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
			`"fertilizer": "AN"`,
			`"mineral_fertilizers": {"AN": {"include": "mineral-fertilizers/AN.json"}}`, // the directory's new name
			`"override": {"begin_sensitive_phase_heat_stress": 600}`,
			`"override": {"leaching_depth": 2}`,
			`"use_vernalization_factor_fix": true`,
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
	// a relative include_base_path is relative to the document - "dir/" is
	// made up, so the parameters absolute (the tests run in the repo root)
	if o, is_obj := reparsed.(jx.Object); is_obj {
		cwd, _ := os.get_working_directory(a)
		jx.obj_set(&o, "include_base_path", jx.s(strings.concatenate({cwd, "/tests/format2_params/"}, a), a), a)
		reparsed = jx.Value(o)
	}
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
	h2a, _ := run.climate_columns_to_reader(jx.get_path(climate, "csv", "columns"), context.temp_allocator)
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
	testing.expect_value(t, jx.string_value(cultivar, "name"), "winter wheat")
	// its "=" (base.json): applied
	testing.expect_value(t, jx.double_value(cultivar, "crop_specific_max_rooting_depth"), 1.3)
	testing.expect_value(t, jx.string_value(jx.get(sowing_crop, "species"), "name"), "wheat")
	testing.expect(t, jx.is_object(jx.get(sowing_crop, "residue")))
	testing.expect(t, jx.is_object(jx.get(ws[1], "fertilizer"))) // AN.json, from the library
	testing.expect(t, jx.bool_value_of(jx.get_path(env, "parameters", "crop_module", "use_vernalization_factor_fix")))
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
			`{"use_secondary_yields": false, "use_nitrogen_response": false,
			  "serialized_monica_state": {"save": {"at_end": true, "no_of_previous_days_serialized_climate_data": 3}}}`,
			`{"=": {"UseSecondaryYields": false, "use_nitrogen_response": false},
			  "serializedMonicaState": {"save": {"at_end": true, "noOfPreviousDaysSerializedClimateData": 3}}}`,
		}) {
		sp := p.make_simulation_parameters()
		errs := p.simulation_parameters_merge(&sp, parse(t, text))
		testing.expectf(t, tl.success(errs), "%v", errs.errors)
		testing.expectf(t, !sp.use_secondary_yields, "%s", text)
		testing.expectf(t, !sp.use_nitrogen_response, "%s", text)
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

	// the irrigation trigger: a fraction; today's "trigger_if_nFC_below_%" in
	// percent (3c0dd383 read every name of it as percent: 0.4 -> 0.004)
	for text in ([]string {
			`{"threshold": 0.4}`,
			`{"trigger_if_nFC_below_%": 40}`,
			`{"trigger_below_nfc": 0.4}`,
			`{"trigger_below_nfc": [40, "%"]}`,
		}) {
		aip := p.make_automatic_irrigation_parameters()
		_ = p.automatic_irrigation_parameters_merge(&aip, parse(t, text))
		testing.expectf(t, abs(aip.trigger_below_nfc - 0.4) < 1e-12, "%s: %v", text, aip.trigger_below_nfc)
	}
	doc, _ := run.old_to_format2(parse(t, `{"AutoIrrigationParams": {"trigger_if_nFC_below_%": 40}}`), parse(t, `{}`), parse(t, `{}`))
	env, _ := run.format2_resolve(doc, "")
	aip := p.make_automatic_irrigation_parameters()
	_ = p.automatic_irrigation_parameters_merge(&aip, jx.get_path(env, "parameters", "simulation", "automatic_irrigation_parameters"))
	testing.expectf(t, abs(aip.trigger_below_nfc - 0.4) < 1e-12, "converted: %v", aip.trigger_below_nfc)

	// the level irrigation fills to: a fraction too; the old names in percent
	for text in ([]string {
			`{"set_to_%nFC": 80}`,
			`{"percent_nfc": 80}`,
			`{"fill_to_nfc": 0.8}`,
			`{"fill_to_nfc": [80, "%"]}`,
		}) {
		aip := p.make_automatic_irrigation_parameters()
		_ = p.automatic_irrigation_parameters_merge(&aip, parse(t, text))
		testing.expectf(t, abs(aip.fill_to_nfc - 0.8) < 1e-12, "%s: %v", text, aip.fill_to_nfc)
	}
}

// Nested objects with names of their own (intercropping, a Harvest's organs):
// read in old and new names, directly and through the converter and the
// resolver (a bug of 3c0dd383 ignored their old keys)
@(test)
test_nested_names :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for text in ([]string {
			`{"intercropping": {"use_intercropping": true, "k_s": 0.5, "PHredux": 0.3, "DVS_PHr": 1.2}}`,
			`{"intercropping": {"use_intercropping": true, "k_s": 0.5, "ph_redux": 0.3, "dvs_ph_redux": 1.2}}`,
		}) {
		cmp := p.make_crop_module_parameters(context.temp_allocator)
		_ = p.crop_module_parameters_merge(&cmp, parse(t, text))
		testing.expectf(t, cmp.use_intercropping, "%s", text)
		testing.expect_value(t, cmp.intercropping_k_s, 0.5)
		testing.expect_value(t, cmp.intercropping_ph_reduction, 0.3)
		testing.expect_value(t, cmp.intercropping_dvs_ph_reduction, 1.2)
	}
	for text in ([]string {
			`{"Leaf": {"export": 80}}`,
			`{"leaf": {"export_percentage": 80}}`,
			`{"leaf": {"export_share": 0.8}}`,
			`{"leaf": {"export_share": [80, "%"]}}`,
		}) {
		h: run.Harvest_Data
		_ = run.harvest_merge(&h, parse(t, text))
		testing.expectf(t, len(h.spec.organ_to_spec_val) == 1, "%s", text)
		for _, sv in h.spec.organ_to_spec_val {
			testing.expectf(t, abs(sv.export_share - 0.8) < 1e-12, "%s: %v", text, sv.export_share)
		}
	}

	// converted and resolved: the new names
	sim := parse(t, `{"include-file-base-path": "tests/format2_params/"}`)
	crop := parse(t, `{
		"CropParameters": {"intercropping": {"k_s": 0.5, "PHredux": 0.3}},
		"cropRotation": [{"worksteps": [{"date": "1991-08-01", "type": "Harvest", "Leaf": {"export": 80}}]}]
	}`)
	doc, cerrs := run.old_to_format2(sim, crop, parse(t, `{}`))
	testing.expectf(t, tl.success(cerrs), "%v", cerrs.errors)
	testing.expectf(t, len(cerrs.warnings) == 0, "%v", cerrs.warnings)
	env, rerrs := run.format2_resolve(doc, "")
	testing.expectf(t, tl.success(rerrs), "%v", rerrs.errors)
	ic := jx.get_path(env, "parameters", "crop_module", "intercropping")
	testing.expect_value(t, jx.double_value(ic, "k_s"), 0.5)
	testing.expect_value(t, jx.double_value(ic, "ph_reduction"), 0.3)
	harvest := jx.array_items(jx.get(jx.array_items(jx.get(env, "rotation"))[0], "worksteps"))[0]
	// the old percent as [80, "%"]
	hd: run.Harvest_Data
	_ = run.harvest_merge(&hd, harvest)
	for _, sv in hd.spec.organ_to_spec_val {
		testing.expectf(t, abs(sv.export_share - 0.8) < 1e-12, "converted: %v", sv.export_share)
	}
}

// The names renamed before format 2 is used (docs/CONVENTIONS.md §2): today's files'
// names and format 2's earlier ones are converted / read as the new ones,
// and the merges read those.
@(test)
test_renamed_names :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	a := context.temp_allocator
	sim := parse(t, `{
		"climate.csv-options": {"start-date": "1991-01-01", "end-date": "1991-12-31", "tav": 8.5, "tamp": 18,
			"no-of-climate-file-header-lines": 2, "header": ["a", "b"]},
		"include-file-base-path": "tests/format2_params/",
		"UseAutomaticIrrigation": true,
		"AutoIrrigationParams": {"amount": 10, "set_to_%nFC": 80, "threshold": 0.4},
		"UseNMinMineralFertilisingMethod": true,
		"NMinUserParams": {"min": 20, "max": 100, "delayInDays": 7},
		"NMinFertiliserPartition": {"id": "U", "name": "urea", "Carbamid": 1, "NH4": 0, "NO3": 0},
		"JulianDayAutomaticFertilising": 89,
		"Modules": {"SoilTemperature": {"impl": "internal", "mode": "integrated"}},
		"output": {"obj-outputs": true}
	}`)
	crop := parse(t, `{
		"cropRotation": [{"worksteps": [
			{"date": "1991-04-01", "type": "MineralFertiliserApplication", "amount": 40, "atLayer": 2,
			 "partition": {"id": "U", "name": "urea", "Carbamid": 1, "NH4": 0, "NO3": 0}},
			{"date": "1991-05-01", "type": "OrganicFertiliserApplication", "amount": 30000, "incorporateIntoLayerNo": 3,
			 "parameters": {"id": "CM", "name": "manure", "AOM_CarbamidContent": 0.1, "CorgContent": 0.4}},
			{"date": "1991-08-01", "type": "Harvest", "exported": false, "incorporateIntoLayerNo": 2},
			{"type": "AutomaticSowing", "earliest-date": "1991-09-01", "latest-date": "1991-10-01", "min-temp": 5,
			 "days-in-temp-window": 3, "min-%-asw": 10, "max-%-asw": 90, "max-3d-precip": 5, "base-temp": 0,
			 "temp-sum-above-base-temp": 100, "avg-soil-temp": {"depth": 0.3, "days": 3, "Tavg": 8},
			 "crop": {"cropParams": {"species": ["include-from-file", "crops/wheat.json"],
				"cultivar": ["include-from-file", "crops/wheat/winter-wheat.json"]},
				"residueParams": ["include-from-file", "crop-residues/wheat.json"]}},
			{"date": "1991-10-01", "type": "SetValue", "var": "Mois", "value": 0.3}]}],
		"CropParameters": {"GrowthRespirationRedux": 0.5}
	}`)
	site := parse(t, `{
		"SiteParameters": {"Latitude": 52, "HeightNN": 30,
			"SoilProfileParameters": [{"Thickness": 2, "KA5TextureClass": "Sl2", "SoilAmmonium": 0.0002, "SoilNitrate": 0.003,
				"SoilOrganicCarbon": [0.8, "%"], "SoilBulkDensity": 1400, "Sand": 0.6, "Clay": 0.1,
				"FieldCapacity": 0.3, "PoreVolume": 0.4, "PermanentWiltingPoint": 0.1}]},
		"EnvironmentParameters": {"AtmosphericCO2s": {"1991": 360}},
		"SoilTemperatureParameters": {"QuartzRawDensity": 2650},
		"SoilOrganicParameters": {"QTenFactor": 2.5},
		"groundwaterInformation": {"groundwaterInformationAvailable": true, "groundwaterInfo": {"1991-01-01": 1.5}}
	}`)

	doc, cerrs := run.old_to_format2(sim, crop, site)
	testing.expectf(t, tl.success(cerrs), "%v", cerrs.errors)
	text := jx.dump_pretty(doc, a)
	for part in ([]string {
			`"annual_average_temperature": 8.5`,
			`"header_lines": 2`,
			`"column_names": ["a", "b"]`,
			`"elevation": 30`,
			`"nh4": 0.0002`,
			`"no3": 0.003`,
			`"groundwater_information": {"depths": {"1991-01-01": 1.5}}`,
			`"automatic_irrigation_parameters": {"amount": 10, "fill_to_nfc": [80, "%"], "trigger_below_nfc": 0.4}`,
			`"n_min_parameters": {"min": 20, "max": 100, "delay": 7}`,
			`"use_n_min_fertilizing": true`,
			`"n_min_fertilizing_doy": 89`,
			`"crop_module": {"growth_respiration_reduction": 0.5}`,
			`"atmospheric_co2_by_year": {"1991": 360}`,
			`"quartz_density": 2650`,
			`"q10_factor": 2.5`,
			`"module": "internal"`,
			`"rows_as_objects": true`,
			`"type": "MineralFertilization"`,
			`"type": "OrganicFertilization"`,
			`"layer": 2`,
			`"layer": 3`,
			`"export": false`,
			`"min_temperature": 5`,
			`"days_in_temperature_window": 3`,
			`"min_asw": [10, "%"]`,
			`"max_precip_3_days": 5`,
			`"temperature_sum_above_base": 100`,
			`"base_temperature": 0`,
			`"avg_soil_temperature": {"depth": 0.3, "days": 3, "min_temperature": 8}`,
			`"output_id": "Mois"`,
		}) {
		testing.expectf(t, strings.contains(text, part), "missing %s in\n%s", part, text)
	}
	for old in ([]string{`"partition"`, `"parameters": "CM"`, `"carbamid"`, `"tav"`, `"mode"`, `"obj_outputs"`}) {
		testing.expectf(t, !strings.contains(text, old), "%s in\n%s", old, text)
	}

	env_doc, rerrs := run.format2_resolve(parse(t, text), "")
	testing.expectf(t, tl.success(rerrs), "%v", rerrs.errors)
	testing.expectf(t, len(rerrs.warnings) == 0, "%v", rerrs.warnings)
	env: run.Env
	merrs := run.env_merge_resolved(&env, env_doc, "")
	testing.expectf(t, tl.success(merrs), "%v", merrs.errors)
	cpp := &env.params
	testing.expect_value(t, cpp.site_params.elevation, 30)
	testing.expect_value(t, len(cpp.site_params.soil_parameters), 20)
	testing.expect_value(t, cpp.site_params.soil_parameters[0].nh4, 0.0002)
	testing.expect_value(t, cpp.site_params.soil_parameters[0].no3, 0.003)
	testing.expect_value(t, cpp.groundwater_information.groundwater_info["1991-01-01"], 1.5)
	testing.expect(t, cpp.groundwater_information.groundwater_information_available)
	aip := cpp.sim_params.automatic_irrigation_parameters
	testing.expect_value(t, aip.fill_to_nfc, 0.8)
	testing.expect_value(t, aip.trigger_below_nfc, 0.4)
	testing.expect_value(t, cpp.sim_params.n_min_parameters.delay, 7)
	testing.expect_value(t, cpp.sim_params.n_min_fertilizer.urea, 1)
	testing.expect(t, cpp.sim_params.use_n_min_fertilizing)
	testing.expect_value(t, cpp.sim_params.n_min_fertilizing_doy, 89)
	testing.expect_value(t, cpp.crop_params.growth_respiration_reduction, 0.5)
	testing.expect_value(t, cpp.env_params.atmospheric_co2_by_year[1991], 360)
	testing.expect_value(t, cpp.soil_temperature_mod_params.quartz_density, 2650)
	testing.expect_value(t, cpp.soil_organic_mod_params.q10_factor, 2.5)
	testing.expect_value(t, cpp.sim_params.modules.soil_temperature.module, "internal")
	testing.expect(t, run.env_return_obj_outputs(&env))
	opts := run.climate_csv_options(env_doc)
	testing.expect_value(t, opts.tav, 8.5)
	testing.expect_value(t, opts.tamp, 18)
	testing.expect_value(t, len(opts.column_names), 2)

	wss := env.crop_rotation[0].all_worksteps
	testing.expect_value(t, len(wss), 5)
	if len(wss) == 5 {
		mf := wss[0].data.(run.Mineral_Fertilization_Data)
		testing.expect_value(t, mf.fertilizer.urea, 1)
		testing.expect_value(t, mf.layer, 2)
		of := wss[1].data.(run.Organic_Fertilization_Data)
		testing.expect_value(t, of.fertilizer.aom_urea_content, 0.1)
		testing.expect_value(t, of.fertilizer.organic_carbon_content, 0.4)
		testing.expect_value(t, of.layer, 3)
		h := wss[2].data.(run.Harvest_Data)
		testing.expect(t, !h.export)
		testing.expect_value(t, h.layer, 2)
		as := wss[3].data.(run.Automatic_Sowing_Data)
		testing.expect_value(t, as.min_temperature, 5)
		testing.expect_value(t, as.days_in_temperature_window, 3)
		testing.expectf(t, abs(as.min_asw - 0.1) < 1e-12, "%v", as.min_asw)
		testing.expectf(t, abs(as.max_asw - 0.9) < 1e-12, "%v", as.max_asw)
		testing.expect_value(t, as.max_precip_3_days, 5)
		testing.expect_value(t, as.temperature_sum_above_base, 100)
		testing.expect(t, as.check_for_soil_temperature)
		testing.expect_value(t, as.days_in_soil_temp_window, 3)
		testing.expect(t, as.is_valid)
	}

	// format 2's earlier names: read, with a warning naming the new one
	old_f2 := parse(t, `{"format": "monica/2",
		"site": {"latitude": 52, "height_nn": 30},
		"parameters": {"crop": {"growth_respiration_redux": 0.5}},
		"output": {"obj_outputs": true},
		"library": {"mineral_fertilizers": {"U": {"id": "U", "name": "urea", "carbamid": 1, "nh4": 0, "no3": 0}}},
		"rotation": [{"worksteps": [
			{"date": "1991-04-01", "type": "MineralFertiliserApplication", "amount": 40, "at_layer": 2, "partition": "U"}]}]}`)
	env2, errs2 := run.format2_resolve(old_f2, "")
	testing.expectf(t, tl.success(errs2), "%v", errs2.errors)
	for w in ([]string {
			"'height_nn' is the old name of 'elevation'",
			"'crop' is the old name of 'crop_module'",
			"'growth_respiration_redux' is the old name of 'growth_respiration_reduction'",
			"'obj_outputs' is the old name of 'rows_as_objects'",
			"'carbamid' is the old name of 'urea'",
			"'MineralFertiliserApplication' is the old name of the type 'MineralFertilization'",
			"'at_layer' is the old name of 'layer'",
			"'partition' is the old name of 'fertilizer'",
		}) {
		testing.expectf(t, has_message(errs2.warnings, w), "no warning %s in %v", w, errs2.warnings)
	}
	testing.expect_value(t, jx.double_value(jx.get(env2, "site"), "elevation"), 30)
	ws := jx.array_items(jx.get(jx.array_items(jx.get(env2, "rotation"))[0], "worksteps"))[0]
	testing.expect_value(t, jx.string_value(ws, "type"), "MineralFertilization")
	testing.expect_value(t, jx.int_value_of(jx.get(ws, "layer")), 2)
	testing.expect_value(t, jx.double_value(jx.get(ws, "fertilizer"), "urea"), 1)
}

// Values checked against their fields (format2_check.odin): the type, the
// unit - converted where it fits, an error where it doesn't.
@(test)
test_format2_value_checks :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	doc := parse(t, `{
		"format": "monica/2",
		"site": {"latitude": "52", "soil_profile": [{"thickness": [30, "cm"], "sand": [60, "%"], "ph": "7",
			"bulk_density": [1.4, "g cm-3"], "organic_carbon": [1, "kg"], "ka5_texture_class": 3}]},
		"parameters": {"simulation": {"use_automatic_irrigation": 1, "serialized_state": {"load": {"at_start": 1}}},
			"crop_module": {"intercropping": {"k_s": "x"}}},
		"rotation": [{"worksteps": [
			{"date": "1991-13-01", "type": "MineralFertilization", "amount": [40, "kg N"]},
			{"date": "1991-04-01", "type": "MineralFertilization", "amount": [0.004, "kgN m-2"]},
			{"date": "1991-05-01", "type": "Cutting", "export": {"leaf": 80}}]}]
	}`)
	env, errs := run.format2_resolve(doc, "")
	for part in ([]string {
			`site.latitude: a number or [value, "unit"], not "52"`,
			`site.soil_profile[0].ph: a number`,
			`site.soil_profile[0].ka5_texture_class: a text, not 3`,
			`site.soil_profile[0].organic_carbon: 'kg' doesn't fit 'kg kg-1'`,
			`parameters.simulation.use_automatic_irrigation: true or false, not 1`,
			`rotation[0].worksteps[0].date: a date ("YYYY-MM-DD"), not "1991-13-01"`,
			`rotation[0].worksteps[0].amount: 'kg N' doesn't fit 'kgN ha-1'`,
			`a Cutting's "export" is true or false`,
			// keys whose field has another name (FIELD_ALIASES)
			`serialized_state.load.at_start: true or false, not 1`,
			`intercropping.k_s: a number`,
		}) {
		testing.expectf(t, has_message(errs.errors, part), "missing error: %s in %v", part, errs.errors)
	}
	layer := jx.array_items(jx.get_path(env, "site", "soil_profile"))[0]
	testing.expect_value(t, jx.double_value(layer, "thickness"), 0.3)
	testing.expect_value(t, jx.double_value(layer, "sand"), 0.6)
	testing.expect_value(t, jx.double_value(layer, "bulk_density"), 1400)
	wss := jx.array_items(jx.get(jx.array_items(jx.get(env, "rotation"))[0], "worksteps"))
	testing.expectf(t, abs(jx.double_value(wss[1], "amount") - 40) < 1e-9, "%v", jx.get(wss[1], "amount"))

	// today's files: as MONICA 3 read them - a unit it ignored is left out (a
	// warning), one its merge converted is kept for the reader; a text with a
	// number is a number
	sim := parse(t, `{"include-file-base-path": "tests/format2_params/"}`)
	crop := parse(t, `{"cropRotation": [{"worksteps": [
		{"date": "1991-04-01", "type": "MineralFertiliserApplication", "amount": [40, "kg N"]},
		{"date": "1991-05-01", "type": "Cutting", "export": {"leaf": 80}, "cut-max-assimilation-rate": 50}]}]}`)
	site := parse(t, `{"SiteParameters": {"Latitude": "52", "HeightNN": [30, "cm"],
		"SoilProfileParameters": [{"Thickness": [30, "cm"], "KA5TextureClass": "Sl2", "SoilOrganicCarbon": 0.8,
			"SoilBulkDensity": 1400, "FieldCapacity": 0.3, "PoreVolume": 0.4, "PermanentWiltingPoint": 0.1}]}}`)
	old_doc, cerrs := run.old_to_format2(sim, crop, site)
	testing.expectf(t, tl.success(cerrs), "%v", cerrs.errors)
	// [40, "kg N"]: today's files leave out the "per ha" - meant so, no warning
	testing.expectf(t, !has_message(cerrs.warnings, ".amount"), "%v", cerrs.warnings)
	testing.expectf(t, has_message(cerrs.warnings, "MONICA 3 ignored the unit and read the value in m"), "%v", cerrs.warnings)
	// the units stay (as the field's where MONICA 3 read another)
	testing.expectf(t, value_with_unit(jx.get_path(old_doc, "site", "elevation"), 30, "m"), "%v", jx.get_path(old_doc, "site", "elevation"))
	amount := jx.get(jx.array_items(jx.get(jx.array_items(jx.get(old_doc, "rotation"))[0], "worksteps"))[0], "amount")
	testing.expectf(t, value_with_unit(amount, 40, "kgN ha-1"), "%v", amount)
	// a description is left out, the unit stays
	desc_set, _ := run.convert_parameter_set(parse(t, `{"AOM_DryMatterContent": [0.85, "kg DM kg FM-1", "Dry matter content"]}`), .Organic_Fertilizer, "test", context.temp_allocator)
	testing.expectf(t, value_with_unit(jx.get(desc_set, "aom_dry_matter_content"), 0.85, "kg DM kg FM-1"), "%v", desc_set)
	env2, rerrs := run.format2_resolve(old_doc, "")
	testing.expectf(t, tl.success(rerrs), "%v", rerrs.errors)
	testing.expect_value(t, jx.double_value(jx.get(env2, "site"), "latitude"), 52)
	testing.expect_value(t, jx.double_value(jx.get(env2, "site"), "elevation"), 30)
	layer2 := jx.array_items(jx.get_path(env2, "site", "soil_profile"))[0]
	testing.expect_value(t, jx.double_value(layer2, "thickness"), 0.3)
	testing.expect_value(t, jx.double_value(layer2, "organic_carbon"), 0.008)
	wss2 := jx.array_items(jx.get(jx.array_items(jx.get(env2, "rotation"))[0], "worksteps"))
	testing.expect_value(t, jx.double_value(wss2[0], "amount"), 40)
	testing.expect_value(t, jx.double_value(wss2[1], "max_assimilation_rate_after_cut"), 0.5)
	cd: run.Cutting_Data
	_ = run.cutting_merge(&cd, wss2[1])
	testing.expect_value(t, cd.organ_id_2_export_fraction[1], 0.8)
	testing.expect_value(t, cd.max_assimilation_rate_after_cut, 0.5)
}

// format2/monica-format2.schema.json is what monica-run schema writes
// (regenerate: build/monica-run schema format2/monica-format2.schema.json)
@(test)
test_format2_schema_current :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	want := strings.concatenate({jx.dump_pretty(run.format2_schema()), "\n"})
	have_bytes, rerr := os.read_entire_file("docs/format2/monica-format2.schema.json", context.allocator)
	testing.expectf(t, rerr == nil, "docs/format2/monica-format2.schema.json: %v", rerr)
	have, _ := strings.replace_all(string(have_bytes), "\r\n", "\n")
	testing.expect(t, have == want, "docs/format2/monica-format2.schema.json isn't current - regenerate it: build/monica-run schema docs/format2/monica-format2.schema.json")
}

@(test)
test_format2_reference_current :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	want := run.format2_reference()
	have_bytes, rerr := os.read_entire_file("docs/format2/reference.md", context.allocator)
	testing.expectf(t, rerr == nil, "docs/format2/reference.md: %v", rerr)
	have, _ := strings.replace_all(string(have_bytes), "\r\n", "\n")
	testing.expect(t, have == want, "docs/format2/reference.md isn't current - regenerate it: build/monica-run reference docs/format2/reference.md")
}

// output: an event's own "file" (relative to the document), file_per_event,
// write_file's default, and the errors
@(test)
test_format2_output_files :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	env, errs := run.format2_resolve(parse(t, `{"format": "monica/2", "output": {"events": [
		{"event": "daily", "columns": ["Date"]},
		{"event": "crop", "file": "crops.csv", "columns": ["Yield"]}]}}`), "dir/")
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	out := jx.get(env, "output")
	testing.expect(t, jx.bool_value_of(jx.get(out, "write_file"))) // an event's file is a file
	evs := jx.array_items(jx.get(out, "events"))
	testing.expect_value(t, jx.string_value(evs[1], "file"), "dir/crops.csv")
	testing.expect(t, jx.is_null(jx.get(evs[0], "file")))

	_, errs = run.format2_resolve(parse(t, `{"format": "monica/2", "output": {"file": "out.csv", "file_per_event": true, "events": [
		{"event": "daily", "file": "out.csv", "columns": ["Date"]},
		{"event": "crop", "file": "c.csv", "columns": ["Yield"]},
		{"event": "run", "file": "c.csv", "columns": ["Yield"]},
		{"event": 3, "columns": ["Yield"]}]}}`), "")
	for part in ([]string {
			`output.events[0].file: 'out.csv' is output.file's file too`,
			`output.events[2].file: 'c.csv' is output.events[1]'s file too`,
			`output.events[3].event: an event`,
		}) {
		testing.expectf(t, has_message(errs.errors, part), "missing error: %s in %v", part, errs.errors)
	}
	_, errs = run.format2_resolve(parse(t, `{"format": "monica/2", "output": {"file_per_event": true}}`), "")
	testing.expect(t, has_message(errs.errors, "output.file_per_event: the events' files are named after output.file"))
}

// The servers' requests: format 2 natively with custom_id/shared_id (kept by
// format2_resolve), the old env's customId/sharedId, and the --old-env policy.
@(test)
test_server_requests :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	f2 := parse(t, `{"format": "monica/2", "custom_id": {"run": 7}, "shared_id": "abc"}`)
	old := parse(t, `{"type": "Env", "customId": "c1", "sharedId": "s1"}`)

	resolved, errs := run.format2_resolve(f2, "")
	testing.expectf(t, !has_message(errs.errors, "custom_id") && !has_message(errs.errors, "shared_id"), "%v", errs.errors)
	testing.expect(t, jx.int_value_of(jx.get(jx.get(resolved, "custom_id"), "run")) == 7)
	testing.expect(t, jx.string_value_of(jx.get(resolved, "shared_id")) == "abc")

	testing.expect(t, run.is_run_request(f2) && run.is_run_request(old))
	testing.expect(t, !run.is_run_request(parse(t, `{"type": "finish"}`)))
	testing.expect(t, jx.int_value_of(jx.get(run.request_custom_id(f2), "run")) == 7)
	testing.expect(t, jx.string_value_of(run.request_custom_id(old)) == "c1")
	testing.expect(t, run.request_shared_id(f2) == "abc" && run.request_shared_id(old) == "s1")

	for policy in run.Old_Env_Policy {
		e := run.check_old_env(f2, policy)
		testing.expectf(t, len(e.errors) == 0 && len(e.warnings) == 0, "format 2 with %v", policy)
	}
	testing.expect(t, tl.success(run.check_old_env(old, .Accept)) && len(run.check_old_env(old, .Accept).warnings) == 0)
	testing.expect(t, tl.success(run.check_old_env(old, .Warn)) && has_message(run.check_old_env(old, .Warn).warnings, "deprecated"))
	testing.expect(t, has_message(run.check_old_env(old, .Reject).errors, "deprecated"))

	p, ok := run.old_env_policy_from_string("warn")
	testing.expect(t, ok && p == .Warn)
	_, ok = run.old_env_policy_from_string("maybe")
	testing.expect(t, !ok)
}

// Parameter sets by hash (run/set_cache.odin): the hash is tests/set_hash.py's,
// the cache drops the least recently used, a server request's sets by hash
// resolve to what was sent in full, unknown ones are listed.
@(test)
test_sets_by_hash :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator

	// the same hash as tests/set_hash.py (keys sorted, %.17g, the escapes)
	v := parse(t, `{"zeta": [1, 2.5, 0.1, -0.0, 1e300, 1234567890123], "alpha": {"unit": "°C d", "tab\tnl\n\u0001q\"b\\": true, "n": null}, "Beta": false, "ä": 3.0}`)
	h, text := run.set_hash(v)
	testing.expectf(t, h == "7725c4a94aa008d1c3ccc11273a40bfb1a3721ffc2fc8c4429565bcefa1d52b1", "%s\n%s", h, text)
	testing.expect(t, run.is_set_hash(h) && !run.is_set_hash("7725C4") && !run.is_set_hash(strings.to_upper(h)))

	// least recently used out
	{
		c := run.set_cache_make(3 * (64 + 64 + 10))
		hs: [4]string
		for i in 0 ..< 4 {
			hs[i], _ = run.set_hash(jx.Value(jx.Integer(i)))
		}
		run.set_cache_put(c, hs[0], "0123456789")
		run.set_cache_put(c, hs[1], "0123456789")
		run.set_cache_put(c, hs[2], "0123456789")
		_, ok := run.set_cache_get(c, hs[0]) // 0 used: 1 is the oldest
		testing.expect(t, ok)
		run.set_cache_put(c, hs[3], "0123456789")
		n, _ := run.set_cache_stats(c)
		testing.expect(t, n == 3)
		_, ok = run.set_cache_get(c, hs[1])
		testing.expect(t, !ok)
		for i in ([]int{0, 2, 3}) {
			_, ok = run.set_cache_get(c, hs[i])
			testing.expectf(t, ok, "%d kept", i)
		}
		// nothing kept with no budget
		c0 := run.set_cache_make(0)
		run.set_cache_put(c0, hs[0], "x")
		_, ok = run.set_cache_get(c0, hs[0])
		testing.expect(t, !ok)
	}

	sim_set := `{"use_secondary_yields": false}`
	profile := `[{"thickness": [0.3, "m"], "ka5_texture_class": "Sl2"}, {"thickness": [1.7, "m"], "ka5_texture_class": "Ls3"}]`
	h_sim, _ := run.set_hash(parse(t, sim_set))
	h_prof, _ := run.set_hash(parse(t, profile))
	cache := run.set_cache_make(1 << 20)
	part :: proc(env: jx.Value, a, b: string) -> string {
		return jx.dump(jx.get(jx.get(env, a), b))
	}

	// in full: resolved, and remembered
	full := parse(t, strings.concatenate({`{"format": "monica/2", "parameters": {"simulation": `, sim_set, `}, "site": {"soil_profile": `, profile, `}}`}))
	sets := run.Request_Sets{cache = cache}
	env1, _ := run.format2_resolve(full, "", context.allocator, &sets)
	testing.expect(t, len(sets.unknown) == 0)

	// by hash: the same
	by_hash := parse(t, strings.concatenate({`{"format": "monica/2", "parameters": {"simulation": {"sha256": "`, h_sim, `"}}, "site": {"soil_profile": {"sha256": "`, h_prof, `"}}}`}))
	sets = run.Request_Sets{cache = cache}
	env2, errs2 := run.format2_resolve(by_hash, "", context.allocator, &sets)
	testing.expectf(t, !has_message(errs2.errors, "sha256"), "%v", errs2.errors)
	testing.expect(t, part(env1, "parameters", "simulation") == part(env2, "parameters", "simulation"))
	testing.expect(t, part(env1, "site", "soil_profile") == part(env2, "site", "soil_profile"))
	testing.expect(t, jx.get(jx.get(env2, "site"), "soil_profile") != nil && len(jx.array_items(jx.get(jx.get(env2, "site"), "soil_profile"))) == 2)

	// by hash with an override
	over := parse(t, strings.concatenate({`{"format": "monica/2", "parameters": {"simulation": {"sha256": "`, h_sim, `", "override": {"use_secondary_yields": true}}}}`}))
	env3, _ := run.format2_resolve(over, "", context.allocator, &sets)
	testing.expect(t, jx.bool_value_of(jx.get(jx.get(jx.get(env3, "parameters"), "simulation"), "use_secondary_yields")))

	// unknown: listed once, an error naming it
	unknown := strings.repeat("0", 64)
	twice := parse(t, strings.concatenate({`{"format": "monica/2", "parameters": {"simulation": {"sha256": "`, unknown, `"}, "environment": {"sha256": "`, unknown, `"}}}`}))
	sets = run.Request_Sets{cache = cache}
	_, errs4 := run.format2_resolve(twice, "", context.allocator, &sets)
	testing.expect(t, len(sets.unknown) == 1 && sets.unknown[0] == unknown)
	testing.expectf(t, has_message(errs4.errors, "send it in full") && !has_message(errs4.errors, "must be a parameter set"), "%v", errs4.errors)

	// not a hash; no server
	_, errs5 := run.format2_resolve(parse(t, `{"format": "monica/2", "parameters": {"simulation": {"sha256": "abc"}}}`), "", context.allocator, &sets)
	testing.expect(t, has_message(errs5.errors, "64 lower case hex digits"))
	_, errs6 := run.format2_resolve(by_hash, "")
	testing.expect(t, has_message(errs6.errors, "for a server's requests"))
}

// A parameter set left out of a format 2 document is nothing read: the
// struct's defaults, which are general/*.json (general_defaults_test.odin);
// the converter leaves a set the old files didn't have out too.
@(test)
test_left_out_sets :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	env, errs := run.format2_resolve(parse(t, `{"format": "monica/2",
		"parameters": {"soil_moisture": {"max_percolation_rate": 9}}}`), "")
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	ps := jx.get(env, "parameters")
	testing.expect_value(t, len(jx.object_items(ps)), 1)
	testing.expect_value(t, jx.int_value_of(jx.get_path(ps, "soil_moisture", "max_percolation_rate")), 9)
	cpp := p.make_central_parameter_provider(context.allocator)
	testing.expect_value(t, cpp.env_params.leaching_depth, 1.6) // general/environment.json
	testing.expect_value(t, cpp.soil_transport_mod_params.dispersion_length, 0.049)

	doc, cerrs := run.old_to_format2(parse(t, `{}`), parse(t, `{}`), parse(t, `{"SoilMoistureParameters": {"MaxPercolationRate": 9}}`))
	testing.expectf(t, tl.success(cerrs), "%v", cerrs.errors)
	cps := jx.get(doc, "parameters")
	for k in ([]string{"crop_module", "environment", "soil_organic", "soil_temperature", "soil_transport"}) {
		testing.expectf(t, jx.is_null(jx.get(cps, k)), "converted parameters.%s: %v", k, jx.get(cps, k))
	}
}

// v is [x, unit]
@(private = "file")
value_with_unit :: proc(v: jx.Value, x: f64, unit: string) -> bool {
	arr, ok := v.(jx.Array)
	return ok && len(arr) == 2 && jx.is_number(arr[0]) && jx.number_value(arr[0]) == x && jx.string_value_of(arr[1]) == unit
}

// The true/false keys' names (docs/CONVENTIONS.md §2): today's format 2 names are
// old names now, read with a warning; a negative old name's value is inverted.
@(test)
test_boolean_renames :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	doc := parse(t, `{"format": "monica/2", "parameters": {
		"simulation": {"frost_kill_on": false, "nitrogen_response_on": false},
		"crop_module": {"disable_daily_root_biomass_to_soil": true, "enable_vernalization_factor_fix": true},
		"soil_moisture": {"texture_kr": true}}}`)
	env, errs := run.format2_resolve(doc, "")
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	testing.expectf(t, has_message(errs.warnings, "frost_kill_on"), "%v", errs.warnings)
	sim := jx.get_path(env, "parameters", "simulation")
	testing.expect(t, jx.is_bool(jx.get(sim, "use_frost_kill")) && !jx.bool_value_of(jx.get(sim, "use_frost_kill")))
	testing.expect(t, jx.is_bool(jx.get(sim, "use_nitrogen_response")) && !jx.bool_value_of(jx.get(sim, "use_nitrogen_response")))
	cm := jx.get_path(env, "parameters", "crop_module")
	testing.expect(t, jx.is_bool(jx.get(cm, "use_daily_root_biomass_to_soil")) && !jx.bool_value_of(jx.get(cm, "use_daily_root_biomass_to_soil")))
	testing.expect(t, jx.bool_value_of(jx.get(cm, "use_vernalization_factor_fix")))
	testing.expect(t, jx.bool_value_of(jx.get_path(env, "parameters", "soil_moisture", "use_texture_kr")))

	// the C++ names (today's files) through the merge
	cmp := p.make_crop_module_parameters(context.allocator)
	testing.expect(t, cmp.use_daily_root_biomass_to_soil) // the default
	p.crop_module_parameters_merge(&cmp, nm.to_new(.Crop_Module, parse(t, `{"__disable_daily_root_biomass_to_soil__": true}`)))
	testing.expect(t, !cmp.use_daily_root_biomass_to_soil)
	p.crop_module_parameters_merge(&cmp, nm.to_new(.Crop_Module, parse(t, `{"__disable_daily_root_biomass_to_soil__": false}`)))
	testing.expect(t, cmp.use_daily_root_biomass_to_soil)
}

// A relative include_base_path is relative to the document; an include path
// that starts with ${VAR} isn't put after include_base_path.
@(test)
test_include_paths :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	a := context.allocator
	fert_of :: proc(env: jx.Value) -> jx.Value {
		ws := jx.array_items(jx.get(jx.array_items(jx.get(env, "rotation"))[0], "worksteps"))
		return jx.get(ws[0], "fertilizer")
	}
	doc := parse(t, `{"format": "monica/2", "include_base_path": "format2_params/",
		"library": {"mineral_fertilizers": {"AN": {"include": "mineral-fertilisers/AN.json"}}},
		"rotation": [{"worksteps": [{"date": "1991-04-01", "type": "MineralFertilization", "fertilizer": "AN", "amount": 40}]}]}`)
	env, errs := run.format2_resolve(doc, "tests/") // the document in tests/
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	testing.expect(t, jx.is_object(fert_of(env)))

	cwd, _ := os.get_working_directory(a)
	os.set_env("MONICA_TEST_INCLUDE_PATHS", strings.concatenate({cwd, "/tests/format2_params"}, a))
	doc2 := parse(t, `{"format": "monica/2", "include_base_path": "/nonexistent/",
		"library": {"mineral_fertilizers": {"AN": {"include": "${MONICA_TEST_INCLUDE_PATHS}/mineral-fertilisers/AN.json"}}},
		"rotation": [{"worksteps": [{"date": "1991-04-01", "type": "MineralFertilization", "fertilizer": "AN", "amount": 40}]}]}`)
	env2, errs2 := run.format2_resolve(doc2, "")
	testing.expectf(t, tl.success(errs2), "%v", errs2.errors)
	testing.expect(t, jx.is_object(fert_of(env2)))

	// the directories' names before MONICA 4 (the documents above) and today's
	// both find the files
	doc3 := parse(t, `{"format": "monica/2", "include_base_path": "format2_params/",
		"library": {"mineral_fertilizers": {"AN": {"include": "mineral-fertilizers/AN.json"}}},
		"rotation": [{"worksteps": [{"date": "1991-04-01", "type": "MineralFertilization", "fertilizer": "AN", "amount": 40}]}]}`)
	env3, errs3 := run.format2_resolve(doc3, "tests/")
	testing.expectf(t, tl.success(errs3), "%v", errs3.errors)
	testing.expect(t, jx.is_object(fert_of(env3)))
	alt, is_old, ok := run.renamed_parameter_path("p/mineral-fertilisers/AN.json", a)
	testing.expect(t, ok && is_old && alt == "p/mineral-fertilizers/AN.json")
	alt, is_old, ok = run.renamed_parameter_path("p/organic-fertilizers/CAM.json", a)
	testing.expect(t, ok && !is_old && alt == "p/organic-fertilisers/CAM.json")
}

// A number as text where the unit goes is an old value kept as a comment
// (monica-parameters 185f5ac): MONICA reads the first, the converter keeps
// the old one as x-<name>_before.
@(test)
test_convert_old_value_comment :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	set, errs := run.convert_parameter_set(
		parse(t, `{"CN_Ratio_AOM_Fast": [0, "80", "C to N ratio of the rapidly decomposing AOM pool"], "CN_Ratio_AOM_Slow": [100, "", "..."]}`),
		.Crop_Residue, "test", context.temp_allocator,
	)
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	testing.expectf(t, jx.number_value(jx.get(set, "cn_ratio_aom_fast")) == 0 && jx.is_number(jx.get(set, "cn_ratio_aom_fast")), "%v", set)
	testing.expectf(t, jx.number_value(jx.get(set, "x-cn_ratio_aom_fast_before")) == 80, "%v", set)
	testing.expectf(t, jx.number_value(jx.get(set, "cn_ratio_aom_slow")) == 100, "%v", set)
	testing.expectf(t, jx.is_null(jx.get(set, "x-cn_ratio_aom_slow_before")), "%v", set)
}

// An included set's keys MONICA doesn't read: a warning each, with the
// closest name (x-*, "type", "id", "metadata" silently); a species file as
// the cultivar: one warning that says so.
@(test)
test_included_set_unread_keys :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	a := context.temp_allocator
	cwd, _ := os.get_working_directory(a)
	// into a JSON string: Windows' backslashes would be escapes
	cwd, _ = strings.replace_all(cwd, "\\", "/", a)
	resolve :: proc(t: ^testing.T, base, cultivar: string) -> tl.Errors {
		doc := parse(t, strings.concatenate({`{"format": "monica/2", "include_base_path": "`, base, `/tests/format2_params/",
			"library": {"crops": {"WW": {"species": {"include": "crops/wheat.json"}, "cultivar": {"include": "`, cultivar, `"},
				"residue": {"include": "crop-residues/wheat.json"}}}},
			"rotations": [{"rotation": [{"worksteps": [{"date": "0000-09-25", "type": "Sowing", "crop": "WW"}]}]}]}`}, context.temp_allocator))
		_, errs := run.format2_resolve(doc, "")
		return errs
	}
	errs := resolve(t, cwd, "crops/wheat/typo.json")
	testing.expectf(t, tl.success(errs), "%v", errs.errors)
	testing.expect_value(t, len(errs.warnings), 1)
	if len(errs.warnings) == 1 {
		w := errs.warnings[0]
		testing.expectf(t, strings.contains(w, "library.crops.WW.cultivar") && strings.contains(w, "typo.json"), "%s", w)
		testing.expectf(t, strings.contains(w, "'max_assimilation_ratee' isn't read by MONICA - ignored - did you mean 'max_assimilation_rate'?"), "%s", w)
	}

	errs = resolve(t, cwd, "crops/wheat.json")
	testing.expect_value(t, len(errs.warnings), 1)
	if len(errs.warnings) == 1 {
		testing.expectf(t, strings.contains(errs.warnings[0], "they are species parameters: is it a species file?"), "%s", errs.warnings[0])
	}
}

// Per stage and per organ arrays shorter than the species has stages and
// organs: errors (MONICA would crash on them), longer ones are fine.
@(test)
test_crop_parameters_check :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	a := context.temp_allocator
	species := parse(t, `{"name": "wheat", "base_temperature": [0, 1, 1], "organ_growth_respiration": [0.4],
		"organ_maintenance_respiration": [0.01], "initial_organ_biomass": [50], "aboveground_organ": [true],
		"storage_organ": [true], "stage_max_root_n_concentration": [0.02, 0.02, 0.02],
		"critical_oxygen_content": [0.08, 0.08, 0.08]}`)
	cultivar := parse(t, `{"name": "ww", "stage_temperature_sum": [100, 500, 300, 20], "base_daylength": [0, 0, 0],
		"optimum_temperature": [30, 30, 30], "daylength_requirement": [0, 0, 0], "drought_stress_threshold": [1, 1, 1],
		"specific_leaf_area": [0.002, 0.002, 0.002], "stage_kc_factor": [0.4, 1, 1], "vernalization_requirement": [0, 0, 0],
		"assimilate_partitioning_coeff": [[1], [1], [1]], "organ_senescence_rate": [[0], [0], [0]]}`)
	check :: proc(species, cultivar: jx.Value) -> [dynamic]string {
		cp := p.make_crop_parameters()
		p.crop_parameters_merge_sj_cj(&cp, species, cultivar)
		return p.crop_parameters_check(&cp, context.temp_allocator)
	}
	errs := check(species, cultivar)
	testing.expectf(t, len(errs) == 0, "%v", errs)

	// a cultivar with a stage less
	short := jx.clone(cultivar, a)
	if o, ok := short.(jx.Object); ok {
		jx.obj_set(&o, "stage_kc_factor", parse(t, `[0.4, 1]`), a)
		jx.obj_set(&o, "organ_senescence_rate", parse(t, `[[0], [0]]`), a)
		short = jx.Value(o)
	}
	errs = check(species, short)
	testing.expect_value(t, len(errs), 1)
	if len(errs) == 1 {
		testing.expectf(t, strings.contains(errs[0], "fewer values than the species' 3 stages: stage_kc_factor (2), organ_senescence_rate (2) - a cultivar of this species?"), "%s", errs[0])
	}

	// the species file as the cultivar
	errs = check(species, species)
	testing.expect_value(t, len(errs), 1)
	if len(errs) == 1 {
		testing.expectf(t, strings.contains(errs[0], "is it a cultivar file?"), "%s", errs[0])
	}
}
