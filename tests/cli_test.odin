// support/tools/cli.odin: the command line parser of monica-run and the
// servers (docs/plan-server-cli.md).
package tests

import "core:testing"
import tl "../src/support/tools"

@(private = "file")
OPTS := []tl.Cli_Option {
	{long = "--help", short = "-h"},
	{long = "--log", value = "LEVEL", deprecated_aliases = {"-l", "--log_level"}},
	{long = "--pull", short = "-i", value = "ADDRESS", aliases = {"--input-address"}},
	{long = "--push", short = "-o", value = "ADDRESS", optional = true},
	{long = "--env-in", value = "SR", aliases = {"--env_in_sr"}},
	{long = "--bind-input", short = "-bi", deprecated = "use --pull bind:ADDRESS"},
	{long = "--start-date", short = "-sd", value = "DATE", removed = "run.start"},
}

@(test)
test_cli_parse :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	res, err := tl.cli_parse(OPTS, {"-i", "tcp://a", "--push=tcp://b", "--env_in_sr", "sr", "doc.json", "--", "-x"})
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(res.args), 5)
	testing.expect_value(t, res.args[0].name, "--pull")
	testing.expect_value(t, res.args[0].value, "tcp://a")
	testing.expect_value(t, res.args[1].name, "--push")
	testing.expect_value(t, res.args[1].value, "tcp://b")
	testing.expect_value(t, res.args[2].name, "--env-in")
	testing.expect_value(t, res.args[2].spelling, "--env_in_sr")
	testing.expect_value(t, res.args[3].name, "")
	testing.expect_value(t, res.args[3].value, "doc.json")
	testing.expect_value(t, res.args[4].value, "-x")
	testing.expect_value(t, len(res.deprecations), 0) // a silent alias

	// an optional value: taken only when the next argument is not an option
	res, err = tl.cli_parse(OPTS, {"-o", "-i", "x"})
	testing.expect_value(t, err, "")
	testing.expect_value(t, res.args[0].has_value, false)
	testing.expect_value(t, res.args[1].value, "x")
	// a negative number is a value
	res, err = tl.cli_parse(OPTS, {"--log", "-1"})
	testing.expect_value(t, res.args[0].value, "-1")
}

@(test)
test_cli_deprecations :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	res, err := tl.cli_parse(OPTS, {"-bi", "-l", "debug", "-bi", "--log_level", "info"})
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(res.args), 4)
	testing.expect_value(t, res.args[1].name, "--log")
	// once per spelling
	testing.expect_value(t, len(res.deprecations), 3)
	testing.expect_value(t, res.deprecations[0], "-bi is deprecated: use --pull bind:ADDRESS")
	testing.expect_value(t, res.deprecations[1], "-l is deprecated: use --log")
	testing.expect_value(t, res.deprecations[2], "--log_level is deprecated: use --log")
}

@(test)
test_cli_errors :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	_, err := tl.cli_parse(OPTS, {"-x"})
	testing.expect_value(t, err, "unrecognized option '-x'; try --help")
	_, err = tl.cli_parse(OPTS, {"-i"})
	testing.expect_value(t, err, "-i needs a value: -i ADDRESS")
	_, err = tl.cli_parse(OPTS, {"--pull", "--help"})
	testing.expect_value(t, err, "--pull needs a value: --pull ADDRESS")
	_, err = tl.cli_parse(OPTS, {"--help=1"})
	testing.expect_value(t, err, "--help takes no value")
	_, err = tl.cli_parse(OPTS, {"-sd", "2000-01-01"})
	testing.expect_value(t, err, "-sd is gone: run.start")
}
