// Port of src/run/monica-zmq-server-main.cpp + src/run/monica-zmq-defaults.h -
// the monica-zmq-server CLI entry point. See run/serve_zmq.odin's file header
// for what serveZmqMonicaFull itself drops (Cap'n Proto sturdy-refs,
// Intercropping).
//
// The command line (docs/how-to-use.md, "The servers' command lines"): one mode, said by its option -
// --serve (REP), --proxy (REP behind a proxy's backend), --pull/--push (a
// pipeline) - with bind/connect as the address' prefix (bind:tcp://*:7777).
// The C++ options still work (-bi, -or, -d, ... with a deprecation warning).
// The control socket is gone (the C++ subscribed to tcp://localhost:8888 for
// "finish"; no monica-zmq-control exists): -c is accepted, warns and does
// nothing; a "finish" message on the work socket still ends the server.
package main

import version "../../monica/version"
import "core:c"
import "core:fmt"
import "core:log"
import "core:os"
import "core:strconv"
import "core:strings"
import mcapnp "../../monica/capnp"
import run "../../monica/run"
import tl "../../support/tools"
import zmq "../../support/zeromq"

APP_NAME :: "monica-zmq-server"
VERSION :: version.VERSION

// C++: monica-zmq-defaults.h
DEF_PROXY_BACKEND_ADDRESS :: "tcp://localhost:5566"
DEF_INPUT_ADDRESS :: "tcp://localhost:6666"
DEF_OUTPUT_ADDRESS :: "tcp://localhost:7777"
DEF_SERVE_ADDRESS :: "tcp://*:6666"

OPTIONS := []tl.Cli_Option {
	{long = "--help", short = "-h", help = "this help"},
	{long = "--help-deprecated", help = "the old options that still work"},
	{long = "--version", short = "-v", help = "the version (and ZeroMQ's)"},
	{long = "--log", value = "LEVEL", help = "what to say on stderr: " + tl.LOG_LEVEL_NAMES + " (default: warning)"},
	{
		long = "--serve",
		short = "-s",
		value = "ADDRESS",
		aliases = {"--serve-address"},
		help = "answer requests on ADDRESS, a REP socket, bound\n(the default mode, on " + DEF_SERVE_ADDRESS + ")",
	},
	{
		long = "--proxy",
		short = "-p",
		value = "ADDRESS,...",
		optional = true,
		aliases = {"--proxy-address"},
		help = "take requests from a proxy's backend (REP, connected;\ndefault " + DEF_PROXY_BACKEND_ADDRESS + ")",
	},
	{
		long = "--pull",
		short = "-i",
		value = "ADDRESS,...",
		aliases = {"--input", "--input-address"},
		help = "a pipeline: pull the requests from ADDRESS (PULL; default\n" + DEF_INPUT_ADDRESS + "); needs --push",
	},
	{
		long = "--push",
		short = "-o",
		value = "ADDRESS,...",
		optional = true,
		aliases = {"--output", "--output-address"},
		help = "a pipeline: push the results to ADDRESS (PUSH; default\n" + DEF_OUTPUT_ADDRESS + ")",
	},
	{long = "--router-out", help = "with --push: send the results over a ROUTER socket"},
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
	{long = "--bind-input", short = "-bi", deprecated = "use --pull bind:ADDRESS"},
	{long = "--connect-input", short = "-ci", deprecated = "use --pull ADDRESS (connect is the default)"},
	{long = "--bind-output", short = "-bo", deprecated = "use --push bind:ADDRESS"},
	{long = "--connect-output", short = "-co", deprecated = "use --push ADDRESS (connect is the default)"},
	{
		long = "--router-output-address",
		short = "-or",
		value = "ADDRESS,...",
		optional = true,
		deprecated = "use --push ADDRESS --router-out",
	},
	{long = "--control-address", short = "-c", value = "ADDRESS", deprecated = "it is ignored: the control socket is gone (\"finish\" on the work socket ends the server)"},
	{long = "--debug", short = "-d", deprecated = "use --log debug"},
	{long = "--print-config", hidden = true},
}

#assert(run.SET_CACHE_DEFAULT_MB == 64) // the help of --set-cache-mb

ADDRESS_HELP :: `An address is connect:ADDRESS (the default for --pull, --push and --proxy)
or bind:ADDRESS (the default for --serve), e.g. --push bind:tcp://*:7777.
Several addresses are separated by commas.`

Mode :: enum {
	Serve,
	Proxy,
	Pipeline,
}

// "bind:tcp://..., ..." -> the addresses without prefix and the op they say
// (default when none says one); err when they say different things.
split_addresses :: proc(s: string, default_op: run.Socket_Op) -> (addresses: [dynamic]string, op: run.Socket_Op, err: string) {
	op = default_op
	said := false
	for a in tl.split_string(s, ",") {
		this_op := default_op
		address := a
		this_said := false
		if strings.has_prefix(a, "bind:") {
			this_op, address, this_said = .Bind, a[len("bind:"):], true
		} else if strings.has_prefix(a, "connect:") {
			this_op, address, this_said = .Connect, a[len("connect:"):], true
		}
		if this_said {
			if said && this_op != op {
				return addresses, op, fmt.tprintf("%q: the addresses of one socket are all bind: or all connect:", s)
			}
			op, said = this_op, true
		}
		append(&addresses, address)
	}
	return
}

fail :: proc(format: string, args: ..any) -> ! {
	fmt.eprintf("%s: ", APP_NAME)
	fmt.eprintfln(format, ..args)
	os.exit(1)
}

main :: proc() {
	context.logger = tl.set_console_logger()
	log_level := tl.console_logger.lowest_level

	parsed, err := tl.cli_parse(OPTIONS, os.args[1:])
	if err != "" {
		fail("%s", err)
	}

	serve_address := DEF_SERVE_ADDRESS
	proxy_address := DEF_PROXY_BACKEND_ADDRESS
	input_address := DEF_INPUT_ADDRESS
	output_address := DEF_OUTPUT_ADDRESS
	modes: bit_set[Mode]
	pull_given, push_given, router_out := false, false, false
	input_op, output_op := run.Socket_Op.Connect, run.Socket_Op.Connect
	old_env_policy := run.Old_Env_Policy.Accept
	set_cache_mb := run.SET_CACHE_DEFAULT_MB
	print_config := false

	major, minor, patch: c.int
	zmq.version(&major, &minor, &patch)

	for a in parsed.args {
		switch a.name {
		case "":
			fail("no arguments besides the options, not %q; try --help", a.value)
		case "--help":
			tl.cli_print_help(fmt.tprintf("%s [MODE] [OPTIONS]", APP_NAME), "Runs MONICA for the requests that come in over ZeroMQ.", OPTIONS, ADDRESS_HELP)
			os.exit(0)
		case "--help-deprecated":
			tl.cli_print_help_deprecated(APP_NAME, OPTIONS)
			os.exit(0)
		case "--version":
			fmt.printfln("%s version %s ZeroMQ version: %d.%d.%d", APP_NAME, VERSION, major, minor, patch)
			os.exit(0)
		case "--log":
			ok: bool
			if log_level, ok = tl.parse_log_level(a.value); !ok {
				fail("--log takes %s, not %q", tl.LOG_LEVEL_NAMES, a.value)
			}
		case "--debug":
			log_level = .Debug
		case "--serve":
			modes += {.Serve}
			serve_address = a.value
		case "--proxy":
			modes += {.Proxy}
			if a.has_value {
				proxy_address = a.value
			}
		case "--pull":
			pull_given = true
			input_address = a.value
		case "--push", "--router-output-address":
			modes += {.Pipeline}
			push_given = true
			router_out ||= a.name == "--router-output-address"
			if a.has_value {
				output_address = a.value
			}
		case "--router-out":
			router_out = true
		case "--bind-input":
			input_op = .Bind
		case "--connect-input":
			input_op = .Connect
		case "--bind-output":
			output_op = .Bind
		case "--connect-output":
			output_op = .Connect
		case "--control-address":
		// the control socket is gone (the file header)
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
	}
	context.logger = tl.set_console_logger(log_level)
	tl.cli_log_deprecations(APP_NAME, parsed)

	if pull_given && !push_given {
		fail("--pull needs --push (a pipeline pulls the requests and pushes the results)")
	}
	if router_out && !push_given {
		fail("--router-out goes with --push")
	}
	if card(modes) > 1 {
		fail("one mode: --serve, --proxy or --pull/--push")
	}

	addresses := make(map[run.Socket_Role]run.Socket_Config)
	mode := Mode.Serve
	for m in modes {
		mode = m
	}
	switch mode {
	case .Pipeline:
		in_addresses, in_op, in_err := split_addresses(input_address, input_op)
		if in_err != "" {
			fail("--pull %s", in_err)
		}
		out_addresses, out_op, out_err := split_addresses(output_address, output_op)
		if out_err != "" {
			fail("--push %s", out_err)
		}
		addresses[.ReceiveJob] = run.Socket_Config{type = .Pull, addresses = in_addresses, op = in_op}
		addresses[.SendResult] = run.Socket_Config{type = router_out ? .Router : .Push, addresses = out_addresses, op = out_op}
	case .Proxy:
		as, op, e := split_addresses(proxy_address, .Connect)
		if e != "" {
			fail("--proxy %s", e)
		}
		addresses[.ReceiveJob] = run.Socket_Config{type = .ProxyReply, addresses = as, op = op}
	case .Serve:
		as, op, e := split_addresses(serve_address, .Bind)
		if e != "" {
			fail("--serve %s", e)
		}
		addresses[.ReceiveJob] = run.Socket_Config{type = .Reply, addresses = as, op = op}
	}

	if print_config {
		for role in run.Socket_Role {
			if cfg, ok := addresses[role]; ok {
				fmt.printfln("%v: %v %v %s", role, cfg.type, cfg.op, strings.join(cfg.addresses[:], ","))
			}
		}
		fmt.printfln("log: %v", log_level)
		fmt.printfln("old-env: %v", old_env_policy)
		fmt.printfln("set-cache-mb: %d", set_cache_mb)
		os.exit(0)
	}

	// sturdy refs in requests (climate.capnp, site.soil_profile): read with
	// the Cap'n Proto schemas built in
	if schema, err, ok := mcapnp.embedded_schema_paths(); ok {
		mcapnp.install_sturdy_ref_readers(schema)
	} else {
		log.warnf("%s: the built-in Cap'n Proto schemas: %s - sturdy refs in requests won't be read", APP_NAME, err)
	}

	zmq_context := zmq.ctx_new()
	defer zmq.ctx_term(zmq_context)
	run.serve_zmq_monica_full(zmq_context, addresses, log_level == .Debug, old_env_policy, run.set_cache_make(set_cache_mb * 1024 * 1024))
}
