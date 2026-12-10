# MONICA

MONICA (MOdel for NItrogen and Carbon in Agro-ecosystems) simulates crops,
soil water, nitrogen and carbon, day by day. This package needs nothing to be
installed: unpack it and run the programs in `bin/`.

- **Linux** (x86-64): any distribution with glibc 2.28 or newer (Debian 10,
  Ubuntu 18.10, RHEL/Rocky/Alma 8, Fedora 29, openSUSE Leap 15.1 and newer).
  Not Alpine (musl).
- **Windows** (x64): Windows 10 or newer.

## What's in it

| | |
|---|---|
| `bin/monica-run` | runs a simulation from a file: `monica-run sim.jsonc` |
| `bin/monica-zmq-server` | MONICA as a ZeroMQ server (requests in, results out) |
| `bin/monica-zmq-proxy` | spreads requests over several ZeroMQ servers |
| `bin/monica-capnp-server` | MONICA as a Cap'n Proto service |
| `bin/monica-capnp-fbp-component` | MONICA as a component of a flow-based pipeline |
| `monica-parameters/` | the crops', fertilizers' and MONICA's general parameters |
| `projects/` | examples, each with a README |
| `documentation/` | the input format (`reference.md`, `how-to-use.md`) and its JSON Schema |

The programs find `monica-parameters/` next to `bin/` themselves. To use
another copy, set the environment variable `MONICA_PARAMETERS` to it.

`monica-run --help` (and `--help` of the others) lists their options.

## The examples

- `projects/Hohenfinow2-single-run`: seven years of a crop rotation at
  Hohenfinow, Germany - everything in one file, `hohenfinow2.jsonc`.
- `projects/Hohenfinow2-format2-features`: sections from files of their own,
  rotations with their own time ranges, automatic sowing and harvest, a
  climate scenario calculated while the weather is read, a calibrated
  cultivar, converting the old three-file format.
- `projects/Hohenfinow2-producer-consumer`: Python scripts that send requests
  to a MONICA server and collect the results.

The input format ("format 2", `"format": "monica/2"`): every parameter, its
unit and its old name in `documentation/reference.md`; editors that know JSON
Schema (VS Code, ...) check and complete a file with
`documentation/monica-format2.schema.json` (the examples' `"$schema"`). The
old input files (sim.json + crop.json + site.json, the env of the Python
scripts) are still read; `monica-run --convert new.jsonc sim.json` converts
them.

MONICA: https://github.com/zalf-rpm/monica - license: `bin/LICENSE` (MPL 2.0).
