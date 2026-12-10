// Odin side of the phase 5 checkpoint 3 (phenology + canopy geometry)
// differential test.
//
// Must emit byte-identical output to
// odin/tests/cpp_ref/crop_module_phenology_ref_main.cpp - see that file's
// header comment for the two-scenario rationale and the step()-excerpt this
// driver replicates.
// Run odin/tests/cpp_ref/run_crop_module_phenology.sh to build both and diff them.
package crop_module_phenology_ref

import core "../../monica/core"
import p "../../monica/params"
import mrun "../../monica/run"
import tr "../../monica/trace"
import clim "../../support/climate"
import d "../../support/date"
import jx "../../support/jsonx"
import tl "../../support/tools"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"


@(private)
jn :: proc(path, name: string) -> string {
	return fmt.tprintf("%s.%s", path, name)
}

dump_crop_module_phenology :: proc(t: ^tr.Tracer, path: string, cm: ^core.Crop_Module) {
	tr.dump(t, jn(path, "vc_Declination"), cm.declination)
	tr.dump(t, jn(path, "vc_AstronomicDayLenght"), cm.astronomic_day_length)
	tr.dump(t, jn(path, "vc_EffectiveDayLength"), cm.effective_day_length)
	tr.dump(t, jn(path, "vc_PhotoperiodicDaylength"), cm.photoperiodic_day_length)
	tr.dump(t, jn(path, "vc_PhotActRadiationMean"), cm.mean_par)
	tr.dump(t, jn(path, "vc_ClearDayRadiation"), cm.clear_day_radiation)
	tr.dump(t, jn(path, "vc_OvercastDayRadiation"), cm.overcast_day_radiation)
	tr.dump(t, jn(path, "vc_ExtraterrestrialRadiation"), cm.extraterrestrial_radiation)
	tr.dump(t, jn(path, "vc_GlobalRadiation"), cm.global_radiation)

	tr.dump(t, jn(path, "vc_OxygenDeficit"), cm.oxygen_deficit)
	tr.dump(t, jn(path, "vc_TimeUnderAnoxia"), cm.time_under_anoxia)

	tr.dump(t, jn(path, "vc_DevelopmentalStage"), cm.developmental_stage)
	tr.dump(t, jn(path, "vc_CurrentTemperatureSum"), cm.current_temperature_sum)
	tr.dump(t, jn(path, "vc_CurrentTotalTemperatureSum"), cm.current_total_temperature_sum)
	tr.dump(t, jn(path, "vc_ErrorStatus"), cm.error_status)
	tr.dump(t, jn(path, "vc_ErrorMessage"), cm.error_message)
	tr.dump(t, jn(path, "vc_GrowthCycleEnded"), cm.growth_cycle_ended)
	tr.dump(t, jn(path, "noOfOrgans"), cm.no_of_organs)
	tr.dump(t, jn(path, "noOfDevStages"), cm.number_of_developmental_stages)
	tr.dump(
		t,
		jn(path, "cropParams.cultivarParams.pc_CultivarId"),
		cm.crop_params.cultivar_params.name,
	)

	tr.dump(t, jn(path, "vc_AnthesisDay"), cm.anthesis_day)
	tr.dump(t, jn(path, "vc_MaturityDay"), cm.maturity_day)
	tr.dump(t, jn(path, "vc_MaturityReached"), cm.maturity_reached)

	tr.dump(t, jn(path, "vc_DaylengthFactor"), cm.day_length_factor)

	tr.dump(t, jn(path, "vc_VernalisationFactor"), cm.vernalization_factor)
	tr.dump(t, jn(path, "vc_VernalisationDays"), cm.vernalization_days)

	tr.dump(t, jn(path, "vc_RelativeTotalDevelopment"), cm.relative_total_development)

	tr.dump(t, jn(path, "vc_KcFactor"), cm.kc_factor)

	tr.dump(t, jn(path, "vc_CropHeight"), cm.crop_height)
	tr.dump(t, jn(path, "vc_CropDiameter"), cm.crop_diameter)

	tr.dump(t, jn(path, "vc_LeafAreaIndex"), cm.leaf_area_index)
	tr.dump(t, jn(path, "vc_GreenAreaIndex"), cm.green_area_index)

	tr.dump(t, jn(path, "vc_SoilCoverage"), cm.soil_coverage)
}

// Replicates just the step()-body excerpt this checkpoint needs, for one day.
// Matches step()'s call order exactly, minus everything not yet ported - see
// crop_module_phenology_ref_main.cpp's phenology_day_step.
phenology_day_step :: proc(
	cm: ^core.Crop_Module,
	mean_air_temperature, global_radiation, sunshine_hours: f64,
	current_date: d.Date,
	julian_day_override: int = -1,
) {
	base_daylength := cm.crop_params.cultivar_params.base_daylength
	critical_oxygen_content := cm.crop_params.species_params.critical_oxygen_content
	daylength_requirement := cm.crop_params.cultivar_params.daylength_requirement
	max_crop_height := cm.crop_params.cultivar_params.max_crop_height
	perennial := cm.crop_params.cultivar_params.is_perennial_crop
	specific_leaf_area := cm.crop_params.cultivar_params.specific_leaf_area
	stage_kc_factor := cm.crop_params.cultivar_params.stage_kc_factor
	stage_temperature_sum := cm.crop_params.cultivar_params.stage_temperature_sum
	vernalisation_requirement := cm.crop_params.cultivar_params.vernalization_requirement
	species_ps := &cm.crop_params.species_params

	julian_day := julian_day_override >= 0 ? julian_day_override : int(d.julian_day(current_date))

	cm.radiation = core.crop_radiation({f64(julian_day), cm.site_params.latitude, global_radiation, sunshine_hours})

	core.stress_oxygen_deficiency(&cm.stress, {critical_oxygen_content = critical_oxygen_content[cm.developmental_stage], developmental_stage = cm.developmental_stage, rooting_layers = cm.rooting_layers, time_under_anoxia_threshold = cm.mod_params.time_under_anoxia_threshold[:], time_step = cm.time_step, soil_layers = cm.soil_column.layers[:]})

	old_developmental_stage := cm.developmental_stage

	// start accumulating temperature sums only after dormancy
	if !d.is_valid(cm.perennial_crop_dormancy_period_end_date) {
		if species_ps.dormancy_end_doy == 0 {
			cm.perennial_crop_dormancy_period_end_date = current_date
		} else {
			cm.perennial_crop_dormancy_period_end_date = d.add(
				d.make_date(
					1,
					1,
					u16(d.year(current_date)),
					false,
					false,
					d.DEFAULT_USE_LEAP_YEARS,
				),
				u64(species_ps.dormancy_end_doy - 1),
			)
		}
	}
	if !perennial || d.ge(current_date, cm.perennial_crop_dormancy_period_end_date) {
		{
			reset_perennial, irregular := core.phenology_development(
				&cm.phenology,
				&cm.crop_params,
				core.phenology_in(cm, mean_air_temperature, current_date, cm.transpiration_deficit, cm.crop_n_reduction, cm.day_length_factor, cm.vernalization_factor),
			)
			if irregular {cm.error_status = true; cm.error_message = "irregular developmental stage"}
			if reset_perennial {
				core.fc_update_crop_parameters_for_perennial(cm)
				core.phenology_reset_perennial(&cm.phenology, &cm.crop_params, cm.number_of_developmental_stages, current_date)
			}
		}
	}

	if core.is_anthesis_day(cm, old_developmental_stage, cm.developmental_stage) {
		cm.anthesis_day = julian_day
	} else if core.is_maturity_day(cm, old_developmental_stage, cm.developmental_stage) {
		cm.maturity_day = julian_day
		cm.maturity_reached = true
	}

	cm.day_length_factor = core.crop_daylength_factor({daylength_requirement = daylength_requirement[cm.developmental_stage], base_daylength = base_daylength[cm.developmental_stage], effective_day_length = cm.effective_day_length, photoperiodic_day_length = cm.photoperiodic_day_length})

	cm.vernalization_factor, cm.vernalization_days = core.crop_vernalisation_factor({mean_air_temperature = mean_air_temperature, vernalization_requirement = vernalisation_requirement[cm.developmental_stage], vernalization_days = cm.vernalization_days, time_step = cm.time_step, enable_fix = core.vernalisation_factor_fix_enabled(cm)})

	if cm.total_temperature_sum == 0.0 {
		cm.relative_total_development = 0.0
	} else {
		cm.relative_total_development = cm.current_total_temperature_sum / cm.total_temperature_sum
	}

	core.canopy_kc_factor(
		&cm.canopy,
		&cm.crop_params,
		{cm.developmental_stage, cm.current_temperature_sum[:], cm.site_params.kc_factor_before_emergence},
	)

	if cm.developmental_stage > 0 {
		max_crop_height := max_crop_height

		core.canopy_growth(
			&cm.canopy,
			&cm.crop_params,
			{
				developmental_stage = cm.developmental_stage,
				mean_air_temperature = mean_air_temperature,
				max_crop_height = max_crop_height,
				current_total_temperature_sum = cm.current_total_temperature_sum,
				current_temperature_sum = cm.current_temperature_sum[:],
				leaf_growth_increment = cm.organ_growth_increment[core.Organ_Leaf],
				leaf_senescence_increment = cm.organ_senescence_increment[core.Organ_Leaf],
				use_temperature_response_of_leaf_expansion = cm.mod_params.use_temperature_response_of_leaf_expansion,
				time_step = cm.time_step,
			},
		)
	}

	cm.no_of_crop_steps += 1
}

main :: proc() {
	args := os.args
	if len(args) < 4 {
		fmt.eprintln(
			"usage: crop_module_phenology_ref <pathToSimJson> <pathToClimateCsv> <numDaysA>",
		)
		os.exit(2)
	}
	path_to_sim_json := args[1]
	path_to_climate_csv := args[2]
	num_days_a, _ := strconv.parse_int(args[3])

	arena: jx.Arena
	if !jx.arena_init(&arena) {
		fmt.eprintln("arena init failed")
		os.exit(1)
	}
	defer jx.arena_destroy(&arena)
	a := jx.arena_allocator(&arena)

	// --- build CentralParameterProvider, exactly like crop_module_ref/main.odin ---
	path_of_sim_json, _ := tl.split_path_to_file(path_to_sim_json, a)

	simr := jx.read_and_parse_json_file(path_to_sim_json, a)
	if tl.failure(simr.errs) {
		tl.print_possible_errors(simr.errs)
		os.exit(1)
	}

	simm := make(jx.Object, 0, a)
	for _m in jx.object_items(simr.result) {
		k, v := _m.key, _m.value
		jx.obj_set(&simm, k, v, a)
	}
	jx.obj_set(&simm, "sim.json", jx.Value(jx.String(strings.clone(path_to_sim_json, a))), a)

	fixup :: proc(m: ^jx.Object, key: string, base: string, a: jx.Allocator) {
		pth := jx.string_value_of(jx.get(jx.Value(m^), key))
		if !tl.is_absolute_path(pth) {
			jx.obj_set(m, key, jx.Value(jx.String(strings.concatenate({base, pth}, a))), a)
		}
	}
	fixup(&simm, "crop.json", path_of_sim_json, a)
	fixup(&simm, "site.json", path_of_sim_json, a)
	fixup(&simm, "climate.csv", path_of_sim_json, a)

	sim_v := jx.Value(simm)

	cropr := jx.read_and_parse_json_file(jx.string_value(sim_v, "crop.json"), a)
	tl.print_possible_errors(cropr.errs)
	siter := jx.read_and_parse_json_file(jx.string_value(sim_v, "site.json"), a)
	tl.print_possible_errors(siter.errs)

	env := mrun.create_env_json_from_json_objects(cropr.result, siter.result, sim_v, a)
	env_params := jx.get(env, "params")

	path_to_soil_dir := tl.fix_system_separator(
		tl.replace_env_vars("${MONICA_PARAMETERS}/soil/", a),
		a,
	)

	cpp := p.make_central_parameter_provider(a)
	_ = p.central_parameter_provider_merge(&cpp, env_params, path_to_soil_dir, a)

	sc := core.make_soil_column(
		cpp.sim_params.layer_thickness,
		cpp.soil_organic_mod_params.max_mineralization_depth,
		cpp.site_params.soil_parameters[:],
		a,
	)

	monica_parameters_dir := tl.fix_system_separator(
		tl.replace_env_vars("${MONICA_PARAMETERS}", a),
		a,
	)

	load :: proc(dir, name: string, a: jx.Allocator) -> jx.Value {
		path := strings.concatenate({dir, "/", name}, a)
		r := jx.read_and_parse_json_file(path, a)
		if tl.failure(r.errs) {
			tl.print_possible_errors(r.errs)
			return jx.Value{}
		}
		return r.result
	}

	wheat_crop_params := p.make_crop_parameters()
	_ = p.crop_parameters_merge_sj_cj(
		&wheat_crop_params,
		load(monica_parameters_dir, "crops/wheat.json", a),
		load(monica_parameters_dir, "crops/wheat/winter-wheat.json", a),
	)

	wheat_residue_params: p.Crop_Residue_Parameters
	_ = p.crop_residue_parameters_merge(
		&wheat_residue_params,
		load(monica_parameters_dir, "crop-residues/wheat.json", a),
	)

	t := tr.make_tracer(os.to_stream(os.stdout), a)
	defer tr.destroy_tracer(&t)

	// === Scenario A: real wheat, real climate, started past germination ===
	{
		cm := core.make_crop_module(
			&sc,
			&wheat_crop_params,
			&wheat_residue_params,
			&cpp.site_params,
			&cpp.crop_params,
			&cpp.sim_params,
			nil,
			a,
		)
		core.set_stage(&cm, 1)

		copts := clim.make_csv_via_header_options()
		_ = clim.csv_via_header_options_merge(
			&copts,
			jx.obj(
				a,
				{"no-of-climate-file-header-lines", jx.i(2)},
				{"csv-separator", jx.s(",", a)},
			),
			a,
		)
		clim_res := clim.read_climate_data_from_csv_file_via_headers(
			path_to_climate_csv,
			copts,
			true,
			a,
		)
		if tl.failure(clim_res.errs) {
			tl.print_possible_errors(clim_res.errs)
			os.exit(1)
		}
		da := clim_res.result

		n := clim.data_accessor_no_of_steps_possible(&da)
		num_days_a_int := int(num_days_a)
		if num_days_a_int > 0 && num_days_a_int < n {
			n = num_days_a_int
		}

		for day in 0 ..< n {
			tavg := clim.data_accessor_data_for_timestep(&da, .tavg, day)
			globrad := clim.data_accessor_data_for_timestep(&da, .globrad, day)
			current_date := clim.data_accessor_date_for_step(&da, day)

			phenology_day_step(&cm, tavg, globrad, 0.0, current_date)

			tr.set_day(&t, day)
			dump_crop_module_phenology(&t, "cropModuleA", &cm)
			free_all(context.temp_allocator)
		}
	}

	// === Scenario B: synthetic perennial/short-day/WangEngel/germination ===
	{
		synth_crop_params := wheat_crop_params
		synth_crop_params.cultivar_params.is_perennial_crop = true
		synth_crop_params.cultivar_params.min_development_temperature_wang_engel = 0.0
		synth_crop_params.cultivar_params.opt_development_temperature_wang_engel = 20.0
		synth_crop_params.cultivar_params.max_development_temperature_wang_engel = 35.0
		synth_crop_params.use_vernalization_factor_fix = false
		synth_crop_params.species_params.dormancy_start_doy = 6
		synth_crop_params.species_params.dormancy_end_doy = 3
		synth_crop_params.cultivar_params.stage_temperature_sum = make(
			[dynamic]f64,
			len(wheat_crop_params.cultivar_params.stage_temperature_sum),
			a,
		)
		for v, i in wheat_crop_params.cultivar_params.stage_temperature_sum {
			synth_crop_params.cultivar_params.stage_temperature_sum[i] = min(v, 5.0)
		}
		synth_crop_params.cultivar_params.daylength_requirement = make(
			[dynamic]f64,
			len(wheat_crop_params.cultivar_params.daylength_requirement),
			a,
		)
		for v, i in wheat_crop_params.cultivar_params.daylength_requirement {
			synth_crop_params.cultivar_params.daylength_requirement[i] = -abs(v) - 1.0
		}

		perennial_next_season := synth_crop_params
		perennial_next_season.cultivar_params.name = "synthetic-next-season"

		synth_crop_mod_params := cpp.crop_params
		synth_crop_mod_params.use_wang_engel_temperature_response_in_phenology = true
		synth_crop_mod_params.use_vernalization_factor_fix = true

		cm := core.make_crop_module(
			&sc,
			&synth_crop_params,
			&wheat_residue_params,
			&cpp.site_params,
			&synth_crop_mod_params,
			&cpp.sim_params,
			nil,
			a,
		)
		perennial_next_season_ptr := new(p.Crop_Parameters, a)
		perennial_next_season_ptr^ = perennial_next_season
		cm.perennial_crop_params = perennial_next_season_ptr
		cm.crop_params.cultivar_params.name = "synthetic-season-1"

		Day :: struct {
			mean_air_temperature, global_radiation, sunshine_hours: f64,
			julian_day:                                             int,
		}
		days := []Day {
			{-2.0, 8.0, 0.0, 1},
			{-1.0, 8.0, 0.0, 2},
			{0.0, 0.0, 6.0, 3},
			{5.0, 10.0, 0.0, 4},
			{10.0, 12.0, 0.0, 5},
			{15.0, 14.0, 0.0, 6},
			{16.0, 14.0, 0.0, 7},
			{17.0, 15.0, 0.0, 8},
			{18.0, 15.0, 0.0, 9},
			{19.0, 16.0, 0.0, 10},
			{20.0, 16.0, 0.0, 11},
			{21.0, 17.0, 0.0, 12},
			{22.0, 17.0, 0.0, 13},
			{20.0, 16.0, 0.0, 14},
			{18.0, 15.0, 0.0, 15},
			{16.0, 14.0, 0.0, 16},
			{14.0, 13.0, 0.0, 17},
			{12.0, 12.0, 0.0, 18},
			{10.0, 11.0, 0.0, 19},
			{8.0, 10.0, 0.0, 20},
		}

		for day_data, day in days {
			// rises above pc_BaseTemperature[0]=0 partway through
			cm.soil_column.layers[0].temperature = -3.0 + f64(day)

			current_date := d.make_date(u8(day_data.julian_day), 1, 2000, false, false, true)
			phenology_day_step(
				&cm,
				day_data.mean_air_temperature,
				day_data.global_radiation,
				day_data.sunshine_hours,
				current_date,
				day_data.julian_day,
			)

			tr.set_day(&t, day)
			dump_crop_module_phenology(&t, "cropModuleB", &cm)
			free_all(context.temp_allocator)
		}
	}
}
