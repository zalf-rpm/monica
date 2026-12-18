# How to use the Odin MONICA: the ways to run it

The Odin MONICA can run in several ways, and with the swappable modules
(Crop2ML packages, `docs/crop2ml-modules.md`) there are a few more. This page
sorts them out. How to *build* the programs is in `how-to-build.md`.

## In short

| Way | What runs | What it's for | How |
|---|---|---|---|
| **MONICA as is** | MONICA's own code for every process | normal simulations; gives the same results as the C++ MONICA | `monica-run sim.json`, no `"Modules"` |
| **Integrated** | a module *instead of* MONICA's own code for one process; MONICA continues with its results | MONICA with another soil temperature or evapotranspiration model | `"Modules": {"SoilTemperature": {"impl": "<module>"}}` |
| **Driver** | MONICA as is (or with an integrated module), plus modules *alongside* that get the same inputs; their results are only reported | comparing models under identical conditions inside MONICA | `"Modules": {"SoilTemperatureDrivers": ["<module>", ...]}` |
| **Standalone** | one module, without MONICA, on inputs from a file | AMEI exercises, testing a module on given inputs | `monica-module run <process> <module> input.json out.csv` |

Integrated and driver can be combined: one module integrated, others (even the
same one) as drivers.

## A day in MONICA, for one process

Two processes can be swapped so far: **soil temperature** and
**evapotranspiration** (part of the soil moisture step). For each, MONICA's day
goes like this:

```mermaid
%%{init: {"flowchart": {"curve": "linear"}}}%%
flowchart TB
    IN["the day's weather and MONICA's state<br/>(soil column, crop, ...)"] --> CHOICE{"Modules.SoilTemperature.impl<br/>or Modules.Evapotranspiration.impl"}
    CHOICE -->|"none or 'internal'<br/>(MONICA as is)"| OWN["MONICA's own code"]
    CHOICE -->|"a module name<br/>(integrated)"| MOD["the module"]
    OWN --> STATE["MONICA's state<br/>(e.g. the soil column's temperatures)"]
    MOD -->|"results written back"| STATE
    STATE --> REST["the rest of the day:<br/>soil moisture, crop, ... and the outputs"]

    IN -.->|"the same inputs"| D1["driver module A"]
    IN -.->|"the same inputs"| D2["driver module B"]
    D1 -.-> REP["reported only, e.g.<br/>modules.soil_temperature_drivers.A.output"]
    D2 -.-> REP
```

- **MONICA as is**: without a `"Modules"` section (or with `"impl": "internal"`)
  nothing of the module machinery runs, and the results are identical to the
  C++ MONICA 3 - CI checks that on every push ([`UPDATING_VERSIONS.md`](UPDATING_VERSIONS.md),
  `cpp_reference`).
- **Integrated**: the module replaces MONICA's own code for that process; the
  rest of MONICA (crop, soil moisture, nitrogen, ...) uses its results. Only
  one module per process can be integrated.
- **Drivers**: they get exactly the inputs MONICA's own code (or the integrated
  module) gets that day, step along, and change nothing - MONICA's results are
  the same with or without them. Their inputs, outputs and internal state can
  be written out by output path, next to MONICA's own values.

## Standalone

```mermaid
%%{init: {"flowchart": {"curve": "linear"}}}%%
flowchart LR
    J["input.json<br/>(per run: site, soil profile)"] --> MM["monica-module run process module"]
    C["daily CSV<br/>(one row per day)"] --> MM
    MM --> O["out.csv<br/>(the module's outputs per day)"]
```

No MONICA at all: `monica-module` reads the inputs from files, runs the module
day by day and writes its outputs. The input format is in
`src/cmd/monica-module/main.odin` (soil temperature) and
`src/cmd/monica-module/evapotranspiration.odin` (evapotranspiration).

    monica-module run SoilTemperature DSSAT_ST_standalone input.json out.csv
    monica-module run Evapotranspiration Monica_AMEI_potential_Evapotranspiration input.json out.csv
    monica-module run Evapotranspiration Monica_Reference_Evapotranspiration input.json out.csv
    monica-module from-sim sim.json input.json      # soil temperature input from a MONICA sim

For soil temperature, `internal` runs MONICA's own soil temperature code
standalone, and `from-sim` writes an input from a sim.json (site, soil
profile, climate).

## Which module can do what

| Process | Module | Integrated | Driver | Standalone |
|---|---|:---:|:---:|:---:|
| soil temperature | MONICA's own (`internal`) | default | - | yes |
| soil temperature | `Monica_SoilTemp`, `DSSAT_ST_standalone`, `DSSAT_EPICST_standalone`, `ApsimCampbell`, `BiomaSurfacePartonSoilSWATC`, `BiomaSurfaceSWATSoilSWATC`, `Simplace_Soil_Temperature`, `SQ_Soil_Temperature`, `Stics_soil_temperature` | yes | yes | yes |
| evapotranspiration | MONICA's own (`internal`) | default | - | - |
| evapotranspiration | `Monica_Evapotranspiration` (MONICA's own as a Crop2ML package) | yes, not with `"evapotranspiration-method": "FAO-56-Dual"` | yes | yes |
| evapotranspiration | `Monica_AMEI_potential_Evapotranspiration` (only ET0 and potential ET) | no - it has no evaporation, transpiration or soil water | yes | yes |
| evapotranspiration | `Monica_Reference_Evapotranspiration` (only ET0) | no - as above | yes | yes |

`Monica_SoilTemp` and `Monica_Evapotranspiration` are MONICA's own code as
Crop2ML packages: integrated, they give MONICA's own results (checked by
`tests/check_drivers.py`). They are built into MONICA; all the others are in
the plugin library `src/plugins/amei` (next section), which the Nix package and the
Docker image load by default.

## Configuration (sim.json)

```json
"Modules": {
  "SoilTemperature": {"impl": "DSSAT_ST_standalone"},
  "SoilTemperatureDrivers": ["Monica_SoilTemp", "ApsimCampbell"],
  "Evapotranspiration": {"impl": "internal"},
  "EvapotranspirationDrivers": ["Monica_Evapotranspiration", "Monica_AMEI_potential_Evapotranspiration",
                                "Monica_Reference_Evapotranspiration"]
}
```

- `impl`: `"internal"` (or no entry) for MONICA's own, or a module name. (In
  format 2: `"modules": {"soil_temperature": {"module": "DSSAT_ST_standalone"},
  "soil_temperature_drivers": [...], "evapotranspiration": {...},
  "evapotranspiration_drivers": [...], "plugins": [...]}`; the messages use
  these names. `"mode"` - only `"integrated"` existed - is gone.)
- `...Drivers`: the modules to run alongside, in this order.
- A wrong name, an integrated module that can't be integrated, or a module
  listed twice stops the run before it starts, with a message.

`examples/Hohenfinow2/sim-min-amei.json` is a complete example, with the
output columns below.

Files named `.jsonc` (sim/crop/site, included parameter files, a format 2
document) may have comments and trailing commas (JSONC), which the C++ MONICA
can't read. A `.json` file must be strict JSON: a comment in it is an error
that says to name it `.jsonc`. (An env sent to a server is read like a
`.jsonc` file.)

```jsonc
{
  // the start of the simulation
  "climate.csv-options": {
    "start-date": "1991-01-01", /* or leave it out */
  },
}
```

In Python, `json5` (`pip install json5`, `json5.loads`) or `pyjson5` read
these files into the usual dicts. A parse error says where, e.g.
`Error parsing JSON (crop.json:12:5): expected ',' or '}' after the value of
"is-winter-crop", found '"cropParams"'`. A key twice in one object is an
error. The keys keep the files' order (the C++ sorts them).

### monica-run's command line

    monica-run [--log LEVEL] [-o FILE] DOCUMENT  # a run; -o: the output file instead of output.file
    monica-run resolve DOCUMENT FILE             # what runs, as one document (below)
    monica-run convert SIM.json FILE             # a MONICA 3 sim.json as one format 2 document
    monica-run convert-parameters DIR            # a monica-parameters directory in format 2's names
    monica-run schema FILE                       # format 2's JSON Schema (docs/format2)
    monica-run reference FILE                    # format 2's reference (docs/format2)

DOCUMENT is a format 2 document, a MONICA 3 sim.json (with its crop.json and
site.json) or a saved server request (`"type": "Env"`). Everything else is in
the document: MONICA 3's options that changed the simulation (`-c`, `-s`,
`-w`, `-sd`, `-ed`, `-op`, `-m`, `-d`) are gone - using one is an error
saying what replaces it. Warnings are always printed (on stderr); `--log debug`
adds what the run does - the files included, the climate, each applied
workstep:

    $ monica-run --log debug examples/Hohenfinow2/sim.json
    Debug: include .../monica-parameters/crops/rye/winter-rye.json
    ...
    Debug: climate .../examples/Hohenfinow2/climate.csv: 1991-01-01 to 1997-12-31
    Debug: run: 1991-01-01 to 1997-12-31
    Debug: 1991-09-23: sowing rye/winter rye
    Debug: 1992-05-05: irrigation, 1 mm
    Debug: 1992-05-07: mineral fertilization, 40 kg N/ha AN
    Debug: 1992-07-27: harvest rye/winter rye
    ...

`--log` takes `debug`, `info`, `warning` (the default) or `error`.

### Format 2: one file

    monica-run convert sim.json sim.jsonc    # sim.json + crop.json + site.json -> one file
    monica-run sim.jsonc                     # runs it

A document with `"format": "monica/2"` is the whole simulation in one file,
with snake_case names: `run`, `climate`, `site`, `parameters`, `library`
(crops and fertilizers by id), `rotation`, `modules`, `output`. Complete
example: `format2/hohenfinow2.jsonc`; the rules and the names:
`docs/format2/README.md`. The old names are still read (with a warning), `x-...`
keys are left alone (for scripts), any other unknown key is an error that
names the closest known one. A parameter set left out of `parameters` is
MONICA's defaults, which are its general parameters
(`monica-parameters/general/*.json`; `tests/general_defaults_test.odin` checks
they are the same) - nothing is read for it. `convert` writes it from
today's files (`sim.json`'s `__` texts become comments); running the result
gives the same output (checked for all the suite's simulations).

Without `MONICA_PARAMETERS`, MONICA looks for a `monica-parameters` directory
next to the directory its binary is in, then in it (the release zips:
`bin/` and `monica-parameters/` side by side).

MONICA itself needs nothing of `monica-parameters`: the general parameters
are its defaults, and the three soil tables (`soil/CapillaryRiseRates.json`,
`SoilCharacteristicData.json`, `SoilCharacteristicModifier.json`) are built
in (`src/monica/soil_params/tables/`; a file of that name in `${MONICA_PARAMETERS}/soil/`
is read instead). Only what a document includes is read from it (crops,
fertilizers, ...).

Values are checked against the parameter they set: its type (number, whole
number, `true`/`false`, text, date `"YYYY-MM-DD"`, list) and its unit. A
number is in the parameter's unit; `[value, "unit"]` gives another one, which
is converted if it fits (`[30, "cm"]` for a depth in m, `[1.4, "g cm-3"]` for
a density in kg m-3, `[80, "%"]` for a fraction) and an error if it doesn't
(`[40, "kg N"]` for an amount in kgN ha-1). A share is always a fraction (0-1);
percent only as `[80, "%"]`. `convert` writes today's values as MONICA 3 read
them: where it ignored a unit, the plain number (with a warning if the unit
said something else).

For editors: `format2/monica-format2.schema.json` (a JSON Schema, written by
`monica-run schema FILE`) gives completion, every parameter's unit and the
checks while typing - put `"$schema": "monica-format2.schema.json"` (the path
to it) at the top of a document, or map `*.jsonc` to it in the editor's
settings.

Every parameter, its value, its unit and its old names: `format2/reference.md`
(written by `monica-run reference FILE`, from the same tables).

### What runs: `resolve`

    monica-run resolve sim.json env.jsonc    # writes env.jsonc, runs nothing
    monica-run env.jsonc                     # runs it

What MONICA runs is always a format 2 document, resolved: a sim.json (with
its crop.json and site.json) and a server request in today's form (`"type":
"Env"`) are converted first, as `convert` does. `monica-run resolve DOCUMENT FILE` writes
it: every include read, every `override` (today's `"="`) applied, library ids
replaced by the entries (`library.outputs` kept, as one object), the output's defaults filled in - in the same structure, with the new
names, the keys in the files' order. Keys MONICA doesn't read (a parameter
file's `"type"`, its explanations) are left out. It doesn't contain the
climate data, only the climate files' absolute paths (the output file's too),
so it runs from any directory. Only what is used is in it: crops of the
library that no rotation uses aren't.

A script can change the file and run it again - the output is the same as
from the sim.json (checked for Hohenfinow2). The paths into the model
(`soil_column.layers.moisture`, `current_crop_module.crop_n_reduction`, ...)
have the same names as the parameters ([`CONVENTIONS.md`](CONVENTIONS.md) §2); the output ids
(`Mois`, `NDef`, ...) are unchanged. monica-run also runs today's env
files (a server request saved as a file); relative climate paths in them are
relative to the file.

One thing differs from before: the simulation's soil layers are the site's
`layer_thickness` and `number_of_layers` (format 2 has them once). Before,
sim.json and site.json each had their own: a request that set 42 × 0.05 m only
in `siteParameters` got 42 soil layers of 0.1 m each (each layer's properties
at twice its depth). Set only in sim.json: the same as before.

### The servers' command lines

The servers take their options in the same style (`--help` lists them):

    monica-zmq-server --serve tcp://*:6666                          # REP (the default)
    monica-zmq-server --proxy tcp://localhost:5566                  # behind a proxy's backend
    monica-zmq-server --pull tcp://host:6677 --push tcp://host:7788 # a pipeline
    monica-zmq-server --pull bind:tcp://*:6666 --push bind:tcp://*:7777
    monica-zmq-proxy --sockets pull-push --frontend 6666 --backend 6677
    monica-capnp-server --host 0.0.0.0 --port 6666 --print-sturdy-ref
    monica-capnp-fbp-component --env-in SR --result-out SR

An address is `connect:` (the default, except for `--serve`) or `bind:`. The
MONICA 3 options (`-bi`, `-or`, `-pps`, `-fst`, `-d`, `-h HOST`, ...) still
work with a deprecation warning until MONICA 5; `--help-deprecated` lists them
with their replacements (`docs/plan-server-cli.md`).

### The servers: format 2 requests

`monica-zmq-server` and `monica-capnp-server` (its `run`, the JSON in
`env.rest`) take a format 2 document as the request, with everything inline or
paths the server can read. Two keys are only for them:

- `custom_id`: any value, returned in the reply as `customId`;
  `{"nodata": true}` (ZeroMQ) returns at once without running.
- `shared_id` (ZeroMQ): sent ahead of the reply (a router's frame).

The reply is the same as before (`customId`, `data`, `errors`, `warnings`),
also the env's warnings now (an old parameter name, ...).

Today's env (`"type": "Env"`, with `customId`/`sharedId`) still works: the
server converts it, the results are the same. The servers' `--old-env` option
phases it out without changing the clients:

    --old-env accept    # the default: converted, as before
    --old-env warn      # converted, with a warning in each reply
    --old-env reject    # refused with an error

To move a script over, `monica-run resolve env.json request.json` turns an
env saved as a file into the format 2 request (with its `custom_id`). Tests:
`tests/zmq_formats_client.py` (both formats, each policy), `tests/capnp/run_client.py`
with a request file.

### Parameter sets by hash

Most of a request is parameter sets that are the same in every request (the
soil profile, the general parameters, the crops). A request may give any of
them - the `parameters`, `site.soil_profile` (the whole list or a layer), a
crop's `species`/`cultivar`/`residue`, a fertilizer - as

    {"sha256": "<hash>"}                          # the set the server has
    {"sha256": "<hash>", "override": {...}}       # with some values changed

where the hash is the sha256 of the set's canonical dump, the set as it would
be sent: keys sorted, `", "` and `": "` as separators, integers as they are,
other numbers `%.17g`, strings JSON-escaped except non-ASCII (`tests/set_hash.py`
computes it; `python set_hash.py set.json` for a file).

The server keeps every set it gets in full, by its hash, in one cache for all
requests (the server computes the hash itself, so a hash is always the same
content and nobody gets another's parameters). The cache is bounded,
`--set-cache-mb N` (default 64, `0`: none), the least recently used set out
first - a server may not have a set any more. A request with a hash the server
doesn't have isn't run; the reply has an error and lists those hashes,

    {"type": "Output", "customId": ..., "errors": [...], "unknown_hashes": ["5ae2..."]}

and the client sends the request again with those sets in full. A client
therefore remembers each set it sent by its hash and replaces the ones the
server has seen - `set_hash.py`'s `by_hash(doc, server_has)` and
`resend(doc, sets, unknown)` do that for a format 2 request. For clients:
zalfmas_common's `zalfmas_common.model.monica_format2` (the same hash, tested
against MONICA's), with `SetsByHash` - one per server, it sends the sets the
server has by hash and resends on `unknown_hashes`:

```python
from zalfmas_common.model.monica_format2 import SetsByHash
sets = SetsByHash()
reply = sets.send(request, send)                # send: request dict -> reply dict
reply = await sets.send_async(request, send)    # Cap'n Proto: an async send
```

Each server (each worker behind a ZeroMQ proxy) has its own cache: behind a
proxy a request may reach a worker without the sets and is sent twice. With a
pipeline (`-o`, the results go to another socket) the client doesn't get the
reply - the sets are best sent in full there. For the
Hohenfinow2 test request this is 15.8 KB in full, 4.6 KB by hash. Tests:
`tests/zmq_hashes_client.py` (ZeroMQ), `tests/capnp/run_client.py` with a
request file `by_hash` wrote (Cap'n Proto).

`monica-run` has no cache: a set by hash is an error there.

### Climate and soil from Cap'n Proto services (sturdy refs)

A server request can name the services to read the climate and the soil profile
from, instead of carrying the data:

```jsonc
"climate": {"capnp": "capnp://<vat id>@host:port/<token>"},   // or a list of them
"site": {"soil_profile": "capnp://host:port", ...}
```

The server (`monica-zmq-server`, `monica-capnp-server`, the fbp component) -
and `monica-run` for a document or sim.json (`climate.csv: "capnp://..."`) -
connects, restores the token from the vat's Restorer (no token: the vat's
bootstrap is the service) and reads a climate `TimeSeries` (`range`, `header`,
`dataT`) or a soil `Profile` (`data`). The climate may also come from
`climate.files`: the sturdy refs' data is merged in, and wins on days both have.
Today's env does the same with a `capnp://...` among `pathToClimateCSV` and as
`SoilProfileParameters` - as the C++ did (`INCLUDE_SR_SUPPORT`). The vat id
isn't checked. A service that can't be reached is an error (in the reply).

These programs link the Cap'n Proto shim (`libmas_capnp_dynamic_shim.so`/`.dll`,
next to them in `build/`). `pixi run capnp-shim-static` and then
`pixi run build-standalone` build the five release binaries (`monica-run`, the
ZeroMQ server and proxy, the Cap'n Proto server and fbp component) with it and
libzmq (built by vcpkg alongside) linked statically: single files, which on
Linux need nothing but glibc (2.28 or newer).

The release package: `pixi run package --version X --parameters
monica-parameters --check` (`tools/package.py`) puts them, the
parameters, the examples (`examples/format2/`) and the documentation into
`build/dist/monica_<platform>_X/` and its zip, and runs the examples in it.
`.github/workflows/release.yml` does it on Linux and Windows for a tag (a draft
release) or by hand (artifacts); `odin.yml` checks it on every push.
`pixi run build-plain` (`odinw.py build monica-run --no-capnp`,
`-define:MONICA_CAPNP=false`) builds `monica-run` with plain Odin instead: no
shim needed, nothing but the system libraries, and a sturdy ref is an error.

The Cap'n Proto schemas are built into the binaries (the shim submodule's
`zalfmas_capnp_schemas`, the version MONICA was built and tested with): no
schema directory is needed. `--schemas DIR` (`monica-capnp-server`, the fbp
component) or `MONICA_CAPNP_SCHEMA_DIR` use other ones. Test:
`tests/capnp/sturdy_ref_services_client.py` (both servers, and `run` for
`monica-run`).

## Modules from plugin libraries

A module doesn't have to be compiled into MONICA: it can come from a shared
library (`.so`, `.dll`) loaded at startup, and then works like a built-in one -
as a driver, integrated, standalone in `monica-module`, with the same results
to the bit ([`module-plugins.md`](module-plugins.md)). The AMEI modules are such a library:

    pixi run python tools/odinw.py build-plugin amei     # -> build/plugins/amei.so (.dll)

```jsonc
"Modules": {
  "SoilTemperature": {"impl": "DSSAT_ST_standalone"},
  "Plugins": ["../../build/plugins/amei"]   // as in examples/Hohenfinow2/sim-min-amei.json
}
```

or `MONICA_MODULE_PLUGINS=<repository>/build/plugins/amei.so` (several separated
like PATH), for every MONICA executable; the Nix package and the Docker image
set it to their copy. Paths in `Plugins` are relative to the working directory,
`${VAR}`s are replaced, and without an extension the platform's is added (one
sim.json for Linux and Windows). The same library under two paths is loaded
once; two *different* libraries with a module of the same name are refused
(e.g. the Nix package's AMEI plugin and a `Plugins` entry naming your own
build: drop one, or set `MONICA_MODULE_PLUGINS=` empty).

A module is a binding package in `src/monica/modules/<process>/<name>/`. Which ones
are built into MONICA is the list in `src/monica/core/builtin_modules.odin`; a
plugin is a package in `src/plugins/<name>/` listing the binding packages it
contains (`src/plugins/amei/plugin.odin`), built with the same Odin and from the
same source tree as MONICA: a plugin built against another version of a
process's `Input`/`Output` is refused, as is one whose module has a built-in
module's name. Paths into a module's own state
(`modules.<process>_drivers.<name>.module...`) work for both kinds.

## Climate data (`climate.csv-options`)

`"climate.csv"` names one file or a list of files (the later ones replace or add
elements, as in the C++ since mas_cpp_misc `96be5bc`); `"climate.csv-options"` says how to read
them. MONICA needs a date and `tmin`, `tmax`, `precip` and `globrad` (or
`sunhours`) per day, in °C, mm, MJ m-2 and h (all units: `ACD_UNITS` in
`src/support/climate/climate_common.odin`); `tavg` is calculated from `tmin` and
`tmax` if it's missing.

The C++ options, all still as they were:

| Key | |
|---|---|
| `csv-separator` | `","` (default), `";"`, `"\t"`; every character given separates |
| `no-of-climate-file-header-lines`, `line-no-of-header-line`, `line-no-of-data-start`, `line-no-of-data-end` | where the header and the data are (1-based) |
| `header` | the column names, if the file has no header line |
| `start-date`, `end-date` | the days to read |
| `header-to-acd-names` | the file's column names to MONICA's: `"Tx": "tmax"`; with arithmetic `"Rs": ["globrad", "/", 100]` (`*`, `/`, `+`, `-`); `"Date": ["pattern-date", "DD/MM/YYYY"]` |

MONICA's names: `iso-date`, `de-date` (`31.12.2000`), `pattern-date`, `day`,
`month`, `year`, `tmin`, `tavg`, `tmax`, `precip`, `globrad`, `wind`, `sunhours`,
`relhumid`, `cloudamount`, `airpress`, `vaporpress`, `co2`, `o3`, `et0`,
`daylength`, `x1`..`x10`, `skip`.

Not in the C++ (the C++ MONICA ignores them):

| Key | |
|---|---|
| `header-to-acd-names` as an object | `"Rs": {"name": "globrad", "unit": "J/cm2"}`, `"T": {"name": "tavg", "unit": "K"}`, `"Rain": {"name": "precip", "calc": ["+", "Snow"]}`, `"Date": {"name": "pattern-date", "pattern": "DD/MM/YYYY"}` |
| `line-no-of-units-line` | a line of the file with each column's unit, e.g. `2`; used for the columns without a conversion in the sim.json |
| `csv-separator: "whitespace"` | runs of blanks and tabs separate (fixed-width files) |
| `decimal-separator: ","` | `1,5` instead of `1.5` (with another `csv-separator`) |
| `missing-values` | e.g. `["NA", "", -9999]`: such a field is no value; a day missing a required element is dropped (and then reported as missing) |
| `doy` | a day-of-year column, with a `year` column |
| `tav`, `tamp` | the climate's annual mean temperature and amplitude, for less than a year of data |

**Units** are converted into MONICA's: temperatures `°C`/`K`/`°F`; radiation
`MJ/m2`, `kJ/m2`, `J/m2`, `J/cm2`, `Wh/m2`, `kWh/m2`, `W/m2` (daily mean),
`cal/cm2` (langley); water `mm`, `cm`, `m`, `in`, `kg/m2`; wind `m/s`, `km/h`,
`kn`, `mph`; durations `h`, `min`, `s`; `%`, `fraction` (0..1), `okta`;
pressures `Pa`, `hPa`/`mbar`, `kPa`, `bar`, `mmHg`; `ppm`, `ppb`. The spelling is
free in case, blanks and `_`, `J cm-2` is `J/cm2`, and a trailing per day
(`MJ m-2 d-1`) may be given. `J/cm2` divides by 100, so it gives exactly the
numbers of `["globrad", "/", 100]`.

**`calc`** is the output columns' (below): a list of steps applied left to
right, `[op, operand]` or `[op]`, with `+ - * / ^ % min max < <= > >= == !=`
and `neg abs sqrt exp ln log10 floor ceil`. An operand is a number, another
column of the file by its header name (in MONICA's unit, if it is mapped to an
element), or `{"column": "x", "calc": [...]}` for brackets. The order is: the
file's number, its unit, the array form's arithmetic, `calc`.

In format 2 the columns are `climate.csv.columns`, keyed by MONICA's element:
`"tmax": "Tx"` (the file's column), `"globrad": {"from": "Rs", "unit": "J/cm2"}`,
`"x2": {"from": "Tx", "calc": [["*", 2]]}`; an element whose column has its name
needs no entry. One column may feed several elements (`"tmax": "Tx", "x1": "Tx"`;
the second one can't have its own unit). Elements not in the file are new
columns: a constant, `"co2": {"value": 400}`, or a calc that starts with its start
value (a column or a number), `"wind": {"calc": ["tmax", ["-", "tmin"]]}`. In a
format 2 calc an operand may also name an element of the columns (it means that
element's column, in MONICA's unit).

Errors name the line, the column and the value that can't be read, the
required elements without a column (with how each column was mapped), names in
`header-to-acd-names` MONICA doesn't know, and the first missing day. Warnings
(printed by `monica-run`) point at implausible values: `tmin > tmax`, negative
`precip`, `globrad` beyond 0..50 MJ m-2, `relhumid` beyond 0..100 %.

## Getting the results out

In format 2 the events go to `output.file`, each section under its name, or to
stdout without one. An event with its own `"file"` (relative to the document)
goes there, only its rows: `{"event": "crop", "file": "crops.csv", "columns":
[...]}`. With `"file_per_event": true` every event without a file of its own
gets one named after `output.file` and the event: `sim-out_daily.csv`,
`sim-out_crop.csv` (MONICA 3's `monica-run -m`; in a MONICA 3 sim.json too:
`"file_per_event": true` in its `output`).

A value per soil layer is given for layers, `["Mois", [1, 3]]` (one column
each) or `["Mois", [1, 3, "AVG"]]` (one value), or for a depth range, whatever
the layers: `["Mois", {"depth": [0, 0.3]}]` - the layers' parts in 0-0.3 m,
averaged by their thickness (`AVG`, the default). `[from, to, op]` takes
`INT` (integrates: value × thickness, summed - for values per volume, e.g.
`NO3` [kgN m-3] gives kgN m-2, `Mois` m of water), `SUM` (each layer adds its
share - for amounts per layer such as `Nmin` [kgN ha-1]), `MIN`, `MAX`,
`MEDIAN`, `FIRST`, `LAST`; the depths are in m or e.g. `[30, "cm"]`. In the
object form: `"layers": {"depth": [0, 0.3]}`. `INT` works for layers too,
`["NO3", [1, 3, "INT"]]`. A warning points at `SUM` over a depth of a value
per volume (more with thinner layers) and at `INT` of one that isn't.
`RootDep` is the rooting depth in layers, `RootingDepth` in m.

Output columns can name any value by path (resolved by `src/support/reflectpath`), with
its unit from the field ([`CONVENTIONS.md`](CONVENTIONS.md) §9a) and optionally a `"calc"`:

| What | Path |
|---|---|
| MONICA's values (also with an integrated module) | e.g. `soil_column.layers.temperature`, `soil_moisture.reference_evapotranspiration` |
| a driver's outputs | `modules.soil_temperature_drivers.<name>.output.layer_temperature`, `modules.evapotranspiration_drivers.<name>.output.reference_evapotranspiration` |
| the inputs a driver got | `modules.<process>_drivers.<name>.input.<field>` (daily ones under `input.daily.<field>`) |
| a driver's own internal state | e.g. `modules.soil_temperature_drivers.DSSAT_ST_standalone.module.Dssat_St.s.srftemp` |

```json
{"path": "modules.soil_temperature_drivers.DSSAT_ST_standalone.output.surface_temperature",
 "name": "DSSAT-Monica.Surf", "unit": "K",
 "calc": ["-", "modules.soil_temperature_drivers.Monica_SoilTemp.output.surface_temperature"]}
```

### Output names

An output name (`"soil.moisture"`, `"crop.yield"`, `"Mois"`) stands for such
a column object, a definition: a path plus perhaps rounding, a unit, layers,
a calc. There are three built-in sets, and a document's own:

| Set | Names | On |
|---|---|---|
| `src/monica/io/outputs-named.jsonc` | the readable names, `crop.lai`, `water.et_actual`, ... | always |
| `monica:monica3` (`src/monica/io/outputs.jsonc`) | MONICA 3's 182 names, `LAI`, `Act_ET`, `Mois`, ... | `{"include": "monica:monica3"}`; a MONICA 3 file run or converted takes it |
| `monica:icasa` (`src/monica/io/outputs-icasa.jsonc`) | ICASA codes, `LAID`, `CWAD`, `CWAM`, ... | `{"include": "monica:icasa"}` |
| the document's | anything | `library.outputs`: definitions, files, the sets above |

```jsonc
"library": {
  "outputs": [
    {"include": "monica:monica3"},          // Mois, Yield, ... (MONICA 3's)
    {"include": "../common/outputs.jsonc"}, // a file of your own: name -> definition
    {
      "yield_t": {"path": "crop.yield", "calc": ["/", 1000], "unit": "t ha-1", "round": 2},
      "water_0_30": {"path": "soil.moisture", "layers": {"depth": [0, 0.3, "INT"]}, "round": 4},
      "Mois": {"path": "Mois", "round": 2}  // MONICA 3's Mois, rounded differently
    }
  ]
}
```

**MONICA 3's names** are definitions in `outputs.jsonc`: a path plus rounding
(`"Act_ET": {"path": "soil_moisture.actual_evapotranspiration", "round": 1,
"unit": "mm"}`), a derived value (`"Yield": {"path":
"derived.crop.primary_yield", "round": 1}`) or a calc (`Pot_ET`, `ETa/ETc`).
In a format 2 document they are names only with `{"include":
"monica:monica3"}`; without it a MONICA 3 name is left out with a warning that
gives its readable name (`ignoring output "Mois" - a MONICA 3 name: use
"soil.moisture", or include MONICA 3's names: ...`). A MONICA 3 file (sim.json
+ crop.json + site.json, a server's old env) is converted to format 2 with the
include, so it runs as before; `monica-run convert` writes it, `resolve` keeps
it (`[{"include": "monica:monica3"}, {...the definitions}]`). Unlike the other
sets the include is not a copy of the definitions but a switch: MONICA 3's
names keep their own rounding rules (below).

**Readable names** (`outputs-named.jsonc`): `domain.quantity` names such as
`crop.lai`, `crop.yield`, `water.et_actual`, `water.transpiration`,
`soil.moisture`, `soil.no3`, `nitrogen.leaching` (the domains: `date`,
`weather`, `crop`, `water`, `soil`, `nitrogen`, `carbon`, `management`). Each
has the value of a MONICA 3 name (its description names it), without the
rounding and with the path's unit; duplicates are gone, and a few values
have a name for the first time (`water.drainage`,
`water.transpiration_potential`, `soil.mineral_n_mass`,
`soil.water_storage`, `crop.harvest_index`, ...). One difference in meaning:
the stresses (`crop.water_stress`, `crop.n_stress`, `crop.heat_stress`, ...)
are 0 = no stress, 1 = the process stops - 1 minus MONICA 3's factors
(`TraDef`, `NDef`, `HeatRed`: 1 = no stress)
([plan-output-names.md](plan-output-names.md)).

**ICASA codes.** For AgMIP and AMEI exercises, `{"include": "monica:icasa"}`
makes the ICASA codes output names (`LAID`, `CWAD`, `ETAD`, `ADAT`, `CWAM`,
`ETCM`, ...). Some are meant for one event (`CWAA` in `anthesis`, `CWAM` in
`maturity`) or a season (`ETCM` in a from/to event):
[output-names-icasa.md](output-names-icasa.md).

**Your own sets.** A file of definitions (name -> definition) is included the
same way, `{"include": "my-outputs.jsonc"}`, relative to the document; a list
combines sets, files and definitions, a later definition of a name replacing
an earlier one.

- `"path"` is a path into the model or an output's name (with its definition:
  rounding, unit, layers, calc).
- Use them like any name: `"yield_t"`, `["yield_t", "MAX"]`, `["water_0_30",
  "AVG"]`, in a `calc` operand, in a SetValue workstep, as a column object's
  `"path"`.
- A name is looked up in the document's definitions (with the included
  files and `monica:icasa`), then MONICA 3's (if included), then the
  readable ones, then as a path. A definition may use its own name
  for the built-in one (`"Mois"` above); a definition that comes back to
  itself (`A` -> `B` -> `A`) is left out with a warning.
- With a `calc` the value and its operands are read unrounded and the result rounded as the
  definition says (not as its `path`'s name does), and it has no unit unless
  `"unit"` gives one. A name's own `calc` comes first, then the one of the
  column object that uses it.
- An explicit `"round"` also rounds a value aggregated over layers or a depth
  range; MONICA 3's names don't round those (as before).
- `resolve` writes the definitions as one object in `library.outputs` (with
  MONICA 3's names: `[{"include": "monica:monica3"}, {...}]`).

### Output shortcuts

A shortcut is a whole output event - its event and its columns - by name, in
`output.events` (`src/monica/io/output-events.jsonc`; each one's columns:
[`format2/reference.md`](format2/reference.md), "Output shortcuts"):

```jsonc
"events": [
  "monica:water-balance",                                        // yearly
  {"include": "monica:water-balance", "event": "daily", "name": "wb-daily"},
  {"include": "events/my-n-check.jsonc"},                        // one of your own
  "monica:crop-summary", "monica:weather", "monica:crop-daily"
]
```

- `"monica:<name>"` is short for `{"include": "monica:<name>"}`. Next to
  the include, `event`, `file` and `name` replace the shortcut's own (not
  `columns`: then it is an event of your own).
- The section, and with `file_per_event` the file (`sim-out_water-balance.csv`),
  is named after the shortcut (or the included file: `my-n-check`). Two entries with the same name are an error: give one a `"name"`. Any event
  can have a `"name"`.
- A file of your own holds one event (`{"event": ..., "columns": [...]}`),
  relative to the document.
- `resolve` writes the events out as they run (the columns, with the name).
- **`monica:water-balance`** has exactly the terms of MONICA's water balance
  check (`docs/mass-balances.md`) plus the irrigation (which goes onto the
  surface before the soil moisture step): `water.storage` (this row) -
  `water.storage` (the row before) = `water.irrigation` + `water.surface_input`
  + `water.capillary_rise_added` + `water.minimum_moisture_added` +
  `water.groundwater_inflow` - `water.runoff` - `water.evaporation` -
  `water.evaporation_surface` - `water.transpiration_soil` -
  `water.shared_transpiration` - `water.drainage`, the fluxes summed over the
  row. `tests/check_shortcuts.py` (CI) checks that every row closes, daily and
  yearly, on all suite simulations, with a groundwater table and with
  intercropping's shared water use. Not with an evapotranspiration module;
  with intercropping in the first crop's output (the second crop's run has a
  copy of the soil). The first row has no row before it.
- The others: `monica:weather`, `monica:crop-daily`, `monica:crop-summary`
  (one row per crop). There is no N balance shortcut yet: the soil's N
  balance has terms between the components (fertilizers, residues, harvest)
  the check doesn't cover.

**Derived values** (`src/monica/io/derived.odin`, listed with units in
[`format2/reference.md`](format2/reference.md)): what a path can't reach because MONICA computes it -
`derived.date.year`, `derived.crop.name`, `derived.crop.primary_yield`,
`derived.crop.organ_biomass` (per organ), `derived.soil.organic_carbon` (per
layer), `derived.soil.som_fast` (per organic layer), ... They are paths like
any other: in a column object, a definition, a `calc`, with layers or a depth
range. One table, one procedure each; a new one is an entry there.

**Organs by name:** `current_crop_module.organ_biomass.leaf` (the organ
arrays' `index` tag), or `"organ": "leaf"` in a column object, or the array
form `["OrgBiom", "Leaf"]`. The organs: root, leaf, shoot, fruit, struct,
sugar. The `derived.crop.organ_*` values only have the organs the species
has.

**The conditional step** in a `calc`, `["?", then, else]`: where the value so
far isn't 0 (a comparison gives 1 or 0), `then`, else `else` (each a number
or an output). `ETa/ETc` without a division by 0:

```jsonc
{"path": "Pot_ET", "calc": [[">", 0], ["?", {"path": "Act_ET", "calc": ["/", "Pot_ET"]}, 1]]}
```

**Missing values:** a value that isn't there - no crop, a layer below the
profile (or below the organic layers for those values), an organ the species
doesn't have - is written as the column's `"missing"` says:

| `"missing"` | written | in a layer aggregate |
|---|---|---|
| `0` (default, as MONICA 3) | 0 | counts as 0 |
| a number, e.g. `-9999` | the number | left out |
| `"NaN"` | NaN | left out |
| `null` | an empty CSV cell, `null` in JSON | left out; time aggregation leaves it out too |
| `"last"` | a layer: the last layer's value there is | left out |

A missing value stays missing through a `calc` (also through the branch a
`"?"` takes, not through the other); the result is written as `"missing"`
says. MONICA 3's organic outputs (`SOMf`, `Nmin`, `OrgN`, ...) have
`"missing": "last"` - its range cut at the last organic layer; unlike MONICA 3,
a range past them has as many values as columns (MONICA 3 wrote fewer, the
row's later columns shifted).

## Saving and loading the model state

A run can save the whole model - at its end, or on any days during it - and
another run can continue it
(e.g. day by day with a weather forecast) or start from it (a spin-up of the
soil carbon once, then many scenarios from there)
(`src/monica/run/state.odin`, `docs/plan-serde.md`). In format 2:

```jsonc
"parameters": {"simulation": {"serialized_state": {
  "save": {"at_end": true, "path": "spin-up.state.json",
           "no_of_previous_days_serialized_climate_data": 10},
  // or snapshots during the run: "at": ["1995-06-15", "xxxx-12-31", "Harvest"],
  // "path": "states/state-{date}.json"
  "load": {"at_start": false, "path": "spin-up.state.json", "model_only": false}
}}}
```

(MONICA 3's `serializedMonicaState`, `atEnd`, `atStart`,
`noOfPreviousDaysSerializedClimateData` too.) The file is JSON of MONICA 4's
own: the model with its fields' names - parameters, soil, crop, the modules'
state, the last days of the climate (at least 3). Not MONICA 3's Cap'n Proto
state: `to_json`/`from_json` are always JSON, and MONICA 3's files can't be
loaded.

The state has the run around the model too: where the crop rotation is,
what the worksteps have recorded (an automatic sowing's window, an
`AutomaticIrrigation` that is done) and the outputs not finished yet (this
year's row, the current crop's). So a run can be saved on any day - between
crops, mid-season, in a sowing window - and a run that loads the state
continues the day after the saved one exactly as one run straight through:
the same daily values, and the yearly and crop rows over the restart are
whole. The loading run must be the saved run's simulation (the same crop
rotation and worksteps, otherwise an error); its climate may start earlier
(the days up to the saved one are skipped), e.g. the whole file again with a
later `end-date`, and its outputs may differ (an event the saved run didn't
have starts on the day after).

Saving during a run: `save.at` lists the days to save at the end of - dates
(`"1995-06-15"`), patterns as for output events (`"xxxx-12-31"`: every year's
end, `"xxxx-xx-01"`: every month's first day) and events (`"Harvest"`,
`"Sowing"`, ...). Always at the end of the day, after the worksteps and the
outputs: the day complete, as a run continuing it starts. `{date}` in the
path is replaced by the day; with several days (or a pattern, an event, or
`at_end` too) the path must have it, else the states would overwrite each
other (an error). Saving changes nothing in the run. A state is about
100-250 KB; a path ending in `.gz` writes it as gzip, about 7 times smaller
(25-40 KB; any gzip reads it, e.g. `zcat`), and loading recognises gzip by
itself. Daily snapshots over 30 years: some GB, gzipped a few hundred MB. MONICA 3's
`SaveMonicaState` workstep is read too (format 2: `"type": "SaveState"`,
`path`, `no_of_previous_days_serialized_climate_data`): it saves at the end
of the day it is applied on - also when MONICA 3 would have saved earlier
that day (`run_at_start_of_day`), so that the state can be continued.

`"load": {"model_only": true, ...}` takes only the model: the run starts at
its own first climate day (give it the climate from the day after the saved
one) and its crop rotation anew - for a spin-up continued by other
scenarios with other crop rotations. The modules (`Modules`) must be the
same as in the saved run. With soil temperature
modules, give `tav` and `tamp` in `climate.csv-options`: otherwise they are
calculated from each run's climate period, and two shorter runs differ from
one long one.

## Which one do I want?

```mermaid
%%{init: {"flowchart": {"curve": "linear"}}}%%
flowchart TB
    Q1{"Do you need MONICA<br/>(crop, soil water, nitrogen)?"}
    Q1 -->|"no, just the model on given inputs"| SA["standalone: monica-module"]
    Q1 -->|yes| Q2{"Should another model<br/>change MONICA's results?"}
    Q2 -->|"yes, replace MONICA's own"| INT["integrated: Modules.SoilTemperature.impl, ..."]
    Q2 -->|"no, only compare"| DRV["drivers: Modules.SoilTemperatureDrivers, ..."]
    Q2 -->|"no modules at all"| ASIS["MONICA as is: no Modules section"]
```

## Not to confuse with

- **The C++ MONICA 3** (branch `monica_cpp_legacy`) is a separate program. MONICA 4 *as is*
  gives the same results; the modules exist only in MONICA 4.
- **The servers** (`monica-zmq-server`, `monica-capnp-server`) run the same
  MONICA as `monica-run`, including the modules - from a format 2 request or
  today's env (see "The servers: format 2 requests").
