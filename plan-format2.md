# Plan: MONICA configuration format 2 (Odin)

A proposal - nothing reads format 2 yet. Examples in `odin/format2/`:

- `hohenfinow2.jsonc`: `installer/Hohenfinow2/sim.json` + `crop.json` + `site.json`,
  complete, in one file
- `split.jsonc` (+ `site.jsonc`, `library.jsonc`): sections from their own files,
  several rotations with their own time ranges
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

| section | content | in the env (now) |
|---|---|---|
| `format` | `"monica/2"` | - |
| `include_base_path` | base of relative `include`s in parameter sets, default `${MONICA_PARAMETERS}/` | `include-file-base-path` |
| `run` | `start`, `end`, `debug` | `climate.csv-options.start-date/end-date`, `debugMode` |
| `climate` | `files` (relative to the file) or `data` or `text` (the CSV itself) or `capnp`; `csv`: the reading options with `columns`; `annual_average_temperature`, `annual_temperature_amplitude` (today's `tav`, `tamp`) | `pathToClimateCSV`, `csvViaHeaderOptions`, `climateData`, `climateCSV` |
| `site` | the site parameters, also `layer_thickness`, `number_of_layers`, `soil_profile` | `params.siteParameters` |
| `parameters` | `simulation`, `crop_module`, `environment`, `soil_moisture`, `soil_organic`, `soil_temperature`, `soil_transport` - parameter sets | `params.simulationParameters` (was all of sim.json), `params.user*Parameters` |
| `library` | `crops`, `mineral_fertilizers`, `organic_fertilizers` - by id | `crop.json` `crops`/`fert-params` via `ref` |
| `rotation` / `rotations` | worksteps; several with `start`/`end` | `cropRotation` / `cropRotations` |
| `modules` | as `Modules` now | `simulationParameters.Modules` |
| `output` | `write_file`, `file`, `file_per_event`, `rows_as_objects`, `csv`, `events` | `output.*`, `events`, `outputs` |
| `x-*` | anything, at any level: ignored by MONICA, for scripts | - |

## Names

- **snake_case everywhere** (`latitude`, `use_secondary_yields`, `is_winter_crop`,
  `organic_carbon`), the structure's keys as well. Values stay as they are: workstep types
  (`"Sowing"`), output ids (`"Yield"`), units, climate elements (`globrad`).
- `fertilizer`, not `fertiliser`.
- **Old names are aliases**: `Latitude`, `csv-separator`, `fertiliser`, ... are read, each
  with a warning that names the new one. Both names in one object: an error.
- The converter, `--resolved` (format 2 later) and everything MONICA writes use the new
  names. `monica-parameters` is converted once, in one commit (to do; until then its files
  are included with their old names, which isn't warned about).
- `x-` keeps its dash: it can never be a snake_case name.

**The table** - done 2026-12-03: `monica/names/names.odin`, generated once from the merge
procedures themselves (every key a `jx.*` call read in them), so no key a merge read was
missing. Per kind of object (41: site, soil layer, simulation, each parameter set, crop
parts, each workstep type, csv options, ...) `{new, old, kind of a nested object}`, 494
names. The new name is the field's name, except:

| old | new | field | why |
|---|---|---|---|
| `SoilProfileParameters` | `soil_profile` | `init_soil_profile_spec` | the key users write |
| `irrigationParameters` | `irrigation_parameters` | `base` | `base` says nothing |
| `LeachingDepth`, `WindSpeedHeight`, `Max/MinGroundwaterDepth`, `calc_nFC_until_depth_m` | `leaching_depth`, ..., `critical_moisture_depth` | `..._m` | the unit is the value's, `[2, "m"]` |
| `UseNMinMineralFertilisingMethod`, `JulianDayAutomaticFertilising`, `NMinFertiliserPartition` | `..._fertilizing_...`, `..._fertilizer_...` | `..._fertilis..._` | spelling |
| a soil layer's `Sand`, `Clay`, `pH`, `CN`, `SoilRawDensity`, `SoilOrganicCarbon`, ... | `sand`, `clay`, `ph`, `cn_ratio`, `raw_density`, `organic_carbon`, ... | `soil_sand_content`, ... | no `soil_` inside `soil_profile` |
| `KA5TextureClass`, `PoreVolume`, `Sceleton` | `ka5_texture_class`, `pore_volume`, `stone_content` | `soil_texture`, `saturation`, `soil_stone_content` | the meaning (KA5), the typo |
| `SpeciesName`, `CultivarName` | `name` (in `species`, `cultivar`) | `species_id`, `cultivar_id` | they are names |
| a workstep's `days`, `after`; Transplant's `initialTemperatureSum`, `initialRootBiomass`, `initialLAI`, ... | `days`, `after`, `initial_temperature_sum`, `initial_root_biomass`, `initial_lai`, ... | `apply_no_of_days_after_event`, `after_event`, `initial_gdd`, `init_root_mass`, `init_lai`, ... | the field is a C++ abbreviation |
| `no-of-climate-file-header-lines` | `no_of_header_lines` | `no_of_header_lines` | (no field read it) |
| `__enable_hourly_FvCB_photosynthesis__` (and the other `__enable_...__` switches) | `enable_hourly_fvcb_photosynthesis`, ... | the same | they are switches, not comments |

Kept from the field, though the old name says something else: `min-temp` ->
`min_temp_threshold`, AutomaticSowing's `max-3d-precip` and AutomaticHarvest's
`max-3d-precip-sum` -> both `max_3day_precip_sum`, `cut-max-assimilation-rate` ->
`cut_max_assimilation_rate_fraction`, Harvest's `export` -> `export_percentage` (now `export_share`, a fraction - plan-names.md).

Found on the way (C++ and Odin alike, not changed): AutomaticSowing reads
`"max-3d-precip"` but writes `"max-3d-precip-sum"` (cultivation-method.cpp:255/284), and
`crop.json` files have the `-sum` key - which MONICA ignores. In format 2 both are
`max_3day_precip_sum`.

**The merges read the new names** - done 2026-12-03. Every merge procedure starts with
`names.to_new(kind, j)`, which renames an object's old names to the new ones (an object
without old names is used as it is; both names: the new one's value), so today's files and
requests run unchanged - the suite gives byte-identical outputs, the zmq reply is the same.
The table is maintained by hand since; `tools/check_format2_names.py` (part of `pixi run
test`) checks that every key a merge reads is in it. Not renamed yet: the structure the
merges still read in the old layout (a Sowing's `crop`/`cropParams`/`residueParams`, the
fertilizations' `partition`/`parameters`, `worksteps`, sim.json's `Modules`,
`LayerThickness`/`NumberOfLayers` in the simulation parameters) - that is format 2's
structure, the next step. The climate CSV options' old names are renamed in
`csv_via_header_options_merge` itself (`support/climate` doesn't use `monica/names`).
What MONICA writes (`*_to_json`) still has the old names: the reference tests compare it
with the C++'s.

**The fields have the table's names** - done 2026-12-04: the parameter structs' fields
that the merges read under another name are renamed to it (41 fields: `Soil_Parameters`'
`soil_sand_content` -> `sand`, `saturation` -> `pore_volume`, `soil_texture` ->
`ka5_texture_class`, ...; `species_id` -> `species_name`; the `__enable_..._fix__` switches
-> `enable_..._fix`; `leaching_depth_m` -> `leaching_depth`; a workstep's `days`, `after`;
Transplant's `initial_*`; the `fertilizing` spelling), with the compiler finding every use.
Not renamed: the model's own state (`Soil_Layer.soil_sand_content` - the output paths
`soil_column.layers....` name those), the nested objects' fields (the serialized state's
`at_start` is `load_serialized_monica_state_at_start`, AutomaticSowing's `avg_soil_temp`),
and what `*_to_json` writes (the C++'s keys, for the reference tests).

**The names reviewed** - done 2026-12-07 (`plan-names.md`): before anybody uses format 2,
every name that is an interface was checked once more and renamed in one go - the model's
state (`soil_column.layers.soil_moisture_m3` -> `.moisture`, `soil_nh4` -> `nh4`,
`crop_n_redux` -> `crop_n_reduction`, ...; the output ids stay), about 90 keys (`height_nn` ->
`elevation`, `carbamid` -> `urea`, `partition`/`parameters` -> `fertilizer`, `-isation` ->
`-ization`, `_redux` -> `_reduction`, ...), the structure (`parameters.crop_module`, the
crop's `perennial_phase`, `climate.annual_*`, `output.rows_as_objects`, one table of workstep
types, `site.groundwater_information: {"depths": {...}}`), the module interfaces (plugin ABI
3) and the units' spelling. Format 2's earlier names are old names now: read, with a
warning. Some keys are gone (MONICA never read them): a Sowing's `sowing_date`/
`harvest_date`, `start_pv_index`, the soil transport's `n_deposition` (the site's is used),
`modules.*.mode`.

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
  can give a JSON Schema for editors (completion, checks while typing) and the reference
  documentation.
- `[value, "unit"]` is checked: a unit that doesn't fit the parameter is an error, a
  convertible one is converted (as in the climate CSV).
- `.jsonc` files may have comments (`//`, `/* */`) and trailing commas; `.json` files are
  strict JSON - a comment there is an error. `__` keys are no longer needed.
- Running on its own, MONICA reads only the library entries that are used.
- A parameter set that's left out is MONICA's defaults, and they are
  `monica-parameters/general/*.json` - done 2026-12-10: the structs' defaults were the C++'s
  in-class ones until then (mostly 0.0, crops didn't grow), now the general files' values;
  `tests/general_defaults_test.odin` checks every field against
  `${MONICA_PARAMETERS}/general` (CI: with the pinned monica-parameters). An old file
  without a set therefore gets the general values too (the C++ used its in-class ones).

No general `ref` and no `include-from-file` at arbitrary places any more; the humus/KA5/
`%`-converter functions become what they are for: values MONICA computes (a `soil_profile`
layer without `soil_sand_content` gets it from `soil_texture`, as the merge already does).

### Climate columns

`climate.csv.columns` (was `header-to-acd-names`) is keyed by MONICA's climate element
(the target), not by the file's header:

- `"precip": "Niederschlag"` - from that column of the file
- `"globrad": {"from": "Radiation", "unit": "J/cm2", "calc": [...]}` - converted; `from`
  left out = the column of the same name
- `"date": {"from": "DE-date", "pattern": "DD.MM.YYYY"}`
- new columns, not in the file: `{"value": 400}` (a constant) or
  `{"calc": ["tmin", ["+", "tmax"], ["/", 2]]}` (from other columns). A calc that starts with
  its start value (a column or a number) makes a new column; one of only `[op, operand]`
  steps converts the column of the same name (or `from`) - the old `["globrad", "/", 100]`
  is `"globrad": {"calc": [["/", 100]]}`. (New columns: done, step 5.)
- the old names of the dates stay elements: `"de-date": "DE-date"`, `"iso-date": "Date"`

The file's columns that already have MONICA's names need no entry (as now). One file column
may feed several elements.

### Soil layers

`site.layer_thickness` and `site.number_of_layers` (default 0.1 m, 20) are the one place
for the simulation's layers. Today both `SiteParameters` (cuts the profile into layers) and
`simulationParameters` (the soil column, soil moisture) read their own copy and nothing keeps
them equal - setting only the site's gives 5 cm soil parameters in a column of 10 cm layers.
Format 2 sets both from `site`. Before 40 × 5 cm is called supported, a run checks what may
still assume 10 cm or 20 layers (output depths by layer index, the modules).

### Output

`output.file` is one path (was `path-to-output` + `file-name`). Each `events` entry may have
its own `"file"`; the entries without go to `output.file`, or - with `"file_per_event":
true` - each to a file of its own named after the event (`sim-out_daily.csv`), which is
what `-m` does today. `-m` then goes.

The CSV's defaults: `,`, a header row and a units row; the file is written when `file` is
given (`write_file` false switches it off). Today's defaults were no separator and no rows
- the converter writes the old values out. `file` is relative to the document (today's
`path-to-output` was relative to the current directory - the same where MONICA is run in
the sim.json's directory).

## Seeing what runs: `--resolved`

`monica-run --resolved sim.jsonc` writes the document with every include, library id and
hash replaced by its content, `override`s applied, defaults filled in - in the same
structure, keys in the file's order. That is what MONICA runs; a script can work on that
file and give it back to MONICA.

Done 2026-12-03 (`run.format2_resolve`): the env MONICA runs is this document -
`env_merge` (`monica/run/env_format2.odin`) reads it; today's sim.json/crop.json/site.json
and today's env requests are converted to format 2 first (`old_to_format2`,
`old_env_to_format2`). Included parameter files (monica-parameters, in the old names) are
read as they are: their reference functions evaluated, `"="`/`DEFAULT` applied, the names
renamed, keys MONICA doesn't read left out. An `override` gets a nested parameter set's
keys (as the merges did it), everything else is replaced. The climate is read from
`climate.files`/`text` (one file with strict date checking, as before), with `climate.csv`,
`run.start`/`end` and the site's latitude. Checked: the suite's 66 simulations (directly
and through `--convert`), Hohenfinow2's `--resolved` files run from elsewhere, the zmq
request with layers in both places - all byte-identical; a server request costs the same
(7.0 against 6.9 ms).

**Changed results:** the simulation's soil layers are now the site's (decided 2026-12-03:
the site wins). Today sim.json's (`simulationParameters`) `LayerThickness`/`NumberOfLayers`
and the site's are read separately: the site's cut the soil profile into layers, the
simulation's thickness is what each of those layers gets in the soil column. A request that
sets them only in `siteParameters` (as `installer/Hohenfinow2/python/test_env.json`: 42 ×
0.05 m) got 42 layers of 0.1 m - a 4.2 m column with each soil layer's properties at twice
its depth; now 42 layers of 0.05 m. Only in sim.json (the usual case before the AMEI
project): as before, the converter moves them to the site. In both and different: the
site's, with a warning.

## Servers: content hashes

A request is format 2 with everything inline (no files). Sending the same parameter sets
again and again is what makes requests big (in `test_env.json` crop and soil parameters are
most of the 32 KB). Instead:

- every parameter set can be sent as `{"sha256": hash}` - the hash of its canonical dump
  (sorted keys, `%.17g`, as jsonx `dump` writes)
- the server keeps the sets it got, by hash (memory bound, least recently used out)
- a hash it doesn't know: the reply has an error and `"unknown_hashes": [...]`; the
  client sends that request again with those sets in full

Done 2026-12-09 (`monica/run/set_cache.odin`; `how-to-use.md`, "Parameter sets by hash"):
`{"sha256": h}` and `{"sha256": h, "override": {...}}` wherever a parameter set is, also
for a list of them (`site.soil_profile`); the servers' `--set-cache-mb` (default 64);
`tests/set_hash.py` is the hash in Python with `by_hash`/`resend` for a client. Tested
with both servers: the Hohenfinow2 request is 15.8 KB in full, 4.6 KB by hash, the
same results.

The same hash is always the same content, so the cache is shared by everyone without one
user seeing another's parameters - no state per user or session, the cache is only an
optimisation the server may empty at any time. A calibration's changing sets are sent in
full (as now), the unchanged ones (soil, the other crops, the general parameters) by hash.
The client side (zalfmas_common) hashes, remembers what the server has, and resends on
`unknown_hashes`.

Requests without `"format"` are the old env (`"type": "Env"`), converted on arrival.

## Old formats: the converter

`monica-run --convert sim.jsonc sim.json` (`run.old_to_format2`). Done 2026-12-03. It is
also how MONICA reads today's files and env requests: converted, then resolved like any
format 2 document (see `--resolved`). `create_env_json_from_json_objects` (today's env) is
left for the reference tests, whose envs `env_merge` converts.

| old | new |
|---|---|
| sim.json `climate.csv`, `climate.csv-options` | `climate.files`, `climate.csv` |
| `climate.csv-options.start-date/end-date` | `run.start/end` |
| `debug?` | `run.debug` |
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
| `"__key"` that MONICA reads (`__enable_..._fix__`) | its new name (`enable_..._fix`) |
| `"_key"`, `"1 key"`, `"1_key"` (switched off) | `"x-_key"`, ... with the old content (data for scripts; a comment would lose it) |
| keys MONICA never read | `x-` keys, with a warning; crop.json's and site.json's top-level ones as `x-crop-...`, `x-site-...` |
| crop.json `crops` not used by a rotation | `library.crops` too |
| `LayerThickness`/`NumberOfLayers` in sim.json and site.json, different | the site's, with a warning |
| every old name (`Latitude`, `csv-separator`, `fertiliser`, ...) | the new name (snake_case, `fertilizer`) |

Checked: `tests/format2_suite.sh` is a `--monica` for the suite's `tests/run.py` that
converts each sim.json and runs the result - all 66 simulations give byte-identical
outputs (2026-12-03). `tests/format2_test.odin`: a round trip and the reader's messages.
`odin/format2/hohenfinow2.jsonc` (written by hand) gives the same output as
`installer/Hohenfinow2/sim.json`.

Not yet in the reader (an error says so): new climate columns, `file` per event and
`file_per_event` (`sha256`: done, "Servers: content hashes"; climate `capnp`: done
2026-12-09, below).

Strict `.json` - done 2026-12-04: a file ending in `.json` is read as strict JSON (the
parser's `strict`: comments, trailing commas, single quotes, unquoted keys, hex, `+1`,
`.5`, `NaN`/`Infinity` and the extra escapes are errors that say to name it `.jsonc`); any
other file (`.jsonc`) and a request's text may have them. All 618 `.json` files of
monica-parameters, both installers and the suite's scenario repositories are strict
already.

## Order of work

1. This proposal, the examples - reviewed 2026-12-03, all of the above agreed.
2. `--resolved` for today's format (sim/crop/site -> the env in file order) - done
   2026-12-03: `monica-run --resolved FILE sim.json`, and monica-run runs env files
   (how-to-use.md).
3. The names (the table under Names), the reader of format 2, the converter; the suite
   through the converter - done 2026-12-03. monica-run runs format 2 (`"format":
   "monica/2"`). The merges read the new names - done 2026-12-03. Format 2 is the structure
   MONICA reads (the env is the resolved document, old files and env requests are
   converted) - done 2026-12-03. The fields renamed, strict `.json` - done 2026-12-04. The
   names reviewed and renamed in one go (`plan-names.md`) - done 2026-12-07. `monica-parameters`
   stays as it is on `master` (C++ MONICA reads it); the format 2 names are on its branch
   `format2` (`monica-run --convert-parameters`, done 2026-12-10; values keep their units).
4. Strict checking from the field tags; JSON Schema - done 2026-12-07. Every value of a
   kind's key is checked against the field of its name (`monica/run/format2_check.odin`):
   the type, and the unit tag - `[value, "unit"]` is converted into the field's unit if it
   fits (`support/units`: prefixes, `ha`, `L`, `%`, what a mass is of - `kgN`, `kg N`), an
   error if it doesn't; a field whose unit is a guess (`unit_guess`) takes only its own. The
   env has the plain numbers. The converter writes today's values as MONICA 3 read them (a
   unit it ignored: the plain number, with a warning where the unit says something else;
   `[70, "kg N"]` without one - the "per ha" left out was meant), so old files give the same
   results. Included parameter files (monica-parameters) aren't checked until they are
   converted. JSON Schema: `monica-run --schema FILE` writes it from the same tables and
   fields - `odin/format2/monica-format2.schema.json` (a unit test checks it is current,
   `pixi run check-format2-schema` that the examples are valid under it; the suite's 68
   converted documents are). Also fixed on the way: a Cutting's shares were percent
   (`cut-max-assimilation-rate`, `export: {"leaf": 80}`): now `max_assimilation_rate_after_cut`
   and `export_shares` (fractions; `export` is true/false only). The reference
   documentation from the tags: `monica-run --reference FILE` writes
   `odin/format2/reference.md` (every parameter set, its names, values, units, old names
   and where it stands; a test checks it is current). On the way the keys read into a field
   of another name (`FIELD_ALIASES`: intercropping, serialized state, the average soil
   temperature of an automatic sowing, the CSV line numbers) and lists of true/false are
   checked too.
5. Climate `columns` with new columns - done 2026-12-07: a constant or a calc from its
   start value, computed per day after the file's columns (the reader's `new_columns`); a
   calc's operand may name an element (its column); one column may feed several elements.
   Per-event output files - done 2026-12-07: an event's `"file"`, `file_per_event`
   (`sim-out_daily.csv`); `-m` is `file_per_event` now, with a warning (its files were
   `sim-out_section_daily.csv`) - to go with MONICA 4.0. The 40 × 5 cm check - started
   2026-12-07: what tied a depth to a layer index now uses the depth (results with 10 cm
   layers unchanged): the evaporation depth, the capillary rise table's distance (dm), the
   oxygen deficiency's 30 cm, the Van Genuchten-Tóth topsoil (30 cm), the root diameter, the
   infiltration depth (no 32-layer cap). Hohenfinow2 at 5 cm vs 10 cm: ET, evaporation and
   recharge within about 4-5 %; yields still up to +18 % (silage maize, less water stress).
   Then (2026-12-08, also in the C++, the same at 10 cm): the water uptake's deficit is
   lost from the deepest 10 cm of the root zone (was: the deepest layer); no water stress
   with the groundwater at most 10 cm below the roots (was: one layer). The percolation's
   `groundwater_table_layer <= 1` stays in layers (the next layer is saturated). Layer
   indices given by users stay (the layers belong to the setup); outputs also take depth
   ranges, `["Mois", {"depth": [0, 0.3]}]`, an `INT` op (integrates) and `RootingDepth` [m]. Left at 5 cm: the
   per-layer soil evaporation (maize), the root zone rounded to layers (rye). Open (model
   questions): diffusive N uptake summed without the layer thickness, the per-layer N
   uptake caps, the dual Kc's 10 cm from the top layer only, the NH4 cap's units.
6. Servers: format 2 natively, content hashes; zalfmas_common. Format 2 natively - done
   2026-12-09: both servers take a format 2 document (`custom_id`, `shared_id` for the
   request), today's env converted on the server as before; `--old-env accept|warn|reject`
   phases the old env out per server (`how-to-use.md`, "The servers: format 2 requests";
   the replies now carry the env's warnings). Content hashes - done 2026-12-09 (see
   "Servers: content hashes"). zalfmas_common - done 2026-12-09:
   `zalfmas_common.model.monica_format2` (the hash, `SetsByHash` for a server: by hash,
   resent on `unknown_hashes`; tested against MONICA's hash and the ZeroMQ server, also
   after a restart).
   Climate and soil from Cap'n Proto sturdy refs - done 2026-12-09: `climate.capnp` (one or
   a list, merged with `files`), `site.soil_profile: "capnp://..."`, and today's env's
   `pathToClimateCSV`/`SoilProfileParameters` as the C++ had them (`INCLUDE_SR_SUPPORT`);
   read by the servers and `monica-run` (`run/sturdy_refs.odin`, `capnp/sturdy_ref.odin`);
   `pixi run build-plain` builds `monica-run` without Cap'n Proto (`-define:MONICA_CAPNP=false`). The schemas are built into the binaries (`support/capnp/odin/zalfmas_schemas`,
   the shim's `capnp_dyn_set_embedded_schemas`), so no schema directory is deployed.
