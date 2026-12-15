// Port of run/serve-monica-zmq.{h,cpp} of the C++ MONICA 3 (serveZmqMonicaFull), plus the
// Msg struct and receiveMsg/s_send/s_sendmore helpers from
// mas_cpp_misc/zeromq/zmq-helper.{h,cpp} that it depends on.
//
// Not ported (see also run_monica.odin's file header): Cap'n Proto sturdy-ref support (INCLUDE_SR_SUPPORT - the
// kj::setupAsyncIo/ConnectionManager, soil-profile and climate-timeseries
// sturdy-ref branches). Intercropping (isIC) runs as in monica-run
// (run_env_monica: run_monica_ic's two linked runs instead of the C++ second
// MonicaModel), the reply the C++ "1"/"2" object. The debug() trace calls are dropped -
// MONICA logs with core:log instead (tools/logging.odin; a request's warnings
// go into its reply), and the env's debug mode is gone: -d is --log debug
// (the servers' options: docs/open-issues.md).
//
// A request is today's env ("type": "Env") or a format 2 document: env_merge
// turns it into the resolved format 2 document (env_format2.odin), whose
// climate (climate.files/text/data, read with climate.csv) read_env_climate
// reads - real producers (examples/Hohenfinow2/python/run-producer.py) send
// pathToClimateCSV and csvViaHeaderOptions and expect the server to read the
// CSV itself.
//
// zmq::error_t exceptions (thrown by cppzmq on every failed bind/connect/
// send/recv) have no Odin analogue; the vendored bindings return C rc codes
// instead, so the C++'s nested try/catch cascade is flattened into sequential
// rc checks with early returns/continues, preserving which failures are fatal
// to serve_zmq_monica_full (receive/send/control socket bind|connect) versus
// which are merely logged and retried (a single message's recv/send).
package run

import "core:c"
import "core:fmt"
import "core:mem"
import mio "../io"
import clim "../../support/climate"
import jx "../../support/jsonx"
import tl "../../support/tools"
import zmq "../../support/zeromq"
import "core:strings"

// ---------------------------------------------------------------------------
// Msg / zmq-helper - port of mas_cpp_misc/zeromq/zmq-helper.{h,cpp}
// ---------------------------------------------------------------------------

// C++: struct Tools::Msg
Msg :: struct {
	json:  jx.Value,
	err:   string,
	topic: string,
	msg:   string,
	valid: bool,
}

// C++: string Msg::type() const
msg_type :: proc(m: ^Msg) -> string {
	return jx.string_value_of(jx.get(m.json, "type"))
}

// C++: Msg Tools::receiveMsg(zmq::socket_t&, int, bool)
receive_msg :: proc(
	socket: ^zmq.Socket,
	topic_char_count: int = 0,
	non_blocking_mode: bool = false,
	allocator := context.allocator,
) -> Msg {
	zmsg: zmq.Message
	rc := zmq.msg_init(&zmsg)
	assert(rc == 0)
	defer zmq.msg_close(&zmsg)

	flags := zmq.Send_Recv_Options.None
	if non_blocking_mode {
		flags = .DONTWAIT
	}
	size := zmq.msg_recv(&zmsg, socket, flags)
	if size == -1 {
		return Msg{valid = false}
	}

	raw := make([]byte, int(size), allocator)
	mem.copy(raw_data(raw), zmq.msg_data(&zmsg), int(size))
	str_msg := string(raw)

	topic := ""
	if topic_char_count > 0 && topic_char_count <= len(str_msg) {
		topic = str_msg[:topic_char_count]
		str_msg = str_msg[topic_char_count:]
	}

	// raw is in `allocator` already: the parser keeps slices of it
	pr := jx.parse(str_msg, "", allocator, copy_text = false)
	if tl.success(pr.errs) {
		return Msg{json = pr.result, topic = topic, valid = true}
	}

	err := ""
	if len(pr.errs.errors) > 0 {
		err = pr.errs.errors[0]
	}
	return Msg{json = jx.Value{}, err = err, topic = topic, msg = str_msg, valid = true}
}

// C++: bool Tools::s_send(zmq::socket_t&, const std::string&)
s_send :: proc(socket: ^zmq.Socket, s: string) -> bool {
	return zmq.send_string(socket, s)
}

// C++: bool Tools::s_sendmore(zmq::socket_t&, const std::string&)
s_sendmore :: proc(socket: ^zmq.Socket, s: string) -> bool {
	return zmq.send_string_more(socket, s)
}

// ---------------------------------------------------------------------------
// socket configuration - port of serve-monica-zmq.h
// ---------------------------------------------------------------------------

// C++: enum monica::SocketType
Socket_Kind :: enum {
	Reply,
	ProxyReply,
	Pull,
	Push,
	Subscribe,
	Router,
	Dealer,
}

// C++: enum monica::SocketRole
Socket_Role :: enum {
	ReceiveJob,
	SendResult,
	Control,
}

// C++: enum monica::SocketOp
Socket_Op :: enum {
	Bind,
	Connect,
}

// C++: struct monica::SocketConfig
Socket_Config :: struct {
	type:      Socket_Kind,
	addresses: [dynamic]string,
	op:        Socket_Op,
}

@(private)
addresses_equal :: proc(a, b: []string) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i in 0 ..< len(a) {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

@(private)
bind_or_connect_all :: proc(socket: ^zmq.Socket, addresses: []string, op: Socket_Op) -> bool {
	for addr in addresses {
		caddr := strings.clone_to_cstring(addr, context.temp_allocator)
		rc: c.int = op == .Connect ? zmq.connect(socket, caddr) : zmq.bind(socket, caddr)
		if rc != 0 {
			return false
		}
	}
	return true
}

// C++: the "Env" branch of serveZmqMonicaFull's message loop
// (serve-monica-zmq.cpp:154-260). With intercropping (run_env_monica) also
// the intercrop's output (ic_out), the reply both as {"1": ..., "2": ...}.
// NOTE(deviation): what MONICA logs while handling the request (log.warnf: an
// output written as 0, a climate file not appended, ...) goes into the
// reply's warnings as well (once each) - the C++ printed it on the server's
// console only.
@(private)
handle_env_message :: proc(
	msg_json: jx.Value,
	path_to_soil_dir: string,
	started_server_in_debug_mode: bool,
	old_env_policy: Old_Env_Policy,
	set_cache: ^Set_Cache,
	allocator := context.allocator,
) -> (out: mio.Output, ic_out: ^mio.Output) {
	context.allocator = allocator
	collector: tl.Log_Collector
	tl.log_collector_init(&collector, tl.console_logger, allocator)
	context.logger = tl.log_collector_logger(&collector)
	out, ic_out = handle_env_message_logged(msg_json, path_to_soil_dir, started_server_in_debug_mode, old_env_policy, set_cache, allocator)
	append(&out.warnings, ..collector.messages[:])
	return
}

@(private)
handle_env_message_logged :: proc(
	msg_json: jx.Value,
	path_to_soil_dir: string,
	started_server_in_debug_mode: bool,
	old_env_policy: Old_Env_Policy,
	set_cache: ^Set_Cache,
	allocator := context.allocator,
) -> (out: mio.Output, ic_out: ^mio.Output) {
	// The request's allocator (an arena in the servers) is also the ambient
	// one for building the env and running the model, so that what MONICA
	// allocates without naming an allocator - arrays and maps growing from
	// their zero value - goes with the request instead of staying on the heap
	// (docs/performance.md O3). Process-lifetime caches name the heap explicitly
	// (tools.process_cache_allocator); nothing in here frees through the
	// context what was allocated elsewhere. The same for temp allocations: the
	// thread's temp allocator is never reset in a server (run_monica's day loop
	// has its own).
	context.allocator = allocator
	context.temp_allocator = allocator

	custom_id := request_custom_id(msg_json)
	out.custom_id = custom_id
	is_no_data_pass_through := jx.is_object(custom_id) && jx.bool_value_of(jx.get(custom_id, "nodata"))

	if is_no_data_pass_through {
		return
	}

	// format 2 natively, the old env converted (or refused: --old-env)
	policy_errs := check_old_env(msg_json, old_env_policy, allocator)
	if tl.failure(policy_errs) {
		out.errors = policy_errs.errors
		out.warnings = policy_errs.warnings
		return
	}

	env: Env
	sets := Request_Sets{cache = set_cache, unknown = make([dynamic]string, allocator)}
	merge_errs := env_merge(&env, msg_json, path_to_soil_dir, allocator, &sets)
	tl.append_errors(&merge_errs, policy_errs)

	if !tl.success(merge_errs) {
		out.errors = merge_errs.errors
		out.warnings = merge_errs.warnings
		out.unknown_hashes = sets.unknown
		return
	}

	eda := read_env_climate(&env, allocator)

	if tl.success(eda.errs) {
		out, ic_out = run_env_monica(&env, allocator)
		out.custom_id = custom_id
	} else if len(env.intercrops) > 0 {
		// the C++ replied with both outputs for intercropping, the second one empty
		ic_out = new_clone(mio.Output{custom_id = custom_id}, allocator)
	}
	// C++: out.errors = eda.errors; - appended rather than assigned, because
	// run_monica can now put an error there itself (the empty-soil-profile guard;
	// see its comment in run_monica.odin) and assigning would drop it, leaving the
	// client with an empty result and no reason. The C++ can assign safely only
	// because runMonica there never sets Output.errors at all.
	if out.errors == nil {
		out.errors = make([dynamic]string, allocator)
	}
	if out.warnings == nil {
		out.warnings = make([dynamic]string, allocator)
	}
	append(&out.errors, ..eda.errs.errors[:])
	// NOTE(deviation): the env's warnings too (format 2's, --old-env warn's);
	// the C++ dropped them on success
	append(&out.warnings, ..merge_errs.warnings[:])
	append(&out.warnings, ..eda.errs.warnings[:])

	return
}

// C++: void monica::serveZmqMonicaFull(zmq::context_t*, map<SocketRole, SocketConfig>)
serve_zmq_monica_full :: proc(
	zmq_context: ^zmq.Context,
	socket_addresses: map[Socket_Role]Socket_Config,
	activate_debug: bool,
	old_env_policy: Old_Env_Policy = .Accept,
	set_cache: ^Set_Cache = nil, // parameter sets by hash; nil: none
) {
	started_server_in_debug_mode := activate_debug

	if len(socket_addresses) == 0 {
		fmt.eprintln("No supplied address for a receiving zmq socket! Exiting.")
		return
	}

	path_to_soil_dir := tl.fix_system_separator(
		tl.replace_env_vars("${MONICA_PARAMETERS}/soil/", context.allocator),
		context.allocator,
	)

	rconfig: Socket_Config
	if cfg, ok := socket_addresses[.ReceiveJob]; ok {
		rconfig = cfg
	}
	r_addresses := rconfig.addresses[:]
	receive_socket_type := zmq.Socket_Type.REP
	if rconfig.type == .Pull {
		receive_socket_type = .PULL
	}
	socket := zmq.socket(zmq_context, receive_socket_type)

	if !bind_or_connect_all(socket, r_addresses, rconfig.op) {
		fmt.eprintf(
			"Couldn't %s zmq socket to address: %s! Error: %s\n",
			rconfig.op == .Bind ? "bind" : "connect",
			strings.join(r_addresses, ",", context.temp_allocator),
			zmq.zmq_error_cstring(),
		)
		return
	}

	s_addresses := r_addresses
	sconfig: Socket_Config
	if cfg, ok := socket_addresses[.SendResult]; ok {
		sconfig = cfg
		s_addresses = sconfig.addresses[:]
	}
	send_socket_type := zmq.Socket_Type.PUSH
	if sconfig.type == .Router {
		send_socket_type = .ROUTER
	}
	send_socket := zmq.socket(zmq_context, send_socket_type)
	distinct_send_socket := !addresses_equal(s_addresses, r_addresses)

	c_addresses := r_addresses
	cconfig: Socket_Config
	if cfg, ok := socket_addresses[.Control]; ok {
		cconfig = cfg
		c_addresses = cconfig.addresses[:]
	}
	control_socket := zmq.socket(zmq_context, .SUB)
	distinct_control_socket := !addresses_equal(c_addresses, r_addresses)

	if distinct_send_socket {
		if !bind_or_connect_all(send_socket, s_addresses, sconfig.op) {
			fmt.eprintf(
				"Couldn't %s zmq push socket to address: %s! Error: %s\n",
				sconfig.op == .Bind ? "bind" : "connect",
				strings.join(s_addresses, ",", context.temp_allocator),
				zmq.zmq_error_cstring(),
			)
			return
		}
	}

	topic_char_count := 0
	if distinct_control_socket {
		topic := "finish"
		topic_char_count = len(topic)
		if !bind_or_connect_all(control_socket, c_addresses, cconfig.op) {
			fmt.eprintf(
				"Couldn't %s zmq subscribe socket to address: %s! Error: %s\n",
				cconfig.op == .Bind ? "bind" : "connect",
				strings.join(c_addresses, ",", context.temp_allocator),
				zmq.zmq_error_cstring(),
			)
			return
		}
		zmq.setsockopt_string(control_socket, .SUBSCRIBE, topic)
	}

	for {
		poll_items := [2]zmq.Poll_Item {
			{socket = socket, events = i16(zmq.Poll_Event.POLLIN)},
			{socket = control_socket, events = i16(zmq.Poll_Event.POLLIN)},
		}
		n_items: c.int = distinct_control_socket ? 2 : 1
		prc := zmq.poll(&poll_items[0], n_items, -1)
		if prc == -1 {
			fmt.eprintf(
				"Exception on trying to receive request message on zmq socket with address: %s! Will continue to receive requests! Error: [%s]\n",
				strings.join(r_addresses, ",", context.temp_allocator),
				zmq.zmq_error_cstring(),
			)
			continue
		}

		msg_arena: jx.Arena
		jx.arena_init(&msg_arena)
		defer jx.arena_destroy(&msg_arena)
		msg_allocator := jx.arena_allocator(&msg_arena)
		// temp allocations of this message (e.g. jx.dump's sorted keys) go with
		// it - the thread's temp allocator is never reset (docs/performance.md O3)
		context.temp_allocator = msg_allocator

		msg: Msg
		if int(poll_items[0].revents) & int(zmq.Poll_Event.POLLIN) != 0 {
			msg = receive_msg(socket, 0, false, msg_allocator)
		}
		if distinct_control_socket && int(poll_items[1].revents) & int(zmq.Poll_Event.POLLIN) != 0 {
			msg = receive_msg(control_socket, topic_char_count, false, msg_allocator)
		}

		msg_t := msg_type(&msg)
		if msg_t == "finish" {
			if rconfig.type != .Pull {
				result_msg := jx.obj(msg_allocator, {"type", jx.sl("ack")})
				reply_socket := distinct_send_socket ? send_socket : socket
				if !s_send(reply_socket, jx.dump(result_msg, msg_allocator)) {
					fmt.eprintf(
						"Exception on trying to reply to 'finish' request with 'ack' message on zmq socket with address(es): %s! Still will finish MONICA process!\n",
						strings.join(s_addresses, ",", context.temp_allocator),
					)
				}
			}
			zmq.setsockopt_int(send_socket, .LINGER, 0)
			zmq.close(send_socket)

			zmq.setsockopt_int(control_socket, .LINGER, 0)
			zmq.close(control_socket)

			zmq.setsockopt_int(socket, .LINGER, 0)
			zmq.close(socket)

			break
		} else if is_run_request(msg.json) {
			shared_id := request_shared_id(msg.json)
			// Each message is an independent run, and msg_arena (destroyed at the
			// end of this iteration) is what the previous one's cached values live
			// in - so drop them before they become dangling. Without this the
			// server died on its SECOND message; see reset_caches' own comment.
			reset_caches()
			out, ic_out := handle_env_message(msg.json, path_to_soil_dir, started_server_in_debug_mode, old_env_policy, set_cache, msg_allocator)

			reply_socket := distinct_send_socket ? send_socket : socket
			ok := true
			if shared_id != "" {
				ok = s_sendmore(reply_socket, shared_id)
			}
			if ok {
				ok = s_send(reply_socket, jx.dump(outputs_to_json(&out, ic_out, msg_allocator), msg_allocator))
			}
			if !ok {
				fmt.eprintf(
					"Exception on trying to reply with result message on zmq socket with address: %s! Will continue to receive requests!\n",
					strings.join(s_addresses, ",", context.temp_allocator),
				)
			}
		} else {
			result_msg := jx.obj(msg_allocator, {"type", jx.sl("error")})
			reply_socket := distinct_send_socket ? send_socket : socket
			if !s_send(reply_socket, jx.dump(result_msg, msg_allocator)) {
				fmt.eprintf(
					"Exception on trying to reply to '%s' request with 'error' message on zmq socket with address: %s! Still will finish MONICA process!\n",
					msg_t,
					strings.join(s_addresses, ",", context.temp_allocator),
				)
			}
		}
	}
}
