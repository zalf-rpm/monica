# Modules as shared libraries (plugins)

A module of a swappable process (soil temperature, evapotranspiration;
`docs/crop2ml-modules.md`) is either

- **built in**: compiled into MONICA, or
- **a plugin**: a shared library (`.so`, `.dll`, `.dylib`) loaded at startup, so that
  experimental modules - mostly those running as drivers beside MONICA - don't have to be
  compiled into MONICA.

A plugin module can do everything a built-in one can, as a driver *and* integrated: the
integration is per process, written against the process's `Input`/`Output`, not per module. Only a
new *process* needs changes in MONICA. Results are the same bits either way.

Built in are MONICA's own two as Crop2ML packages (`Monica_SoilTemp`,
`Monica_Evapotranspiration`), which the checks compare MONICA with; whether a module is built in
is one line in `src/monica/core/builtin_modules.odin`. All AMEI modules are in the plugin library
`src/plugins/amei`. How to use plugins: `docs/how-to-use.md`, "Modules from plugin libraries".

## What crosses the boundary

The process interface is the boundary: a module only sees its process's `Input` (plain
numbers and slices, MONICA's units) and writes its `Output` (numbers, slices MONICA allocated).
Across the library boundary:

- **Data**: `^Input` and `^Output` as raw pointers to MONICA's structs. The plugin is compiled
  against the same process package, so it has the same struct definitions. A **layout hash**
  (computed on both sides from Odin's type info: names, offsets, sizes and types of all fields,
  recursively) rejects a plugin built against another layout.
- **Calls**: `"c"` procedures on an opaque instance pointer: make, init, step, destroy, and the
  two for output paths into the module's state. No Odin `context` crosses (each Odin shared
  library has its own runtime); every exported procedure starts with its own
  `runtime.default_context()`.
- **Memory**: never crosses. The plugin allocates and frees its own memory; it only reads `Input`
  and fills `Output`'s numbers and existing slices, never resizes them. The step allocator MONICA
  passes to built-in modules (a scratch arena, reset after each step; a lasting allocator for the
  first step, for modules that size arrays lazily) is recreated on the plugin side: a lasting
  allocator for init and the first step, a per-instance arena reset after every later step.
- **Description**: per module the process name, the module name, `integrated`, `needs_layers`,
  `inputs`, `outputs` (the `Module_Entry` fields), as C strings and arrays.

One library can contain several modules (e.g. all AMEI soil temperature modules).

## ABI (package `monica/modules/plugin`)

`src/monica/modules/plugin/plugin.odin` has the definitive version; in short:

```odin
ABI_VERSION :: 4

Module_Info :: struct {
	abi_version:  u32,
	process:      cstring, // "soil_temperature", "evapotranspiration"
	name:         cstring, // as in the document's modules section
	input_hash:   u64,     // layout hashes of the process's Input and Output
	output_hash:  u64,
	integrated:   b8,
	needs_layers: b8,
	inputs:       [^]cstring, n_inputs: i32,   // nil: all
	outputs:      [^]cstring, n_outputs: i32,
	make:         proc "c" (info: ^Module_Info) -> rawptr,
	init:         proc "c" (instance: rawptr, input: rawptr),
	step:         proc "c" (instance: rawptr, input, output: rawptr),
	destroy:      proc "c" (instance: rawptr),
	path_compile: proc "c" (info: ^Module_Info, path: cstring, out: ^Path_Info) -> rawptr,
	path_read:    proc "c" (instance: rawptr, path: rawptr, open_index: i32, value: ^f64) -> b8,
	state_save:   proc "c" (instance: rawptr, len: ^i64) -> [^]u8,   // JSON, the plugin's
	state_load:   proc "c" (instance: rawptr, text: [^]u8, len: i64) -> cstring, // nil or the error
	user:         rawptr, // the plugin's own (its Module_Entry)
}

// exported by every plugin
monica_module_plugin :: proc "c" (n: ^i32) -> [^]Module_Info
```

`ABI_VERSION` changes whenever `Module_Info` or the meaning of its procedures changes (2: the
path procedures; 3: the processes and the interfaces' fields renamed to the parameters' names -
`"soil_temperature"`, `"evapotranspiration"`, `pore_volume`, `stone_content`, `doy`,
`reference_evapotranspiration`, `aboveground_biomass`, `elevation`, `bare_soil_kc_factor`, the
output `surface_temperature`; 4: `state_save`, `state_load`).

The package also has the host's registry (load a library, check its modules, find a module by
process and name) and `layout_hash`. It imports no process package; the process packages import
it.

## Host side

- A module is `{data: rawptr, type: typeid}` (the binding's struct); the process package has no
  union of module types. `Module_Entry` has a `plugin` field. `find_module(name)` looks in the
  built-in table (filled at startup by `register_builtin`), then among the loaded plugins of its
  process, and returns a `Module_Entry` whose procedures call the plugin's.
  `make_module(entry, allocator)` replaces `entry.make(allocator)` (a plugin entry's make needs
  the entry). The "known: ..." lists in the error messages include plugin modules.
- A plugin module with the name of a built-in one is refused (the built-in one wins, and the
  library is reported); two libraries with a module of the same name are refused too.
- Loading: the document's `modules.plugins` (sim.json `"Modules": {"Plugins": [...]}`,
  relative to the working directory) and the environment variable `MONICA_MODULE_PLUGINS`
  (paths separated like PATH), for all executables, `monica-module` included. `${VAR}`s in a
  path are replaced, and the platform's extension is added when there is none (one document for
  Linux and Windows). A library is loaded once per process, by its path; the same library under
  two paths is loaded once. Errors (not found, no `monica_module_plugin`, ABI version or layout
  hash mismatch, unknown process) are run errors like an unknown module name; any load error
  fails the run, also one in a module the run doesn't use.
- Output paths: `input`/`output` of a plugin module work as for a built-in one
  (`modules.evapotranspiration_drivers.<name>.output.x`). **Paths into a module's state** keep
  their form (`...drivers.<name>.module.Dssat_St.s.srftemp`): `reflectpath` has *foreign types*
  (`register_foreign`): at a registered type the rest of the path goes to a hook, with the last
  string map key (the driver's name). MONICA's hooks (`src/monica/core/module_paths.odin`)
  compile it against the binding's struct - in MONICA for a built-in module, in the plugin for a
  plugin's (`path_compile`, `path_read`; both use `plugin.compile_module_path`). Read-only; unit
  and layer dimension come from the module's types. Only through a driver (the integrated module
  has no name in the path).
- A saved model state (`src/monica/run/state.odin`): a plugin module's state is the plugin's
  (`state_save`, `state_load`): JSON of its binding's struct (`plugin.module_state_to_json`,
  `support/serde`), which MONICA puts into the state file as `{"plugin": ...}` and hands back
  on loading. A plugin without them (nil) can't be in a saved state: saving fails with its name.

## Plugin side

- Each process package has `plugin_module_info(entry, name)` and the `"c"` procedures wrapping a
  `Module_Entry` (dead code in MONICA itself, linked only into plugins), in
  `src/monica/modules/<process>/plugins.odin` (both sides).
- Each binding is its own package, `src/monica/modules/<process>/<name>/`, importing only its
  process's interface; a plugin is a package in `src/plugins/<name>/` with the exported
  `monica_module_plugin`, listing the `Module_Entry`s it contains. It imports the process
  package(s) and its binding(s).
- Built with `python tools/odinw.py build-plugin <name>` into `build/plugins/`
  (`-build-mode:shared`), with the same flags as MONICA: `cr_math` linked statically (built with
  `-fPIC`), no FMA contraction (generic x86-64), so results are the same bits.
- Nix and Docker build `plugins/amei` and set `MONICA_MODULE_PLUGINS` to it, so the packaged
  MONICA has the AMEI modules. `examples/Hohenfinow2/sim-min-amei.json` names the pixi build's.

## Checks

- `tests/check_plugins.py` (CI, Linux and Windows): MONICA's built-in two as plugin twins
  (`tests/plugins/test_modules`: `Plugin_Monica_Evapotranspiration`,
  `Plugin_Monica_SoilTemp`) give exactly the built-in module's outputs as drivers,
  integrated, through state paths (with a layer dimension and the plugin's unit) and standalone;
  the AMEI plugin with an extension-less path, twice under two paths, and unknown without it.
  `tests/plugins/test_broken` (another ABI version, an unknown process, another layout, a
  built-in's name) is refused module by module while its good module loads.
- `tests/check_modules.sh` runs every AMEI module from the plugin (Odin == generated Python,
  drivers and integrated, `module.Dssat_St.s.srftemp` through the plugin).
- `tests/modules_test.odin`: the layout hash is stable and changes with the layout.

## Out of scope

- Plugins for new processes: a new process needs its interface in MONICA (process package,
  gathering in core, configuration).
- A stable ABI across Odin versions or MONICA versions: plugins are built with MONICA's pinned
  Odin from the same source tree; the version and hash checks refuse anything else.
- The C++ MONICA 3 (and its AMEI branch) has no plugins.
