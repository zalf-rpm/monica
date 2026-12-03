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
| `climate` | `files` (relative to the file) or `data` or `capnp`; `csv`: the reading options with `columns` | `pathToClimateCSV`, `csvViaHeaderOptions`, `climateData` |
| `site` | the site parameters, also `layer_thickness`, `number_of_layers`, `soil_profile` | `params.siteParameters` |
| `parameters` | `simulation`, `crop`, `environment`, `soil_moisture`, `soil_organic`, `soil_temperature`, `soil_transport` - parameter sets | `params.simulationParameters` (was all of sim.json), `params.user*Parameters` |
| `library` | `crops`, `mineral_fertilizers`, `organic_fertilizers` - by id | `crop.json` `crops`/`fert-params` via `ref` |
| `rotation` / `rotations` | worksteps; several with `start`/`end` | `cropRotation` / `cropRotations` |
| `modules` | as `Modules` now | `simulationParameters.Modules` |
| `output` | `write_file`, `file`, `file_per_event`, `obj_outputs`, `csv`, `events` | `output.*`, `events`, `outputs` |
| `x-*` | anything, at any level: ignored by MONICA, for scripts | - |

## Names

- **snake_case everywhere, the same as the Odin fields** (`latitude`, `use_secondary_yields`,
  `is_winter_crop`, `soil_organic_carbon`). The structure's keys are snake_case as well.
  Values stay as they are: workstep types (`"Sowing"`), output ids (`"Yield"`), units, climate
  elements (`globrad`).
- `fertilizer`, not `fertiliser`.
- **Old names are aliases**: `Latitude`, `csv-separator`, `is-winter-crop`, `fertiliser`, ...
  are read, each with a warning that names the new one. Both names in one object: an error.
  The alias is the field's tag (`old:"Latitude"`), so one table gives the known keys, the
  aliases, the JSON Schema and the documentation - and is deleted in one place when the
  aliases go (a later format version, or `--strict` now).
- The converter, `--resolved` and everything MONICA writes use the new names.
  `monica-parameters` is converted once, in one commit.
- `x-` keeps its dash: it can never be a snake_case name.

Where the JSON name and the field differ today, the **field is renamed**, so that the rule
stays "name = field". Before the names are frozen, one pass over them (the examples use
these already):

| JSON (example) | field now | why |
|---|---|---|
| `soil_profile` | `init_soil_profile_spec` | the key users write |
| `irrigation_parameters` | `base` (in `Automatic_Irrigation_Parameters`) | `base` says nothing |
| `leaching_depth`, `wind_speed_height` | `leaching_depth_m`, `wind_speed_height_m` | the unit is the tag's, `[2, "m"]` |
| `n_min_fertilizer_partition`, `use_n_min_mineral_fertilizing_method`, `julian_day_automatic_fertilizing` | `..._fertiliser_...`, `..._fertilising_...` | spelling |

Still to look at (kept as the fields are, in the examples): `soil_texture` for
`KA5TextureClass` (KA5 lost from the name?), `saturation` for `PoreVolume`,
`soil_stone_content` for `Sceleton`, `cultivar_id` for `CultivarName`, the `soil_` prefix
inside `soil_profile`, `min_temp_threshold` for `min-temp`.

## Rules

- **Parameter sets** (`parameters.*`, the parts of a library crop, fertilizers, also
  `n_min_fertilizer_partition`) are one of:
  - an object: the parameters
  - `{"include": "path"}`: from a file (relative to `include_base_path`)
  - `{"include": "path", "override": {...}}`: the file with these values changed (the old
    `"="`); `override` also works with `sha256`
  - `{"sha256": "..."}`: a set the server has (requests only, see below)
  - a string: an id in the library section of the kind the slot expects (`"crop": "WW"` in a
    Sowing -> `library.crops`, `"partition": "AN"` -> `library.mineral_fertilizers`,
    `"parameters": "CADLM"` in an OrganicFertilization -> `library.organic_fertilizers`)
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
- A parameter set that's left out is MONICA's default; a test checks that the defaults are
  `monica-parameters/general/*.json`.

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
  `{"calc": ["tmin", ["+", "tmax"], ["/", 2]]}` (from other columns - the first element is
  the start value)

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

## Seeing what runs: `--resolved`

`monica-run --resolved sim.jsonc` writes the document with every include, library id and
hash replaced by its content, `override`s applied, defaults filled in - in the same
structure, keys in the file's order. That is what MONICA runs; a script can work on that
file and give it back to MONICA.

## Servers: content hashes

A request is format 2 with everything inline (no files). Sending the same parameter sets
again and again is what makes requests big (in `test_env.json` crop and soil parameters are
most of the 32 KB). Instead:

- every parameter set can be sent as `{"sha256": hash}` - the hash of its canonical dump
  (sorted keys, `%.17g`, as jsonx `dump` writes)
- the server keeps the sets it got, by hash (memory bound, least recently used out)
- a hash it doesn't know: reply `{"error": "unknown_hashes", "hashes": [...]}`; the
  client sends that request again with those sets in full

The same hash is always the same content, so the cache is shared by everyone without one
user seeing another's parameters - no state per user or session, the cache is only an
optimisation the server may empty at any time. A calibration's changing sets are sent in
full (as now), the unchanged ones (soil, the other crops, the general parameters) by hash.
The client side (zalfmas_common) hashes, remembers what the server has, and resends on
`unknown_hashes`.

Requests without `"format"` are the old env (`"type": "Env"`), converted on arrival.

## Old formats: the converter

`monica-convert sim.json > sim.jsonc` (and as a library function, used by `monica-run`
and the servers for old input):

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
| crop.json `CropParameters` | `parameters.crop` |
| crop.json `cropRotation` / `cropRotations` | `rotation` / `rotations` (`cropRotation` inside -> `rotation`) |
| `["include-from-file", p]` | `{"include": p}` |
| `{"=": X, k: v}` | `{"include": ..., "override": {k: v}}` |
| `["ref", "crops", "WW"]` | `"WW"`, the entry into `library.crops` |
| crop in a workstep inline (`{"is-winter-crop", "cropParams": {"species", "cultivar"}, "residueParams"}`) | kept inline: `{"is_winter_crop", "species", "cultivar", "residue"}` |
| `["ref", X, Y]` into other sections | into `library.<kind>` if the slot has a kind, else resolved |
| `["%", v]`, `["KA5-texture-class->clay", ...]` etc. | resolved (the value) |
| `"__key": "text"` | a `// key text` comment |
| `"_key"`, `"1 key"` (switched off) | a commented-out block |
| sim.json's other keys (MONICA never read them) | `x-` keys, with a warning |
| every old name (`Latitude`, `csv-separator`, `fertiliser`, ...) | the new name (snake_case, `fertilizer`) |

The converter's output for Hohenfinow2 is checked by running both and comparing the
outputs byte for byte (the suite); the C++ comparison runs through the converter too.

## Order of work

1. This proposal, the examples - reviewed 2026-12-03, all of the above agreed.
2. `--resolved` for today's format (sim/crop/site -> the env in file order) - done
   2026-12-03: `monica-run --resolved FILE sim.json`, and monica-run runs env files
   (how-to-use.md).
3. The field review (the table under Names), the alias tags; the reader of format 2 into
   the env, the converter, both in jsonx/run; the suite through the converter.
4. Strict checking from the field tags; JSON Schema.
5. Climate `columns` with new columns; per-event output files (then `-m` goes); the
   40 × 5 cm check.
6. Servers: format 2 natively, content hashes; zalfmas_common.
