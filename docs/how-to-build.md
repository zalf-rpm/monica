# How to build MONICA

There are several ways to build MONICA 4. They differ in where they build,
what they produce, and what they are meant for. This page explains which one
does what. For the C++ MONICA 3 see `how-to-build.md` on the branch
`monica_cpp_legacy`. The ways to *use* the programs (MONICA as is, modules
integrated, as drivers, standalone) are in [`how-to-use.md`](how-to-use.md).

In every case, clone with the git submodules first: `vendor/mas_cpp_misc`
(CORE-MATH, `cr_math`), `src/support/capnp` (the Cap'n Proto shim) and
`monica-parameters` (the parameters, branch `format2`):

    git clone --recurse-submodules https://github.com/zalf-rpm/monica.git
    # or, in an existing clone:
    git submodule update --init --recursive

## Overview

| OS | Way | Command | Builds in | Result | Meant for |
|---|---|---|---|---|---|
| Linux, Windows | pixi | `pixi run build` | `build/` | there, `-o:speed` | day-to-day work, CI's pixi jobs and test suites |
| Linux, Windows | pixi, debug | `pixi run build-debug` | `build/` | there, unoptimized with debug info | a debugger |
| Linux, Windows | pixi, single binary | `pixi run build-standalone` | `build/` | a self-contained `monica-capnp-server` | releases without the shim library |
| Linux | Nix package | `nix build .#monica` (= `nix build`) | a sandbox, result in `/nix/store` | `result/bin/` (link) | a reproducible build, CI's Nix job |
| Linux | Nix dev shell | `nix develop` | - | the tools for the pixi build and the editor | Odin language server, debugger, vcpkg's C++ needs |
| any | Docker | `docker build -f docker/Dockerfile .` | Docker | an image | `zalfrpm/monica-cluster`, a drop-in for the MONICA 3 image |

All of them build the same programs from `src/cmd/`:

| Program | What |
|---|---|
| `monica-run` | runs a format 2 document or a sim.json, like the C++ `monica-run` |
| `monica-zmq-server`, `monica-zmq-proxy` | the ZeroMQ server and proxy (the Docker image runs them) |
| `monica-capnp-server`, `monica-capnp-fbp-component` | the Cap'n Proto service and FBP component - need the shim |
| `monica-module` | runs a swappable module ([`crop2ml-modules.md`](crop2ml-modules.md)) standalone |

CI (`.github/workflows/odin.yml`) builds with pixi on Linux and Windows, with
Nix and with Docker, runs the test suites (`tests/suites.toml`) with the
pixi-built `monica-run`, and checks that the results are identical, value by
value, to the C++ MONICA 3 at the commit pinned in `versions.json`
(`cpp_reference`, see [`UPDATING_VERSIONS.md`](UPDATING_VERSIONS.md); intercropping
is compared with tolerances).

All commands below run in the repository root.

## pixi (Linux and Windows)

Needs [pixi](https://pixi.sh). It brings Python, clang, CMake, Ninja and
zeromq (pinned in `pixi.lock`); the Odin compiler itself isn't on conda-forge
and is downloaded by `tools/odinw.py` at the version and SHA256 in
`versions.json`, into `.odin/`. `pixi run <task>` does that on first use.

A fresh checkout, the first time:

    pixi run capnp-shim       # the Cap'n Proto shim (needs vcpkg, see below), once
    pixi run build            # all programs into build/
    pixi run test             # the unit tests (tests/)

Without the shim, `pixi run build` stops at the first program that needs it and
says so: the Cap'n Proto programs, and `monica-run` and `monica-zmq-server`
for sturdy refs in requests. Without it you can build `monica-run` with plain
Odin (no Cap'n Proto sturdy refs then), and the two programs that never need it:

    pixi run build-plain
    pixi run build monica-zmq-proxy monica-module

| Task | Does |
|---|---|
| `pixi run build [targets]` | builds into `build/` with `-o:speed` (see below); `--opt <level>` for another level |
| `pixi run build-debug` | the same unoptimized (`-o:none`) with debug info (`-debug`) |
| `pixi run test` | the unit tests in `tests/` |
| `pixi run capnp-shim` | builds the shim library `src/support/capnp/shim_dynamic` (CMake + vcpkg's Cap'n Proto) |
| `pixi run capnp-shim-static` | the shim as one static library and a static libzmq, for `build-standalone` |
| `pixi run build-standalone` | the five release programs (`monica-run`, `monica-zmq-server`, `monica-zmq-proxy`, `monica-capnp-server`, `monica-capnp-fbp-component`) as single files: Cap'n Proto, libzmq and the C++ runtime linked in (Linux: only glibc 2.28+ needed) |
| `pixi run build-plain` | `monica-run` with plain Odin: no shim, no Cap'n Proto |
| `pixi run package --version X --parameters DIR --check` | the release zip from the standalone programs (`tools/package.py`), its examples run |
| `pixi run clean` | removes `build/` and the shim's CMake build directories |
| `pixi run odin -- <args>` | the pinned Odin compiler, e.g. `pixi run odin -- version` |
| `pixi run gen-amei` | regenerates `src/amei/` from the pinned Crop2ML packages ([`crop2ml-modules.md`](crop2ml-modules.md)) |
| `pixi run suites`, `compare`, `deviation`; `pixi run -e validate validate` | the test suites, simulated vs measured ([`tests/README.md`](../tests/README.md)) |
| `pixi run python tools/odinw.py check-pins` | checks that every pin in `versions.json` exists everywhere |

What `tools/odinw.py` (behind the tasks) does:

- builds CORE-MATH (`vendor/mas_cpp_misc/cr_math`) into `build/cr_math/` on demand,
  with `mas_cpp_misc`'s own CMake flags, and links every program against it
  ([`CONVENTIONS.md`](CONVENTIONS.md) §1);
- calls `odin build src/cmd/<program> -o:speed -out:build/<program>`. `-o:speed`
  gives the same results as an unoptimized build (all suite simulations
  byte-identical, [`performance.md`](performance.md) O1), and it is what CI compares with the
  C++. `--opt minimal` (or `none`, `size`, `aggressive`) for another level;
- copies the shim library next to the Cap'n Proto programs, which find it
  there at run time;
- with `MONICA_VERSION` set (e.g. `MONICA_VERSION=4.0.1 pixi run
  build-standalone`), builds that version into the programs (`--version`;
  default `4.0.0-dev`, `src/monica/version`). `release.yml` sets it.

### Cap'n Proto shim: vcpkg

The two Cap'n Proto programs call Cap'n Proto's C++ library through a small C
API, the shim (`src/support/capnp/shim_dynamic`, a submodule), built with CMake.
Cap'n Proto comes from vcpkg, in manifest mode at the version and baseline in
`versions.json` (`odinw.py` generates the manifest):

    git clone https://github.com/microsoft/vcpkg ~/GitHub/vcpkg    # full history: the baseline must be reachable
    ~/GitHub/vcpkg/bootstrap-vcpkg.sh -disableMetrics               # bootstrap-vcpkg.bat on Windows
    export VCPKG_ROOT=~/GitHub/vcpkg                                 # the Nix dev shell sets this default
    pixi run capnp-shim

The first build compiles Cap'n Proto (a few minutes); vcpkg's binary cache
makes later ones quick.

### Windows

Additionally needs an MSVC toolchain: Odin can't link a Windows executable
without MSVC's and the Windows SDK's libraries, and their license forbids
redistributing them, so conda-forge can't provide them. `odinw.py` looks, in
this order, for an already active developer environment, `$VCVARS`, a portable
toolchain fetched with `setup-msvc`, and an installed Visual Studio (via
`vswhere`):

    pixi run check-msvc                            # which toolchain a build would use
    pixi run setup-msvc -- --accept-license        # fetch a portable one into msvc/ (don't redistribute it)

With Visual Studio and "Desktop development with C++" installed nothing else
is needed. `clang` from pixi (`clang-cl`) builds CORE-MATH, which MSVC can't
compile. Programs get `.exe` and land in `build/` like on Linux; zeromq's DLL is
found through pixi's environment (`pixi run` puts it on `PATH`).

## Nix (Linux)

### Nix package: `nix build .#monica`

    nix build .#monica       # or just `nix build`: monica is the default package

Nix builds in a sandbox and
stores the package in `/nix/store`; `result` is a link to it, replaced by
every `nix build`. Odin, zeromq, Cap'n Proto, the shim and CORE-MATH are all
built from pinned sources (`flake.lock`, and `versions.json` for Odin and Cap'n
Proto). `-o:speed`, like `pixi run build`. The Cap'n Proto programs are
wrapped to find their schemas in the store.

Other packages of the flake: `odin` (the compiler), `capnproto`,
`capnp-shim` and `cr-math`.

### Nix dev shell

`nix develop` gives the pinned Odin compiler, `ols`
(the Odin language server), CMake, Ninja, clangd, gdb and lldb, and sets
`VCPKG_ROOT` to `~/GitHub/vcpkg` if it isn't set. It is meant to go with the
pixi build: pixi supplies Python, clang and zeromq, the shell what pixi
doesn't (a C++ compiler for vcpkg's source build of Cap'n Proto, editor and
debugger tooling).

## Docker

    docker build -f docker/Dockerfile -t zalfrpm/monica-cluster .

The build context is the repository root (it needs `docker/` as well as
`src/`). Unlike the MONICA 3 Dockerfile it builds the checked-out working tree,
including the submodules. Releases push the image as
`zalfrpm/monica-cluster:<version>` (`.github/workflows/release.yml`). It is a
drop-in for the MONICA 3 image: same Debian
release, `/run/monica` layout, environment variables and `supervisord.conf`
(two `monica-zmq-proxy` and `$monica_instances` `monica-zmq-server` workers).
Cap'n Proto is built from source in the image at the pinned version.

## Releases

On `main`, at the commit to release:

    ./tag_and_release.sh MAJOR MINOR PATCH [EXTRA]     # e.g. false false true

MAJOR, MINOR, PATCH are `true`/`false` (at most one `true`); the script
takes the newest version tag in the history, increases that number, and pushes
the new tag (with EXTRA as a label: `4.0.1.beta1`). The tag is the version:
there is no version file. The pushed tag starts `.github/workflows/release.yml`:

- the packages for Linux and Windows (with monica-parameters `format2`, the
  examples run in each package) in a **draft release** of the tag,
- the Docker image `zalfrpm/monica-cluster:<tag>`,

and `odin.yml` adds the test results and the validation to the draft. Check
the draft on GitHub, then publish it. Releases of MONICA 3 (C++, branch
`monica_cpp_legacy`, its own `tag_and_release.sh` and `on-tag.yml`) should be
published with "Set as the latest release" unchecked (`gh release edit
<tag> --latest=false`), so the newest MONICA 4 stays "Latest".

## Running

`monica-run` reads a format 2 document or a sim.json; the parameter files are
found through `MONICA_PARAMETERS` (a checkout of
[monica-parameters](https://github.com/zalf-rpm/monica-parameters), e.g. the
submodule):

    export MONICA_PARAMETERS=$PWD/monica-parameters
    cd examples/Hohenfinow2 && ../../build/monica-run sim-min.json

More in [`how-to-use.md`](how-to-use.md).

## Checks

| Command | Checks |
|---|---|
| `pixi run test` | the unit tests |
| `bash tests/diff_outputs.sh --save`, then `bash tests/diff_outputs.sh` | that a change keeps the Hohenfinow2 outputs byte-identical (snapshot, then compare) |
| `pixi run gen-amei`, then `pixi run bash tests/check_modules.sh` | the swappable modules: standalone against the Crop2ML Python reference, as drivers, integrated (needs `MONICA_PARAMETERS`) |
| `pixi run suites -- --monica build/monica-run --out <dir>`, then `pixi run compare -- <dir> <C++ results>` | the test suites, compared with a C++ MONICA 3 run - what CI does ([`tests/README.md`](../tests/README.md)) |
| `bash tests/diff_vs_cpp.sh` | `sim-min.json` with a C++ MONICA 3 `monica-run` (default: the checkout `../monica`, built in its `build/`) and the Odin one, every output section diffed |

## Which one when

- **Working on the code** (Linux or Windows): pixi, `pixi run build` and
  `pixi run test`; on Linux in the Nix dev shell for `ols` and the debugger.
- **Only `monica-run`, no Cap'n Proto**: `pixi run build-plain` - no
  vcpkg needed.
- **A reproducible Linux build**: `nix build .#monica`.
- **The server image**: `docker build -f docker/Dockerfile .`.
- **Reproducing a CI job**: the same way as the job - pixi for the pixi jobs
  (`capnp-shim`, `build`, `test`), `nix build .#monica` for the Nix job.

## Things to know

- **CPU with FMA**: CORE-MATH is built with FMA instructions, so the programs
  need an x86-64 CPU from 2012/2013 on ([`CONVENTIONS.md`](CONVENTIONS.md) §1). MONICA's own
  code is built for generic x86-64, without FMA contraction - that is part of
  getting the same results as the C++.
- **`-o:speed` by default**: that is what CI compares with the C++. Another
  optimization level (`--opt`) should give the same results - no fast-math, no
  FMA - but only the default is checked.
- **Pins**: the Odin compiler, zeromq, Cap'n Proto, vcpkg's baseline, the
  Crop2ML packages and the C++ reference are pinned in `versions.json`; how to
  move them is in [`UPDATING_VERSIONS.md`](UPDATING_VERSIONS.md).
- **Odin's conventions** (naming, memory, math, units): [`CONVENTIONS.md`](CONVENTIONS.md).
