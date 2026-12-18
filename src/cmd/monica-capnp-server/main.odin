// Port of src/run/monica-capnp-server-main.cpp - the monica-capnp-server CLI
// entry point. The capability it serves lives in monica/capnp (port of
// run/run-monica-capnp.{h,cpp}); read that file's header first, it explains why
// this goes through Cap'n Proto's dynamic API rather than generated code.
//
// BOOTSTRAP. Like the C++ (RestorableServiceMain::startRestorerSetup), the
// connection's bootstrap capability is a *Restorer*, and clients reach MONICA
// through capnp://<host>:<port>/<token> -> restore(token). See
// monica/capnp/restorer.odin for which parts of the C++ Restorer that covers and
// which it deliberately leaves out (vat ids, sealing, storage, registrar).
// --serve-as-bootstrap serves RunMonica directly instead, which is the C++'s own
// startRestorerSetup(serviceAsBootstrap = true) - handy for a client that just
// wants `capnp://host:port` with no token.
//
// The command line (docs/how-to-use.md, "The servers' command lines"): RestorableServiceMain's options
// for the parts of the Restorer that are not ported (--registrar_sr,
// --reg_name, ... see OPTIONS) are accepted and ignored with a warning.
// --output_srs and --srt are --print-sturdy-ref's and --token's old names,
// accepted silently (scripts parse the monicaSR= line).
//
// -h: the C++ (RestorableServiceMain) binds it to the host, kj::MainBuilder
// spells help --help. -h with a value is still the host (with a deprecation
// warning); -h alone, or before another option, is the help.
package main

import version "../../monica/version"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:time"
import mcapnp "../../monica/capnp"
import run "../../monica/run"
import capnp_dyn "../../support/capnp/odin/capnp_dynamic"
import tl "../../support/tools"

APP_NAME :: "monica-capnp-server"
VERSION :: version.VERSION

// C++: RestorableServiceMain's defaults, narrowed to what a direct bootstrap uses.
DEF_HOST :: "localhost"
DEF_PORT :: "6666"

// Not a C++ option: the C++ links generated code, so it needs no schema files at
// runtime; the dynamic API parses the raw .capnp instead and has to find them.
SCHEMA_DIR_ENV :: "MONICA_CAPNP_SCHEMA_DIR"

// "-h HOST" (the C++'s host) before --help, so that cli_parse finds it for
// "-h"; main says help when it has no value. --help's short is for the help.
OPTIONS := []tl.Cli_Option {
	{long = "-h", value = "HOST", optional = true, hidden = true},
	{long = "--help", short = "-h", help = "this help"},
	{long = "--help-deprecated", help = "the old options that still work"},
	{long = "--version", short = "-v", help = "the version"},
	{long = "--log", value = "LEVEL", help = "what to say on stderr: " + tl.LOG_LEVEL_NAMES + " (default: warning)"},
	{long = "--host", value = "HOST", help = "the host or IP to listen on (default " + DEF_HOST + ")"},
	{long = "--port", short = "-p", value = "PORT", help = "the port to listen on (default " + DEF_PORT + "; 0 picks a free one)"},
	{long = "--name", short = "-n", value = "NAME", help = "the service's name"},
	{long = "--description", value = "TEXT", help = "the service's description"},
	{
		long = "--token",
		short = "-t",
		value = "TOKEN",
		aliases = {"--srt"},
		help = "the sturdy ref's token (default: a fresh UUID4)",
	},
	{
		long = "--print-sturdy-ref",
		aliases = {"--output_srs"},
		help = "print the sturdy ref clients connect to (monicaSR=...) to stdout",
	},
	{
		long = "--serve-as-bootstrap",
		help = "serve MONICA itself as the bootstrap capability, so a client can\nconnect to capnp://HOST:PORT with no token (default: a Restorer\nis the bootstrap, as in the C++ server)",
	},
	{
		long = "--schemas",
		value = "DIR",
		help = "a zalfmas_capnp_schemas directory to use instead of the built-in\nones (default: $" + SCHEMA_DIR_ENV + ", else the built-in ones)",
	},
	{
		long = "--old-env",
		value = "POLICY",
		help = "accept, warn or reject (default: accept): requests are format 2\n(\"format\": \"monica/2\"); an old env (\"type\": \"Env\") is converted,\nconverted with a warning in the reply, or refused",
	},
	{
		long = "--set-cache-mb",
		value = "N",
		help = "memory for the parameter sets requests may give by hash\n({\"sha256\": ...}; default 64 MB; 0: none)",
	},
	// the C++ options
	{long = "--debug", short = "-d", deprecated = "use --log debug"},
	// RestorableServiceMain's options for the Restorer parts that are not
	// ported (the file header)
	{long = "--restorer_container_sr", value = "SR", deprecated = IGNORED, hidden = true},
	{long = "--service_container_sr", value = "SR", deprecated = IGNORED, hidden = true},
	{long = "--registrar_sr", value = "SR", deprecated = IGNORED, hidden = true},
	{long = "--reg_name", value = "NAME", deprecated = IGNORED, hidden = true},
	{long = "--reg_category", value = "CATEGORY", deprecated = IGNORED, hidden = true},
	{long = "--local_host", value = "HOST", deprecated = IGNORED, hidden = true},
	{long = "--sr_host", value = "HOST", deprecated = IGNORED, hidden = true},
	{long = "--sr_port", value = "PORT", deprecated = IGNORED, hidden = true},
	{long = "--check_IP", value = "IP", deprecated = IGNORED, hidden = true},
	{long = "--check_port", value = "PORT", deprecated = IGNORED, hidden = true},
	{long = "--startup_info_writer_sr", value = "SR", deprecated = IGNORED, hidden = true},
	{long = "--startup_info_id", value = "ID", deprecated = IGNORED, hidden = true},
	{long = "--init_from_storage", value = "VALUE", deprecated = IGNORED, hidden = true},
	{long = "--print-config", hidden = true},
}

print_help :: proc() {
	tl.cli_print_help(fmt.tprintf("%s [OPTIONS]", APP_NAME), "Offers a MONICA as a Cap'n Proto service.", OPTIONS)
}

@(private)
IGNORED :: "it is ignored: the Restorer's registry and storage parts are not ported"

#assert(run.SET_CACHE_DEFAULT_MB == 64) // the help of --set-cache-mb

fail :: proc(format: string, args: ..any) -> ! {
	fmt.eprintf("%s: ", APP_NAME)
	fmt.eprintfln(format, ..args)
	os.exit(1)
}

main :: proc() {
	args := os.args

	// C++: MonicaCapnpServerMain's members plus RestorableServiceMain's.
	started_server_in_debug_mode := false
	old_env_policy := run.Old_Env_Policy.Accept
	set_cache_mb := run.SET_CACHE_DEFAULT_MB
	name := ""
	description := ""
	host := DEF_HOST
	port := DEF_PORT
	output_sturdy_refs := false
	srt := "" // C++: MonicaCapnpServerMain::srt, the -t/--srt fixed token
	service_as_bootstrap := false

	schema_root := os.get_env(SCHEMA_DIR_ENV, context.allocator)

	context.logger = tl.set_console_logger()
	log_level := tl.console_logger.lowest_level
	print_config := false

	parsed, err := tl.cli_parse(OPTIONS, os.args[1:])
	if err != "" {
		fail("%s", err)
	}
	for a in parsed.args {
		switch a.name {
		case "":
			fail("no arguments besides the options, not %q; try --help", a.value)
		case "-h":
			if !a.has_value {
				print_help()
				os.exit(0)
			}
			host = a.value
			append(&parsed.deprecations, "-h HOST is deprecated: use --host HOST (-h alone is the help)")
		case "--help":
			print_help()
			os.exit(0)
		case "--help-deprecated":
			tl.cli_print_help_deprecated(
				APP_NAME,
				OPTIONS,
				"  -h HOST      use --host HOST (-h alone is the help)\n\n" +
				"accepted and ignored (the Restorer's registry and storage parts are not ported):\n" +
				"  --restorer_container_sr, --service_container_sr, --registrar_sr, --reg_name,\n" +
				"  --reg_category, --local_host, --sr_host, --sr_port, --check_IP, --check_port,\n" +
				"  --startup_info_writer_sr, --startup_info_id, --init_from_storage",
			)
			os.exit(0)
		case "--version":
			fmt.printfln("%s version %s", APP_NAME, VERSION)
			os.exit(0)
		case "--log":
			ok: bool
			if log_level, ok = tl.parse_log_level(a.value); !ok {
				fail("--log takes %s, not %q", tl.LOG_LEVEL_NAMES, a.value)
			}
		case "--debug":
			started_server_in_debug_mode = true
			log_level = .Debug
		case "--name":
			name = a.value
		case "--description":
			description = a.value
		case "--host":
			host = a.value
		case "--port":
			port = a.value
		case "--token":
			srt = a.value
		case "--print-sturdy-ref":
			output_sturdy_refs = true
		case "--serve-as-bootstrap":
			service_as_bootstrap = true
		case "--schemas":
			schema_root = a.value
		case "--old-env":
			ok: bool
			if old_env_policy, ok = run.old_env_policy_from_string(a.value); !ok {
				fail("--old-env takes accept, warn or reject, not %q", a.value)
			}
		case "--set-cache-mb":
			mb, ok := strconv.parse_int(a.value)
			if !ok || mb < 0 {
				fail("--set-cache-mb takes a number of MB (0: none), not %q", a.value)
			}
			set_cache_mb = mb
		case "--print-config":
			print_config = true
		}
		// the ignored Restorer options: nothing to do
	}
	context.logger = tl.set_console_logger(log_level)
	tl.cli_log_deprecations(APP_NAME, parsed)
	if log_level == .Debug {
		started_server_in_debug_mode = true
	}
	if print_config {
		fmt.printfln("host: %s", host)
		fmt.printfln("port: %s", port)
		fmt.printfln("name: %s", name)
		fmt.printfln("description: %s", description)
		fmt.printfln("token: %s", srt)
		fmt.printfln("print-sturdy-ref: %v", output_sturdy_refs)
		fmt.printfln("serve-as-bootstrap: %v", service_as_bootstrap)
		fmt.printfln("schemas: %s", schema_root)
		fmt.printfln("log: %v", log_level)
		fmt.printfln("old-env: %v", old_env_policy)
		fmt.printfln("set-cache-mb: %d", set_cache_mb)
		os.exit(0)
	}

	// the schemas built in (the ones this MONICA was built and tested with),
	// or a directory given
	schema: mcapnp.Schema_Paths
	if schema_root == "" {
		err: string
		ok: bool
		if schema, err, ok = mcapnp.embedded_schema_paths(); !ok {
			fmt.eprintfln("%s: the built-in Cap'n Proto schemas: %s", APP_NAME, err)
			os.exit(1)
		}
	} else if schema = mcapnp.make_schema_paths(schema_root); !os.exists(schema.model) {
		fmt.eprintfln(
			"%s: Cap'n Proto schema not found at %s.\n  Point --schemas (or $%s) at the zalfmas_capnp_schemas directory.",
			APP_NAME,
			schema.model,
			SCHEMA_DIR_ENV,
		)
		os.exit(1)
	}

	// C++: auto ownedRunMonica = kj::heap<RunMonica>(startedServerInDebugMode);
	//      if (name.size() > 0) runMonica->setName(name);
	// sturdy refs in a request's JSON (climate.capnp, site.soil_profile), next
	// to env.timeSeries/env.soilProfile
	mcapnp.install_sturdy_ref_readers(schema)

	run_monica := mcapnp.make_run_monica(started_server_in_debug_mode, schema)
	run_monica.old_env_policy = old_env_policy
	run_monica.set_cache = run.set_cache_make(set_cache_mb * 1024 * 1024)
	if len(name) > 0 {
		run_monica.name = name
	}
	if len(description) > 0 {
		run_monica.description = description
	}

	// C++: MonicaEnvInstance::Client runMonicaClient = kj::mv(ownedRunMonica);
	//
	// host_async, not host: run() has to call back into the timeSeries/soilProfile
	// capabilities it is handed, which the shim only permits from a deferred
	// handler - see monica/capnp/run_monica_capnp.odin's header.
	client, host_err, host_ok := capnp_dyn.host_async(
		schema.model,
		schema.root,
		"EnvInstance",
		mcapnp.handle_call,
		run_monica,
	)
	if !host_ok {
		fmt.eprintfln("%s: could not host EnvInstance: %s", APP_NAME, host_err)
		os.exit(1)
	}

	// C++: startRestorerSetup(runMonicaClient) - the Restorer becomes the
	// connection's bootstrap capability and MONICA is reached by restoring a
	// token, unless --serve-as-bootstrap asks for the C++'s serviceAsBootstrap
	// behaviour instead.
	restorer: ^mcapnp.Restorer
	bootstrap := client
	if !service_as_bootstrap {
		restorer = mcapnp.make_restorer(schema, host)
		bootstrap, host_err, host_ok = capnp_dyn.host(
			schema.persistence,
			schema.root,
			"Restorer",
			mcapnp.restorer_handle_call,
			restorer,
		)
		if !host_ok {
			fmt.eprintfln("%s: could not host Restorer: %s", APP_NAME, host_err)
			os.exit(1)
		}
	}

	address := strings.concatenate({host, ":", port})
	server, listen_err, listen_ok := capnp_dyn.listen(address, bootstrap)
	if !listen_ok {
		fmt.eprintfln("%s: could not listen on %s: %s", APP_NAME, address, listen_err)
		os.exit(1)
	}

	// C++: auto monicaSR = restorer->saveStr(runMonicaClient, srt, nullptr, false)
	//        .wait(...).sturdyRef;
	//      if (outputSturdyRefs && monicaSR.size() > 0) cout << "monicaSR=" << ...
	//
	// The port has to be known first (--port 0 asks the OS to pick one), which is
	// what the C++'s Restorer::setPort does after the bind resolves.
	monica_sr := ""
	if restorer != nil {
		mcapnp.restorer_set_port(restorer, capnp_dyn.server_port(server))
		sr_err: string
		sr_ok: bool
		_, monica_sr, sr_err, sr_ok = mcapnp.restorer_save_str(restorer, client, srt)
		if !sr_ok {
			fmt.eprintfln("%s: could not register the MONICA sturdy ref: %s", APP_NAME, sr_err)
			os.exit(1)
		}
	} else {
		// No Restorer, so no token: the bootstrap address IS the reference.
		monica_sr = fmt.aprintf("capnp://%s:%d", host, capnp_dyn.server_port(server))
	}
	if output_sturdy_refs && len(monica_sr) > 0 {
		fmt.printfln("monicaSR=%s", monica_sr)
	}

	// C++: kj::NEVER_DONE.wait(ioContext.waitScope) - the shim runs the event loop
	// on the server's own background thread, so this thread just has to stay alive.
	for {
		time.sleep(1 * time.Second)
	}
}
