// The command line parser of monica-run and the servers (docs/plan-server-cli.md).
// A program describes its options in a table of Cli_Option; cli_parse reads
// os.args with it, and cli_print_help writes the help from the same table, so
// help and code cannot drift apart. The same rules everywhere:
//
// - `--opt VALUE` and `--opt=VALUE`; a short option (`-o`) takes its value as
//   the next argument.
// - An unknown option is an error ("try --help"), an option missing its value
//   too. `--` ends the options.
// - Old spellings: `aliases` are accepted silently and shown nowhere (the
//   underscore names other programs pass, `--output_srs`, ...);
//   `deprecated_aliases` are accepted with a warning naming the new spelling.
//   An option with `deprecated` set is an old option of its own (`-bi`): it
//   works, warns, and is listed by --help-deprecated only. `removed`: an error
//   saying what replaces it.
// - The warnings go to the log at level warning (cli_log_deprecations, after
//   --log is known), once per spelling.
package tools

import "core:fmt"
import "core:log"
import "core:strings"

Cli_Option :: struct {
	long:               string, // "--pull": the name shown and the key the program switches on
	short:              string, // "-i" or ""
	value:              string, // the value's name in the help ("ADDRESS"); "" for a flag
	optional:           bool, // the value may be left out: the next argument is the value only if it is not an option
	help:               string, // lines separated by "\n"
	aliases:            []string, // accepted silently, shown nowhere
	deprecated_aliases: []string, // accepted with a warning: use `long`
	deprecated:         string, // the option is an old one: what to do instead ("use --log debug")
	removed:            string, // the option is gone: what to use instead (an error)
	hidden:             bool, // accepted, shown nowhere (test options)
}

// One option or positional argument as given.
Cli_Arg :: struct {
	name:      string, // the option's `long` ("" for a positional)
	spelling:  string, // as written on the command line
	value:     string,
	has_value: bool,
}

Cli_Result :: struct {
	args:         [dynamic]Cli_Arg,
	deprecations: [dynamic]string, // "-bi is deprecated: use --pull bind:ADDRESS"
}

// The spelling's option: (index, is the spelling deprecated, what to use instead)
@(private)
cli_find :: proc(options: []Cli_Option, spelling: string) -> (index: int, deprecated: bool, instead: string) {
	for o, i in options {
		if o.long == spelling || (o.short != "" && o.short == spelling) {
			return i, o.deprecated != "", o.deprecated
		}
		for a in o.aliases {
			if a == spelling {
				return i, o.deprecated != "", o.deprecated
			}
		}
		for a in o.deprecated_aliases {
			if a == spelling {
				return i, true, o.deprecated != "" ? o.deprecated : fmt.tprintf("use %s", o.long)
			}
		}
	}
	return -1, false, ""
}

@(private)
cli_is_option :: proc(arg: string) -> bool {
	if len(arg) < 2 || arg[0] != '-' {
		return false
	}
	// a negative number is a value
	c := arg[1]
	return !(c >= '0' && c <= '9' || c == '.')
}

// Reads args (os.args[1:]) with the options table. err is the message to print
// ("unrecognized option '-x'; try --help"), without the program's name.
cli_parse :: proc(
	options: []Cli_Option,
	args: []string,
	allocator := context.allocator,
) -> (
	res: Cli_Result,
	err: string,
) {
	res.args = make([dynamic]Cli_Arg, allocator)
	res.deprecations = make([dynamic]string, allocator)
	only_positionals := false
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		if only_positionals || !cli_is_option(arg) {
			append(&res.args, Cli_Arg{spelling = arg, value = arg, has_value = true})
			continue
		}
		if arg == "--" {
			only_positionals = true
			continue
		}
		spelling, inline_value, has_inline := arg, "", false
		if strings.has_prefix(arg, "--") {
			if eq := strings.index_byte(arg, '='); eq > 0 {
				spelling, inline_value, has_inline = arg[:eq], arg[eq + 1:], true
			}
		}
		index, deprecated, instead := cli_find(options, spelling)
		if index < 0 {
			return res, fmt.aprintf("unrecognized option '%s'; try --help", spelling, allocator = allocator)
		}
		o := options[index]
		if o.removed != "" {
			return res, fmt.aprintf("%s is gone: %s", spelling, o.removed, allocator = allocator)
		}
		if deprecated {
			msg := fmt.aprintf("%s is deprecated: %s", spelling, instead, allocator = allocator)
			seen := false
			for d in res.deprecations {
				seen ||= d == msg
			}
			if !seen {
				append(&res.deprecations, msg)
			}
		}
		a := Cli_Arg {
			name     = o.long,
			spelling = spelling,
		}
		switch {
		case o.value == "":
			if has_inline {
				return res, fmt.aprintf("%s takes no value", spelling, allocator = allocator)
			}
		case has_inline:
			a.value, a.has_value = inline_value, true
		case i + 1 < len(args) && !cli_is_option(args[i + 1]):
			i += 1
			a.value, a.has_value = args[i], true
		case !o.optional:
			return res, fmt.aprintf("%s needs a value: %s %s", spelling, spelling, o.value, allocator = allocator)
		}
		append(&res.args, a)
	}
	return res, ""
}

// The parse's deprecation warnings, at level warning (call after context.logger
// has the --log level).
cli_log_deprecations :: proc(app: string, res: Cli_Result) {
	for d in res.deprecations {
		log.warnf("%s: %s", app, d)
	}
}

// "-i, --pull ADDRESS"
@(private)
cli_left :: proc(o: Cli_Option, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	if o.short != "" {
		fmt.sbprintf(&b, "%s, ", o.short)
	} else {
		strings.write_string(&b, "    ")
	}
	strings.write_string(&b, o.long)
	if o.value != "" {
		fmt.sbprintf(&b, o.optional ? " [%s]" : " %s", o.value)
	}
	return strings.to_string(b)
}

@(private)
cli_print_options :: proc(options: []Cli_Option, deprecated: bool) {
	width := 0
	for o in options {
		if o.hidden || o.removed != "" || (o.deprecated != "") != deprecated {
			continue
		}
		width = max(width, len(cli_left(o, context.temp_allocator)))
	}
	width = min(width, 28)
	for o in options {
		if o.hidden || o.removed != "" || (o.deprecated != "") != deprecated {
			continue
		}
		left := cli_left(o, context.temp_allocator)
		help := o.help
		if deprecated {
			help = o.deprecated
		}
		lines := strings.split(help, "\n", context.temp_allocator)
		if len(left) > width {
			fmt.printfln("  %s", left)
			for l in lines {
				fmt.printfln("  %*s  %s", width, "", l)
			}
		} else {
			for l, k in lines {
				fmt.printfln("  %-*s  %s", width, k == 0 ? left : "", l)
			}
		}
	}
}

// The help: the usage line, a text, the options (not the deprecated and hidden
// ones), and a text after them.
cli_print_help :: proc(usage, intro: string, options: []Cli_Option, outro := "") {
	fmt.printfln("usage: %s", usage)
	if intro != "" {
		fmt.println()
		fmt.println(intro)
	}
	fmt.println()
	fmt.println("options:")
	cli_print_options(options, false)
	if outro != "" {
		fmt.println()
		fmt.println(outro)
	}
}

// --help-deprecated: the old options that still work, and what replaces them.
cli_print_help_deprecated :: proc(app: string, options: []Cli_Option, outro := "") {
	fmt.printfln("%s: old options that still work (with a warning) until MONICA 5:", app)
	fmt.println()
	cli_print_options(options, true)
	any_alias := false
	for o in options {
		if len(o.deprecated_aliases) > 0 && o.deprecated == "" && !o.hidden {
			if !any_alias {
				fmt.println()
				fmt.println("old spellings of current options:")
				any_alias = true
			}
			fmt.printfln("  %s: use %s", strings.join(o.deprecated_aliases, ", ", context.temp_allocator), o.long)
		}
	}
	if outro != "" {
		fmt.println()
		fmt.println(outro)
	}
}
