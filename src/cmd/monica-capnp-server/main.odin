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
// These RestorableServiceMain options are still accepted-and-ignored rather than
// silently dropped, since they only mean something for the parts of the Restorer
// that are not ported: --restorer_container_sr, --service_container_sr,
// --registrar_sr, --reg_name, --reg_category, --local_host, --sr_host,
// --sr_port, --check_IP, --check_port, --startup_info_writer_sr,
// --startup_info_id, --init_from_storage.
//
// NOTE(c++-quirk): -h is --host, NOT help - RestorableServiceMain binds it that
// way and kj::MainBuilder spells help --help. Reproduced.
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

print_help :: proc() {
	fmt.printfln("%s [options]", APP_NAME)
	fmt.println()
	fmt.println("Offers a MONICA as a Cap'n Proto service.")
	fmt.println()
	fmt.println("options:")
	fmt.println()
	fmt.println("     --help ... this help output")
	fmt.printfln(" -v | --version ... outputs %s version", APP_NAME)
	fmt.println()
	fmt.printfln("      --log LEVEL ... what to say on stderr: %s (default: warning)", tl.LOG_LEVEL_NAMES)
	fmt.println(" -d | --debug ... --log debug")
	fmt.println(" -n | --name [NAME] ... name of service")
	fmt.println("      --description [TEXT] ... description of service")
	fmt.printfln(" -h | --host [HOST] (default: %s) ... host/IP to bind to (NOT help)", DEF_HOST)
	fmt.printfln(" -p | --port [PORT] (default: %s) ... port to bind to, 0 picks a free one", DEF_PORT)
	fmt.println(" -t | --srt [TOKEN] ... use a fixed sturdy ref token instead of a fresh UUID4")
	fmt.println(
		"      --serve-as-bootstrap ... serve MONICA itself as the bootstrap capability, so a client",
	)
	fmt.println(
		"                               can connect to capnp://HOST:PORT with no token (default: a",
	)
	fmt.println("                               Restorer is the bootstrap, as in the C++ server)")
	fmt.println("      --output_srs ... print the sturdy ref clients should connect to, to stdout")
	fmt.printfln(
		"      --schemas [DIR] (default: $%s, else the schemas built in) ... a zalfmas_capnp_schemas directory to use instead of the built-in ones",
		SCHEMA_DIR_ENV,
	)
	fmt.println(
		"      --old-env accept|warn|reject (default: accept) ... requests are format 2 (\"format\": \"monica/2\"); an old env (\"type\": \"Env\") is converted, converted with a warning in the reply, or refused",
	)
	fmt.printfln(
		"      --set-cache-mb N (default: %d) ... memory for the parameter sets requests may give by hash (%s); 0: none",
		run.SET_CACHE_DEFAULT_MB,
		`{"sha256": ...}`,
	)
	fmt.println()
	fmt.println("Options accepted but ignored, for the Restorer parts that are not ported:")
	fmt.println(
		"      --restorer_container_sr, --service_container_sr, --registrar_sr, --reg_name,",
	)
	fmt.println(
		"      --reg_category, --local_host, --sr_host, --sr_port, --check_IP, --check_port,",
	)
	fmt.println("      --startup_info_writer_sr, --startup_info_id, --init_from_storage")
}

// Options that take an argument and are accepted purely for command-line
// compatibility with the C++ - see the file header.
@(private)
IGNORED_WITH_ARG :: []string {
	"--restorer_container_sr",
	"--service_container_sr",
	"--registrar_sr",
	"--reg_name",
	"--reg_category",
	"--local_host",
	"--sr_host",
	"--sr_port",
	"--check_IP",
	"--check_port",
	"--startup_info_writer_sr",
	"--startup_info_id",
	"--init_from_storage",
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

	i := 1
	for i < len(args) {
		arg := args[i]
		has_value := i + 1 < len(args)

		ignored := false
		for opt in IGNORED_WITH_ARG {
			if arg == opt {
				ignored = true
				if has_value {
					i += 1
				}
				break
			}
		}
		if ignored {
			i += 1
			continue
		}

		switch {
		case arg == "-d" || arg == "--debug":
			started_server_in_debug_mode = true
			log_level = .Debug
		case arg == "--log" && has_value:
			i += 1
			level, ok := tl.parse_log_level(args[i])
			if !ok {
				fmt.eprintfln("%s: --log takes %s, not %q", APP_NAME, tl.LOG_LEVEL_NAMES, args[i])
				os.exit(1)
			}
			log_level = level
		case (arg == "-n" || arg == "--name") && has_value:
			i += 1
			name = args[i]
		case arg == "--description" && has_value:
			i += 1
			description = args[i]
		case (arg == "-h" || arg == "--host") && has_value:
			i += 1
			host = args[i]
		case (arg == "-p" || arg == "--port") && has_value:
			i += 1
			port = args[i]
		case (arg == "-t" || arg == "--srt") && has_value:
			i += 1
			srt = args[i]
		case arg == "--output_srs":
			output_sturdy_refs = true
		case arg == "--serve-as-bootstrap":
			service_as_bootstrap = true
		case arg == "--schemas" && has_value:
			i += 1
			schema_root = args[i]
		case arg == "--old-env" && has_value:
			i += 1
			ok: bool
			if old_env_policy, ok = run.old_env_policy_from_string(args[i]); !ok {
				fmt.eprintfln("%s: --old-env takes accept, warn or reject, not %q", APP_NAME, args[i])
				os.exit(1)
			}
		case arg == "--set-cache-mb" && has_value:
			i += 1
			mb, ok := strconv.parse_int(args[i])
			if !ok || mb < 0 {
				fmt.eprintfln("%s: --set-cache-mb takes a number of MB (0: none), not %q", APP_NAME, args[i])
				os.exit(1)
			}
			set_cache_mb = mb
		case arg == "--help":
			print_help()
			os.exit(0)
		case arg == "-v" || arg == "--version":
			fmt.printfln("%s version %s", APP_NAME, VERSION)
			os.exit(0)
		case:
			fmt.eprintfln("%s: unrecognized option '%s'; try --help", APP_NAME, arg)
			os.exit(1)
		}
		i += 1
	}
	context.logger = tl.set_console_logger(log_level)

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
