# Plan: the server command lines

**Implemented (2026-12-17)**, with the decisions at the end. It covers
`monica-zmq-server`, `monica-zmq-proxy`, `monica-capnp-server` and
`monica-capnp-fbp-component`; `monica-run` uses the same parser
(`src/support/tools/cli.odin`). `tests/check_cli.py` (CI) runs every old
spelling against its new one with the hidden `--print-config`.

## Constraints

- **Every option that works today keeps working.** That includes the
  single-dash long ones (`-bi`, `-ci`, `-bo`, `-co`, `-or`, `-pps`, `-prs`,
  `-fst`, `-bst`) and the underscore ones (`--output_srs`, `--env_in_sr`,
  `--log_level`, ...). Docker (`docker/supervisord.conf`,
  `docker/start_monica_with_proxy.sh`), the HPC scripts and users' run
  scripts call them.
- An old spelling that has a new one gets a **deprecation warning** on
  stderr, once per option, at level warning:
  `monica-zmq-server: -bi is deprecated, use --input-bind`. `--log error`
  hides it. A spelling that is not deprecated (`-i`, `-o`, `-p`) says
  nothing.
- Nothing is removed before MONICA 5.

## What is wrong today

| Program | Problem |
|---|---|
| all | Four parsers that each behave differently: an unknown option is ignored (zmq server, proxy) or an error (capnp server, fbp component). An option with a missing value is ignored silently (`-s` at the end of the line does nothing). |
| all | `--log LEVEL` on two programs, `-l/--log_level` on the fbp component, `-d` meaning "debug" on the proxy and doing nothing. |
| zmq server | Three ways to receive work (serve with REP, via a proxy, pipeline PULL/PUSH), but the mode comes from which options are present and in which priority order (`-o` beats `-p` beats `-s`). `-i` alone does not switch on the pipeline, `-o` does. |
| zmq server | Bind or connect is a separate flag (`-bi`/`-ci`, `-bo`/`-co`) instead of part of the address. The help for `-i` shows `[bind\|connect]` as a value, which the code does not accept. |
| zmq server | `-or` is "`-o`, but a ROUTER socket": the socket type is mixed into the option name. |
| zmq server | The help shows the wrong default for `-p` (a reproduced C++ quirk) and has unbalanced `]`. |
| proxy | `-p`, `-pps` and `-prs` are presets for `-fst`/`-bst`. The help says `--backend-type`, the code reads `--backend-socket-type`. `-c` is accepted and ignored (no control node in the port). A bad port number silently falls back to the default. |
| capnp server | `-h` is the host, not help: `monica-capnp-server -h` is an "unrecognized option" error, and `-h --port 7000` takes `--port` as the host. |
| capnp server | 13 options from the C++ Restorer/registry are accepted and ignored. |
| fbp component | `--env_in_sr` style (underscores) next to `--serve-as-bootstrap` style (dashes) in the other program. |

## The new style

The same rules as `monica-run`:

1. Long options are `--words-with-dashes`. Short options are one letter
   (`-o`, `-v`), and only for the most common ones.
2. `-h`/`--help` and `-v`/`--version` everywhere. `--log LEVEL` everywhere
   (`debug`, `info`, `warning`, `error`).
3. One shared parser in `support/tools` (`cli.odin`): a table of options
   (name, short, aliases, deprecated aliases, takes a value, help text). It
   gives the same behaviour everywhere: an unknown option is an error with
   "try --help"; an option missing its value is an error; `--opt=value` and
   `--opt value` both work; the help is generated from the table, so it
   cannot drift from the code.
4. Old spellings are aliases in that table, marked deprecated where there is
   a new one. They are left out of `--help` and listed in a
   `--help-deprecated` section. `--help` stays short.

## monica-zmq-server

The mode is explicit. The addresses carry bind or connect as a prefix
(`bind:` / `connect:`), so one option says everything about a socket.

```
monica-zmq-server [--log LEVEL] [MODE OPTIONS] [--control ADDRESS] [--old-env ...] [--set-cache-mb N]

modes (pick one; default: --serve tcp://*:6666):
  --serve ADDRESS                  answer requests on ADDRESS (REP, bound)
  --proxy ADDRESS[,ADDRESS...]     take work from proxies' backends (connect)
  --pull ADDRESS[,...] --push ADDRESS[,...]
                                   pipeline: pull envs, push results
                                   an address is connect:ADDR (default) or bind:ADDR
  --router-out                     with --push: send the results over a ROUTER socket

  --control ADDRESS                 the control messages (SUB, connect; default tcp://localhost:8888)
```

| Old | New | Deprecated? |
|---|---|---|
| `-s/--serve-address ADDR` | `--serve ADDR` | `--serve-address` and `-s` stay, not deprecated |
| `-p/--proxy-address [ADDRS]` | `--proxy [ADDRS]` | `-p` stays; `--proxy-address` stays |
| `-i/--input-address ADDRS` | `--pull ADDRS` | `-i` stays as the short of `--pull` |
| `-o/--output-address [ADDRS]` | `--push [ADDRS]` | `-o` stays as the short of `--push` |
| `-bi/--bind-input` | `--pull bind:ADDR` | yes |
| `-ci/--connect-input` | the default | yes |
| `-bo/--bind-output` | `--push bind:ADDR` | yes |
| `-co/--connect-output` | the default | yes |
| `-or/--router-output-address [ADDRS]` | `--push ADDRS --router-out` | yes |
| `-c/--control-address ADDR` | `--control ADDR` | `-c` stays |
| `-d/--debug` | `--log debug` | yes |

Two changes in behaviour, both visible only to wrong command lines:

- `--pull` without `--push` (or the other way round) is an error. Today `-i`
  alone is ignored and the server serves on `tcp://*:6666`, which looks
  like it works but never receives anything.
- Two modes at once (`--serve` and `--proxy`) is an error. Today the
  priority order picks one.

`-i bind` / `-i connect`, which the help offers but the code never
accepted, are not added.

## monica-zmq-proxy

```
monica-zmq-proxy [--frontend PORT] [--backend PORT] [--sockets KIND]

  --frontend PORT     clients connect here (default 5555)
  --backend PORT      the servers connect here (default 5566)
  --sockets KIND      router-dealer (default), pull-push, pull-router,
                      or FRONT-BACK with any two of router, dealer, push, pull, req, rep
```

| Old | New | Deprecated? |
|---|---|---|
| `-f/--frontend-port` | `--frontend` | `-f`, `--frontend-port` stay |
| `-b/--backend-port` | `--backend` | `-b`, `--backend-port` stay |
| `-pps/--pull-push-sockets` | `--sockets pull-push` | yes |
| `-p/--pipeline-ports` | `--sockets pull-push` | yes (already "deprecated" in the help) |
| `-prs/--pull-router-sockets` | `--sockets pull-router` | yes |
| `-fst/--frontend-socket-type T` | `--sockets T-...` | yes |
| `-bst/--backend-socket-type T` | `--sockets ...-T` | yes; `--backend-type`, which the help shows, accepted too |
| `-c/--start-control-node` | - | yes: warns that it does nothing (as today) |
| `-d/--debug` | `--log debug` | yes |

A port that is not a number is an error instead of the default.

## monica-capnp-server

| Old | New | Deprecated? |
|---|---|---|
| `-h/--host HOST` | `--host HOST` | `-h` with a value stays the host (compatibility), but warns: `-h` alone, or with no value, is help |
| `--help` | `-h`/`--help` | - |
| `-p/--port` | same | - |
| `-n/--name`, `--description` | same | - |
| `-t/--srt TOKEN` | `--token TOKEN` | `--srt`, `-t` stay |
| `--output_srs` | `--print-sturdy-ref` | yes |
| `--serve-as-bootstrap` | same | - |
| `-d/--debug` | `--log debug` | yes |
| the 13 ignored Restorer/registry options | - | yes: warn "ignored, not ported" (today they are silent) |

`-h` is the one real conflict. The proposal: `-h` followed by something that
is not an option is the host, as today, with a deprecation warning; `-h`
alone or followed by an option prints help. Nothing that works today breaks;
`-h` alone stops being an error.

## monica-capnp-fbp-component

| Old | New | Deprecated? |
|---|---|---|
| `--env_in_sr SR` | `--env-in SR` | yes |
| `--config_in_sr SR` | `--config-in SR` | yes |
| `--result_out_sr SR` | `--result-out SR` | yes |
| `-O/--output_json_default_config` | `--print-default-config` | `-O` stays; the long form is deprecated |
| `-l/--log_level LEVEL` | `--log LEVEL` | yes (`-l` too) |
| `-n/--name` | - | yes: warns that it is ignored |
| `--help` | `-h`/`--help` | - |

The FBP runner (mas-infrastructure) starts components with the underscore
names, so those have to stay accepted for as long as the runner uses them.
The deprecation is about the help and the docs; a runner change can follow
in its own time.

## Order of work

1. `support/tools/cli.odin`: the option table and the parser, with tests
   (unknown option, missing value, `--x=y`, aliases, deprecation warning once).
2. `monica-run` moves to it (no visible change); this proves the parser.
3. The four programs, one commit each. Each keeps a test that runs every old
   spelling from the tables above and checks it parses to the same config
   as before (`--print-config`, a hidden option that prints the parsed
   settings and exits, makes this testable without starting sockets).
4. Docker files and docs/how-to-build.md, docs/how-to-use.md switch to the
   new spellings. The Docker env `monica_proxy_out_mode=-pps` becomes
   `--sockets pull-push`; old values in users' compose files still work.

## Decisions

- **`--pull`/`--push`** are shown (the ZeroMQ terms); `--input`/`--output`
  (and the old `--input-address`/`--output-address`, `-i`/`-o`) are accepted
  too.
- **The control socket is gone** in `monica-zmq-server` (it subscribed to
  `tcp://localhost:8888` for "finish"; nothing publishes there): `-c` is
  accepted, warns and does nothing. A `{"type": "finish"}` on the work
  socket still ends the server. The proxy's `-c` warns and does nothing, as
  before.
- **Silent aliases**: `--output_srs` (capnp server) and `--env_in_sr`,
  `--config_in_sr`, `--result_out_sr`, `--output_json_default_config` (FBP
  component) are accepted without a warning and shown nowhere: code (the FBP
  runner, scripts reading `monicaSR=`) passes them. So are `--srt` and
  `--proxy-address`, `--serve-address`, `--frontend-port`, `--backend-port`.
- **`-O`** is the short of `--print-default-config`.
- `--push` alone (old: `-o` alone) still works with the default pull
  address; `--pull` alone is an error.
- The 13 ignored Restorer options warn; `--help-deprecated` lists them in one
  paragraph.
