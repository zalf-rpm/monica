# MONICA Odin port: performance review

Status: written 2026-11-03; code references updated and Linux measurements added
2026-12-01. Done: O1 (`-o:speed` is the default build), O4's CSV
formatting and column storage (Hohenfinow2 on Linux: 1.98 s -> 0.16 s, 73 -> 27 MB),
O2, O3 including the servers (memory flat over 1000+ requests), O5 (7 years without outputs 13.7 MB, C++ 12.3 MB). Companion to the review of the
C++ MONICA (`PERFORMANCE.md` in the C++ repo, C++ `master`; finding numbers like "C++ B5"
refer to it). Paths below are relative to `odin/` unless they say otherwise. Findings
come from reading the code plus the measurements below; the leak and copy findings were
checked by hand (no `delete` in `monica/core/soil_organic.odin`, no
`free_all(context.temp_allocator)` outside `cmd/monica-module`).

## Measurements

### Windows (2026-11-03)

Windows, 8 cores. `monica-run` on the C++ repo's `installer/Hohenfinow2/sim.json`
(7 years, ~178 output entries, many daily and per layer, 2.9 MB CSV, ~552k cells),
median of 5 runs, all three binaries alternating:

| Binary | Time |
|---|---|
| C++ Release (`pixi run build`, MSVC `/O2`) | 0.67-1.0 s |
| Odin `pixi run build` (no `-o`, i.e. `-o:minimal`) | 6.1 s |
| Odin `pixi run build-release` (`-o:speed`) | 5.6 s |

**All three CSVs are byte-identical** - also the `-o:speed` one (for this simulation).

Where the time goes (C++ Release vs Odin `-o:speed`, same 7 years, `"events"` of
`sim.json` replaced):

| Outputs | C++ | Odin |
|---|---|---|
| none | 171 ms | 148 ms |
| daily `Date` | 188 ms | 148 ms |
| daily `Date`, `AbBiom`, `Mois` | 222 ms | 219 ms |
| `sim.json`'s ~178 entries | 668 ms | 3475 ms |
| 31 days of `sim.json` (setup + a month) | 121 ms | 173 ms |

- **The model step is as fast as in C++**: ~50 ms for 7 years after ~120-150 ms of
  setup, i.e. ~20 us per day. The port's daily simulation is not the problem.
- **The whole gap is in the output path**: with many daily outputs Odin spends ~3.3 s
  on collecting and writing them, C++ ~0.5-0.8 s.
- **CSV formatting explains a good part of it**: a stand-alone benchmark of
  `fmt.wprintf(w, "%.6g", x)` into a 64 KiB `bufio` writer takes 1.78 us per value at
  `-o:speed` and 3.48 us at `-o:minimal`; `strconv.write_float(..., 'g', 6, 64)` takes
  0.20 / 0.82 us. With 552k cells that is ~1.0 s (`-o:speed`) / ~1.9 s (default) for
  `fmt` alone, against ~0.1 s with `strconv`. The rest (~2 s) is collection; a profiler
  would have to break that down (candidates: O6, O7).
- **Memory**: peak working set without outputs is 26 MB for Odin vs 13 MB for C++ -
  about 5 KB more per simulated day, which fits the leaks below (O2, O3); ~180 MB more
  for a 100-year run, and in the servers it adds up across requests. With `sim.json`'s
  outputs: 84 MB vs 61 MB. (Sampled while running, approximate.)

### Linux (2026-12-01)

Linux x86-64, same `sim.json`, `/usr/bin/time` (elapsed, max RSS), median of 5 (3 for
the breakdown), binaries alternating. The C++ Release binary (`_cmake_release`, GCC
`-O3`) predates the A1-A3 fixes, so it is used for timing only.

| Outputs | C++ Release | Odin `-o:minimal` | Odin `-o:speed` |
|---|---|---|---|
| none | 0.08 s, 12 MB | 0.18 s, 21 MB | 0.07 s, 21 MB |
| daily `Date` | 0.08 s | 0.18 s | 0.07 s |
| `sim.json`'s ~178 entries | 0.63 s, 60 MB | 1.98 s, 73 MB | 1.21 s, 73 MB |

- `-o:speed` matters much more than on Windows: 1.65x overall, 2.5x for the model step.
  With it the model step is as fast as C++; the output path takes ~1.1 s vs ~0.55 s.
- `-no-bounds-check` on top of `-o:speed`: 1.16 s vs 1.20 s (~3%), same results.
- Memory: still ~9 MB more than C++ without outputs (O2, O3).
- After O4 (same day, `-o:speed`): `sim.json`'s ~178 entries 0.16 s, 27 MB (C++ 0.63 s,
  60 MB); no outputs 0.08 s, 21 MB.
- The whole test suite run (66 simulations, `-j 8`): 36 s `-o:minimal`, 29 s `-o:speed`
  (mostly git and process start).

## A. C++ bugs: how the port handles them

The port reproduces the C++ quirks on purpose, to stay value-by-value identical, and
documents them with `NOTE(c++-quirk)`. Fixing any of them has to happen on both sides
together, with a deliberate baseline update.

- **C++ A1-A3: fixed (2026-11-04)**, together with the C++ `master` (`cbaae4cb`, see
  its `QUIRK-FIXES.md`) and the C++ copy in `src/`; `cpp_reference` points at that commit.
  A1: the top soil layer is referenced in `soil_organic_urea` and
  `soil_organic_volatilisation` (no more copy, no `clone_aom_pool`); A2: the root
  taper divides as `f64` (`calc_root_density_factor_and_sum`); A3: the automatic sowing
  temperature sum runs from the sowing window's start (`automatic_sowing_condition`).
  The fixed port is identical to the fixed C++ in both test suites.
- **C++ A4 (`ref` cache keyed without root): applies within a run**
  (`monica/run/create_env.odin:37-60`), not across requests (`reset_caches` per request,
  `serve_zmq.odin:413`, `run_monica_capnp.odin:451`).
- **C++ A5 (races): does not apply.** `activateDebug` isn't ported, the zmq server is
  single-threaded, the capnp server runs models under `rm.lock`
  (`run_monica_capnp.odin:445-452`) - no race, but one run at a time per process.
- **C++ A6 (unguarded `cereal-stem-elongation` event): no longer applies** - the crop step
  now returns its events (`Crop_Events`) instead of calling `fire_event`
  (`crop_phenology.odin:353-358`, names in `crop_to_soil.odin:111-118`).
- **C++ A7 (`hourlyGlobrads.back()` UB): applies differently** - `crop_photosynthesis.odin:504-514`
  tracks `prev_hgr` starting at 0.0, which is defined and matches C++ wherever C++ isn't UB.

Found only in the port:

- **`avg-soil-temp` automatic sowing would crash**: `as.get_avg_soil_temps()` is a nil
  proc call (`monica/run/worksteps.odin:424-426`; the wiring was dropped, see
  `workstep.odin:106-115`: `workstep_register_daily_function`, `workstep.odin:728`, is
  never called). Not checked by running it.

## O. Odin-specific findings

### O1. Shipped builds are barely optimized (high) - done 2026-12-01

Was: `tools/odinw.py` added `-o:speed` only with `--release`, so pixi, Nix and Docker
built `-o:minimal` (Odin's default), and the docs called `-o:speed` "not what the
comparisons validate" - it had simply never been compared. It shouldn't change results:
no fast-math in Odin, no FMA on the generic x86-64 target (CONVENTIONS.md §1), LLVM
doesn't reassociate float math without fast-math, `cr_math` calls are external.

Now:

- `odinw.py build` and `build-plugin` use `-o:speed` by default, `--opt <level>` for
  another (`tools/odinw.py:64, 594-598, 665`); `pixi run build-debug` builds `-o:none
  -debug` for a debugger (`build-release` is gone). `../flake.nix:169-175` and
  `Dockerfile:63-68` build `-o:speed` too, so CI's compare job checks this build.
- Checked: all 66 suite simulations byte-identical between `-o:minimal` and `-o:speed`
  (Linux), `tests/check_plugins.py` and `tests/check_modules.sh` pass (AMEI modules
  identical to the generated Python), unit tests unchanged (they build unoptimized).
- Not done: `-no-bounds-check` - ~3% (Linux measurements) isn't worth losing the checks.
  `-microarch` stays off (FMA).

### O2. `context.temp_allocator` is never reset (high, results unchanged) - done 2026-12-01

Done differently than proposed below: the day loop in `run_monica` gets its own temp
arena, reset after every day (`reset_scratch`), instead of `free_all` on the global temp
allocator - setup allocates from that one, and resetting it would have to prove that no
setup result points into it. The `Stage-<n>` event names, which stay in the event maps
until the next day, come from a table (`crop_to_soil.odin`, `STAGE_EVENT_NAMES`).
`-define:MONICA_POISON_SCRATCH=true` overwrites the arena before every reset: all 66 suite
simulations identical with it, so nothing keeps a temp allocation across days. The
servers' temp allocations outside the day loop are not covered.

Was:


- The default temp allocator is a growing arena; `free_all(context.temp_allocator)` only
  appears in `cmd/monica-module/main.odin:219` (and `evapotranspiration.odin:149`, tests) - not in `monica-run`, the zmq
  server or the capnp server.
- Per-day temp allocations: `core/soil_organic.odin:1069-1070, 1162`,
  `core/crop_n_uptake.odin:92-95` (C++ B6, N uptake), `core/soil_transport.odin:215`
  (per sub-step), `io/build_output.odin:111, 125` (per aggregation),
  `run/run_monica.odin:378, 431` (obj-outputs), `crop_to_soil.odin:116` (`fmt.tprintf`).
- Roughly 1 KB per day (~35 MB per 100 years); in the servers unbounded across requests
  (one arena per thread for capnp).
- Change: `free_all(context.temp_allocator)` at the end of each day in
  `run/run_monica.odin` (~`:997`) - `monica/trace/trace.odin:284` already assumes this.
  Order matters: after `monica_model_clear_events` (`core/monica_model.odin:285`),
  because `monica_model_add_crop_events` (`:163-168`) stores the `tprintf`'d event name as a
  map key without cloning it.

### O3. Heap allocations per day that are never freed (high, results unchanged) - mostly done 2026-12-01

Done: `soil_organic`'s 34 work arrays per day (urea, MIT, nitrification, denitrification)
are slices of one zeroed buffer in `Soil_Organic.scratch` (`work_arrays`); the root density
factors, the dead-roots map and the sorted keys are freed after use; `clear_events`
swaps and clears the two event maps. Massif, 1 vs 7 years without outputs: Odin grows
~0.75 KB per day (was ~4.5 KB), C++ ~0.3 KB; the rest is the climate map per day (O5).
All 66 suite simulations identical (also with `MONICA_POISON_SCRATCH`). Not done: the
hourly FvCB maps (off by default).

**Servers - done 2026-12-01.** Measured with load clients (`tests/zmq_load_client.py`,
`tests/capnp/load_client.py`, `fbp_harness.py` with more envs), Hohenfinow2 fixtures:

| | before | now |
|---|---|---|
| `monica-zmq-server` (obj-outputs env) | +0.85 MB per request | 9.6 MB flat over 1500 requests |
| `monica-capnp-server` | +2.9 MB per run | 16.5 MB flat over 1000 runs |
| `monica-capnp-fbp-component` (inline MONICA) | +~0.8 MB per env | ~20 MB flat over 300 envs |

Replies byte-identical to before; alternating two envs, each always gets its reply; the
capnp acceptance tests (`run_client` + `compare_with_monica_run`, `capability_client`,
`malformed_client`) and the fbp harness pass. What it took:
- **Results with the run's allocator**: `Store_Data.allocator` (`run_monica`'s, the
  request's arena in a server) for the columns, the obj-outputs rows (values fetched into
  the scratch arena and copied, like the columns) and the aggregation; `Monica_Model.allocator`
  for the climate history and the worksteps' crops and residues.
- **The request's arena as `context.allocator` and `context.temp_allocator`** while the
  env is built and the model runs (`handle_env_message`, `run_monica_env`): everything
  that grows from a zero value without naming an allocator goes with the request.
  Process-lifetime caches already name the heap (`tools.process_cache_allocator`);
  `supported_patterns`' map now does too. Not around `capnp_dyn`, which frees what it
  decoded through the context (`free_params`) - that is what corrupted the heap when the
  whole capnp handler ran with an ambient arena.
- **Temp allocators**: a thread's temp allocator is never reset in a server; the zmq
  loop, the capnp call and each fbp message get their arena as temp allocator
  (`capnp_dyn` copies every string it sends into it - the result JSON too).
- **capnp_dyn values**: the decoded `env.rest` (the env JSON) is freed after parsing (the
  JSON parser copies its strings); the fbp component frees each message, IP and Env
  (`free_params`, now public) and runs MONICA in its own arena.

**capnp server speed - done 2026-12-01.** A capnp run took ~60-70 ms longer than the same
env through the zmq server, whatever its length. Callgrind: 81% of the server's
instructions were `capnp::SchemaParser::parseDiskFile` - the shim made a new
`SchemaParser` and parsed the `.capnp` files (with their imports) on every call. The shim
now shares one parser (`shared_schema_parser()`, mas_capnp_odin_shim `35e0346`), which
caches what it parsed. And `pixi run capnp-shim` built the shim, with vcpkg's Cap'n
Proto, as Debug; now RelWithDebInfo (Nix and Docker already built Release). Per request,
`tests/capnp/load_client.py` / `tests/zmq_load_client.py` with the same env:

| env | zmq | capnp before | shared parser | + RelWithDebInfo shim |
|---|---|---|---|---|
| `test_env.json` (160 days) | 9.6 ms | 81 ms | 32 ms | 11.2 ms |
| `sim-min` (2557 days) | 69 ms | 148 ms | 98 ms | 80 ms |

The rest (2-11 ms) is the dynamic API: the result JSON (777 KB for `sim-min`) converted
through the C shim, and the pycapnp client.

**Server profile and the JSON reply - done 2026-12-01.** Callgrind of the zmq server,
20 requests `test_env.json`: the simulation ~50% of the instructions (the model step ~38%,
the obj-output rows ~7%), writing the reply (`jx.dump`) ~25%, parsing the env ~12.5%,
reading the climate CSV ~9%. The servers get a ready env, so reference resolution
(`find_and_replace_references`) isn't part of it - that is `monica-run`'s setup only.
In the reply:
- `%.17g` (json11's number format, ~14%): `support/tools/format_g.odin` computes the 17
  digits exactly with u128 integers - x = m * 2^e, one product m * 10^k (< 2^127), shift
  and remainder, ties to even - for 0 and finite doubles from ~1e-6 to ~1e38; strconv
  for the rest. 37 ns instead of 226 ns per number; identical to strconv and libc's
  printf on 38 million values (32 million through the fast path; random bits, ties at
  the 17th digit and neighbours, whole numbers, powers of two), pinned in
  `tests/json_number_format_test.odin`. The %g string assembly is shared with the CSV's
  %.6g.
- Object keys (sorted, as json11's std::map, ~4-5%): `jx.dump` keeps the sorted key
  lists it made and reuses one for an object with exactly the same keys (obj-output
  rows, output ids).

JSON output of all 66 suite simulations (149 MB) and the zmq replies (up to 777 KB)
byte-identical. Per request, old and new alternating, 100 requests:

| | before | now |
|---|---|---|
| zmq, `test_env.json` (160 days) | 9.2 ms | 8.1 ms |
| zmq, `sim-min` (2557 days) | 72 ms | 63 ms |
| capnp, `test_env.json` | 10.3 ms | 9.1 ms |
| capnp, `sim-min` | 82.5 ms | 70 ms |

**Climate CSV reader and zeros in the CSV - done 2026-12-02.** Callgrind of `monica-run`
`sim.json`: reading `climate.csv` (130 KB, 5100 lines) cost 73.5 M of 899 M instructions
(8%) - `split_string` per line and field 35 M, a `map[ACD]f64` per day in a map per date
19 M, the number parsing 5 M. Now (`support/climate/climate_file_io.odin`) the header
becomes a plan per column, the fields are slices of the file, the days rows of
`[ACD]f64` in an array (sorted only if the file isn't in order): 15.5 M, mostly
`parse_f64`. And a third of the numbers in the CSV output are 0, which `%.6g`'s fast path
sent to strconv (50 M, 5.6%); now written directly. Together 899 M -> 794 M instructions.
All 66 suite simulations and the zmq reply for `test_env.json` byte-identical.

**JSON reading - done 2026-12-03.** Setup of Hohenfinow2 `sim.json` besides the
climate was ~52 M instructions: `pattern_from_file` parsing the included parameter
files with core:encoding/json 21 M, `find_and_replace_references` rebuilding every object
and array with its keys sorted and cloned, and `pattern_ref` 11 M. Now:
- own parser (`support/jsonx/parse.odin`): slices of the text for the strings, arrays and
  objects allocated once with their size, objects as member lists in the file's order
  instead of hash maps; reads JSONC (comments, trailing commas) and the JSON5 parts the
  old one read; messages with file, line and column. `test_env.json` (48 KB) 750 -> 250
  us, a crop file 31 -> 9 us.
- `find_and_replace_references` copies on write: a subtree without a pattern is the
  original value.
- included files are cached for the process, checked by time and size (servers, batch).
- files are read as bytes, not through `read_file` (which drops the line breaks, as the
  C++ - it would break `//` comments and the line numbers).

- `monica-run` and `monica-module` resolve only the parts of crop.json and site.json the env
  takes (crops not in the rotation aren't read); library use (`create_env_json_from_json_objects`,
  `resolve_all` default true) resolves everything as before, for scripts using the rest as
  templates. Hohenfinow2 uses most of its crops: 1 M less.

Setup (without the climate) 52 M -> ~14 M, `monica-run` 794 M -> 754 M instructions. All
66 suite simulations and the zmq reply for `test_env.json` byte-identical.

Was:


`monica-run` and the model use the plain `context.allocator` (`cmd/monica-run/main.odin:131`
-> `run_monica.odin:968` -> `monica_model.odin:931`), and nothing frees these:

- `core/soil_organic.odin:199-205` (`soil_organic_urea`, 7 arrays) and `:386-434` (`soil_organic_mit`,
  26 arrays): 33 `make([dynamic]f64, nools)` per day, no `delete` in the file
  (C++ B5, worse here: leaked). (The daily `clone_aom_pool` copy went away with the A1 fix.)
- `core/crop_root_system.odin:225` (root density factors, daily), `:264` (dead roots as a
  `map[int]f64`), `soil_organic.odin:1454` (sorted `keys` array for that map).
- `core/monica_model.odin:427-430`: `clear_events` makes a new map daily and drops the
  old one.
- Hourly FvCB (off by default): 6 maps per hour in `voc_guenther.odin:67-68` /
  `voc_jjv.odin:177-178`, 144 per day; `crop_voc.odin:51-52` drop the previous
  day's accumulator maps.
- In the servers these escape the per-request arena (`serve_zmq.odin:372-375`), because
  a zero-value `[dynamic]`/map takes `context.allocator` on first use. Same for
  `Store_Data.results` / `intermediate_results` (now columns, 8 bytes per number, O4),
  `model.climate_data`
  (`run_monica.odin:931`) and the `ref_cache` maps (`run/create_env.odin:37-60`,
  `reset_caches` sets them to nil without freeing).
- Change: scratch arrays as members sized once in the constructors (zeroed where C++ relies
  on `vector(n)` zero-init); dead roots as a dense `[]f64` per layer (ascending order =
  `std::map` order, identical); swap + `clear()` for the event maps; pass the request
  allocator explicitly where results are built. Don't make the arena the ambient
  allocator: `monica/capnp/run_monica_capnp.odin:351-358` records that this corrupted the
  heap.

### O4. Output path: ~5x slower than C++ (high) - formatting done 2026-12-01

- **CSV formatting with `fmt`** - done: `io/csv_format.odin:139-146` writes numbers with
  `strconv.write_float(..., 'g', precision, 64)` for every precision (the leading `+`
  dropped; `+Inf` kept as `fmt` wrote it). Checked byte for byte against libc's
  `printf("%.6g")` and `fmt`'s `%.6g` on 14 million values (random bit patterns, ties at
  the 7th digit, integers, subnormals, `-0`), pinned in `tests/csv_number_format_test.odin`;
  all 66 suite simulations identical. Hohenfinow2 `sim.json` on Linux (`-o:speed`):
  **1.20 s -> 0.29 s** (C++ 0.63 s), memory unchanged. Most of the cost wasn't the
  formatting but `fmt.wprintf`'s path through the `io.Writer`: `fmt.bprintf` into a stack
  buffer gives 0.37 s; in a stand-alone loop `wprintf` costs only ~0.3 us more per value,
  in `monica-run` ~1.5 us (not investigated further).

  Then a fast path (`io/number_format.odin`): `strconv` uses an arbitrary-precision
  decimal and was still ~half of `monica-run`'s instructions (callgrind). For precision 6,
  |x| is scaled into [1e5, 1e6) with one multiplication or division by an exact power of
  ten (correctly rounded, < 1.2e-10 off) and rounded to an integer; within 1e-6 of a tie,
  or outside ~[1e-17, 1e22), the exact `strconv` path decides. 30 ns instead of 128 ns per
  value; identical to the exact path and to libc on 43 million values (random bits, ties
  at the 7th digit and their neighbours, rounded outputs). Hohenfinow2: **0.28 s ->
  0.21 s**.
- **Rounding every output value calls `pow`** - done (`tools.pow10`,
  `support/tools/algorithms.odin:31-44`; ~0.02 s). Was: `support/tools/algorithms.odin:39`
  (`cr_math.pow(10, digits)`) per value, per layer, per day via `round_or_not`
  (`io/output_paths.odin:491`). A table of exact powers of ten (0-22) is identical,
  since `cr` `pow` is correctly rounded. The C++ `Tools::round` has the same cost
  (`mas_cpp_misc/tools/algorithms.h:441`, now C++ B17a).
- **Values as `jx.Value`** - done 2026-12-01: results are columns
  (`io/output_columns.odin`): a column takes the kind of its first value - `f64` per row,
  a fixed number of `f64`s per row (layers), or a string - and turns generic (`jx.Value`s,
  as before) for anything else: bools (which aggregate as 0), mixed kinds, varying layer
  counts. Integers become `f64` (the CSV writes both through `%.6g`; `jx.dump` writes the
  same text for whole numbers). Aggregation runs on the `f64`s (`column_aggregate_into`),
  the CSV writer reads the columns directly, JSON (`output_to_json`, the servers) is
  built from them at the end. Values are fetched into a per-section scratch arena
  (`Store_Data.scratch`, reset after each day's store) and copied into the columns, so the
  per-day arrays and `Date` strings of the getters below no longer stay allocated.
  Checked: CSV of all 66 suite simulations and their JSON output byte-identical, the
  obj-outputs form too (Hohenfinow2); a validation build
  (`-define:MONICA_POISON_SCRATCH=true`) overwrites the scratch memory after every
  day, with the same results (no getter keeps scratch memory); unit tests compare columns
  with the `jx.Value` path (`tests/output_columns_test.odin`). Hohenfinow2: **0.21 s ->
  0.16 s, 72 -> 27 MB** peak (C++ 0.63 s, 60 MB).
- **Per-day allocations in collection** (`io/build_output.odin:150-151`), now in the
  scratch arena: every unaggregated layer output allocates an array per day growing from
  capacity 0 (give it `to-from+1`); every aggregated layer output allocates `vs`; `Date`
  allocates twice per day (`:543`, `to_iso_date_string` + clone in `jx.s`); obj-outputs
  build a map and clone a key per output per day (`run_monica.odin:375-381`) - compute
  names once. Small now.
- Lambda outputs do one int-keyed map lookup per output per day
  (`io/output_paths.odin:395`): store the proc pointer in `OId` when parsing.
- `for oid, i in output_ids` (`run_monica.odin:355`) and `oid := oid_in`
  (`build_output.odin:144`) copy a ~150-byte struct; use `for &oid`. Low.

### O5. Per-day climate map and unbounded history (medium, bit-identical) - storage done 2026-12-01

Done: a day's climate data is `clim.Day` (`support/climate/climate_common.odin`):
`[ACD]f64` plus the `bit_set[ACD]` of elements present - the same set every day (an
element is in the climate data or not; `globrad` may come from `sunhours`), so the model
keeps `climate_data: [dynamic][ACD]f64` and one `climate_present`
(`monica_model_today`). Lookups with a fallback go through `clim.day_get`; sums over the
history check presence once (the sowing temperature sum must: `max(0, 0 - base_temp)`
isn't 0). reflectpath got the enum-array step: on an enumerated array a segment naming
an enum value is a fixed index, remembering the enum type for `path_unit`
(`tests/reflectpath_enum_array_test.odin`), so `climate_data.#last.tavg` keeps its form.
All 66 suite simulations identical (also with `MONICA_POISON_SCRATCH`), module and plugin
checks unchanged. Gain small: 7 years without outputs 14.9 -> 13.7 MB, no measurable time.
The history is still kept whole (272 bytes per day).

Was:


- `support/climate/climate_common.odin:261-286` builds a new `map[ACD]f64` per day
  (1-2 heap allocations, ~10 hashed inserts), appended to a history that is never trimmed
  (`run_monica.odin:931`, `core/monica_model.odin:71`); ~15 hashed lookups per day
  (`monica_model.odin:698-829, 872-925`).
- Change: `[ACD]f64` plus `bit_set[ACD]` per day, keeping the "0 if missing" semantics.
  The `climate_data.#last.tavg` output aliases (`io/output_paths.odin:88-219`) use
  reflectpath's map-key step, so reflectpath would need an enum-array step. Bounding the
  history is possible now that A3 is fixed (the sowing check only reads the sowing window).

### O6. `cr_math` calls

`support/cr_math/cr_math.odin:25-37` binds `cr_*` directly as foreign C calls - same cost
as in C++, nothing can be constant-folded. All C++ items about constant-argument math
carry over 1:1 (below).

### O7. `[dynamic]` fields indexed through a struct pointer in hot loops (low, bit-identical)

Measured 2026-12-09 (branch `experiment-static-soil-temperature`,
`experiments/static-arrays/RESULTS.md`): in a loop over `st.solution[i]` on a
`[dynamic]f64` field, the compiler reloads the array's pointer and length from memory at
every access (a store through another pointer might have changed them) and checks the
index against that length. Taking slices once at the top of the procedure
(`solution := st.solution[:n]`) keeps pointer and length in registers:
`soil_temperature_step` 635 -> 363 ns at 20 layers (-43 %), as fast as fixed-size arrays
(`[60]f64`, 377 ns) or no bounds checks (358 ns); results identical.

- The ceiling for the whole run is small: all bounds checks off saves 3 % (20 layers) to
  8 % (40 layers) of a 7-year run without outputs (59 -> 57 ms, 85 -> 78 ms). Local slices
  can win back part of that while keeping the checks.
- Candidates: the per-layer loops of the soil modules (soil moisture, soil organic, soil
  transport, soil temperature) and the crop's root/water/N uptake - those indexing several
  `[dynamic]` fields of the module struct per iteration. Loops over
  `soil_column.layers[i].x` (an array of structs) are a different pattern; measure
  before changing them.
- Fixed-size arrays bring the same gain, but change the types, weaken the bounds checks
  (against the maximum, not the layers in use) and touch the I/O (output by path,
  state) - not worth it for speed.

## C++ findings carried over to the port

Same fixes as in C++, same result identity; doing them on both sides together keeps the
code comparable line by line.

| C++ | Port | Where |
|---|---|---|
| B1 debug output | **does not apply** - `debug()` wasn't ported | only `crop_to_soil.odin:116` (`tprintf`, O2) |
| B2 sowing sum, quadratic | applies | `run/worksteps.odin:474-488`: keep `(n_done, partial_sum)` in `Automatic_Sowing_Data` (not reset in `reinit`) |
| B3 climate copies | copies **don't apply** (map assignment copies the header); history does | O5 |
| B4 pF ~5x per layer per day | applies | `core/soil_column.odin:159-190`, called at `soil_organic.odin:267, 446, 977, 1079, 1086`; `res.m = 1.0` (`soil/soil_pwp_fc_sat.odin:445-452`) makes `pow(x, 1/m)` at `soil_column.odin:182` an exact identity |
| B5/B6 scratch vectors | applies, leaked | O3 |
| B7 frost constants | applies | `core/frost_component.odin:49-59` |
| B8 ET0 twice, ~13 trig each | applies | `core/soil_moisture.odin:1242-1302`, now via `crop_radiation` and the shared `fao56_et0` (`core/et0.odin:69-146`: `pow(...,5.26)` `:76`, `log` `:98`; `sin(8°)`/`sin(-6°)` `crop_radiation.odin:64, 74`); `crop_radiation.odin:43-129` (`crop_radiation`, was `fc_radiation`, 17 `cr` calls), `crop_et0.odin:70-86` (`crop_et0` -> `fao56_et0`); `pow(T, 4.0)` (`et0.odin:119-120`, shared by both) must stay |
| B9 pH constants | applies | `soil_organic.odin:254, 260, 299, 955, 1260`; `soil_organic_temp_on_nitrification` evaluated twice per layer (`:1078, 1085`) |
| B10 per-day constants | applies | deprivation factor `soil_moisture.odin:1395-1400`; soil temperature factorization `soil_temperature.odin:241-247` (`:234-235` always 0); transport `soil_transport.odin:280-301`; root density `exp` `crop_root_system.odin:228, 233` (rebuild in `fc_update_crop_parameters_for_perennial`, `crop_module.odin:466`); `referenceTempResponseExpansion` `crop_canopy.odin:226-227, 236-237`; stage sums `crop_canopy.odin:168, 189, 76-116`; REW strings `soil_moisture.odin:844-886` (cheap). Capillary rise: no `std::function`, but a string- plus int-map lookup per layer (`soil/soil_tables.odin:53-63`). FC/SAT/PWP copies **don't apply** |
| B11 exact `pow` replacements | applies | `soil_temperature.odin:290` (`sqrt`), `soil_organic.odin:826, 996, 1001, 1005, 1010, 1016`, `soil/soil_pwp_fc_sat.odin:452`; duplicate `pow(2, x)` `crop_photosynthesis.odin:685 = 708` (5 per day: `651, 660, 685, 708, 732`); `pow(x, 1.0)` `crop_phenology.odin:407` is `x`; the `pow(c, temperature)`/`pow(c, wind)` factors at `soil_organic.odin:995-1009` can move out of the pool loop (same multiplication order). `pow(T, 3.0)` (`soil_organic.odin:234`) must stay |
| B12 light interception | applies once | `crop_photosynthesis.odin:441 = 464` (the intercropping copy wasn't ported) |
| B13 `OId` copies | mostly doesn't apply | no vtable, slices, no `std::function`; see O4 |
| B14 output function lookup | applies differently | path outputs use a plan compiled once (`support/reflectpath/reflectpath.odin:521-694`, cheap); lambda outputs see O4 |
| B15 unused `origSpec.dump()` | doesn't apply (removed, `run_monica.odin:475`) | |
| B16 results storage | applies differently | no heap node per scalar; columns of `f64` (O4, done); the end-of-run copy doesn't apply |
| B17 CSV `endl` flush | doesn't apply | 64 KiB `bufio`, one flush per section (`csv_format.odin:194`); but see O4 (`fmt`) |
| B18 unused env dump | doesn't apply | |
| B19 climate round trip, re-read per request | applies | `run/create_env_json.odin:174-190` -> `run_monica.odin:159`; `serve_zmq.odin:231-238`, `run_monica_capnp.odin:573-581` |
| B20 pattern map copy | doesn't apply (built once); `include-from-file` re-read per run applies | `run/create_env.odin:90, 282` |
| small: `clearEvents` | applies differently | O3 |
| small: `.at()` | as bounds checks | O1 |
| small: `dailyValues` | not ported | see the crash note in A |
| small: `allDynamicWorkstepsFinished` | doesn't apply (enum compare) | |
| C hourly FvCB | applies 1:1 | day-invariant sums in the hour loop `crop_o3.odin:42-49` (`o3_hourly_step`, called per hour); hourly radiation `crop_photosynthesis.odin:508-520` (`[24]f64` instead of temp arrays); `vcmax`/`jmax` twice per hour (`crop_voc.odin:139, 143`); `photosynthesis_fvcb.odin` constant `pow(10, -n)` at `284, 302-303, 346-349, 558-559, 614`, `pow(x, 2)` at `143, 149, 302, 303, 306, 347, 478`; `pow(x, 3)` (`348, 475`) and the ring-buffer sums (`crop_voc.odin:78-98`) must stay |

## Suggested order

1. **Output path (O4)**: `%.6g` via `strconv` plus a fast exact path, the `round` power
   table, columns instead of `jx.Value`s - done, Hohenfinow2 now 0.16 s and 27 MB (C++
   0.63 s, 60 MB; without outputs Odin 0.08 s, 21 MB). Left: getters writing straight into
   the columns (no `jx.Value` per day at all), lambda lookup, setup
   (`find_and_replace_references`); the climate CSV reader - done 2026-12-02.
2. **Memory (O2, O3)** - done, except the servers and hourly FvCB: per-day `free_all(context.temp_allocator)` (after
   `clear_events`), members instead of leaked per-day arrays, explicit allocators in the
   servers. Matters most for long runs and long-running servers.
3. **Build (O1)**: done (`-o:speed` default, validated; `-no-bounds-check` not worth it).
4. B2 running sum (with automatic sowing) - not worth it (a sowing window of ~60 days is
   ~1800 additions per day while it is open); O5 climate storage - done.
5. The model-internal C++ items (B4, B7-B12) together with the C++ side - small in
   absolute terms, the whole model step is ~20 us per day.
6. Any further quirk fix (A4-A7) only on both sides together, as A1-A3 were.
7. Local slices in hot per-layer loops (O7) - procedure by procedure, each measured and
   the suite checked; at most a few percent of a run, so when touching a procedure anyway.
