// MONICA's logging (no C++ counterpart: the C++ printed with cout/cerr and
// its debug() stream). Library code logs with core:log - log.warnf for what a
// user should know about (an output that is written as 0, a renamed
// parameter directory, a climate file that can't be appended), log.debugf for
// what a run does (worksteps, files read). Nothing per day or per layer: the
// outputs are for that.
//
// Which logger: monica-run and the servers set stderr_logger (set_console_logger) (--log LEVEL,
// default warning); the servers wrap it in a Log_Collector per request, so the
// request's warnings go into the reply's "warnings". context.logger is per
// thread: a thread a run starts (intercropping) must be given it.
package tools

import "base:runtime"
import "core:fmt"
import "core:log"
import "core:strings"
import "core:sync"

LOG_LEVEL_NAMES :: "debug, info, warning, error"

// "debug", "info", "warning" (or "warn"), "error"
parse_log_level :: proc(s: string) -> (level: log.Level, ok: bool) {
	switch strings.to_lower(s, context.temp_allocator) {
	case "debug":
		return .Debug, true
	case "info":
		return .Info, true
	case "warning", "warn":
		return .Warning, true
	case "error":
		return .Error, true
	}
	return .Warning, false
}

// The process' logger (monica-run's, a server's, set by set_console_logger):
// for code that starts from a fresh context - a Cap'n Proto callback - to
// pass messages on to.
console_logger: log.Logger

// stderr_logger(lowest) as the process' logger: console_logger and the
// returned one, for context.logger.
set_console_logger :: proc(lowest := log.Level.Warning) -> log.Logger {
	console_logger = stderr_logger(lowest)
	return console_logger
}

// A logger writing "Warning: <text>" (Debug, Info, Warning, Error, Fatal) to
// stderr, one line per message.
stderr_logger :: proc(lowest := log.Level.Warning) -> log.Logger {
	return log.Logger{stderr_logger_proc, nil, lowest, nil}
}

@(private)
stderr_logger_proc :: proc(
	data: rawptr,
	level: log.Level,
	text: string,
	options: log.Options,
	location := #caller_location,
) {
	name: string
	switch {
	case level < .Info:
		name = "Debug"
	case level < .Warning:
		name = "Info"
	case level < .Error:
		name = "Warning"
	case level < .Fatal:
		name = "Error"
	case:
		name = "Fatal"
	}
	fmt.eprintfln("%s: %s", name, text)
}

// Collects the warnings (and errors) logged while it is context.logger - a
// server request's - and passes every message on to next as well. Each
// message once: "water balance wrong!" on 300 days is one warning. Thread-safe
// (both intercropping runs log into the request's collector).
Log_Collector :: struct {
	mutex:     sync.Mutex,
	messages:  [dynamic]string,
	allocator: runtime.Allocator,
	next:      log.Logger,
}

// The collector's messages are allocated with allocator (the request's).
log_collector_init :: proc(c: ^Log_Collector, next: log.Logger, allocator := context.allocator) {
	c.messages = make([dynamic]string, allocator)
	c.allocator = allocator
	c.next = next
}

// The logger to set as context.logger; c must outlive its use.
log_collector_logger :: proc(c: ^Log_Collector) -> log.Logger {
	lowest := log.Level.Warning
	if c.next.procedure != nil && c.next.lowest_level < lowest {
		lowest = c.next.lowest_level
	}
	return log.Logger{log_collector_proc, c, lowest, nil}
}

@(private)
log_collector_proc :: proc(
	data: rawptr,
	level: log.Level,
	text: string,
	options: log.Options,
	location := #caller_location,
) {
	c := (^Log_Collector)(data)
	if level >= .Warning {
		sync.guard(&c.mutex)
		for m in c.messages {
			if m == text {
				return // said already, also to next
			}
		}
		append(&c.messages, strings.clone(text, c.allocator))
	}
	if c.next.procedure != nil && level >= c.next.lowest_level {
		c.next.procedure(c.next.data, level, text, options, location)
	}
}
