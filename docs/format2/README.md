# MONICA input format 2

The specification of MONICA's input format 2 (`"format": "monica/2"`): its structure, the
rules for parameter sets and includes, the names, content hashes for servers, and how the
MONICA 3 files (sim.json, crop.json, site.json, the env) are converted to it. Next to this
file, both generated from the Odin structs' field tags (don't edit them by hand):

- `reference.md`: every parameter set with its names, values, units, old names and where it
  stands (`monica-run reference FILE`);
- `monica-format2.schema.json`: a JSON Schema for editors (`monica-run schema FILE`).

How to run documents, the servers and their options: `docs/how-to-use.md`. Examples in this
directory:

- `hohenfinow2.jsonc`: `examples/Hohenfinow2/sim.json` + `crop.json` + `site.json`,
  complete, in one file
- `split.jsonc` (+ `site.jsonc`, `library.jsonc`): sections from their own files,
  several rotations with their own time ranges
- `intercropping.jsonc`: two crops grown together (`intercrops`)
- `server-request.jsonc`: a server request, parameter sets by content hash

## Goals

1. **The file is the structure in memory.** Resolving fills values in where they are
   and never moves anything; MONICA's env has the same sections with the same names. What a
   script changes in the env, it can find in the file.
2. **One file**, split into several only if wanted - each file is then one section.
3. **Fixed rules instead of free references**: things referred to have ids in `library`;
   unknown keys are errors.
4. **Old files keep running**: a converter old -> new, the only place that knows the old
   layout, removable later.
5. **Servers stateless and efficient**: parameter sets by content hash.

## Structure

| section | content | in the MONICA 3 format |
|---|---|---|
| `format` | `"monica/2"` | - |
| `include_base_path` | base of relative `include`s in parameter sets, default `${MONICA_PARAMETERS}/` | `include-file-base-path` |
| `run` | `start`, `end`, `debug` | `climate.csv-options.start-date/end-date`, `debugMode` |
| `climate` | `files` (relative to the file) or `data` or `text` (the CSV itself) or `capnp`; `csv`: the reading options with `columns`; `annual_average_temperature`, `annual_temperature_amplitude` (MONICA 3's `tav`, `tamp`) | `pathToClimateCSV`, `csvViaHeaderOptions`, `climateData`, `climateCSV` |
| `site` | the site parameters, also `layer_thickness`, `number_of_layers`, `soil_profile` | `params.siteParameters` |
| `parameters` | `simulation`, `crop_module`, `environment`, `soil_moisture`, `soil_organic`, `soil_temperature`, `soil_transport` - parameter sets | `params.simulationParameters` (was all of sim.json), `params.user*Parameters` |
| `library` | `crops`, `mineral_fertilizers`, `organic_fertilizers`, `outputs` - by id | `crop.json` `crops`/`fert-params` via `ref` |
| `rotation` / `rotations` | worksteps; several with `start`/`end` | `cropRotation` / `cropRotations` |
| `modules` | the swappable processes and plugin libraries (`docs/crop2ml-modules.md`, `docs/module-plugins.md`) | `simulationParameters.Modules` |
| `output` | `write_file`, `file`, `file_per_event`, `rows_as_objects`, `csv`, `events` | `output.*`, `events`, `outputs` |
| `intercrops` | crops grown together with the one above ([`../intercropping.md`](../intercropping.md)): a list of `{rotation` or `rotations, output}` | `cropRotation2` / `cropRotations2`, `output.events2`, `output.file-name2` |
| `x-*` | anything, at any level: ignored by MONICA, for scripts | - |

## Names

- **snake_case everywhere** (`latitude`, `use_secondary_yields`, `is_winter_crop`,
  `organic_carbon`), the structure's keys as well. Values stay as they are: workstep types
  (`"Sowing"`), output names (`"crop.yield"`, MONICA 3's `"Yield"`), units, climate elements (`globrad`).
- `fertilizer`, not `fertiliser`; `-ization`, not `-isation`. Switches are booleans named
  `use_...` (`docs/CONVENTIONS.md`).
- **Old names are aliases**: `Latitude`, `csv-separator`, `fertiliser`, ... are read, each
  with a warning that names the new one. Both names in one object: an error.
- The converter, `resolve` and everything MONICA writes in format 2 use the new names.
  The `monica-parameters` submodule is on its branch `format2`, whose files have the new
  names (written by `monica-run convert-parameters`; values keep their units). Its master
  keeps the old names for the C++ MONICA 3; MONICA 4 reads those too.
- `x-` keeps its dash: it can never be a snake_case name.

**The table**: `src/monica/names/names.odin`, per kind of object (site, soil layer,
simulation, each parameter set, crop parts, each workstep type, csv options, ...)
`{new, old, kind of a nested object}`. It was generated once from the merge procedures
themselves (every key a `jx.*` call read in them), so no key a merge read was missing; since
then it is maintained by hand, and `tools/check_format2_names.py` (part of `pixi run test`)
checks that every key a merge reads is in it. The new name is mostly the C++ field's name in
snake_case, except:

| old | new | the C++ field | why |
|---|---|---|---|
| `SoilProfileParameters` | `soil_profile` | `init_soil_profile_spec` | the key users write |
| `irrigationParameters` | `irrigation_parameters` | `base` | `base` says nothing |
| `LeachingDepth`, `WindSpeedHeight`, `Max/MinGroundwaterDepth`, `calc_nFC_until_depth_m` | `leaching_depth`, ..., `critical_moisture_depth` | `..._m` | the unit is the value's, `[2, "m"]` |
| `UseNMinMineralFertilisingMethod`, `JulianDayAutomaticFertilising`, `NMinFertiliserPartition` | `use_n_min_fertilizing`, `n_min_fertilizing_doy`, `n_min_fertilizer` | `..._fertilis..._` | spelling, booleans |
| a soil layer's `Sand`, `Clay`, `pH`, `CN`, `SoilRawDensity`, `SoilOrganicCarbon`, ... | `sand`, `clay`, `ph`, `cn_ratio`, `raw_density`, `organic_carbon`, ... | `soil_sand_content`, ... | no `soil_` inside `soil_profile` |
| `KA5TextureClass`, `PoreVolume`, `Sceleton` | `ka5_texture_class`, `pore_volume`, `stone_content` | `soil_texture`, `saturation`, `soil_stone_content` | the meaning (KA5), the typo |
| `SpeciesName`, `CultivarName` | `name` (in `species`, `cultivar`) | `species_id`, `cultivar_id` | they are names |
| a workstep's `days`, `after`; Transplant's `initialTemperatureSum`, `initialRootBiomass`, `initialLAI`, ... | `days`, `after`, `initial_temperature_sum`, `initial_root_biomass`, `initial_lai`, ... | `apply_no_of_days_after_event`, `after_event`, `initial_gdd`, `init_root_mass`, `init_lai`, ... | the field is a C++ abbreviation |
| `no-of-climate-file-header-lines` | `header_lines` | - | (no field read it) |
| `__enable_hourly_FvCB_photosynthesis__` (and the other `__enable_...__` switches) | `use_hourly_fvcb_photosynthesis`, ... | the same | they are switches, not comments |

Other examples: `min-temp` -> `min_temperature`, AutomaticSowing's `max-3d-precip` and
AutomaticHarvest's `max-3d-precip-sum` -> both `max_precip_3_days`,
`cut-max-assimilation-rate` -> `max_assimilation_rate_after_cut`, Harvest's `export` ->
`export_share` (a fraction). `reference.md` lists every name with its old ones.

A quirk of MONICA 3 (C++ and Odin alike, not changed): AutomaticSowing reads
`"max-3d-precip"` but writes `"max-3d-precip-sum"` (C++ cultivation-method.cpp), and
`crop.json` files have the `-sum` key - which MONICA 3 ignores. In format 2 both are
`max_precip_3_days`.

**How the names are read.** Every merge procedure starts with `names.to_new(kind, j)`,
which renames an object's old names to the new ones (an object without old names is used as
it is; both names: the new one's value), so MONICA 3 files and requests run unchanged. The
climate CSV options' old names are renamed in `csv_via_header_options_merge` itself
(`support/climate` doesn't use `monica/names`). What MONICA writes with `*_to_json` keeps
the C++'s keys, for the reference tests.

**The fields have the table's names**: the parameter structs' fields carry the names the
merges read (`Soil_Parameters.sand`, `pore_volume`, `ka5_texture_class`, ...,
`species_name`, the `use_..._fix` switches, `leaching_depth`, a workstep's `days`, `after`,
Transplant's `initial_*`). Keys read into a field of another name are listed in
`FIELD_ALIASES` (`src/monica/run/format2_check.odin`): intercropping, the serialized state
(`at_start` is `load_serialized_monica_state_at_start`), the average soil temperature of an
automatic sowing, the CSV line numbers.

**The names are interfaces.** Before format 2 was used, every name that is an interface was
reviewed once and renamed in one go: the model's state (`soil_column.layers.soil_moisture_m3`
-> `.moisture`, `soil_nh4` -> `nh4`, `crop_n_redux` -> `crop_n_reduction`, ...; the output
ids stay), about 90 keys (`height_nn` -> `elevation`, `carbamid` -> `urea`,
`partition`/`parameters` -> `fertilizer`, `-isation` -> `-ization`, `_redux` ->
`_reduction`, ...), the structure (`parameters.crop_module`, the crop's `perennial_phase`,
`climate.annual_*`, `output.rows_as_objects`, one table of workstep types,
`site.groundwater_information: {"depths": {...}}`), the module interfaces (plugin ABI 3,
`docs/module-plugins.md`) and the units' spelling. Earlier format 2 names are old names
now: read, with a warning. Some keys are gone because MONICA never read them: a Sowing's
`sowing_date`/`harvest_date`, `start_pv_index`, the soil transport's `n_deposition` (the
site's is used), `modules.*.mode`.

## Rules

- **Parameter sets** (`parameters.*`, the parts of a library crop, fertilizers, also
  `n_min_fertilizer`) are one of:
  - an object: the parameters
  - `{"include": "path"}`: from a file (relative to `include_base_path`)
  - `{"include": "path", "override": {...}}`: the file with these values changed (the old
    `"="`); `override` also works with `sha256`
  - `{"sha256": "..."}`: a set the server has (requests only, see below)
  - a string: an id in the library section of the kind the slot expects (`"crop": "WW"` in a
    Sowing -> `library.crops`, `"fertilizer": "AN"` -> `library.mineral_fertilizers`,
    `"fertilizer": "CADLM"` in an OrganicFertilization -> `library.organic_fertilizers`)
- **Crops in worksteps**: a string is a library id, an object is the crop itself
  (`{"is_winter_crop", "species", "cultivar", "residue"}`). No generated ids: a script
  that makes many crops puts them inline; one that only wants library crops checks for a
  string.
- **Sections** may be `{"include": "file.jsonc"}` (relative to the including file); the file
  holds exactly what would stand there.
- An unknown key is an error, with the known ones and "did you mean". `x-*` keys are
  ignored everywhere. The known keys come from the Odin structs' field tags - the same tags
  give the JSON Schema and the reference (step 4 below).
- `[value, "unit"]` is checked: a unit that doesn't fit the parameter is an error, a
  convertible one is converted (as in the climate CSV).
- `.jsonc` files may have comments (`//`, `/* */`) and trailing commas; `.json` files are
  strict JSON: comments, trailing commas, single quotes, unquoted keys, hex, `+1`, `.5`,
  `NaN`/`Infinity` and the extra escapes are errors that say to name the file `.jsonc`
  (the parser's `strict`). A request's text may have them. `__` keys are no longer needed.
- Running on its own, MONICA reads only the library entries that are used.
- A parameter set that's left out is MONICA's defaults, and they are
  `monica-parameters/general/*.json`: the structs' defaults are those files' values, and
  `tests/general_defaults_test.odin` checks every field against
  `${MONICA_PARAMETERS}/general` (CI: with the pinned monica-parameters). An old file
  without a set therefore gets the general values too, where the C++ MONICA 3 used its
  in-class defaults (mostly 0.0).

No general `ref` and no `include-from-file` at arbitrary places any more; the humus/KA5/
`%`-converter functions become what they are for: values MONICA computes (a `soil_profile`
layer without `sand` gets it from `ka5_texture_class`, as the merge does).

### Climate columns

`climate.csv.columns` (was `header-to-acd-names`) is keyed by MONICA's climate element
(the target), not by the file's header:

- `"precip": "Niederschlag"` - from that column of the file
- `"globrad": {"from": "Radiation", "unit": "J/cm2", "calc": [...]}` - converted; `from`
  left out = the column of the same name
- `"date": {"from": "DE-date", "pattern": "DD.MM.YYYY"}`
- new columns, not in the file: `{"value": 400}` (a constant) or
  `{"calc": ["tmin", ["+", "tmax"], ["/", 2]]}` (from other columns), computed per day after
  the file's columns. A calc that starts with its start value (a column or a number) makes a
  new column; one of only `[op, operand]` steps converts the column of the same name (or
  `from`) - the old `["globrad", "/", 100]` is `"globrad": {"calc": [["/", 100]]}`. A
  calc's operand may name an element (its column).
- the old names of the dates stay elements: `"de-date": "DE-date"`, `"iso-date": "Date"`

The file's columns that already have MONICA's names need no entry. One file column may feed
several elements.

### Soil layers

`site.layer_thickness` and `site.number_of_layers` (default 0.1 m, 20) are the one place
for the simulation's layers. In the MONICA 3 format both `SiteParameters` (cuts the profile
into layers) and `simulationParameters` (the soil column, soil moisture) read their own copy
and nothing kept them equal - setting only the site's gave 5 cm soil parameters in a column
of 10 cm layers. Format 2 sets both from `site` (see "Changed results" below).

Other layer sizes than 20 x 10 cm: what tied a depth to a layer index uses the depth (the
evaporation depth, the capillary rise table's distance, the oxygen deficiency's 30 cm, the
Van Genuchten-Tóth topsoil, the root diameter, the infiltration depth, the water uptake's
deficit taken from the deepest 10 cm of the root zone, no water stress with the groundwater
at most 10 cm below the roots); results with 10 cm layers are the same as with the layer
index. The percolation's `groundwater_table_layer <= 1` stays in layers (the next layer is
saturated). Layer indices given by users stay (the layers belong to the setup); outputs
also take depth ranges, `["Mois", {"depth": [0, 0.3]}]`, an `INT` op (integrates) and
`RootingDepth` [m]. At 40 x 5 cm, results still differ from 20 x 10 cm (yields up to
+18 %); the diagnosis and the model questions it raised are in `docs/open-issues.md`.

### Output

`output.file` is one path (was `path-to-output` + `file-name`). Each `events` entry may have
its own `"file"`; the entries without go to `output.file`, or - with `"file_per_event":
true` - each to a file of its own named after the event (`sim-out_daily.csv`). monica-run's
`-m` is gone: `file_per_event` (its files were `sim-out_section_daily.csv`).

The CSV's defaults: `,`, a header row and a units row; the file is written when `file` is
given (`write_file` false switches it off). MONICA 3's defaults were no separator and no
rows - the converter writes the old values out. `file` is relative to the document (MONICA
3's `path-to-output` was relative to the current directory - the same where MONICA is run in
the sim.json's directory).

Output names (`"crop.yield"`, ...) are definitions, built in (the readable names,
`src/monica/io/outputs-named.jsonc`), included (MONICA 3's names: `{"include":
"monica:monica3"}`, which the converter writes; the ICASA codes: `{"include":
"monica:icasa"}`; files of one's own) or added in `library.outputs`:
`docs/how-to-use.md`, "Output names".

## Checking values, the JSON Schema and the reference (step 4)

Every value of a kind's key is checked against the field of its name
(`src/monica/run/format2_check.odin`): the type, and the unit tag. `[value, "unit"]` is
converted into the field's unit if it fits (`support/units`: prefixes, `ha`, `L`, `%`, what a
mass is of - `kgN`, `kg N`), an error if it doesn't; a field whose unit is a guess
(`unit_guess`, `docs/unit-proposals.md`) takes only its own. Lists of true/false and the keys
in `FIELD_ALIASES` are checked too. The env has the plain numbers. The converter writes
MONICA 3 files' values as MONICA 3 read them (a unit it ignored: the plain number, with a
warning where the unit says something else; `[70, "kg N"]` without "per ha" - the left-out
"per ha" was meant), so old files give the same results. Included parameter files in the old
names (monica-parameters' master) aren't checked.

From the same tables and fields: `monica-run schema FILE` writes
`monica-format2.schema.json`, `monica-run reference FILE` writes `reference.md`. A unit
test checks that both are current, `pixi run check-format2-schema` that the examples (and
the suite's converted documents) are valid under the schema.

A Cutting's shares are fractions: `max_assimilation_rate_after_cut` and `export_shares`
(`export` is true/false only), where MONICA 3 had percent (`cut-max-assimilation-rate`,
`export: {"leaf": 80}`).

## Seeing what runs: `resolve`

`monica-run resolve sim.jsonc FILE` writes the document with every include, library id
and hash replaced by its content, `override`s applied, defaults filled in - in the same
structure, keys in the file's order. That is what MONICA runs; a script can work on that
file and give it back to MONICA.

The env MONICA runs is this resolved document (`run.format2_resolve`): `env_merge`
(`src/monica/run/env_format2.odin`) reads it; MONICA 3 files (sim.json/crop.json/site.json)
and env requests are converted to format 2 first (`old_to_format2`,
`old_env_to_format2`). Included parameter files in the old names are read as they are: their
reference functions evaluated, `"="`/`DEFAULT` applied, the names renamed, keys MONICA
doesn't read left out. An `override` gets a nested parameter set's keys (as the merges did
it), everything else is replaced. The climate is read from `climate.files`/`text` (one file
with strict date checking), with `climate.csv`, `run.start`/`end` and the site's latitude.

**Changed results:** the simulation's soil layers are the site's. MONICA 3 read sim.json's
(`simulationParameters`) `LayerThickness`/`NumberOfLayers` and the site's separately: the
site's cut the soil profile into layers, the simulation's thickness is what each of those
layers got in the soil column. A request that set them only in `siteParameters` (as
`examples/Hohenfinow2/python/test_env.json`: 42 x 0.05 m) got 42 layers of 0.1 m in MONICA
3, a 4.2 m column with each soil layer's properties at twice its depth; MONICA 4 gives 42
layers of 0.05 m. Only in sim.json (the usual case): as before, the converter moves them to
the site. In both and different: the site's, with a warning.

## Servers: content hashes

A request is format 2 with everything inline (no files). Both servers take a format 2
document (`custom_id`, `shared_id` for the request); an old env (`"type": "Env"`, no
`"format"`) is converted on the server, and `--old-env accept|warn|reject` phases it out per
server (`docs/how-to-use.md`, "The servers: format 2 requests"). The replies carry the env's
warnings.

Sending the same parameter sets again and again is what makes requests big (in
`test_env.json` crop and soil parameters are most of the 32 KB). Instead:

- every parameter set can be sent as `{"sha256": hash}` - the hash of its canonical dump
  (sorted keys, `%.17g`, as jsonx `dump` writes); `{"sha256": h, "override": {...}}` works
  too, also for a list of sets (`site.soil_profile`)
- the server keeps the sets it got, by hash (memory bound, least recently used out;
  `--set-cache-mb`, default 64; `src/monica/run/set_cache.odin`)
- a hash it doesn't know: the reply has an error and `"unknown_hashes": [...]`; the
  client sends that request again with those sets in full

The same hash is always the same content, so the cache is shared by everyone without one
user seeing another's parameters - no state per user or session, the cache is only an
optimization the server may empty at any time. A calibration's changing sets are sent in
full, the unchanged ones (soil, the other crops, the general parameters) by hash. The client
side hashes, remembers what the server has, and resends on `unknown_hashes`:
`zalfmas_common.model.monica_format2` (the hash, `SetsByHash`), and `tests/set_hash.py`
(the hash in Python with `by_hash`/`resend`). The Hohenfinow2 request is 15.8 KB in full,
4.6 KB by hash, with the same results. How to use it: `docs/how-to-use.md`, "Parameter sets
by hash".

Climate and soil may also come from Cap'n Proto sturdy refs: `climate.capnp` (one or a
list, merged with `files`), `site.soil_profile: "capnp://..."`, and in the old env
`pathToClimateCSV`/`SoilProfileParameters` as the C++ had them (`INCLUDE_SR_SUPPORT`). The
servers and `monica-run` read them (`src/monica/run/sturdy_refs.odin`,
`src/monica/capnp/sturdy_ref.odin`); the schemas are built into the binaries, so no schema
directory is deployed. `pixi run build-plain` builds `monica-run` without Cap'n Proto.

## Old formats: the converter

`monica-run convert sim.json sim.jsonc` (`run.old_to_format2`). It is also how MONICA reads
MONICA 3 files and env requests: converted, then resolved like any format 2 document (see
`resolve`). `create_env_json_from_json_objects` (the MONICA 3 env) is left for the
reference tests, whose envs `env_merge` converts.

| old | new |
|---|---|
| sim.json `climate.csv`, `climate.csv-options` | `climate.files`, `climate.csv` |
| `climate.csv-options.start-date/end-date` | `run.start/end` |
| `debug?` | - (nothing read it) |
| `include-file-base-path` | `include_base_path` |
| sim.json `UseSecondaryYields` ... (the keys `simulation_parameters_merge` reads) | `parameters.simulation` (`LayerThickness`, `NumberOfLayers` -> `site`) |
| sim.json `Modules` | `modules` |
| sim.json `output` | `output` (`write-file?` -> `write_file`, `path-to-output` + `file-name` -> `file`, `csv-options` -> `csv`, `events` -> list of `{"event", "columns"}`); `-m` -> `file_per_event` |
| `csv-options.header-to-acd-names` | `climate.csv.columns`, keyed the other way round |
| site.json `SiteParameters` | `site` (`SoilProfileParameters` -> `soil_profile`) |
| site.json `EnvironmentParameters` ... | `parameters.environment` ... |
| crop.json `CropParameters` | `parameters.crop_module` |
| crop.json `cropRotation` / `cropRotations` | `rotation` / `rotations` (`cropRotation` inside -> `rotation`) |
| `["include-from-file", p]` | `{"include": p}` |
| `{"=": X, k: v}` | `{"include": ..., "override": {k: v}}` |
| `["ref", "crops", "WW"]` | `"WW"`, the entry into `library.crops` |
| crop in a workstep inline (`{"is-winter-crop", "cropParams": {"species", "cultivar"}, "residueParams"}`) | kept inline: `{"is_winter_crop", "species", "cultivar", "residue"}` |
| `["ref", X, Y]` into other sections | into `library.<kind>` if the slot has a kind, else resolved |
| `["%", v]`, `["KA5-texture-class->clay", ...]` etc. | resolved (the value) |
| `"__key": "text"` | a `// key text` comment |
| `"__key"` that MONICA reads (`__enable_..._fix__`) | its new name (`use_..._fix`) |
| `"_key"`, `"1 key"`, `"1_key"` (switched off) | `"x-_key"`, ... with the old content (data for scripts; a comment would lose it) |
| keys MONICA never read | `x-` keys, with a warning; crop.json's and site.json's top-level ones as `x-crop-...`, `x-site-...` |
| crop.json `crops` not used by a rotation | `library.crops` too |
| `LayerThickness`/`NumberOfLayers` in sim.json and site.json, different | the site's, with a warning |
| every old name (`Latitude`, `csv-separator`, `fertiliser`, ...) | the new name (snake_case, `fertilizer`) |
| a Cutting's percent (`cut-max-assimilation-rate`, `export: {"leaf": 80}`) | fractions (`max_assimilation_rate_after_cut`, `export_shares`) |

Checks: `tests/format2_suite.sh` is a `--monica` for the suite's `tests/run.py` that converts
each sim.json and runs the result - the outputs are byte-identical to running the sim.json.
`tests/format2_test.odin`: a round trip and the reader's messages. `hohenfinow2.jsonc`
(written by hand) gives the same output as `examples/Hohenfinow2/sim.json`.
