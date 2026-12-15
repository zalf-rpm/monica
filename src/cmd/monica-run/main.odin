// The monica-run CLI, ported from run/monica-run-main.cpp of the C++
// MONICA 3.
//
// Not ported (see also run_monica.odin's header comment): Cap'n
// Proto/ZeroMQ RPC (kj::setupAsyncIo, ConnectionManager, sturdy-ref
// soil-profile/climate-timeseries/intercropping connections - -icrsr/-icwsr
// and the whole "check if there were sturdy refs to time-series" block), the
// Cap'n Proto intercropping (isAsyncIC) and -o2/--path-to-output-file2 (the
// intercrop's output file is its output section's: run_monica_ic,
// write_run_output), and the getCapillaryRiseRate closure
// wiring (already baked directly into soil_moisture.odin's
// read_capillary_rise_rates, no per-run wiring needed - same "closure
// becomes a package-level lookup" pattern already used for
// calculateAndSetPwpFcSatFunctions in central_parameter_provider_merge).
//
// activateDebug (the C++ global controlling debug()<<... output) is not
// ported: nothing in this port's call graph reads it - see monica_model.odin
// and run_monica.odin, neither of which carry a debug-trace facility.
package main

import version "../../monica/version"
import "core:bufio"
import "core:fmt"
import "core:io"
import "core:os"
import "core:slice"
import "core:strings"
import mcapnp "../../monica/capnp"
import mio "../../monica/io"
import run "../../monica/run"
import jx "../../support/jsonx"
import tl "../../support/tools"

APP_NAME :: "monica-run"
VERSION :: version.VERSION

print_help :: proc() {
	fmt.printfln("%s [options] path-to-sim-json", APP_NAME)
	fmt.println()
	fmt.println("options:")
	fmt.println()
	fmt.println(" -h   | --help ... this help output")
	fmt.printfln(" -v   | --version ... outputs %s version", APP_NAME)
	fmt.println()
	fmt.println(" -d   | --debug ... show debug outputs")
	fmt.println(
		" -sd  | --start-date ISO-DATE (default: start of given climate data) ... date in iso-date-format yyyy-mm-dd",
	)
	fmt.println(
		" -ed  | --end-date ISO-DATE (default: end of given climate data) ... date in iso-date-format yyyy-mm-dd",
	)
	fmt.println(" -m   | --write-multiple-output-files ... (old) a file per event - \"file_per_event\": true in the output section")
	fmt.println(" -op  | --path-to-output DIRECTORY (default: .) ... path to output directory")
	fmt.println(" -o   | --path-to-output-file FILE ... path to output file")
	fmt.println(" -c   | --path-to-crop FILE (default: ./crop.json) ... path to crop.json file")
	fmt.println(" -s   | --path-to-site FILE (default: ./site.json) ... path to site.json file")
	fmt.println(" -w   | --path-to-climate FILE (default: ./climate.csv) ... path to climate.csv")
	fmt.println(" -r   | --resolved FILE ... write the env MONICA would run (everything resolved, command line applied) to FILE and stop")
	fmt.println("      --convert FILE ... write the sim.json (with its crop.json and site.json) as one format 2 document (docs/format2/README.md) to FILE and stop")
	fmt.println("      --schema FILE ... write the JSON Schema of format 2 (for editors) to FILE and stop")
	fmt.println("      --reference FILE ... write the reference of format 2's parameters (Markdown) to FILE and stop")
	fmt.println("      --convert-parameters DIR ... convert the parameter sets of a monica-parameters directory (crops, crop-residues, fertilisers, general) to format 2's names, in place, and stop")
	fmt.println()
	fmt.println("path-to-sim-json may also be such an env file (\"type\": \"Env\"): it is run as it is.")
}

@(private)
sanitize_section_filename :: proc(orig_spec: string, allocator := context.allocator) -> string {
	s, _ := strings.replace_all(orig_spec, "\"", "", allocator)
	s, _ = strings.replace_all(s, "*", "_star_", allocator)
	s, _ = strings.replace_all(s, "?", "_qm_", allocator)
	s, _ = strings.replace_all(s, "|", "_bar_", allocator)
	s, _ = strings.replace_all(s, "<", "_lb_", allocator)
	s, _ = strings.replace_all(s, ">", "_rb_", allocator)
	s, _ = strings.replace_all(s, ":", "_colon_", allocator)
	return s
}

// file_per_event: an event named by a word (daily, crop, Sowing, ...) gives
// sim-out_<event>.csv; one given as an object or a list (an "at", a "from"/
// "to" range, ...) is numbered by its place in output.events:
// sim-out_event-3.csv
event_file_suffix :: proc(orig_spec: string, index: int, allocator := context.allocator) -> string {
	name := strings.trim(orig_spec, "\"")
	plain := name != ""
	for c in name {
		if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_' || c == '-' || c == '.') {
			plain = false
			break
		}
	}
	return plain ? sanitize_section_filename(name, allocator) : fmt.aprintf("event-%d", index + 1, allocator = allocator)
}

// Cap'n Proto: sturdy refs in a document (climate.capnp, site.soil_profile
// "capnp://...", in sim.json climate.csv) are read from climate/soil
// services, with the schemas built in. -define:MONICA_CAPNP=false (`odinw.py
// build --no-capnp`, `pixi run build-plain`) builds monica-run without -
// plain Odin, no Cap'n Proto shim linked (Odin links a foreign library only
// if it is used); a sturdy ref is an error then.
MONICA_CAPNP :: #config(MONICA_CAPNP, true)

main :: proc() {
	when MONICA_CAPNP {
		if schema, err, ok := mcapnp.embedded_schema_paths(); ok {
			mcapnp.install_sturdy_ref_readers(schema)
		} else {
			fmt.eprintfln("monica-run: the built-in Cap'n Proto schemas: %s - sturdy refs won't be read", err)
		}
	}
	args := os.args

	debug := false
	debug_set := false
	start_date := ""
	end_date := ""
	path_to_output := ""
	path_to_output_file := ""
	path_to_output_dir := "."
	write_multiple_output_files := false
	path_to_sim_json := "./sim.json"
	path_to_resolved := ""
	path_to_convert := ""
	crop := ""
	site := ""
	climate := ""

	if len(args) <= 1 {
		print_help()
		return
	}

	i := 1
	for i < len(args) {
		arg := args[i]
		switch {
		case arg == "-d" || arg == "--debug":
			debug = true
			debug_set = true
		case (arg == "-sd" || arg == "--start-date") && i + 1 < len(args):
			i += 1
			start_date = args[i]
		case (arg == "-ed" || arg == "--end-date") && i + 1 < len(args):
			i += 1
			end_date = args[i]
		case (arg == "-op" || arg == "--path-to-output") && i + 1 < len(args):
			i += 1
			path_to_output = args[i]
		case (arg == "-o" || arg == "--path-to-output-file") && i + 1 < len(args):
			i += 1
			path_to_output_file = args[i]
		case (arg == "-m" || arg == "--write-multiple-output-files"):
			write_multiple_output_files = true
		case arg == "--schema" && i + 1 < len(args):
			i += 1
			schema := jx.dump_pretty(run.format2_schema(context.allocator), context.allocator)
			if err := os.write_entire_file(args[i], transmute([]byte)strings.concatenate({schema, "\n"})); err != nil {
				fmt.eprintfln("Error: couldn't write %s: %v", args[i], err)
				os.exit(1)
			}
			os.exit(0)
		case arg == "--reference" && i + 1 < len(args):
			i += 1
			if err := os.write_entire_file(args[i], transmute([]byte)run.format2_reference(context.allocator)); err != nil {
				fmt.eprintfln("Error: couldn't write %s: %v", args[i], err)
				os.exit(1)
			}
			os.exit(0)
		case arg == "--convert" && i + 1 < len(args):
			i += 1
			path_to_convert = args[i]
		case arg == "--convert-parameters" && i + 1 < len(args):
			i += 1
			os.exit(convert_parameters(args[i]) ? 0 : 1)
		case (arg == "-r" || arg == "--resolved") && i + 1 < len(args):
			i += 1
			path_to_resolved = args[i]
		case (arg == "-c" || arg == "--path-to-crop") && i + 1 < len(args):
			i += 1
			crop = args[i]
		case (arg == "-s" || arg == "--path-to-site") && i + 1 < len(args):
			i += 1
			site = args[i]
		case (arg == "-w" || arg == "--path-to-climate") && i + 1 < len(args):
			i += 1
			climate = args[i]
		case arg == "-h" || arg == "--help":
			print_help()
			os.exit(0)
		case arg == "-v" || arg == "--version":
			fmt.printfln("%s version %s", APP_NAME, VERSION)
			os.exit(0)
		case:
			path_to_sim_json = arg
		}
		i += 1
	}

	a := context.allocator

	path_of_sim_json, _ := tl.split_path_to_file(path_to_sim_json, a)

	simr := jx.read_and_parse_json_file(path_to_sim_json, a)
	if tl.failure(simr.errs) {
		tl.print_possible_errors(simr.errs)
		os.exit(1)
	}

	if path_to_convert != "" {
		if !convert_to_format2(path_to_convert, simr.result, path_of_sim_json, crop, site, a) {
			os.exit(1)
		}
		return
	}

	// the env MONICA runs: the resolved format 2 document (docs/format2/README.md)
	cli := Cli_Overrides{start_date, end_date, debug_set, debug, path_to_output, crop, site, climate}
	doc: jx.Value
	doc_errs: tl.Errors
	if jx.string_value(simr.result, "type") == "Env" {
		doc, doc_errs = run.old_env_to_format2(env_from_env_file(simr.result, path_of_sim_json, cli), a)
	} else if run.is_format2(simr.result) {
		doc, doc_errs = run.format2_resolve(simr.result, path_of_sim_json, a)
		apply_cli(doc, cli, a)
	} else {
		// sim.json (+ crop.json, site.json): converted
		sim, crop_doc, site_doc := docs_from_sim_json(simr.result, path_to_sim_json, path_of_sim_json, cli)
		f2, cerrs := run.old_to_format2(sim, crop_doc, site_doc, a)
		if tl.failure(cerrs) {
			tl.print_possible_errors(cerrs)
			os.exit(1)
		}
		doc, doc_errs = run.format2_resolve(f2, "", a)
	}
	tl.print_possible_errors(doc_errs, true)
	if tl.failure(doc_errs) {
		os.exit(1)
	}

	if path_to_resolved != "" {
		if !write_resolved_env(path_to_resolved, doc, a) {
			os.exit(1)
		}
		return
	}

	path_to_soil_dir := tl.fix_system_separator(tl.replace_env_vars("${MONICA_PARAMETERS}/soil/", a), a)

	env: run.Env
	merge_errs := run.env_merge_resolved(&env, doc, path_to_soil_dir, a)
	tl.print_possible_errors(merge_errs, debug) // like the C++: warnings only with -d
	if tl.failure(merge_errs) {
		os.exit(1)
	}
	// the climate (unless the env has it: climate.data)
	clim_r := run.read_env_climate(&env, a)
	tl.print_possible_errors(clim_r.errs, true)
	if tl.failure(clim_r.errs) {
		os.exit(1)
	}
	// Odin only: switch on soil mineral N as rate/state (plan phase I) for
	// comparison runs without editing the simulation's parameter files.
	if os.get_env("MONICA_MINERAL_N_AS_RATES", a) == "1" {
		env.params.soil_organic_mod_params.use_mineral_n_as_rates = true
	}

	// intercropping (format 2's intercrops): the crops in two runs, linked
	// (run_monica_ic); the outputs: the document's crop's, then the intercrop's
	outs: [dynamic]mio.Output
	outs.allocator = a
	if len(env.intercrops) > 0 {
		ic_outs := run.run_monica_ic(&env, a)
		append(&outs, ..ic_outs[:])
	} else {
		append(&outs, run.run_monica(&env, a))
	}
	return_obj_outputs := run.env_return_obj_outputs(&env)

	// NOTE(deviation): the C++ main ignores runMonica's Output.errors, because
	// there runMonica never sets any. run_monica.odin's empty-soil-profile guard
	// does (see its comment), and silently writing an empty CSV instead of saying
	// why would be worse than the crash it replaces.
	failed := false
	printed := make(map[string]bool, allocator = a)
	for out in outs {
		for e in out.errors {
			if e not_in printed { // both crops' runs may say the same
				fmt.eprintfln("%s", e)
				printed[e] = true
			}
			failed = true
		}
	}
	if failed {
		os.exit(1)
	}

	write_run_output(outs[0], jx.get(doc, "output"), path_to_output_file, path_to_output_dir, write_multiple_output_files, return_obj_outputs, a)
	// the intercrop's output: its own file (-o is the document's crop's)
	for out, i in outs[1:] {
		write_run_output(out, jx.get(jx.array_items(jx.get(doc, "intercrops"))[i], "output"), "", ".", write_multiple_output_files, return_obj_outputs, a)
	}
}

// Writes a run's output as the document's output section says (or the
// command line: path_to_output_file, -m).
@(private)
write_run_output :: proc(
	out: mio.Output,
	output: jx.Value,
	path_to_output_file_: string,
	path_to_output_dir_: string,
	write_multiple_output_files: bool,
	return_obj_outputs: bool,
	a := context.allocator,
) {
	path_to_output_file := path_to_output_file_
	path_to_output_dir := path_to_output_dir_
	if path_to_output_file == "" && jx.bool_value_of(jx.get(output, "write_file")) {
		path_to_output_file = tl.fix_system_separator(jx.string_value(output, "file"), a)
		if dir, _ := tl.split_path_to_file(path_to_output_file, a); dir != "" {
			path_to_output_dir = strings.trim_right(dir, "/\\")
		}
	}

	csv := jx.get(output, "csv")
	csv_sep := jx.string_value(csv, "separator")
	include_header_row := jx.bool_value_of(jx.get(csv, "include_header_row"))
	include_units_row := jx.bool_value_of(jx.get(csv, "include_units_row"))
	include_agg_rows := jx.bool_value_of(jx.get(csv, "include_aggregation_rows"))
	// NOTE(deviation): not in the C++ - significant digits of the numbers,
	// default 6 as the C++ writes them (see mio.write_json_scalar)
	precision := 6
	if pv := jx.get(csv, "precision"); jx.is_number(pv) {
		precision = clamp(jx.int_value_of(pv), 1, 17)
	}

	// where each section (event) goes: its own "file", one of its own with
	// file_per_event (named after the output file: sim-out_daily.csv), else
	// the output file, or stdout
	file_per_event := jx.bool_value_of(jx.get(output, "file_per_event"))
	if write_multiple_output_files {
		fmt.eprintln("Warning: -m is the old way to write a file per event - set \"file_per_event\": true in the output section (format 2)")
		file_per_event = true
	}
	write_file := jx.bool_value_of(jx.get(output, "write_file"))
	events := jx.array_items(jx.get(output, "events"))
	targets := make([]string, len(out.data), a)
	for section, i in out.data {
		ev_file := ""
		if write_file && i < len(events) {
			ev_file = jx.string_value(events[i], "file")
		}
		switch {
		case ev_file != "":
			targets[i] = tl.fix_system_separator(ev_file, a)
		case file_per_event:
			base := path_to_output_file != "" ? path_to_output_file : jx.string_value(output, "file")
			dir, filename := tl.split_path_to_file(base, a)
			dir = strings.trim_right(dir, "/\\")
			if dir == "" {
				dir = path_to_output_dir
			}
			stem := filename
			if dot := strings.last_index(filename, "."); dot != -1 {
				stem = filename[:dot]
			}
			if stem == "" {
				stem = "sim-out"
			}
			targets[i] = tl.fix_system_separator(
				strings.concatenate({dir, "/", stem, "_", event_file_suffix(section.orig_spec, i, a), ".csv"}, a),
				a,
			)
		case:
			targets[i] = path_to_output_file // "" = stdout
		}
	}

	written := make(map[string]bool, allocator = a)
	for target, i in targets {
		if target in written {
			continue
		}
		written[target] = true
		// the output file (or stdout) holds its sections each with its name;
		// an event's own file only its rows
		own_file := target != path_to_output_file

		fout: ^os.File
		to_file := target != ""
		if to_file {
			path, _ := tl.split_path_to_file(target, a)
			if path != "" && !tl.ensure_dir_exists(path, a) {
				fmt.eprintfln("Error failed to create path: '%s'.", path)
			}
			ferr: os.Error
			fout, ferr = os.open(target, os.O_WRONLY | os.O_CREATE | os.O_TRUNC, os.Permissions_Default_File)
			if ferr != nil {
				fmt.eprintfln("Error: can't open the output file \"%s\": %v", target, ferr)
				os.exit(1)
			}
		}

		// buffered: sim-min-out.csv alone is thousands of rows - unbuffered
		// os.File writes were one write() syscall per cell.
		bw: bufio.Writer
		bufio.writer_init(&bw, to_file ? os.to_stream(fout) : os.to_stream(os.stdout), 1 << 16, a)
		w := bufio.writer_to_stream(&bw)

		for section, j in out.data[i:] {
			if targets[i + j] != target {
				continue
			}
			if !own_file || !to_file {
				io.write_string(w, "\"")
				io.write_string(w, sanitize_section_filename(section.orig_spec, a))
				io.write_string(w, "\"\r\n")
			}
			mio.write_output_header_rows(w, section.output_ids[:], csv_sep, include_header_row, include_units_row, include_agg_rows)
			if return_obj_outputs {
				mio.write_output_obj(w, section.output_ids[:], section.results_obj[:], csv_sep, precision)
			} else {
				mio.write_output(w, section.output_ids[:], section.results[:], csv_sep, precision)
			}
			if !own_file {
				io.write_string(w, "\r\n")
			}
		}

		bufio.writer_flush(&bw)
		bufio.writer_destroy(&bw)
		if to_file {
			os.close(fout)
		}
	}
}

// What the command line changes in the simulation (the sim.json's or the env's)
@(private)
Cli_Overrides :: struct {
	start_date, end_date: string,
	debug_set, debug:     bool,
	path_to_output:       string,
	crop, site, climate:  string,
}

// sim.json -> the sim.json as amended (paths relative to the current
// directory, the command line), its crop.json and site.json - as the C++'s
// monica-run takes them
@(private)
docs_from_sim_json :: proc(
	sim_in: jx.Value,
	path_to_sim_json, path_of_sim_json: string,
	cli: Cli_Overrides,
) -> (
	sim_v, crop_doc, site_doc: jx.Value,
) {
	start_date, end_date := cli.start_date, cli.end_date
	debug_set, debug := cli.debug_set, cli.debug
	path_to_output, crop, site, climate := cli.path_to_output, cli.crop, cli.site, cli.climate
	a := context.allocator
	simm := make(jx.Object, 0, a)
	for _m in jx.object_items(sim_in) {
		k, v := _m.key, _m.value
		jx.obj_set(&simm, k, v, a)
	}

	// climate.csv-options: overlay CLI start-date/end-date onto whatever the
	// sim.json already had
	csvos := make(jx.Object, 0, a)
	for _m in jx.object_items(jx.get(jx.Value(simm), "climate.csv-options")) {
		k, v := _m.key, _m.value
		jx.obj_set(&csvos, k, v, a)
	}
	if start_date != "" {
		jx.obj_set(&csvos, "start-date", jx.s(start_date, a), a)
	}
	if end_date != "" {
		jx.obj_set(&csvos, "end-date", jx.s(end_date, a), a)
	}
	jx.obj_set(&simm, "climate.csv-options", jx.Value(csvos), a)

	if debug_set {
		jx.obj_set(&simm, "debug?", jx.b(debug), a)
	}

	if path_to_output != "" {
		jx.obj_set(&simm, "path-to-output", jx.s(path_to_output, a), a)
	}

	jx.obj_set(&simm, "sim.json", jx.s(path_to_sim_json, a), a)

	if crop != "" {
		jx.obj_set(&simm, "crop.json", jx.s(crop, a), a)
	}
	path_to_crop_json := jx.string_value(jx.Value(simm), "crop.json")
	if !tl.is_absolute_path(path_to_crop_json) {
		jx.obj_set(&simm, "crop.json", jx.s(strings.concatenate({path_of_sim_json, path_to_crop_json}, a), a), a)
	}

	if site != "" {
		jx.obj_set(&simm, "site.json", jx.s(site, a), a)
	}
	path_to_site_json := jx.string_value(jx.Value(simm), "site.json")
	if !tl.is_absolute_path(path_to_site_json) {
		jx.obj_set(&simm, "site.json", jx.s(strings.concatenate({path_of_sim_json, path_to_site_json}, a), a), a)
	}

	if climate != "" {
		jx.obj_set(&simm, "climate.csv", jx.s(climate, a), a)
	}
	climate_csv_v := jx.get(jx.Value(simm), "climate.csv")
	if jx.is_string(climate_csv_v) {
		path_to_climate_csv := jx.string_value_of(climate_csv_v)
		if !tl.is_absolute_path(path_to_climate_csv) {
			jx.obj_set(&simm, "climate.csv", jx.s(
				strings.concatenate({path_of_sim_json, path_to_climate_csv}, a),
				a,
			), a)
		}
	} else if jx.is_array(climate_csv_v) {
		ps := make(jx.Array, 0, a)
		for jv in jx.array_items(climate_csv_v) {
			path_to_climate_csv := jx.string_value_of(jv)
			if tl.is_absolute_path(path_to_climate_csv) {
				append(&ps, jx.s(path_to_climate_csv, a))
			} else {
				append(&ps, jx.s(strings.concatenate({path_of_sim_json, path_to_climate_csv}, a), a))
			}
		}
		jx.obj_set(&simm, "climate.csv", jx.Value(ps), a)
	}

	sim_v = jx.Value(simm)

	cropr := jx.read_and_parse_json_file(jx.string_value(sim_v, "crop.json"), a)
	tl.print_possible_errors(cropr.errs)
	siter := jx.read_and_parse_json_file(jx.string_value(sim_v, "site.json"), a)
	tl.print_possible_errors(siter.errs)
	return sim_v, cropr.result, siter.result
}

// the command line's changes in a resolved format 2 document
@(private)
apply_cli :: proc(doc: jx.Value, cli: Cli_Overrides, a := context.allocator) {
	d, ok := doc.(jx.Object)
	if !ok {
		return
	}
	run_s, _ := jx.get(doc, "run").(jx.Object)
	if cli.start_date != "" {
		jx.obj_set(&run_s, "start", jx.s(cli.start_date, a), a)
	}
	if cli.end_date != "" {
		jx.obj_set(&run_s, "end", jx.s(cli.end_date, a), a)
	}
	if cli.debug_set {
		jx.obj_set(&run_s, "debug", jx.b(cli.debug), a)
	}
	jx.obj_set(&d, "run", jx.Value(run_s), a)
	if cli.climate != "" {
		c, _ := jx.get(doc, "climate").(jx.Object)
		jx.obj_set(&c, "files", jx.Value(jx.arr(a, jx.s(cli.climate, a))), a)
		jx.obj_remove(&c, "data")
		jx.obj_remove(&c, "text")
		jx.obj_set(&d, "climate", jx.Value(c), a)
	}
}

// Today's env file (a server request saved as a file): with the command
// line's changes. Relative climate paths are relative to the file.
@(private)
env_from_env_file :: proc(env_in: jx.Value, path_of_env_file: string, cli: Cli_Overrides) -> jx.Value {
	a := context.allocator
	env := jx.clone(env_in, a).(jx.Object)

	if cli.start_date != "" || cli.end_date != "" {
		csvos := jx.clone(jx.get(jx.Value(env), "csvViaHeaderOptions"), a)
		o, ok := csvos.(jx.Object)
		if !ok {
			o = make(jx.Object, 0, a)
		}
		if cli.start_date != "" {
			jx.obj_set(&o, "start-date", jx.s(cli.start_date, a), a)
		}
		if cli.end_date != "" {
			jx.obj_set(&o, "end-date", jx.s(cli.end_date, a), a)
		}
		jx.obj_set(&env, "csvViaHeaderOptions", jx.Value(o), a)
	}
	if cli.debug_set {
		jx.obj_set(&env, "debugMode", jx.b(cli.debug), a)
	}
	if cli.climate != "" {
		jx.obj_set(&env, "pathToClimateCSV", jx.s(cli.climate, a), a)
		jx.obj_remove(&env, "climateData")
	} else {
		jx.obj_set(&env, "pathToClimateCSV", climate_paths_relative_to(
			jx.get(jx.Value(env), "pathToClimateCSV"), path_of_env_file, a,
		), a)
	}

	return jx.Value(env)
}

// the paths (a string or an array of them) with `dir` in front of the relative ones
@(private)
climate_paths_relative_to :: proc(paths: jx.Value, dir: string, a := context.allocator) -> jx.Value {
	fix :: proc(p, dir: string, a := context.allocator) -> string {
		if p == "" || tl.is_absolute_path(p) || strings.contains(p, "capnp://") {
			return p
		}
		return strings.concatenate({dir, p}, a)
	}
	if jx.is_string(paths) {
		return jx.s(fix(jx.string_value_of(paths), dir, a), a)
	}
	if !jx.is_array(paths) {
		return paths
	}
	ps := make(jx.Array, 0, a)
	for p in jx.array_items(paths) {
		append(&ps, jx.s(fix(jx.string_value_of(p), dir, a), a))
	}
	return jx.Value(ps)
}

// --resolved: the env MONICA would run - a format 2 document, every include,
// library id and override resolved, the command line applied. Without the
// read climate (climate.data): the env names its files (absolute paths, so
// the file can be run from anywhere - the output file too), and running it
// reads them again.
@(private)
write_resolved_env :: proc(path: string, doc: jx.Value, a := context.allocator) -> bool {
	d, ok := doc.(jx.Object)
	if !ok {
		fmt.eprintln("Error: couldn't create the env (see the errors above).")
		return false
	}
	cwd, _ := os.get_working_directory(a)
	cwd_slash := strings.concatenate({cwd, "/"}, a)
	out := make(jx.Object, 0, len(d), a)
	for m in d {
		switch m.key {
		case "climate":
			c := make(jx.Object, 0, a)
			for cm in jx.object_items(m.value) {
				switch cm.key {
				case "data":
					continue
				case "files":
					jx.obj_put(&c, cm.key, climate_paths_relative_to(cm.value, cwd_slash, a))
				case:
					jx.obj_put(&c, cm.key, cm.value)
				}
			}
			jx.obj_put(&out, m.key, jx.Value(c))
		case "output":
			o := make(jx.Object, 0, a)
			for om in jx.object_items(m.value) {
				if om.key == "file" {
					jx.obj_put(&o, om.key, climate_paths_relative_to(om.value, cwd_slash, a))
				} else {
					jx.obj_put(&o, om.key, om.value)
				}
			}
			jx.obj_put(&out, m.key, jx.Value(o))
		case:
			jx.obj_put(&out, m.key, m.value)
		}
	}
	text := jx.dump_pretty(jx.Value(out), a)
	if err := os.write_entire_file(path, transmute([]byte)text); err != nil {
		fmt.eprintfln("Error: couldn't write '%s': %v", path, err)
		return false
	}
	return true
}

// The converted document's relative paths - the climate files, the output
// file, a relative include_base_path - are relative to sim.json; a format 2
// document's are relative to itself. Written elsewhere than sim.json's
// directory, they get the way from there to sim.json's directory in front.
@(private)
rebase_converted_paths :: proc(doc: jx.Value, path_of_sim_json, out_path: string, a := context.allocator) {
	ta := context.temp_allocator
	sim_dir, e1 := os.get_absolute_path(path_of_sim_json == "" ? "." : path_of_sim_json, ta)
	out_parent := os.dir(out_path)
	out_dir, e2 := os.get_absolute_path(out_parent == "" ? "." : out_parent, ta)
	if e1 != nil || e2 != nil {
		return
	}
	prefix, e3 := os.get_relative_path(out_dir, sim_dir, ta)
	if e3 != nil || prefix == "." {
		return
	}
	rebased :: proc(p, prefix: string, a := context.allocator) -> string {
		if p == "" || tl.is_absolute_path(p) || strings.has_prefix(p, "${") {
			return p
		}
		joined := strings.concatenate({prefix, "/", p}, context.temp_allocator)
		cleaned, err := os.clean_path(joined, a)
		return err == nil ? cleaned : strings.clone(joined, a)
	}
	o, _ := doc.(jx.Object)
	if base := jx.get(doc, "include_base_path"); jx.is_string(base) {
		jx.obj_set(&o, "include_base_path", jx.s(rebased(jx.string_value_of(base), prefix, a), a), a)
	}
	if climate, ok := jx.get(doc, "climate").(jx.Object); ok {
		if files, fok := jx.get(jx.Value(climate), "files").(jx.Array); fok {
			for &f in files {
				f = jx.s(rebased(jx.string_value_of(f), prefix, a), a)
			}
		}
	}
	if out, ok := jx.get(doc, "output").(jx.Object); ok {
		if f := jx.get(jx.Value(out), "file"); jx.is_string(f) {
			jx.obj_set(&out, "file", jx.s(rebased(jx.string_value_of(f), prefix, a), a), a)
		}
	}
}

// --convert-parameters: every parameter set file of a monica-parameters
// directory (run.parameter_file_kind: crops/, crop-residues/,
// mineral-fertilizers/, organic-fertilizers/, general/) rewritten in format
// 2's names, in place - same paths, strict JSON; the soil tables and
// projects/ are left as they are. A warning per value whose meaning needed a
// guess, a file that can't be converted is left alone (an error, at the end).
@(private)
convert_parameters :: proc(dir: string) -> bool {
	Walk :: struct {
		root:      string,
		converted: int,
		failed:    [dynamic]string,
	}
	walk :: proc(w: ^Walk, rel: string) {
		path := rel == "" ? w.root : strings.concatenate({w.root, "/", rel}, context.temp_allocator)
		entries, err := os.read_all_directory_by_path(path, context.temp_allocator)
		if err != nil {
			append(&w.failed, strings.clone(path))
			return
		}
		slice.sort_by(entries, proc(a, b: os.File_Info) -> bool {return a.name < b.name})
		for e in entries {
			r := rel == "" ? e.name : strings.concatenate({rel, "/", e.name}, context.temp_allocator)
			if e.type == .Directory {
				if e.name != ".git" {
					walk(w, r)
				}
				continue
			}
			kind := run.parameter_file_kind(r)
			if kind == .None {
				continue
			}
			full := strings.concatenate({w.root, "/", r}, context.temp_allocator)
			jr := jx.read_and_parse_json_file(full, context.temp_allocator)
			if tl.failure(jr.errs) {
				tl.print_possible_errors(jr.errs)
				append(&w.failed, strings.clone(r))
				continue
			}
			// a species or cultivar file says so, wherever it is
			// (crop-residues/maizeP3.json is a species)
			if !jx.is_null(jx.get(jr.result, "SpeciesName")) {
				kind = .Species
			} else if !jx.is_null(jx.get(jr.result, "CultivarName")) {
				kind = .Cultivar
			}
			set, errs := run.convert_parameter_set(jr.result, kind, r, context.temp_allocator)
			tl.print_possible_errors(errs, true)
			if tl.failure(errs) {
				append(&w.failed, strings.clone(r))
				continue
			}
			text := jx.dump_pretty(set, context.temp_allocator)
			if werr := os.write_entire_file(full, transmute([]byte)text); werr != nil {
				fmt.eprintfln("Error: couldn't write '%s': %v", full, werr)
				append(&w.failed, strings.clone(r))
				continue
			}
			w.converted += 1
		}
	}
	w := Walk{root = strings.trim_right(dir, "/\\")}
	walk(&w, "")
	fmt.printfln("converted %d parameter sets in %s", w.converted, dir)
	for f in w.failed {
		fmt.eprintfln("Error: not converted: %s", f)
	}
	return len(w.failed) == 0
}

// --convert: sim.json + crop.json + site.json -> one format 2 document
@(private)
convert_to_format2 :: proc(
	path: string,
	sim: jx.Value,
	path_of_sim_json, crop_path, site_path: string,
	a := context.allocator,
) -> bool {
	if run.is_format2(sim) {
		fmt.eprintln("Error: the document is format 2 already.")
		return false
	}
	doc_path :: proc(given: string, sim: jx.Value, key, dir: string, a := context.allocator) -> string {
		p := given != "" ? given : jx.string_value(sim, key)
		if p == "" || tl.is_absolute_path(p) || given != "" {
			return p
		}
		return strings.concatenate({dir, p}, a)
	}
	cropr := jx.read_and_parse_json_file(doc_path(crop_path, sim, "crop.json", path_of_sim_json, a), a)
	siter := jx.read_and_parse_json_file(doc_path(site_path, sim, "site.json", path_of_sim_json, a), a)
	if tl.failure(cropr.errs) || tl.failure(siter.errs) {
		tl.print_possible_errors(cropr.errs)
		tl.print_possible_errors(siter.errs)
		return false
	}
	doc, errs := run.old_to_format2(sim, cropr.result, siter.result, a)
	tl.print_possible_errors(errs, true)
	if tl.failure(errs) {
		return false
	}
	rebase_converted_paths(doc, path_of_sim_json, path, a)
	text := jx.dump_pretty(doc, a)
	if err := os.write_entire_file(path, transmute([]byte)text); err != nil {
		fmt.eprintfln("Error: couldn't write '%s': %v", path, err)
		return false
	}
	return true
}
