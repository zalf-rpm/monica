# Plan: code structure - mass balances, unit check, soil components

Goal: the remaining "Code structure" points of `docs/open-issues.md` (section
8), the first two before MONICA 4.0:

- C. mass-balance checks per component (water, N, C)
- D. a unit check at the component boundaries (instead of `distinct f64`)
- A. `soil_moisture.odin` split: water balance vs. evapotranspiration
- B. `soil_organic.odin` with declared inputs

Written 2026-12-16 on main-next (dd03e297).

## Point 1, the `Soil_To_Crop` read view: done in substance

The crop is split into components (`crop_*.odin`) with declared `_In`
structs; the soil values they read are tagged `src:"soil"` and checked by
`tools/component_check.py`; no crop component writes into the soil, what
goes back goes through `Crop_To_Soil`. What is left of the literal point:
`Crop_Module.soil_column` fills the `_In` structs (about 20 places in
`crop_module.odin`), and 7 of them get the whole `[]Soil_Layer` for about 7
values (moisture, FC, PWP, thickness, clay, pore volume, NO3). Odin has no
read-only slices, so a `Soil_To_Crop` struct would mostly document; it is
done together with A (same boundary): filled in `monica_model` before the
crop step, `Crop_Module.soil_column` removed.

## Rules for every step

A and B are pure restructurings: the same floating-point operations in the
same order, so the CI comparison with the C++ checks each step. C and D add
checks only; they change no result. Anything C finds is documented first;
fixing it changes results and is decided separately (like the mineral N
rates).

## C. Mass-balance checks (before 4.0) - done 2026-12-16

Done as below: `pixi run check-balances`, in CI on Linux; what is checked
and what it found (snow as a depth only, NO3 leaving with the water flux at
the leaching depth, C created by the decomposition - all the same in the
C++): `docs/mass-balances.md`. The tolerance is 1e-6 for all three: with the
found inconsistencies accounted for (diagnostic values, no result changed),
every balance closes to rounding.

1. **Measure first.** A diagnostic computes each day's residual of every
   balance over the hohenfinow2 and muencheberg_v140 suites:
   - water [mm]: change of the stored water (layers, surface water, snow)
     = precipitation + irrigation - runoff - evaporation - transpiration -
     drainage at the bottom + groundwater and capillary inflow;
   - N [kg N ha-1]: change of mineral + organic N (pools, AOM, microbial
     biomass) = deposition + fertilizer + residues + fixation - leaching -
     N2 - N2O - NH3 - crop uptake;
   - C [kg C ha-1]: change of the organic pools = residues and organic
     fertilizer - decomposer respiration.
   Where a balance doesn't close: which term, which days, a C++ quirk or an
   error.
2. **Then the checks**, behind `-define:MONICA_BALANCE_CHECKS=true` (no cost
   otherwise): each component checks its own balance per day, with the
   tolerances found in 1 and the known exceptions documented. A CI job builds
   with it and runs the suites.

## D. Unit check (before 4.0) - done 2026-12-16

Done as below for the crop components: 122 fills compared (38 are computed
values, not compared); one finding, `max_crop_n_demand` is per day in the
`_In` structs too (a tag, no result changed).

Not `distinct f64`: such a type doesn't mix with `f64` in Odin, so every
formula touching a boundary value would need casts - against the literal
port. Instead `component_check.py` gets a `unit` finding: an `_In` field
filled from a field with another `unit:` tag (mm vs m, kg ha-1 vs kg m-2).
Crop components now, the soil components after A and B.

## A. `soil_moisture.odin` (1477 lines) - done 2026-12-16

1. Group `Soil_Moisture`'s 49 fields with `using`: water balance,
   evapotranspiration, snow and frost (already components). Outputs' paths as
   in the crop's step 1. - done: `Soil_Water_Balance`, `Soil_Evapotranspiration`.
2. Evapotranspiration as a component (`soil_evapotranspiration.odin`):
   `reference_evapotranspiration`, `dual_kc_precomputation`,
   `evapotranspiration`, `texture_kr`, `get_deprivation_factor`, with
   `soil_evapotranspiration_impl.odin` (the swappable modules); an
   `Evapotranspiration_In` and its own state. It delivers the water taken per
   layer and the water balance applies it - identical only if the order of
   the operations stays, to check per loop. - done: the loop keeps the
   moisture the layer above is left with in a local (the same operations as
   `soil_moisture_take_evapotranspiration`, which then changes the layers and
   the surface water); `soil_reference_evapotranspiration` is a function;
   `evapotranspiration_cover` sets Kc and the coverage where the step did.
   Identical: suites, extra scenarios, plugin check (ET modules integrated and
   as drivers).
3. Soil moisture is the water balance: `soil_moisture_step` keeps the order
   snow, frost, infiltration, percolation/groundwater, ET, capillary rise;
   its 15 positional parameters become a `Soil_Moisture_In`. - done; the
   caller passed no irrigation (the C++ does), fixed after it.
4. `Soil_To_Crop` (point 1). - done: `Crop_Module.soil` replaces the
   `^Soil_Column`, a view of the layers and copies of the column's values,
   filled before each crop step (`soil_to_crop_of`, crop_to_soil.odin).
5. `component_check.py` learns the soil files. - done: SOIL_FILE_COMPONENT
   (Water_Balance, Evapotranspiration), fills found in monica_model.odin too;
   components.md has a soil section. A is done (2026-12-16).

## B. `soil_organic.odin` (1797 lines) - done 2026-12-16

1. (done) Group `Soil_Organic`'s fields by process: urea, decomposition and the
   AOM/SOM/SMB pools, volatilisation, nitrification, denitrification, N2O,
   NEP/NEE.
2. The N processes get `_In` structs instead of `^Soil_Organic`; MONICA's or
   STICS' nitrification/denitrification/N2O is a procedure chosen at setup
   (swappable like soil temperature) instead of `if`s. - done for
   nitrification, denitrification and N2O (`soil_nitrogen.odin`): the
   variant chosen by make_soil_organic, rates into their own state, applied
   to the layers by `soil_nitrification_apply`/`soil_denitrification_apply`
   or taken as the demands (rates mode). Identical: suites, Hohenfinow2 with
   STICS nit/denit/N2O, the rates mode and both. Urea hydrolysis and both
   NH3 volatilisations followed (`Urea_In`, `Volatilisation_In`,
   `Manure_Volatilisation_In`); identical in the same variants, also with
   urea fertiliser. The decomposition (MIT) stays `soil_organic_mit(so)`: it
   changes the pools soil organic owns; its NH4/NO3 change (mineralisation,
   immobilisation) goes into its state and `soil_decomposition_apply`
   applies it, like the others.
3. `soil_organic_add_organic_matter` (about 220 lines) to the management /
   residue side (`architecture.md` section 7). - done:
   `soil_organic_matter.odin`, `add_organic_matter` on the soil column and the
   day's additions (`Soil_Organic_Additions`, embedded in Soil_Organic);
   `soil_organic_add_organic_matter(_amount)` stay as the callers' entry.
4. (done) `Soil_Layer`'s fields grouped by owner (water, temperature,
   mineral N, organic pools, texture and hydraulics); `field_deps.py writers`
   shows a component writing into a group it doesn't own. `Soil_Layer` embeds
   `Soil_Layer_Properties`, `Soil_Layer_Water`, `Soil_Layer_Mineral_N` and
   `Soil_Layer_Organic` with `using` (temperature stays a single field);
   field access, struct literals and the output paths are unchanged.

## E. File names and packages

1. (done 2026-12-16) Every file of `core/` that belongs to the crop or the
   soil carries the prefix: `soil_snow`, `soil_frost`, `soil_organic_matter`,
   `soil_stics`, `soil_evapotranspiration_impl`, `crop_o3_impact`,
   `crop_photosynthesis_fvcb`, `crop_voc_common/_guenther/_jjv`. Without a
   prefix: the model level (`monica_model`, `mass_balance`, `intercropping`,
   `builtin_modules`, `module_paths`) and `et0` (crop and soil).
2. (done 2026-12-17, before 4.0 after all: `plan-packages.md`, which also
   put the research code - hourly FvCB/O3/VOC, STICS, intercropping - into
   packages of its own; the layout in `docs/architecture.md` section 1)
   `core/` as packages `core/soil`, `core/crop` and the model on
   top. In Odin a folder is a package and packages can't import each other in
   a cycle, so this is the compiler enforcing the boundaries, not only
   tidying. Needed first (`field_deps.py files src/monica/core`):
   - a shared base package: `Soil_Column`/`Soil_Layer`, `Crop_To_Soil`,
     `Soil_To_Crop`, `et0`;
   - the crop calls into the soil only through the model:
     `soil_organic_add_organic_matter` (residues, crop_module) and
     `n_uptake` (soil_transport; crop_module, crop_management);
   - `soil_to_crop_of` and `crop_to_soil` filled at the model level
     (crop_to_soil.odin uses `Crop_Module` and `Soil_Moisture`);
   - the module glue (`soil_evapotranspiration_impl`,
     `soil_temperature_impl`, which use `Monica_Model`) in the model package,
     soil moisture calling the ET through a procedure value;
   - every `core.X` outside (run, io, modules, plugins, drivers, tests)
     renamed to its package.

## Order

C (diagnostic, then checks), D, then A, B. A and B change nothing users see
and could also come after 4.0.
