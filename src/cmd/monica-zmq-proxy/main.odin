// Port of src/run/monica-zmq-proxy-main.cpp - the monica-zmq-proxy CLI: binds
// a frontend and a backend socket and runs zmq_proxy between them. The Docker
// image's supervisord.conf runs two of these (jobs in, results out) in front
// of the monica-zmq-server workers.
//
// The command line (docs/how-to-use.md, "The servers' command lines"): --sockets KIND says the socket
// types; the C++ options (-pps, -prs, -fst, -bst, ...) still work with a
// deprecation warning. -c/--start-control-node and -d are accepted and do
// nothing (with a warning): the C++ shells out to a `monica-zmq-control`
// binary that neither the C++ CMake build nor this port produces, and the
// proxy has no debug output. A port that is not a number is an error (the
// C++ stoi() aborted).
package main

import version "../../monica/version"
import "core:c"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import tl "../../support/tools"
import zmq "../../support/zeromq"

APP_NAME :: "monica-zmq-proxy"
VERSION :: version.VERSION

// C++: monica-zmq-defaults.h
DEF_PROXY_FRONTEND_PORT :: 5555
DEF_PROXY_BACKEND_PORT :: 5566

OPTIONS := []tl.Cli_Option {
	{long = "--help", short = "-h", help = "this help"},
	{long = "--help-deprecated", help = "the old options that still work"},
	{long = "--version", short = "-v", help = "the version"},
	{long = "--log", value = "LEVEL", help = "what to say on stderr: " + tl.LOG_LEVEL_NAMES + " (default: warning)"},
	{
		long = "--frontend",
		short = "-f",
		value = "PORT",
		aliases = {"--frontend-port"},
		help = "the clients connect here (default 5555)",
	},
	{
		long = "--backend",
		short = "-b",
		value = "PORT",
		aliases = {"--backend-port"},
		help = "the servers connect here (default 5566)",
	},
	{
		long = "--sockets",
		value = "KIND",
		help = "router-dealer (default), pull-push, pull-router, or FRONT-BACK\nwith any two of router, dealer, push, pull, req, rep",
	},
	// the C++ options
	{long = "--pull-push-sockets", short = "-pps", deprecated = "use --sockets pull-push"},
	{long = "--pipeline-ports", short = "-p", deprecated = "use --sockets pull-push"},
	{long = "--pull-router-sockets", short = "-prs", deprecated = "use --sockets pull-router"},
	{long = "--frontend-socket-type", short = "-fst", value = "TYPE", deprecated = "use --sockets TYPE-BACKEND"},
	{
		long = "--backend-socket-type",
		short = "-bst",
		value = "TYPE",
		aliases = {"--backend-type"},
		deprecated = "use --sockets FRONTEND-TYPE",
	},
	{
		long = "--start-control-node",
		short = "-c",
		value = "PORT",
		optional = true,
		deprecated = "it is ignored: there is no control node",
	},
	{long = "--debug", short = "-d", deprecated = "it is ignored: the proxy has nothing to say"},
	{long = "--print-config", hidden = true},
}

// C++: auto parseSocketType = [](const string &s)
parse_socket_type :: proc(s: string) -> (zmq.Socket_Type, bool) {
	switch strings.to_lower(s, context.temp_allocator) {
	case "router": return .ROUTER, true
	case "dealer": return .DEALER, true
	case "push":   return .PUSH, true
	case "pull":   return .PULL, true
	case "req":    return .REQ, true
	case "rep":    return .REP, true
	}
	return {}, false
}

bind_or_exit :: proc(s: ^zmq.Socket, port: int) {
	address := fmt.ctprintf("tcp://*:%d", port)
	if zmq.bind(s, address) != 0 {
		fmt.eprintfln(
			"Couldn't bind %s socket to address: %s! Error: [%s]",
			APP_NAME,
			address,
			zmq.strerror(zmq.errno()),
		)
		os.exit(1)
	}
}

fail :: proc(format: string, args: ..any) -> ! {
	fmt.eprintf("%s: ", APP_NAME)
	fmt.eprintfln(format, ..args)
	os.exit(1)
}

parse_port :: proc(option, s: string) -> int {
	port, ok := strconv.parse_int(s)
	if !ok || port < 0 || port > 65535 {
		fail("%s takes a port number, not %q", option, s)
	}
	return port
}

main :: proc() {
	context.logger = tl.set_console_logger()

	parsed, err := tl.cli_parse(OPTIONS, os.args[1:])
	if err != "" {
		fail("%s", err)
	}

	frontend_port := DEF_PROXY_FRONTEND_PORT
	backend_port := DEF_PROXY_BACKEND_PORT
	frontend_type := zmq.Socket_Type.ROUTER
	backend_type := zmq.Socket_Type.DEALER
	print_config := false
	log_level := tl.console_logger.lowest_level

	for a in parsed.args {
		switch a.name {
		case "":
			fail("no arguments besides the options, not %q; try --help", a.value)
		case "--help":
			tl.cli_print_help(fmt.tprintf("%s [OPTIONS]", APP_NAME), "Binds a frontend and a backend socket and passes the messages between them.", OPTIONS)
			os.exit(0)
		case "--help-deprecated":
			tl.cli_print_help_deprecated(APP_NAME, OPTIONS)
			os.exit(0)
		case "--version":
			fmt.printfln("%s version %s", APP_NAME, VERSION)
			os.exit(0)
		case "--log":
			ok: bool
			if log_level, ok = tl.parse_log_level(a.value); !ok {
				fail("--log takes %s, not %q", tl.LOG_LEVEL_NAMES, a.value)
			}
		case "--frontend":
			frontend_port = parse_port(a.spelling, a.value)
		case "--backend":
			backend_port = parse_port(a.spelling, a.value)
		case "--sockets":
			kinds := strings.split(a.value, "-", context.temp_allocator)
			ok1, ok2: bool
			if len(kinds) == 2 {
				frontend_type, ok1 = parse_socket_type(kinds[0])
				backend_type, ok2 = parse_socket_type(kinds[1])
			}
			if !ok1 || !ok2 {
				fail("--sockets takes FRONT-BACK with router, dealer, push, pull, req or rep (router-dealer, pull-push, ...), not %q", a.value)
			}
		case "--pull-push-sockets", "--pipeline-ports":
			frontend_type, backend_type = .PULL, .PUSH
		case "--pull-router-sockets":
			frontend_type, backend_type = .PULL, .ROUTER
		case "--frontend-socket-type":
			ok: bool
			if frontend_type, ok = parse_socket_type(a.value); !ok {
				fail("%s takes router, dealer, push, pull, req or rep, not %q", a.spelling, a.value)
			}
		case "--backend-socket-type":
			ok: bool
			if backend_type, ok = parse_socket_type(a.value); !ok {
				fail("%s takes router, dealer, push, pull, req or rep, not %q", a.spelling, a.value)
			}
		case "--start-control-node", "--debug":
		// ignored (the file header)
		case "--print-config":
			print_config = true
		}
	}
	context.logger = tl.set_console_logger(log_level)
	tl.cli_log_deprecations(APP_NAME, parsed)

	if print_config {
		fmt.printfln("frontend: %v %d", frontend_type, frontend_port)
		fmt.printfln("backend: %v %d", backend_type, backend_port)
		os.exit(0)
	}

	zmq_context := zmq.ctx_new()

	// socket facing clients
	frontend := zmq.socket(zmq_context, frontend_type)
	bind_or_exit(frontend, frontend_port)

	// socket facing services
	backend := zmq.socket(zmq_context, backend_type)
	if backend_type == .ROUTER {
		mandatory: c.int = 1
		zmq.setsockopt(backend, .ROUTER_MANDATORY, &mandatory, size_of(mandatory))
	}
	bind_or_exit(backend, backend_port)

	// Only returns on error (e.g. the context being terminated).
	if zmq.proxy(frontend, backend, nil) != 0 {
		fmt.eprintfln("Couldn't start proxy! Error: [%s]", zmq.strerror(zmq.errno()))
		os.exit(1)
	}
}
