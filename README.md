[![Build and test](https://github.com/zalf-rpm/monica/actions/workflows/odin.yml/badge.svg?branch=main)](https://github.com/zalf-rpm/monica/actions/workflows/odin.yml?query=branch%3Amain)

# MONICA - The Model for Nitrogen and Carbon in Agro-ecosystems

> 📖 **Documentation: https://zalf-rpm.github.io/monica-documentation/**
> (the model, its parameters, how to use MONICA; MONICA 3:
> [version 3.7](https://zalf-rpm.github.io/monica-documentation/3.7/))
>
> 📈 **Validation over the versions: https://zalf-rpm.github.io/monica_validation/**
> (simulated vs measured, for every push to `main` and every release)

MONICA is a dynamic, process-based agro-ecosystem model. It simulates crop
growth, soil water, and the transport and bio-chemical turnover of nitrogen and
carbon in soil and plant, in daily time steps. The processes are modelled
mechanistically and linked so that the feedbacks between them are reproduced
as close to nature as possible. MONICA works one-dimensionally and represents
1 m² of surface area and 2 m of depth.

The acronym MONICA is derived from "MOdel of Nitrogen and Carbon dynamics in
Agro-ecosystems".

This repository is MONICA 4, written in [Odin](https://odin-lang.org). Its
results are identical to those of the C++ MONICA 3: CI runs the test suites
with both on every push and compares the results value by value. Intercropping
runs differently from MONICA 3 (two linked runs) and its results are close, not
identical. The model state is saved as JSON; MONICA 3's Cap'n Proto state files
can't be read ([docs/open-issues.md](docs/open-issues.md)).

## Getting MONICA

- **Release packages** for Linux (x86-64, glibc 2.28 or newer) and Windows (x64)
  on the [releases page](https://github.com/zalf-rpm/monica/releases): unpack
  the zip and run the programs in `bin/`. The package contains the parameters
  (monica-parameters), examples and the input format's documentation.
- **Docker image** `zalfrpm/monica-cluster:<version>`: the ZeroMQ server and
  proxy, for running many simulations.
- **Build it yourself** with [pixi](https://pixi.sh) (Linux, Windows) or Nix
  (Linux):

      git clone --recurse-submodules https://github.com/zalf-rpm/monica.git
      cd monica
      pixi run build-plain    # monica-run into build/; `pixi run build` for all programs
      pixi run test

  All ways to build, and what they need: [docs/how-to-build.md](docs/how-to-build.md).

## Running it

`monica-run` runs a simulation from a format 2 document (one JSON file with the
site, the soil, the crop rotation, the climate files and the outputs) or from
the older sim.json/crop.json/site.json files:

    export MONICA_PARAMETERS=$PWD/monica-parameters
    cd examples/format2/projects/Hohenfinow2-single-run
    ../../../../build/monica-run -o out.csv hohenfinow2.jsonc

The programs:

| | |
|---|---|
| `monica-run` | runs a simulation from a file; `--help` lists the options |
| `monica-zmq-server`, `monica-zmq-proxy` | MONICA as a ZeroMQ server, and a proxy that spreads requests over several servers |
| `monica-capnp-server`, `monica-capnp-fbp-component` | MONICA as a Cap'n Proto service and as a component of a flow-based pipeline |
| `monica-module` | runs a swappable module (soil temperature, evapotranspiration, e.g. from Crop2ML) on its own |

The examples are in [examples/](examples/): [examples/format2](examples/format2/)
(format 2 projects) and [examples/Hohenfinow2](examples/Hohenfinow2/) (the
older format). How to use MONICA, its modules and outputs:
[docs/how-to-use.md](docs/how-to-use.md); the input format:
[docs/format2/](docs/format2/) and its parameter reference
[docs/format2/reference.md](docs/format2/reference.md).

## Documentation

The [MONICA documentation](https://zalf-rpm.github.io/monica-documentation/)
describes the model, its parameters and how to use it; its Developers tab shows
the code's architecture from [docs/](docs/). How the results compare with
measurements, push by push and release by release:
[monica_validation](https://zalf-rpm.github.io/monica_validation/).

The developer documentation is in [docs/](docs/): building
([how-to-build.md](docs/how-to-build.md)), using
([how-to-use.md](docs/how-to-use.md)), the code's structure
([architecture.md](docs/architecture.md), [components.md](docs/components.md);
alternatives to MONICA's processes: [process-slots.md](docs/process-slots.md)),
the conventions for writing code ([CONVENTIONS.md](docs/CONVENTIONS.md)) and
updating pinned versions ([UPDATING_VERSIONS.md](docs/UPDATING_VERSIONS.md)).
The tests and test suites: [tests/README.md](tests/README.md).

## Repository layout

| | |
|---|---|
| `src/` | the code: `monica/` (the model), `support/` (shared helpers), `cmd/` (the programs), `plugins/`, `amei/` (generated Crop2ML modules) |
| `tests/` | unit tests and the test suites |
| `tools/` | the build wrapper (`odinw.py`), packaging, checks, the MCP server |
| `docs/` | developer documentation, the format 2 reference |
| `examples/` | example simulations |
| `docker/` | the Docker image |
| `monica-parameters/`, `vendor/mas_cpp_misc/`, `src/support/capnp/` | submodules: the parameters; CORE-MATH and other shared C++ code; the Cap'n Proto shim |

## MONICA 3 (C++)

The C++ MONICA 3 is on the branch
[`monica_cpp_legacy`](https://github.com/zalf-rpm/monica/tree/monica_cpp_legacy).
Its Docker images are the 3.x tags of `zalfrpm/monica-cluster`.

## Contributing

Contributions are welcome.

## Credits

MONICA is a model of the [Research Platform "Data Analysis & Simulation"](https://www.zalf.de/en/struktur/fds/Pages/default.aspx) at the [Leibniz Centre for Agricultural Landscape Research (ZALF)](http://www.zalf.de/en).

Authors
* Claas Nendel (claas (dot) nendel [at] zalf (dot) de)
* Xenia Specka (xenia (dot) specka [at] zalf (dot) de)
* Michael Berg-Mohnicke (michael (dot) berg [at] zalf (dot) de)

Maintainers:
Currently maintained by the authors.

## License

MONICA is distributed under the [Mozilla Public License, v. 2.0](http://mozilla.org/MPL/2.0/).
