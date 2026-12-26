# Odin conventions

Read this before writing any Odin in this tree. All code follows these decisions; changing
one of them means touching thousands of lines.

MONICA 4 is a port of the C++ MONICA 3 (branch `monica_cpp_legacy`); C++ file names below
(`src/core/...cpp`, `src/io/build-output.cpp`) are files of that branch.

## 1. The prime directive: translate literally

**Do not improve anything.** The acceptance test is byte-identical CSV output against the C++
build, so any "cleanup" is a potential regression with no upside.

- Keep C++ procedure names (snake_cased) and argument order. Names are snake_case without the
  C++'s `vc_` / `vs_` / `vw_` / `pc_` / `vm_` / `vo_` prefixes: struct fields, locals, parameters
  and procedures, leading underscores dropped and scientific symbols lowercased
  (`EF_ISO` -> `ef_iso`). New code follows the same rule. [`NAME_MAP.md`](NAME_MAP.md) maps struct
  fields back to C++.
- Keep statement order in numeric routines. Reassociating float arithmetic (`a*b + a*c` ->
  `a*(b+c)`) changes the last bits.
- Port one C++ procedure at a time. Do not merge, split or inline.
- When the C++ has a quirk or an outright bug, **reproduce it and comment it** with
  `// NOTE(c++-quirk): ...`. Several already exist in `src/support/date` — see `date_to_absolute_date`.

### Mixed int/float arithmetic

C++ promotes `int` to `double` implicitly in mixed expressions; Odin requires explicit conversion.
Casting the wrong operand silently turns float division into truncating integer division. **For
every arithmetic line containing an integer variable or literal, check the C++ promotion rules
before writing the Odin.** This class of bug already bit the C++ branch once.

```odin
// C++: double x = a / b;   with int a, b   -> integer division, THEN widened
x := f64(a / b)     // correct
// C++: double x = a / double(b);
x := f64(a) / f64(b)  // correct
```

Odin's `/` and `%` on signed integers truncate toward zero, matching C/C++. `f64 -> int`
conversion truncates toward zero, matching C++. `math.round` rounds half away from zero, matching
`std::round`.

### Constant expressions: in `double`, like the C++

Odin folds **untyped** constant expressions exactly (as rationals; since Odin dev-2026-10/11,
odin-lang/Odin#7666 and #7880) and rounds once, at the end. The C++ computes every step in
`double`. So `1.0 - 0.33` is 0.67000000000000004 in Odin but 0.66999999999999993 in the C++ (and
in Odin up to dev-2026-08), and one such last bit moves MONICA's results. Whenever two constants
meet in an operation - literals, or an untyped named constant like `PI :: 3.14159...` - and one of
them isn't exactly representable, **type an operand**: a typed constant makes Odin fold in `f64`,
step by step, like the C++.

```odin
x := a / (1.0 - 0.33)        // wrong: exact, then rounded
x := a / (f64(1.0) - 0.33)   // right: double, as the C++
y := 0.009 * 100.0 * clay    // wrong: (0.009 * 100.0) is a constant subexpression
y := f64(0.009) * 100.0 * clay
```

`x * 0.2 * 0.3` is `(x * 0.2) * 0.3` and has no constant subexpression; `x * (0.2 * 0.3)` and
`0.2 * 0.3 * x` have. `pixi run check-const-folding` (part of `pixi run test`) finds every constant
expression of `src/` and `tests/` that folds differently from `double`
(`tools/check_const_folding`). Generated code (`src/amei/`) is reported but doesn't fail the check:
it has to be fixed in the generator.

### Rounding: `double`, like the C++

`mas_cpp_misc`'s `round_to_digits` (behind `Tools::round(x, digits)`) computes in `double` on
every platform. It used `long double`, which is 80 bits with GCC on x86-64 but 64 bits with MSVC,
so Linux and Windows rounded ties differently (0.015 -> 0.01 vs. 0.02, seen in RelDev).
`tools.round`'s `f64` matches it exactly.

### Transcendental functions: `cr_math` only

**Every `exp`, `log`, `log2`, `log10`, `pow`, `sin`, `cos`, `tan`, `asin`, `acos` and `atan` call
goes through `src/support/cr_math`** - CORE-MATH, the same library the C++ MONICA calls (`cr::exp` ...,
`mas_cpp_misc/cr_math`). Never `core:math`'s and never `core:c/libc`'s.

Why: the platform math libraries (glibc, Microsoft's UCRT) return results within about one unit
in the last place, but for different arguments a different neighbour of the exact value - and
`core:math` is a third, pure-Odin implementation with its own last bits. MONICA is sensitive
enough that one last-bit difference in an `exp`/`pow` result moves harvest yields by several
percent a few years later: C++ builds on Windows and Linux differed in 8-21% of all output values
over 48 simulations until the switch. The same mechanism made GCC 16 builds differ from GCC 15
(compile-time evaluation of math calls with constant arguments). CORE-MATH is *correctly
rounded*: every call returns the double nearest to the exact result, so every platform and
compiler gives bit-identical results. `core:c/libc` is no alternative: it matches the C++ only
on Windows, where both call the MSVC CRT. With `cr_math` on both sides, Odin and C++ match on
Windows and Linux. [`cr-math.md`](cr-math.md)
explains correct rounding and the "last bit" in more detail.

What stays: `libc.sqrt`, `math.sqrt` and `libc.fabs` (IEEE 754 makes `sqrt` correctly rounded
everywhere, and `core:math`'s is the intrinsic, the CPU's instruction; `fabs` is exact), and `core:math`'s non-transcendental helpers (`math.round`, `math.floor`,
`math.abs`, `math.PI`, ...). A function `cr_math` doesn't have yet (`atan2`, `sinh`, `exp2`, ...)
gets added on the C++ side first (`mas_cpp_misc/cr_math/README.md`), then to
`src/support/cr_math/cr_math.odin` - so both sides keep calling the same code.

`tools/odinw.py` builds the library from the `mas_cpp_misc` submodule (`vendor/mas_cpp_misc`) into `build/cr_math/` (on
demand in `build`/`test`, explicitly with `pixi run python tools/odinw.py cr-math`), with
`mas_cpp_misc`'s own CMake flags: `-ffp-contract=off` and FMA instructions (`CR_MATH_FMA`, as in
the C++ build), so the executables need an x86-64 CPU with FMA (Intel 2013+, AMD 2012+).

**No FMA contraction in the port's own code.** With identical math functions, remaining
differences can only come from code generation, e.g. LLVM fusing `a*b+c` into one rounding. Odin
targets a generic x86-64 by default, which has no FMA instruction, so it can't; keep it that way
(no `-microarch:native` or FMA target features for MONICA's code). FMA instructions in a binary
must come only from `cr_math`'s objects. And keep the evaluation order of expressions identical to
the C++ - floating-point addition and multiplication are not associative.

**Enforced, not just documented:** `tests/conventions_test.odin`'s
`test_transcendentals_use_cr_math` fails on any `math.<name>(` or `libc.<name>(` (except
`sqrt`) for the C `<math.h>` §7.12 trig/hyperbolic/exponential/logarithmic/power/gamma
families, as part of `pixi run test`; `bash tests/check_transcendentals.sh` is the
same check as a quick standalone script.

## 2. Naming

C++ is `namespace::camelCase`; Odin is `package` + `snake_case`. Map mechanically:

| C++ | Odin |
| --- | --- |
| `Tools::Errors` | `tools.Errors` |
| `Tools::readFile` | `tools.read_file` |
| `Tools::Date` | `date.Date` |
| `monica::makeSoilColumn` | `core.make_soil_column` |
| struct field `vc_LeafAreaIndex` | field `leaf_area_index` |

Struct fields don't keep their C++ spelling; [`NAME_MAP.md`](NAME_MAP.md) is the C++-name ->
Odin-name lookup, one table per struct.

**Names that are an interface** (the model's state reachable by a path - output specs,
`SetValue` -, format 2's keys, the module interfaces):

- the same quantity has the same name everywhere: a parameter, the state holding it, a
  module's input (`pore_volume`, `nh4`, `elevation`, `stone_content`)
- no unit in the name - the `unit:` tag says it (`moisture`, not `soil_moisture_m3`; `delay`,
  not `delay_in_days`); a share of something names the something (`initial_moisture_of_fc`,
  `fill_to_nfc`)
- a share is a fraction (0-1): a plain number is a fraction, `[80, "%"]` is percent (read
  with `transform_if_percent`); an old name in percent is converted to `[value, "%"]`
  (`names.OLD_NAMES_IN_PERCENT`)
- no prefix that repeats the struct (`Soil_Layer.clay`, not `soil_clay_content`)
- American spelling (`fertilizer`, `-ization`), whole words (`_reduction`, not `_redux`;
  `actual_`, not `act_`; `number_of_`, not `no_of_`); scientific symbols stay (`kc`, `lai`,
  `ef_iso`), so do the `aom_`/`som_`/`smb_` pool prefixes
- true/false keys, one form per job: a model switch that turns a process or a
  variant on is `use_<process>` (`use_frost_kill`, `use_texture_kr`; no `enable_`, `disable_` or
  `_on`); a property of a thing is `is_<...>` (`is_winter_crop`, `is_drip_irrigation`); an
  option of an action or a file (a workstep, the output, the state files) is a verb or short
  phrase without a prefix (`export`, `repeat`, `write_file`, `include_header_row`). No negative
  names: `true` always switches something on (`use_daily_root_biomass_to_soil`, default `true`;
  the old name `disable_daily_root_biomass_to_soil` is read inverted, `names.OLD_NAMES_INVERTED`)
- units in tags in one style: glued substance (`kgN ha-1`, `kgDM ha-1`), negative exponents,
  no slashes (`kg m-3`, `J kg-1 K-1`, `d-1`), `°`, `umol`, `kg L-1` (not `dm-3`: DM is dry
  matter)

A rename keeps the old name readable: format 2's table (`src/monica/names`) gets a row for it, the
output ids (`Mois`, `NDef`, ...) and `NAME_MAP.md` follow the paths.

**Packages follow the model's parts, not the C++ namespaces:** the C++ `src/core/` is the package
`core` and its packages `crop`, `soil` and `shared` (§6), not one package per
`monica::soilcolumn`/`monica::soiltemperature`/`monica::soilmoisture`/... namespace. `SoilTemperature`,
`SoilMoisture`, `SnowComponent`, `FrostComponent` and their free procedures all live in
`src/monica/core/soil/`. Two C++ namespaces that declare a free function of the same name
(`soiltemperature::step` and `soilmoisture::step`) would collide there - disambiguate by prefixing
with the owning struct's snake_case name (`soil_temperature_step`, `soil_moisture_step`), not by
picking one to leave bare. Check for a name collision before adding a new free procedure to a
package.

## 3. Memory

- **Config JSON lives in an arena and is never individually freed.** `json.Value` owns
  its `Array`/`Object`; shallow-copying it — which the C++ does freely, e.g.
  `findAndReplaceReferences` — would double-free under a tracking allocator. One
  `virtual.Arena` for the whole config, destroyed at exit.
- Procedures that allocate take `allocator := context.allocator` as the last parameter.
- `Errors` owns its strings (they are cloned on append). Call `errors_destroy` if you are not
  running under an arena.
- The model state (`MonicaModel` and its submodules) is heap-allocated **once** and never moved:
  submodules hold back-pointers to `SoilColumn`. Take pointers only after allocation.

## 3a. JSON: known divergences from json11

Found by re-dumping 455 real MONICA parameter files through both implementations (json11 and
the Odin reader). jsonx has its own parser (`src/support/jsonx/parse.odin`); both differences
are pinned by tests. Objects are member lists in the file's order, not hash maps;
`dump` sorts the keys like json11's `std::map`. Beyond json11 it reads comments and trailing
commas (JSONC) and the JSON5 extensions of core:encoding/json's `.JSON5`.

1. **Empty object keys are silently dropped.** `{"": 13.1}`
   parses without error but loses the entry. Exactly one
   parameter file hits this (`monica-parameters/projects/fnr-voce/maize.json`, evidently a typo),
   it is not part of the Hohenfinow2 fixture, and MONICA never looks up `""`. Only empty keys are
   affected — every other key is inserted normally.
2. **Duplicate object keys are an error, not last-wins.** The message names the key and the
   line; json11 overwrites. No MONICA parameter file currently has duplicate keys (all 455 agreed on
   parse success/failure), but a future one would fail loudly in Odin and silently in C++.

Everything else matches byte for byte, including number classification, `%.17g` double formatting,
sorted key order and string escaping.

## 4. Error handling

Port `Tools::Errors` / `Tools::EResult<T>` rather than switching to Odin's `->  (T, Error)`
idiom. MONICA accumulates *multiple* errors and warnings across a merge and inspects them later;
that is not what a single return-value error models.

```odin
errs: tools.Errors
tools.append_error(&errs, "something went wrong")
if tools.failure(errs) { ... }

res := tools.EResult(f64){ result = 1.5 }
```

## 5. `Maybe`

C++ `Tools::Maybe<T>` and `kj::Maybe<T>` both map to Odin's builtin `Maybe(T)` (a `union{T}`).

**The three-state semantics are load-bearing.** `unset` must never collapse to the zero value —
that is exactly how the `__enable_vernalisation_factor_fix__` bug came about in the C++
refactoring: flattened from `kj::Maybe<bool>` to `bool{false}`, it lost its fallback to the crop
module parameters' value, and the vernalisation factor grew past 1 through the winter. When the
C++ reads `x.orDefault(fallback)`, the Odin must read
`v, ok := x.?; value := ok ? v : fallback` — never `x.? or_else T{}`.

## 6. Layout

```
src/
  monica/             <- the model (the port of the C++ src/)
    core/             <- the model: Monica_Model, the day's order, the crop <-> soil exchange, the module glue
      crop/           <- the crop module and its components
        hourly/       <- research: hourly FvCB photosynthesis, O3, VOC
      soil/           <- the soil processes (water, ET, snow, frost, temperature, organic matter, N)
        stics/        <- research: STICS nitrification, denitrification, N2O
      shared/         <- what crop and soil both use: the soil column, the crop <-> soil interface, ET0
      intercropping/  <- research: the link between two crops' runs
    params/           <- the parameter structs
    soil_params/      <- soil parameters, pedotransfer functions, soil tables
    run/              <- the run loop, worksteps, format 2, env creation, the ZeroMQ server
    io/               <- outputs: definitions (outputs.jsonc), derived values, CSV/JSON writing
    names/            <- format 2's names and the old names they replace
    modules/          <- the swappable modules (soil temperature, evapotranspiration), the plugin
                         interface, the Crop2ML state helpers
    capnp/            <- the Cap'n Proto services
    version/
  support/            <- port of the needed mas_cpp_misc subset, and helpers; no monica import
    tools/            <- Errors/EResult, string, file and algorithm helpers
    date/             <- Tools::Date
    jsonx/            <- the forgiving json11-style JSON reader and accessors
    climate/          <- DataAccessor + CSV reader
    reflectpath/      <- compiled field-path resolver
    serde/            <- any struct tree as JSON and back (the saved model state)
    cr_math/          <- CORE-MATH bindings (§1)
    calc/, units/, fbp/, zeromq/, capnp/ (the Cap'n Proto shim, a submodule)
  cmd/                <- the programs: monica-run, monica-zmq-server, monica-zmq-proxy,
                         monica-capnp-server, monica-capnp-fbp-component, monica-module
  plugins/            <- module plugins (amei)
  amei/               <- generated Crop2ML packages (pixi run gen-amei), not edited by hand
tests/                <- unit tests (one Odin package), the test suites, check scripts
tools/                <- odinw.py (build), component_check.py, package.py, mcp/, ...
docs/                 <- developer docs, this file; docs/format2/ the format 2 reference
examples/             <- Hohenfinow2 and format 2 example documents
vendor/mas_cpp_misc   <- submodule (CORE-MATH sources, Cap'n Proto schemas)
monica-parameters     <- submodule (branch format2)
```

`support/tools` deliberately does **not** import `support/date` (and vice versa) except where the
C++ does, to keep the dependency graph acyclic.

The packages of `core/` keep the model's boundaries ([`architecture.md`](architecture.md), the
packages): `crop`
and `soil` import only `shared` (and their research packages), never each other; what one needs
from the other goes through the model. A name from another package is written with its prefix
(`shared.Soil_Column`, `soil.Soil_Moisture`). Code that isn't part of the calibrated model - a
port nobody has validated, an alternative algorithm - goes into a **research package** of its
own below the component it belongs to, reached through one call or a process slot
([`process-slots.md`](process-slots.md)); its header says what it is, how it is switched on and
how far it is tested.

## 7. Testing

`pixi run test` runs the unit tests (`tests/*.odin`, one package), from the repository root -
`tests/conventions_test.odin` walks the relative paths `src` and `tests`, so it fails with
`ENOENT` from anywhere else. With `MONICA_PARAMETERS` set it also checks that the parameter
structs' defaults are monica-parameters' `general/*.json`. Numeric unit tests come in two kinds:

1. **Ported C++ assertions.** `Tools::testDate()` and `Tools::testRoundFloorCeil()` are ground
   truth copied verbatim from the C++ source — every assertion there must pass unchanged.
2. **Differential sweeps.** For `Date`, walk a multi-year range day by day and check that
   round-tripping, `julianDay`, `numberOfDaysTo` and `+`/`-` stay self-consistent.

The model as a whole is checked by whole simulations, not unit tests:

- **The test suites** (`tests/run.py`, `tests/suites.toml`, [`tests/README.md`](../tests/README.md)):
  Hohenfinow2, muencheberg_v140 and microlysimeter, run with any `monica-run` and compared value
  by value (`pixi run compare`). CI (`.github/workflows/odin.yml`) runs them on Linux and
  Windows and compares the results with the C++ MONICA 3 at the commit pinned in
  `versions.json` (`cpp_reference`); they must be identical (except `cpp_reference.ignore`:
  intercropping, which MONICA 4 runs differently - compared with tolerances,
  `tests/check_intercropping.py`).
- **Before/after a change** that must not move a value: `tests/diff_outputs.sh --save` before,
  `tests/diff_outputs.sh` after (the Hohenfinow2 fixtures, byte for byte);
  `tests/refactor_gate.sh` runs this together with the unit tests and the other checks.
- **Against a local C++ build:** `tests/diff_vs_cpp.sh` runs the C++ and the Odin `monica-run`
  on sim-min.json and byte-diffs every output section.
- `tests/regressions.py` (documents that once crashed monica-run), `tests/check_plugins.py`,
  `tests/check_modules.sh`, `tests/check_drivers.py` (the module plugins and Crop2ML modules).

## 8. Building reproducibly (`pixi.toml`)

All ways to build (pixi, Nix, Docker) and when to use which: [`how-to-build.md`](how-to-build.md). This section is
about how the pixi build is pinned.

`pixi run build` builds all programs of `src/cmd/` into `build/` (`monica-run`,
`monica-zmq-server`, ...); `pixi run test` runs the unit tests (§7).

Two halves are pinned separately, because **Odin is not packaged on conda-forge**:

- the conda-forge dependencies (`clang` on Linux, `zeromq` 4.3.5 everywhere) via `pixi.lock`;
- the compiler itself by release tag **and SHA256** in `tools/odinw.py` (`ODIN_TAG`). Bump all
  three fields there together.

**Windows additionally needs an MSVC toolchain, and always will.** Odin cannot link a PE binary
without MSVC's `lib\x64` plus the Windows SDK `um\x64` / `ucrt\x64` import libraries; conda-forge
ships none of those, and the Windows SDK EULA permits redistributing only "the results of running
such Distributable Code through a linker", never the `.lib` files. `-linker:lld` does **not** avoid
this — Odin ships its own `bin/lld-link.exe` and still hard-fails with `VS library path not found`,
a check that is not gated on the linker choice. `tools/odinw.py` resolves a toolchain in this order:
an already-active developer environment → `$VCVARS` → a portable toolchain from
`pixi run setup-msvc -- --accept-license` → a locally installed Visual Studio via `vswhere`. The
portable toolchain is Microsoft's compiler, downloaded under the Visual Studio license into
`msvc/`, which is gitignored and **must not be redistributed**.

Anything under a hidden directory (`.odin/`, `.pixi/`) is out of scope for the §1 transcendentals
guard — the bootstrapped compiler's own `core` library legitimately calls `math.pow`/`math.atanh`.

## 9. Output ids: prefer a path over a lambda

`src/monica/io/outputs.jsonc` (built into the binary, read by `output_paths.odin`) defines each
legacy output name as a *path* into `Monica_Model` (`"soil_column.layers.nh4"`) plus rounding,
which `src/support/reflectpath` resolves. Adding an output that is just "read this field, round to
N digits" is one entry there, not a new proc. A value that is genuinely computed (a proc call, a
`Date` method, per-layer arithmetic, a guard that is not the array bound) is a *derived value*: an
entry in `src/monica/io/derived.odin`'s table (a procedure that gets the model and returns the
value and whether there is one), reached as `derived.<name>`, and its output name a definition in
`outputs.jsonc` that points to it. Arithmetic over values a path reaches is a definition with a
`calc`, not a derived value. No output has code of its own. A new output name goes into
`src/monica/io/outputs-named.jsonc` (the readable names: `domain.quantity`, no rounding, the
path's unit, a description), not into `outputs.jsonc`, which stays MONICA 3's. How users name outputs:
[`how-to-use.md`](how-to-use.md), "Getting the results out".

The same paths are the *write* side: the SetValue workstep sets any field a path reaches, through
`oid_set_value`; a derived value is settable only with a `set` procedure (`crop.stage`).

Two consequences for the rules above. Field names matter - path *segments*
are what make the path definitions of `outputs.jsonc` resolve, and `tests/output_paths_test.odin`
fails if one drifts: after renaming a field, fix the paths that name it (and add its row to
`NAME_MAP.md`). Never rename an output name itself: that is the C++ output name a sim.json asks
for, and `test_every_alias_is_a_cpp_output_name` fails if one is not in `CPP_OUTPUT_NAMES`, the
fixed list of the C++ MONICA 3's output names in that test. And a path leaf reached through a nil
pointer or an unset `Maybe` yields *missing*, which the output layer turns into `0.0` - that is
the C++ `... ? ... : 0.0` ternary, not a violation of §5; §5 still governs everything that reads
a `Maybe` in model code.

## 9a. Units: a `unit` tag on the field

A field's unit is a struct tag on its declaration, so it changes together with the field:

```odin
actual_evaporation: f64 `unit:"mm"`,
layer_temperature:  []f64 `unit:"°C"`, // each element
```

`src/support/reflectpath` reads the tag of the last field a path names, once when the path is
compiled, and the output prints it in the units row (`output."csv-options"."include-units-row"`).
A day's climate data is a map, not fields: its units are `climate.ACD_UNITS`, next to the `ACD`
enum. Write units like MONICA's output table (`"kgN ha-1"`, `"m3 m-3"`, `"mm"` for a day's amount),
`"0-1"` for fractions, `"1"` for other dimensionless numbers, and `unit:""` for what is no
quantity (flags, categories). Don't repeat the unit in the comment.

Legacy output names keep the unit of the output table (`build_output.odin`, `output_paths.odin`),
which must match the C++ MONICA 3's table (`src/io/build-output.cpp`) for the outputs to stay
byte-identical; a wrong unit there is fixed in both (and in the C++ MONICA 3 and AMEI), not kept. `tests/output_units_calc_test.odin` checks that every field behind a
legacy alias and every field of the modules' `Input`/`Output` structs has a tag. The parameter
structs (`src/monica/params`) carry the units documented in `monica-parameters` (`[value, "unit"]`)
or in the C++ header `monica-parameters.h`; the others - 203, mostly crop species and cultivar
parameters - carry a guessed unit, marked with a second tag
`unit_guess:"high"|"medium"|"low"` (the confidence; [`unit-proposals.md`](unit-proposals.md) gives the reasoning).
The other structs' numeric fields carry guessed units the same way (423 fields,
[`unit-proposals-structs.md`](unit-proposals-structs.md)); untagged are only the infrastructure
packages (`capnp`, `io`) and non-numeric fields. Reviewing a guess means correcting `unit` if needed and deleting
`unit_guess`; the mark is never printed, the unit is (in units rows) like any other. The generated Crop2ML packages
(`src/amei/`) get theirs from the XML ([`crop2ml-modules.md`](crop2ml-modules.md) §2).

An object-form output column may override the unit (`"unit"`) and transform the value
(`"calc"`, `src/monica/io/output_calc.odin`); a `"calc"` without `"unit"` prints no unit.

## 9b. Crop components: state, declared inputs, wiring

The crop module is split into components ([`components.md`](components.md), generated from the
code; [`architecture.md`](architecture.md), the crop components). A component looks like this
(`src/monica/core/crop/crop_canopy.odin`, `crop_stress.odin`, `crop_n_status.odin`):

```odin
Crop_Canopy :: struct {...}            // its state, embedded in Crop_Module with `using canopy: Crop_Canopy`

Canopy_Growth_In :: struct {           // what it reads on a day, from outside its state
	developmental_stage:       int `unit:"" src:"Phenology"`,
	leaf_growth_increment:     f64 `unit:"kgDM ha-1" src:"Growth" lag:"1d"`,
	...
}

canopy_growth :: proc(c: ^Crop_Canopy, ps: ^p.Crop_Parameters, input: Canopy_Growth_In) {...}
```

- **Names.** State `Crop_<Component>`, embedded as `<component>`; inputs `<Process>_In`;
  a procedure that updates state `<component>_<process>(state, params, input)`
  (`canopy_growth`, `stress_heat`, `n_status_step` when there is only one); a function without
  state `crop_<what>(input) -> result` (`crop_radiation`, `crop_daylength_factor`).
- **A procedure writes only its own state** and reads only its state, its `input` and the
  parameters. Everything from elsewhere - other components, the soil, the weather - is an
  input field, filled in `crop_module_step` (the wiring). A new dependency is a new input field.
- **Inputs are values.** `input` is passed by value, so it can't be written (large structs go by
  reference internally - no cost). A slice in an input is a view of someone else's array: read
  it, never write through it.
- **Tags on input fields.** `unit` on every number (§9a; `unit:""` for flags), `src` = where the
  value comes from - a component (its state struct without `Crop_`: `Phenology`, `Growth`,
  `Root_System`, ...) or `weather`, `site`, `soil`, `soil moisture`, `species`, `cultivar`,
  `crop parameters`, `crop module parameters`, `simulation parameters` - and `lag:"1d"` when it
  is the previous day's value (from `Crop_Carry_Over`, architecture.md, previous-day values). Optional
  `cat:"state"|"rate"|"aux"` (Crop2ML's categories). `tests/component_inputs_test.odin` checks
  units and the vocabulary; add each new `*_In` there.
- **Checks and the generated reference.** `pixi run check-components` (`tools/component_check.py`)
  reports input fields nobody reads, previous-day inputs that aren't the carry-over (or state not
  yet written that day, read in place), same-day inputs filled before their source runs,
  fields filled from another component than their `src`, and fields filled from a field with
  another `unit` (a unit without a label fits the labelled one, as in `src/support/units`:
  `kg m-2` fits `kgN m-2`; computed values aren't compared). `pixi run gen-components-doc`
  regenerates [`components.md`](components.md) - the component graph, each component's state and inputs - from the
  code; regenerate it with every change of a component's state or inputs.
- **The soil components** follow the same rules where they are split
  (`soil_evapotranspiration.odin`, the water balance in `soil_moisture.odin`, `soil_nitrogen.odin`): state
  `Soil_<Component>` embedded in `Soil_Moisture` or `Soil_Organic` with `using`, inputs `<Process>_In` with the
  same tags (`src` also `crop` = `Crop_To_Soil`, `snow`, `irrigation`, or a soil component), filled by the soil step or
  `monica_model_general_step`. The checks above cover them except order and lag (crop step only).
- **Bit-identical moves.** When a procedure becomes a component, its body moves verbatim -
  `cm.x` becomes `state.x`, `input.x` or `ps.x`, nothing else - so the C++ comparison stays
  exact. Unreachable branches may go, with a comment saying why.
