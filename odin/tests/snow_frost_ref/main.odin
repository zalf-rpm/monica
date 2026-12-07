// Odin side of the phase 4 snow-component/frost-component differential test.
//
// Must emit byte-identical output to odin/tests/cpp_ref/snow_frost_ref_main.cpp
// - see that file's header comment for the rationale. Constructs SnowComponent/
// FrostComponent directly the way initializeFromParams (soilmoisture.cpp:88-92)
// does, since Soil_Moisture itself isn't ported yet.
// Run odin/tests/cpp_ref/run_snow_frost.sh to build both and diff them.
package snow_frost_ref

import core "../../monica/core"
import p "../../monica/params"
import mrun "../../monica/run"
import tr "../../monica/trace"
import clim "../../support/climate"
import jx "../../support/jsonx"
import tl "../../support/tools"
import "core:bufio"
import "core:fmt"
import "core:io"
import "core:os"
import "core:strconv"
import "core:strings"

main :: proc() {
	args := os.args
	if len(args) < 4 {
		fmt.eprintln("usage: snow_frost_ref <pathToSimJson> <pathToClimateCsv> <numDays>")
		os.exit(2)
	}
	path_to_sim_json := args[1]
	path_to_climate_csv := args[2]
	num_days, _ := strconv.parse_int(args[3])

	arena: jx.Arena
	if !jx.arena_init(&arena) {
		fmt.eprintln("arena init failed")
		os.exit(1)
	}
	defer jx.arena_destroy(&arena)
	a := jx.arena_allocator(&arena)

	// --- build CentralParameterProvider, exactly like central_params_ref ---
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

	// --- build SoilColumn, then SnowComponent/FrostComponent exactly like
	// initializeFromParams (soilmoisture.cpp:88-92) ---
	sc := core.make_soil_column(
		cpp.sim_params.layer_thickness,
		cpp.soil_organic_mod_params.max_mineralization_depth,
		cpp.site_params.soil_parameters[:],
		a,
	)

	snow: core.Snow_Component
	core.initialize_snow_component(&snow, &sc, &cpp.soil_moisture_mod_params)
	frost: core.Frost_Component
	core.initialize_frost_component(
		&frost,
		&sc,
		cpp.soil_moisture_mod_params.hydraulic_conductivity_reduction,
		cpp.env_params.time_step,
		a,
	)

	// --- climate ---
	copts := clim.make_csv_via_header_options()
	_ = clim.csv_via_header_options_merge(
		&copts,
		jx.obj(a, {"no-of-climate-file-header-lines", jx.i(2)}, {"csv-separator", jx.s(",", a)}),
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
	if num_days > 0 && int(num_days) < n {
		n = int(num_days)
	}

	// buffered: a multi-year daily trace is millions of lines
	bw: bufio.Writer
	bufio.writer_init(&bw, os.to_stream(os.stdout), 1 << 16, a)
	defer bufio.writer_flush(&bw)
	w := bufio.writer_to_stream(&bw)

	t := tr.make_tracer(w, a)
	defer tr.destroy_tracer(&t)

	for day in 0 ..< n {
		tavg := clim.data_accessor_data_for_timestep(&da, .tavg, day)
		precip := clim.data_accessor_data_for_timestep(&da, .precip, day)

		core.calc_snow_layer(&snow, tavg, precip)
		core.calc_soil_frost(&frost, tavg, snow.snow_depth)

		tr.set_day(&t, day)
		tr.dump(&t, "snowComponent", snow)
		tr.dump(&t, "frostComponent", frost)
		free_all(context.temp_allocator)
	}

	_ = io.Writer{}
}
