// The monica-run CLI, ported from run/monica-run-main.cpp of the C++
// MONICA 3 - its command line cleaned up for MONICA 4: a run is
// `monica-run [-o FILE] DOCUMENT`, everything else a command (resolve,
// convert, convert-parameters, schema, reference). MONICA 3's options that
// changed the simulation (-c, -s, -w, -sd, -ed, -op, -m, -d) are gone - the
// document says it; using one is an error naming the replacement
// (REMOVED_OPTIONS).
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
// ported: MONICA 4 logs with core:log (tools/logging.odin) - warnings by
// default, --log debug for what a run does (the files read, the worksteps).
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
	fmt.printfln("%s [--log LEVEL] [-o FILE] DOCUMENT ... run a simulation", APP_NAME)
	fmt.printfln("%s COMMAND ...", APP_NAME)
	fmt.println()
	fmt.println("DOCUMENT: a format 2 document (docs/format2/README.md), a MONICA 3 sim.json")
	fmt.println("(with its crop.json and site.json) or a saved server request (\"type\": \"Env\").")
	fmt.println()
	fmt.println("options:")
	fmt.println(" -o FILE ... the output file (default: the document's output.file, or stdout)")
	fmt.printfln(" --log LEVEL ... what to say on stderr: %s (default: warning)", tl.LOG_LEVEL_NAMES)
	fmt.println(" -h | --help ... this help")
	fmt.println(" -v | --version ... the version")
	fmt.println()
	fmt.println("commands:")
	fmt.println(" resolve DOCUMENT FILE ... write the document as MONICA runs it (format 2, everything resolved) to FILE")
	fmt.println(" convert SIM.json FILE ... write a MONICA 3 sim.json (with its crop.json and site.json) as one format 2 document to FILE")
	fmt.println(" convert-parameters DIR ... convert the parameter sets of a monica-parameters directory to format 2's names, in place")
	fmt.println(" schema FILE ... write format 2's JSON Schema (docs/format2/monica-format2.schema.json)")
	fmt.println(" reference FILE ... write format 2's reference (docs/format2/reference.md)")
}

// The options and modes before MONICA 4 - an error naming what replaces them
@(private)
REMOVED_OPTIONS := [?][2]string {
	{"-c", "the crop file is the sim.json's crop.json (or the format 2 document's rotation)"},
	{"--path-to-crop", "the crop file is the sim.json's crop.json (or the format 2 document's rotation)"},
	{"-s", "the site file is the sim.json's site.json (or the format 2 document's site)"},
	{"--path-to-site", "the site file is the sim.json's site.json (or the format 2 document's site)"},
	{"-w", "the climate is the document's (climate.files)"},
	{"--path-to-climate", "the climate is the document's (climate.files)"},
	{"-sd", "the start date is the document's run.start"},
	{"--start-date", "the start date is the document's run.start"},
	{"-ed", "the end date is the document's run.end"},
	{"--end-date", "the end date is the document's run.end"},
	{"-op", "the output directory is part of the document's output.file (or -o FILE)"},
	{"--path-to-output", "the output directory is part of the document's output.file (or -o FILE)"},
	{"-m", "a file per event: \"file_per_event\": true in the document's output section"},
	{"--write-multiple-output-files", "a file per event: \"file_per_event\": true in the document's output section"},
	{"-d", "warnings are always printed, more with --log debug"},
	{"--debug", "warnings are always printed, more with --log debug"},
	{"-r", "monica-run resolve DOCUMENT FILE"},
	{"--resolved", "monica-run resolve DOCUMENT FILE"},
	{"--convert", "monica-run convert SIM.json FILE"},
	{"--convert-parameters", "monica-run convert-parameters DIR"},
	{"--schema", "monica-run schema FILE"},
	{"--reference", "monica-run reference FILE"},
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
	// warnings (and with --log debug what a run does) to stderr
	context.logger = tl.set_console_logger()
	log_level := tl.console_logger.lowest_level
	args := os.args[1:]
	if len(args) == 0 {
		print_help()
		return
	}
	a := context.allocator

	// the commands: monica-run COMMAND ARGS
	command_args :: proc(args: []string, names: string) -> []string {
		n := strings.count(names, " ") + 1
		if len(args) != n + 1 {
			fmt.eprintfln("Usage: %s %s %s", APP_NAME, args[0], names)
			os.exit(1)
		}
		return args[1:]
	}
	switch args[0] {
	case "resolve":
		p := command_args(args, "DOCUMENT FILE")
		doc := document(p[0], a)
		os.exit(write_resolved_env(p[1], doc, a) ? 0 : 1)
	case "convert":
		p := command_args(args, "SIM.json FILE")
		simr := read_json(p[0], a)
		path_of_sim_json, _ := tl.split_path_to_file(p[0], a)
		os.exit(convert_to_format2(p[1], simr, path_of_sim_json, a) ? 0 : 1)
	case "convert-parameters":
		p := command_args(args, "DIR")
		os.exit(convert_parameters(p[0]) ? 0 : 1)
	case "schema":
		p := command_args(args, "FILE")
		schema := jx.dump_pretty(run.format2_schema(a), a)
		os.exit(write_file(p[0], strings.concatenate({schema, "\n"}, a)) ? 0 : 1)
	case "reference":
		p := command_args(args, "FILE")
		os.exit(write_file(p[0], run.format2_reference(a)) ? 0 : 1)
	}

	// a run: [--log LEVEL] [-o FILE] DOCUMENT
	path_to_output_file := ""
	path_to_doc := ""
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		switch {
		case arg == "-h" || arg == "--help":
			print_help()
			os.exit(0)
		case arg == "-v" || arg == "--version":
			fmt.printfln("%s version %s", APP_NAME, VERSION)
			os.exit(0)
		case arg == "-o" && i + 1 < len(args):
			i += 1
			path_to_output_file = args[i]
		case arg == "-o":
			fmt.eprintln("Error: -o needs the output file: -o FILE.")
			os.exit(1)
		case arg == "--log" && i + 1 < len(args):
			i += 1
			level, ok := tl.parse_log_level(args[i])
			if !ok {
				fmt.eprintfln("Error: --log %s: the level is one of %s.", args[i], tl.LOG_LEVEL_NAMES)
				os.exit(1)
			}
			log_level = level
		case arg == "--log":
			fmt.eprintfln("Error: --log needs the level: --log LEVEL (%s).", tl.LOG_LEVEL_NAMES)
			os.exit(1)
		case strings.has_prefix(arg, "-") && len(arg) > 1:
			for r in REMOVED_OPTIONS {
				if r[0] == arg {
					fmt.eprintfln("Error: %s is gone (MONICA 4): %s.", arg, r[1])
					os.exit(1)
				}
			}
			fmt.eprintfln("Error: unknown option %s (%s --help).", arg, APP_NAME)
			os.exit(1)
		case path_to_doc != "":
			fmt.eprintfln("Error: one document to run, not %s and %s.", path_to_doc, arg)
			os.exit(1)
		case:
			path_to_doc = arg
		}
	}
	context.logger = tl.set_console_logger(log_level)
	if path_to_doc == "" {
		fmt.eprintfln("Error: no document to run (%s --help).", APP_NAME)
		os.exit(1)
	}

	doc := document(path_to_doc, a)

	path_to_soil_dir := tl.fix_system_separator(tl.replace_env_vars("${MONICA_PARAMETERS}/soil/", a), a)

	env: run.Env
	merge_errs := run.env_merge_resolved(&env, doc, path_to_soil_dir, a)
	tl.print_possible_errors(merge_errs, true)
	if tl.failure(merge_errs) {
		os.exit(1)
	}
	// the climate (unless the env has it: climate.data)
	clim_r := run.read_env_climate(&env, a)
	tl.print_possible_errors(clim_r.errs, true)
	if tl.failure(clim_r.errs) {
		os.exit(1)
	}

	// intercropping (format 2's intercrops): the crops in two runs, linked
	// (run_env_monica); the outputs: the document's crop's, then the intercrop's
	outs: [dynamic]mio.Output
	outs.allocator = a
	out, ic_out := run.run_env_monica(&env, a)
	append(&outs, out)
	if ic_out != nil {
		append(&outs, ic_out^)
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

	write_run_output(outs[0], jx.get(doc, "output"), path_to_output_file, return_obj_outputs, a)
	// the intercrop's output: its own file (-o is the document's crop's)
	for out, i in outs[1:] {
		write_run_output(out, jx.get(jx.array_items(jx.get(doc, "intercrops"))[i], "output"), "", return_obj_outputs, a)
	}
}

// Writes a run's output as the document's output section says (or the
// command line's -o: path_to_output_file).
@(private)
write_run_output :: proc(
	out: mio.Output,
	output: jx.Value,
	path_to_output_file_: string,
	return_obj_outputs: bool,
	a := context.allocator,
) {
	path_to_output_file := path_to_output_file_
	path_to_output_dir := "."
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

// A JSON file, or the errors and exit
@(private)
read_json :: proc(path: string, a := context.allocator) -> jx.Value {
	r := jx.read_and_parse_json_file(path, a)
	if tl.failure(r.errs) {
		tl.print_possible_errors(r.errs)
		os.exit(1)
	}
	return r.result
}

@(private)
write_file :: proc(path, text: string) -> bool {
	if err := os.write_entire_file(path, transmute([]byte)text); err != nil {
		fmt.eprintfln("Error: couldn't write '%s': %v", path, err)
		return false
	}
	return true
}

// The document MONICA runs: the resolved format 2 document
// (docs/format2/README.md) of a format 2 document, a sim.json (+ crop.json,
// site.json, converted) or a saved server request ("type": "Env"). Or the
// errors and exit.
@(private)
document :: proc(path: string, a := context.allocator) -> jx.Value {
	in_ := read_json(path, a)
	dir, _ := tl.split_path_to_file(path, a)
	doc: jx.Value
	errs: tl.Errors
	if jx.string_value(in_, "type") == "Env" {
		doc, errs = run.old_env_to_format2(env_from_env_file(in_, dir), a)
	} else if run.is_format2(in_) {
		doc, errs = run.format2_resolve(in_, dir, a)
	} else {
		sim, crop_doc, site_doc := docs_from_sim_json(in_, path, dir)
		f2, cerrs := run.old_to_format2(sim, crop_doc, site_doc, a)
		if tl.failure(cerrs) {
			tl.print_possible_errors(cerrs)
			os.exit(1)
		}
		doc, errs = run.format2_resolve(f2, "", a)
	}
	tl.print_possible_errors(errs, true)
	if tl.failure(errs) {
		os.exit(1)
	}
	return doc
}

// sim.json -> the sim.json with its paths (crop.json, site.json,
// climate.csv) relative to the current directory, its crop.json and
// site.json - as the C++'s monica-run takes them
@(private)
docs_from_sim_json :: proc(
	sim_in: jx.Value,
	path_to_sim_json, path_of_sim_json: string,
) -> (
	sim_v, crop_doc, site_doc: jx.Value,
) {
	a := context.allocator
	simm := make(jx.Object, 0, a)
	for m in jx.object_items(sim_in) {
		jx.obj_set(&simm, m.key, m.value, a)
	}
	jx.obj_set(&simm, "sim.json", jx.s(path_to_sim_json, a), a)
	for key in ([]string{"crop.json", "site.json"}) {
		p := jx.string_value(jx.Value(simm), key)
		if !tl.is_absolute_path(p) {
			jx.obj_set(&simm, key, jx.s(strings.concatenate({path_of_sim_json, p}, a), a), a)
		}
	}
	if c := jx.get(jx.Value(simm), "climate.csv"); !jx.is_null(c) {
		jx.obj_set(&simm, "climate.csv", climate_paths_relative_to(c, path_of_sim_json, a), a)
	}

	sim_v = jx.Value(simm)
	cropr := jx.read_and_parse_json_file(jx.string_value(sim_v, "crop.json"), a)
	tl.print_possible_errors(cropr.errs)
	siter := jx.read_and_parse_json_file(jx.string_value(sim_v, "site.json"), a)
	tl.print_possible_errors(siter.errs)
	return sim_v, cropr.result, siter.result
}

// A saved server request ("type": "Env"): its relative climate paths are
// relative to the file
@(private)
env_from_env_file :: proc(env_in: jx.Value, path_of_env_file: string) -> jx.Value {
	a := context.allocator
	env := jx.clone(env_in, a).(jx.Object)
	jx.obj_set(&env, "pathToClimateCSV", climate_paths_relative_to(
		jx.get(jx.Value(env), "pathToClimateCSV"), path_of_env_file, a,
	), a)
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
	return write_file(path, jx.dump_pretty(jx.Value(out), a))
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
	path_of_sim_json: string,
	a := context.allocator,
) -> bool {
	if run.is_format2(sim) {
		fmt.eprintln("Error: the document is format 2 already.")
		return false
	}
	doc_path :: proc(sim: jx.Value, key, dir: string, a := context.allocator) -> string {
		p := jx.string_value(sim, key)
		if p == "" || tl.is_absolute_path(p) {
			return p
		}
		return strings.concatenate({dir, p}, a)
	}
	cropr := jx.read_and_parse_json_file(doc_path(sim, "crop.json", path_of_sim_json, a), a)
	siter := jx.read_and_parse_json_file(doc_path(sim, "site.json", path_of_sim_json, a), a)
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
	return write_file(path, jx.dump_pretty(doc, a))
}
