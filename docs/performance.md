# MONICA 4 (Odin): performance

Where MONICA 4's time and memory go compared with the C++ MONICA 3, the decisions made about
it (O1-O7), and how the findings of the C++ review apply here. The C++ review is
`PERFORMANCE.md` of the C++ MONICA 3 (branch `monica_cpp_legacy`); finding numbers like
"C++ B5" refer to it. Paths are relative to `src/` (`core/...`, `run/...`, `io/...` are under
`src/monica/`); line numbers are those of 2026-12-01 and may have moved. Findings come from
reading the code plus the measurements below; the leak and copy findings were checked by hand.

Open leftovers (low priority) are in `docs/open-issues.md`.

## Measurements

### Windows (2026-11-03, before O1-O5)

Windows, 8 cores. `monica-run` on Hohenfinow2's `sim.json` (`examples/Hohenfinow2`; 7 years,
~178 output entries, many daily and per layer, 2.9 MB CSV, ~552k cells), median of 5 runs,
all three binaries alternating:

| Binary | Time |
|---|---|
| C++ Release (`pixi run build`, MSVC `/O2`) | 0.67-1.0 s |
| Odin, `-o:minimal` (then the default) | 6.1 s |
| Odin, `-o:speed` | 5.6 s |

**All three CSVs are byte-identical** - also the `-o:speed` one.

Where the time went (C++ Release vs Odin `-o:speed`, same 7 years, `"events"` of `sim.json`
replaced):

| Outputs | C++ | Odin |
|---|---|---|
| none | 171 ms | 148 ms |
| daily `Date` | 188 ms | 148 ms |
| daily `Date`, `AbBiom`, `Mois` | 222 ms | 219 ms |
| `sim.json`'s ~178 entries | 668 ms | 3475 ms |
| 31 days of `sim.json` (setup + a month) | 121 ms | 173 ms |

- **The model step is as fast as in C++**: ~50 ms for 7 years after ~120-150 ms of setup,
  i.e. ~20 us per day.
- **The whole gap was in the output path**: with many daily outputs Odin spent ~3.3 s on
  collecting and writing them, C++ ~0.5-0.8 s (O4).
- **CSV formatting explained a good part of it**: a stand-alone benchmark of
  `fmt.wprintf(w, "%.6g", x)` into a 64 KiB `bufio` writer takes 1.78 us per value at
  `-o:speed` and 3.48 us at `-o:minimal`; `strconv.write_float(..., 'g', 6, 64)` takes
  0.20 / 0.82 us. With 552k cells that is ~1.0 s / ~1.9 s for `fmt` alone, against ~0.1 s
  with `strconv`.
- **Memory**: peak working set without outputs was 26 MB for Odin vs 13 MB for C++ - about
  5 KB more per simulated day (the leaks of O2, O3). With `sim.json`'s outputs: 84 MB vs
  61 MB. (Sampled while running, approximate.)

### Linux (2026-12-01)

Linux x86-64, same `sim.json`, `/usr/bin/time` (elapsed, max RSS), median of 5 (3 for the
breakdown), binaries alternating. The C++ Release binary (GCC `-O3`) predates the A1-A3
fixes, so it is used for timing only.

| Outputs | C++ Release | Odin `-o:minimal` | Odin `-o:speed` |
|---|---|---|---|
| none | 0.08 s, 12 MB | 0.18 s, 21 MB | 0.07 s, 21 MB |
| daily `Date` | 0.08 s | 0.18 s | 0.07 s |
| `sim.json`'s ~178 entries | 0.63 s, 60 MB | 1.98 s, 73 MB | 1.21 s, 73 MB |

- `-o:speed` matters much more than on Windows: 1.65x overall, 2.5x for the model step.
  With it the model step is as fast as C++.
- `-no-bounds-check` on top of `-o:speed`: 1.16 s vs 1.20 s (~3%), same results.
- **After O4** (`-o:speed`): `sim.json`'s ~178 entries **0.16 s, 27 MB** (C++ 0.63 s,
  60 MB); no outputs 0.08 s, 21 MB. After O5: 7 years without outputs 13.7 MB (C++ 12.3 MB).
- The whole test suite run (66 simulations, `-j 8`): 36 s `-o:minimal`, 29 s `-o:speed`
  (mostly git and process start).

## A. C++ bugs: how the port handles them

The port reproduces the C++ quirks on purpose, to stay value-by-value identical with the C++
MONICA 3, and documents them with `NOTE(c++-quirk)` (`docs/CONVENTIONS.md`). Fixing any of them
has to happen on both sides together, with a deliberate baseline update (`cpp_reference` in
`versions.json` moved to the fixed C++).

- **C++ A1-A3: fixed** on both sides (C++ `cbaae4cb`, see its `QUIRK-FIXES.md`); the fixed
  port is identical to the fixed C++ in both test suites. A1: the top soil layer is referenced
  in the urea hydrolysis and the volatilisations (`soil_nitrogen.odin`; no more copy
  of the AOM pools, no `clone_aom_pool`); A2: the root taper divides as `f64` (`calc_root_density_factor_and_sum`);
  A3: the automatic sowing temperature sum runs from the sowing window's start
  (`automatic_sowing_condition`).
- **C++ A4 (`ref` cache keyed without root): applies within a run** (`run/create_env.odin`),
  not across requests (`reset_caches` per request in `serve_zmq.odin` and
  `run_monica_capnp.odin`).
- **C++ A5 (races): does not apply.** `activateDebug` isn't ported, the zmq server is
  single-threaded, the capnp server runs models under `rm.lock` - no race, but one run at a time
  per process.
- **C++ A6 (unguarded `cereal-stem-elongation` event): does not apply** - the crop step returns
  its events (`Crop_Events`) instead of calling `fire_event` (`crop_phenology.odin`, names in
  `crop_to_soil.odin`).
- **C++ A7 (`hourlyGlobrads.back()` UB): applies differently** - `crop_photosynthesis.odin`
  tracks `prev_hgr` starting at 0.0, which is defined and matches C++ wherever C++ isn't UB.

Found only in the port: the `avg-soil-temp` automatic sowing called a nil procedure (the C++
daily-function wiring hadn't been ported); it is wired now (`automatic_sowing_record_daily`,
`run/worksteps.odin`).

## O. Odin-specific findings and decisions

### O1. Shipped builds are optimized (`-o:speed`)

`tools/odinw.py build` and `build-plugin` use `-o:speed` by default, `--opt <level>` for
another; `pixi run build-debug` builds `-o:none -debug` for a debugger. `flake.nix` and
`docker/Dockerfile` build `-o:speed` too, so CI's compare job checks this build.

Odin's default is `-o:minimal`, and it had been assumed that only that build was validated.
`-o:speed` doesn't change results: no fast-math in Odin, no FMA on the generic x86-64 target
(`CONVENTIONS.md` §1), LLVM doesn't reassociate float math without fast-math, `cr_math` calls
are external. Checked: all 66 suite simulations byte-identical between `-o:minimal` and
`-o:speed`, `tests/check_plugins.py` and `tests/check_modules.sh` pass, unit tests unchanged
(they build unoptimized).

Not used: `-no-bounds-check` (~3% isn't worth losing the checks), `-microarch` (FMA).

### O2. The day loop's temp allocator is reset every day

The day loop in `run_monica` has its own temp arena, reset after every day (`reset_scratch`).
Not `free_all` on the global temp allocator: setup allocates from that one, and resetting it
would have to prove that no setup result points into it. The `Stage-<n>` event names, which stay
in the event maps until the next day, come from a table (`crop_to_soil.odin`,
`STAGE_EVENT_NAMES`). `-define:MONICA_POISON_SCRATCH=true` overwrites the arena before every
reset: all 66 suite simulations are identical with it, so nothing keeps a temp allocation across
days.

Before, `context.temp_allocator` (a growing arena) was never reset in `monica-run` or the
servers: roughly 1 KB per day (~35 MB per 100 years), unbounded across requests in the servers.

### O3. No heap allocations per day that aren't freed

- `soil_organic`'s 34 work arrays per day (urea, MIT, nitrification, denitrification) are slices
  of one zeroed buffer in `Soil_Organic.scratch` (`work_arrays`), zeroed where C++ relies on
  `vector(n)` zero-init (C++ B5: those were allocated per day, and leaked here). The root density
  factors, the dead-roots map and the sorted keys are freed after use; `clear_events` swaps and
  clears the two event maps.
- Massif, 1 vs 7 years without outputs: Odin grows ~0.75 KB per day (was ~4.5 KB), C++
  ~0.3 KB; the rest is the climate history (O5). All 66 suite simulations identical (also with
  `MONICA_POISON_SCRATCH`).
- Not done: the hourly FvCB path (off by default) still allocates its maps per day
  (`crop_voc_guenther.odin`, `crop_voc_jjv.odin`: 6 maps per hour; `crop_voc.odin` drops the previous
  day's accumulator maps) - `docs/open-issues.md`.

**Servers.** Memory stays flat over many requests. Measured with load clients
(`tests/zmq_load_client.py`, `tests/capnp/load_client.py`, `tests/capnp/fbp_harness.py` with more envs),
Hohenfinow2 fixtures:

| | before | now |
|---|---|---|
| `monica-zmq-server` (obj-outputs env) | +0.85 MB per request | 9.6 MB flat over 1500 requests |
| `monica-capnp-server` | +2.9 MB per run | 16.5 MB flat over 1000 runs |
| `monica-capnp-fbp-component` (inline MONICA) | +~0.8 MB per env | ~20 MB flat over 300 envs |

Replies are byte-identical; alternating two envs, each always gets its reply. How:
- **Results with the run's allocator**: `Store_Data.allocator` (`run_monica`'s, the request's
  arena in a server) for the columns, the obj-outputs rows (values fetched into the scratch arena
  and copied, like the columns) and the aggregation; `Monica_Model.allocator` for the climate
  history and the worksteps' crops and residues.
- **The request's arena as `context.allocator` and `context.temp_allocator`** while the env is
  built and the model runs (`handle_env_message`, `run_monica_env`): everything that grows from
  a zero value without naming an allocator goes with the request. Process-lifetime caches name
  the heap explicitly (`tools.process_cache_allocator`, `supported_patterns`' map). Not around
  `capnp_dyn`, which frees what it decoded through the context (`free_params`) - that is what
  corrupted the heap when the whole capnp handler ran with an ambient arena.
- **Temp allocators**: a thread's temp allocator is never reset in a server; the zmq loop, the
  capnp call and each fbp message get their arena as temp allocator (`capnp_dyn` copies every
  string it sends into it - the result JSON too).
- **capnp_dyn values**: the decoded `env.rest` (the env JSON) is freed after parsing (the JSON
  parser copies its strings); the fbp component frees each message, IP and Env (`free_params`)
  and runs MONICA in its own arena.

**capnp server speed.** A capnp run took ~60-70 ms longer than the same env through the zmq
server, whatever its length: 81% of the server's instructions were
`capnp::SchemaParser::parseDiskFile`, a new `SchemaParser` per call. The shim shares one parser
(`shared_schema_parser()`, which caches what it parsed), and `pixi run capnp-shim` builds it
RelWithDebInfo (it was Debug). Per request, same env:

| env | zmq | capnp before | shared parser | + RelWithDebInfo shim |
|---|---|---|---|---|
| `test_env.json` (160 days) | 9.6 ms | 81 ms | 32 ms | 11.2 ms |
| `sim-min` (2557 days) | 69 ms | 148 ms | 98 ms | 80 ms |

The rest (2-11 ms) is the dynamic API: the result JSON (777 KB for `sim-min`) converted through
the C shim, and the pycapnp client.

**Server profile and the JSON reply.** Callgrind of the zmq server, 20 requests
`test_env.json`: the simulation ~50% of the instructions (the model step ~38%, the obj-output
rows ~7%), writing the reply (`jx.dump`) ~25%, parsing the env ~12.5%, reading the climate CSV
~9%. In the reply:
- `%.17g` (json11's number format): `support/tools/format_g.odin` computes the 17 digits exactly
  with u128 integers - x = m * 2^e, one product m * 10^k (< 2^127), shift and remainder, ties to
  even - for 0 and finite doubles from ~1e-6 to ~1e38; strconv for the rest. 37 ns instead of
  226 ns per number; identical to strconv and libc's printf on 38 million values (random bits,
  ties at the 17th digit and neighbours, whole numbers, powers of two), pinned in
  `tests/json_number_format_test.odin`. The %g string assembly is shared with the CSV's %.6g.
- Object keys (sorted, as json11's std::map): `jx.dump` keeps the sorted key lists it made and
  reuses one for an object with exactly the same keys (obj-output rows, output ids).

Per request, before and after, 100 requests: zmq 9.2 -> 8.1 ms (`test_env.json`), 72 -> 63 ms
(`sim-min`); capnp 10.3 -> 9.1 ms, 82.5 -> 70 ms.

**Climate CSV reader.** Reading `climate.csv` (130 KB, 5100 lines) cost 8% of `monica-run`
`sim.json` (`split_string` per line and field, a map per day in a map per date). The reader
(`support/climate/climate_file_io.odin`) makes a plan per column from the header, the fields are
slices of the file, the days rows of `[ACD]f64` in an array (sorted only if the file isn't in
order): 73.5 M -> 15.5 M instructions, mostly `parse_f64`. A third of the numbers in the CSV
output are 0, which the `%.6g` fast path writes directly.

**JSON reading.** The setup of Hohenfinow2 `sim.json` besides the climate went from ~52 M to
~14 M instructions:
- own parser (`support/jsonx/parse.odin`): slices of the text for the strings, arrays and objects
  allocated once with their size, objects as member lists in the file's order instead of hash
  maps; reads JSONC (comments, trailing commas) and the JSON5 parts the old one read; messages
  with file, line and column. `test_env.json` (48 KB) 750 -> 250 us, a crop file 31 -> 9 us.
- `find_and_replace_references` copies on write: a subtree without a pattern is the original
  value.
- included files are cached for the process, checked by time and size (servers, batch).
- files are read as bytes, not through `read_file` (which drops the line breaks, as the C++ -
  it would break `//` comments and the line numbers).
- `monica-run` and `monica-module` resolve only the parts of crop.json and site.json the env
  takes (crops not in the rotation aren't read); library use
  (`create_env_json_from_json_objects`, `resolve_all` default true) resolves everything, for
  scripts using the rest as templates.

### O4. The output path

With many daily outputs, the output path was ~5x slower than in C++. Now Hohenfinow2's
`sim.json` takes 0.16 s and 27 MB (C++ 0.63 s, 60 MB):

- **CSV numbers without `fmt`**: `io/csv_format.odin` writes numbers with
  `strconv.write_float(..., 'g', precision, 64)` for every precision (the leading `+` dropped;
  `+Inf` kept as `fmt` wrote it), checked byte for byte against libc's `printf("%.6g")` and
  `fmt`'s `%.6g` on 14 million values (random bit patterns, ties at the 7th digit, integers,
  subnormals, `-0`), pinned in `tests/csv_number_format_test.odin`. 1.20 s -> 0.29 s. Most of
  the cost wasn't the formatting but `fmt.wprintf`'s path through the `io.Writer`.
- **A fast path for precision 6** (`io/number_format.odin`): `strconv` uses an
  arbitrary-precision decimal and was still ~half of `monica-run`'s instructions. |x| is scaled
  into [1e5, 1e6) with one multiplication or division by an exact power of ten (correctly
  rounded, < 1.2e-10 off) and rounded to an integer; within 1e-6 of a tie, or outside
  ~[1e-17, 1e22), the exact `strconv` path decides. 30 ns instead of 128 ns per value; identical
  to the exact path and to libc on 43 million values. 0.28 s -> 0.21 s.
- **Rounding every output value** uses a table of exact powers of ten (0-22, `tools.pow10`,
  `support/tools/algorithms.odin`) instead of `cr_math.pow(10, digits)` per value; identical,
  since `cr` `pow` is correctly rounded. (The C++ `Tools::round` has the same cost, C++ B17a.)
- **Values as columns** (`io/output_columns.odin`): a column takes the kind of its first value -
  `f64` per row, a fixed number of `f64`s per row (layers), or a string - and turns generic
  (`jx.Value`s) for anything else: bools (which aggregate as 0), mixed kinds, varying layer
  counts. Integers become `f64` (the CSV writes both through `%.6g`; `jx.dump` writes the same
  text for whole numbers). Aggregation runs on the `f64`s (`column_aggregate_into`), the CSV
  writer reads the columns directly, JSON (`output_to_json`, the servers) is built from them at
  the end. Values are fetched into a per-section scratch arena (`Store_Data.scratch`, reset after
  each day's store) and copied into the columns, so the per-day arrays and `Date` strings of the
  getters don't stay allocated. Checked with `MONICA_POISON_SCRATCH` (no getter keeps scratch
  memory) and `tests/output_columns_test.odin` (columns vs the `jx.Value` path). 0.21 s ->
  0.16 s, 72 -> 27 MB.
- Small, left as they are: the per-day allocations in collection (now in the scratch arena);
  the getters still produce a `jx.Value` per value before it goes into a column (writing
  straight into the columns: `docs/open-issues.md`); a few ~150-byte `OId` copies per day.

All of it byte-identical: CSV and JSON output of all 66 suite simulations, the obj-outputs form.

### O5. The climate history

A day's climate data is `clim.Day` (`support/climate/climate_common.odin`): `[ACD]f64` plus the
`bit_set[ACD]` of elements present - the same set every day (an element is in the climate data
or not; `globrad` may come from `sunhours`), so the model keeps
`climate_data: [dynamic][ACD]f64` and one `climate_present` (`monica_model_today`). Lookups with
a fallback go through `clim.day_get` (the "0 if missing" semantics of the C++'s absent map key);
sums over the history check presence once (the sowing temperature sum must: `max(0, 0 -
base_temp)` isn't 0). reflectpath has an enum-array step: on an enumerated array a segment naming
an enum value is a fixed index, remembering the enum type for `path_unit`
(`tests/reflectpath_enum_array_test.odin`), so `climate_data.#last.tavg` keeps its form. Before,
each day was a new `map[ACD]f64` (1-2 heap allocations, ~10 hashed inserts, ~15 hashed lookups
per day). Gain small: 7 years without outputs 14.9 -> 13.7 MB, no measurable time.

The history is kept whole (272 bytes per day). Bounding it is possible since A3 (the sowing
check only reads the sowing window): `docs/open-issues.md`.

### O6. `cr_math` calls

`support/cr_math/cr_math.odin` binds `cr_*` directly as foreign C calls - same cost as in C++,
nothing can be constant-folded. All C++ items about constant-argument math carry over 1:1
(below).

### O7. `[dynamic]` fields indexed through a struct pointer in hot loops (low, bit-identical)

Measured 2026-12-09 (branch `experiment-static-soil-temperature`,
`experiments/static-arrays/RESULTS.md` there): in a loop over `st.solution[i]` on a
`[dynamic]f64` field, the compiler reloads the array's pointer and length from memory at every
access (a store through another pointer might have changed them) and checks the index against
that length. Taking slices once at the top of the procedure (`solution := st.solution[:n]`)
keeps pointer and length in registers: `soil_temperature_step` 635 -> 363 ns at 20 layers
(-43 %), as fast as fixed-size arrays (`[60]f64`, 377 ns) or no bounds checks (358 ns); results
identical.

- The ceiling for the whole run is small: all bounds checks off saves 3 % (20 layers) to 8 %
  (40 layers) of a 7-year run without outputs (59 -> 57 ms, 85 -> 78 ms). Local slices can win
  back part of that while keeping the checks.
- Candidates: the per-layer loops of the soil modules (soil moisture, soil organic, soil
  transport, soil temperature) and the crop's root/water/N uptake - those indexing several
  `[dynamic]` fields of the module struct per iteration. Loops over `soil_column.layers[i].x`
  (an array of structs) are a different pattern; measure before changing them.
- Fixed-size arrays bring the same gain, but change the types, weaken the bounds checks
  (against the maximum, not the layers in use) and touch the I/O (output by path, state) - not
  worth it for speed.

Whether to do it: `docs/open-issues.md` (procedure by procedure, each measured, when touching a
procedure anyway).

## C++ findings carried over to the port

Same fixes as in C++, same result identity; doing them on both sides together keeps the code
comparable line by line. The model-internal ones (B4, B7-B12) are small in absolute terms (the
whole model step is ~20 us per day) and are left for a change together with the C++; B2 isn't
worth it (a sowing window of ~60 days is ~1800 additions per day while it is open).

| C++ | Port | Where |
|---|---|---|
| B1 debug output | **does not apply** - `debug()` wasn't ported | |
| B2 sowing sum, quadratic | applies | `run/worksteps.odin`: keep `(n_done, partial_sum)` in `Automatic_Sowing_Data` (not reset in `reinit`) |
| B3 climate copies | copies **don't apply** (map assignment copies the header); history does | O5 |
| B4 pF ~5x per layer per day | applies | `core/shared/soil_column.odin:159-190`, called at `soil_organic.odin:267, 446, 977, 1079, 1086`; `res.m = 1.0` (`soil/soil_pwp_fc_sat.odin:445-452`) makes `pow(x, 1/m)` at `soil_column.odin:182` an exact identity |
| B5/B6 scratch vectors | applied | O3 |
| B7 frost constants | applies | `core/soil/soil_frost.odin:49-59` |
| B8 ET0 twice, ~13 trig each | applies | `core/soil/soil_moisture.odin:1242-1302`, now via `crop_radiation` and the shared `fao56_et0` (`core/shared/et0.odin:69-146`: `pow(...,5.26)` `:76`, `log` `:98`; `sin(8°)`/`sin(-6°)` `crop_radiation.odin:64, 74`); `crop_radiation.odin:43-129` (`crop_radiation`, was `fc_radiation`, 17 `cr` calls), `crop_et0.odin:70-86` (`crop_et0` -> `fao56_et0`); `pow(T, 4.0)` (`et0.odin:119-120`, shared by both) must stay |
| B9 pH constants | applies | `soil_organic.odin:254, 260, 299, 955, 1260`; `n_temp_on_nitrification` evaluated twice per layer (`soil_nitrogen.odin`, `nitrification_monica`) |
| B10 per-day constants | applies | deprivation factor `soil_moisture.odin:1395-1400`; soil temperature factorization `soil_temperature.odin:241-247` (`:234-235` always 0); transport `soil_transport.odin:280-301`; root density `exp` `crop_root_system.odin:228, 233` (rebuild in `fc_update_crop_parameters_for_perennial`, `crop_module.odin:466`); `referenceTempResponseExpansion` `crop_canopy.odin:226-227, 236-237`; stage sums `crop_canopy.odin:168, 189, 76-116`; REW strings `soil_moisture.odin:844-886` (cheap). Capillary rise: no `std::function`, but a string- plus int-map lookup per layer (`soil/soil_tables.odin:53-63`). FC/SAT/PWP copies **don't apply** |
| B11 exact `pow` replacements | applies | `soil_temperature.odin:290` (`sqrt`), `soil_organic.odin:826, 996, 1001, 1005, 1010, 1016`, `soil/soil_pwp_fc_sat.odin:452`; duplicate `pow(2, x)` `crop_photosynthesis.odin:685 = 708` (5 per day: `651, 660, 685, 708, 732`); `pow(x, 1.0)` `crop_phenology.odin:407` is `x`; the `pow(c, temperature)`/`pow(c, wind)` factors at `soil_organic.odin:995-1009` can move out of the pool loop (same multiplication order). `pow(T, 3.0)` (`soil_organic.odin:234`) must stay |
| B12 light interception | applies once | `crop_photosynthesis.odin:441 = 464` (the intercropping copy wasn't ported) |
| B13 `OId` copies | mostly doesn't apply | no vtable, slices, no `std::function`; see O4 |
| B14 output function lookup | applies differently | path outputs use a plan compiled once (`support/reflectpath/reflectpath.odin`, cheap); output names are definitions, no lambdas |
| B15 unused `origSpec.dump()` | doesn't apply (removed) | |
| B16 results storage | applies differently | no heap node per scalar; columns of `f64` (O4); the end-of-run copy doesn't apply |
| B17 CSV `endl` flush | doesn't apply | 64 KiB `bufio`, one flush per section (`csv_format.odin`); see O4 |
| B18 unused env dump | doesn't apply | |
| B19 climate round trip, re-read per request | applies | `run/create_env_json.odin` -> `run_monica.odin`; `serve_zmq.odin`, `run_monica_capnp.odin` |
| B20 pattern map copy | doesn't apply (built once); `include-from-file` re-read per run: cached (O3, JSON reading) | `run/create_env.odin` |
| small: `clearEvents` | applies differently | O3 |
| small: `.at()` | as bounds checks | O1 |
| small: `dailyValues` | not ported | |
| small: `allDynamicWorkstepsFinished` | doesn't apply (enum compare) | |
| C hourly FvCB | applies 1:1 | day-invariant sums in the hour loop `crop_o3.odin:42-49` (`o3_hourly_step`, called per hour); hourly radiation `crop_photosynthesis.odin:508-520` (`[24]f64` instead of temp arrays); `vcmax`/`jmax` twice per hour (`crop_voc.odin:139, 143`); `crop_photosynthesis_fvcb.odin` constant `pow(10, -n)` at `284, 302-303, 346-349, 558-559, 614`, `pow(x, 2)` at `143, 149, 302, 303, 306, 347, 478`; `pow(x, 3)` (`348, 475`) and the ring-buffer sums (`crop_voc.odin:78-98`) must stay |

Any further quirk fix (A4-A7) only on both sides together, as A1-A3 were.
