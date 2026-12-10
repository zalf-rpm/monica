# Open issues (temporary, updated 2026-12-10)

A list to check back on. Points 1 and 2 wait for the scientists; points 3-5
are ours.

## 1. Waiting for Claas (model questions)

- **Bare-soil evaporation by soil texture** (Amazirh et al. 2021, texture-based Kr
  in the FAO dual Kc; doi:10.1016/j.agwat.2021.106827, cited in
  `kc-evaporation-options.md`). Five questions went to him
  on 2026-12-07:

  **Status 2026-12-08:** implemented as switches (Odin, defaults = today):
  `dual_kc_without_crop`, `texture_kr`, `hermes_reducer_with_dual_kc`; the KA5
  REW bug fixed (Odin and the C++ master); sand/clay missing: the FAO Kr. Runs
  and analysis: `kc-evaporation-options.md`.

  - Would evaporation be reduced twice, together with the HERMES factor?
    (`odin/monica/core/soil_moisture.odin`: Kr in `dual_kc_precomputation`,
    and `get_e_reducer_1` in the per-layer evaporation loop)

    Only with the dual Kc (`dual_kc_method` on and a crop emerged, `:1119`) is
    soil evaporation reduced in two steps:

    1. **FAO Kr** in `dual_kc_precomputation` (`:906-968`): the top layer's
       depletion `de = 1000 * (fc0 - θ0) * ze` (`ze = 0.1` m), with TEW/REW
       `kr = (tew - de) / (tew - rew)` once `de > rew` (`:936-945`);
       `ke = kr * (kc_max - kcb)`, `e_pot_dual_kc = et0 * ke` (`:962-968`).
       The potential soil evaporation is already reduced for a dry topsoil.
       This Kr is what Amazirh bases on texture.
    2. **The HERMES factors** in the per-layer loop (`:1136-1174`):
       `e_reducer = e_reducer_1 * e_reducer_2 * e_reducer_3` (`:1169`),
       `evaporation[i] = e_reducer * e_pot_dual_kc` (`:1174`).
       - `e_reducer_1` (`get_e_reducer_1`, `:1310`, HERMES branch `:1363`) is
         the second dryness reduction, from the layer's relative evaporable
         water `(θ - 0.33 pwp) / (fc - 0.33 pwp)`: 1 to 0.9 above 0.33, steeply
         to 0.275 down to 0.22, near 0 below.
       - `e_reducer_2` (`get_deprivation_factor`) spreads evaporation over the
         evaporation depth (the shares add up to 1) - not a dryness factor.
       - `e_reducer_3`: 0.1 if a layer is drier than the one above.

    Kr and `e_reducer_1` both say "dry soil evaporates less". Example: topsoil
    at relative water 0.25 gives `e_reducer_1 ≈ 0.45`; with Kr ≈ 0.4 that day,
    about 0.18 is left instead of about 0.4 with either one alone. A texture Kr
    would still be multiplied by the HERMES curve.

    On bare soil (`:1208`) and before emergence the dual Kc isn't used at all:
    only `Kc * e_reducer_1 * ...` - so Amazirh's Kr (about bare soil!) would
    have no effect there today.

    Possible decisions: (1) with the dual Kc, `e_reducer_1 = 1` (Kr limits by
    dryness, HERMES only spreads over depth); (2) keep `e_reducer_1`, drop Kr
    (texture into the HERMES curve); (3) keep both on purpose (calibrated).
    And: the texture Kr on bare soil too.
  - Its scope (bare soil only, or also the dual Kc with a crop?).
  - The default.
  - The KA5 REW case bug (the texture cases never match; REW always comes
    from the FC0 formula).
  - What to do when sand and clay are missing.
  - Also: should `kc_factor_without_crop` (soil moisture) and
    `kc_factor_before_emergence` (site) be one parameter?
- **Transplant efficiency:** dividing the total root effectivity by an
  efficiency below 1 raises the planned water uptake by 1/eff (also in the C++,
  crop-module.cpp; not changed).
- **From the 40 x 5 cm check:**
  - The diffusive N uptake is summed without the layer thickness.
  - The per-layer N uptake caps.
  - The dual Kc takes its 10 cm from the top layer only (`ze = 0.1`, but the
    moisture of layer 0, which is 5 cm at 5 cm layers).
  - The units of the NH4 cap.

## 2. 5 cm vs 10 cm layers - a question for the scientists

Hohenfinow2 1991-1997 at 40 x 5 cm still differs from 20 x 10 cm: rye +11 %,
silage maize +18 %, potato +7 %, spring barley +5 %, soil evaporation -4.5 %.
The diagnosis (2026-12-09, branch `experiment-5cm-diagnosis`,
`experiments/5cm-diagnosis/RESULTS.md`) tried the two suspected causes - the
per-layer evaporation, the root zone rounded to layers - and the emergence's
top layer as switches that make 5 cm behave like 10 cm: they don't remove the
differences, the causes are resolution effects amplified by threshold rules:

- **Maize:** with 10 cm layers evaporation and the young crop's roots draw on
  the same top layer; evaporation empties it below the wilting point and the
  maize has no transpiration for days (June 1993), ~20 % less leaf area all
  season. With 5 cm the top 5 cm dries first and limits evaporation itself (a
  dry crust), 5-10 cm keeps water for the roots - arguably the more physical
  result.
- **Rye:** before emergence the temperature sum only grows while the top layer's
  moisture is below field capacity (and above PWP + 20 % of the available
  water). In winter the topsoil hovers at field capacity; 0.005 m3 m-3 more
  water (5 cm) moves the emergence by weeks.
- **Root zone:** rounding it to 10 cm brings back rye's water stress but not its
  yield.

Questions: which layer size fits measured data better (topsoil moisture,
emergence dates)? Should the threshold rules become gradual (the emergence
moisture window without the hard FC limit, a continuous `e_reducer_3`)?

## 3. Ours: format 2 and monica-run

- **Booleans: one naming rule.** Proposal in `plan-booleans.md`: model
  switches `use_...`, properties `is_...`, options of actions and files
  without a prefix. No negative names (`disable_daily_root_biomass_to_soil`
  becomes `use_daily_root_biomass_to_soil`). The current names stay readable.
  Waiting for the decision.
- **Named outputs instead of the legacy output procedures.** Today an output
  name is either an alias (125 of the C++'s 181 names: a path plus rounding,
  `monica/io/output_paths.odin`) or a computed one (56 procedures,
  `monica/io/build_output.odin`). A column can already name any value by path
  with a `calc`. Idea: an output *definition* is such a column with a name
  (`{"path": ..., "calc": ..., "unit": ..., "round": ...}`), and a column may
  use the name.
  - Built-in definitions: a JSON file embedded in the binary (as the soil
    tables), replacing the alias table. It also replaces those computed
    outputs that a `calc` over paths can express.
  - Definitions in a document, e.g. in the library section, so a file of
    readable names can be shared and included. That cleans up the
    inconsistent C++ names without breaking them: the old names stay as the
    built-in set.
  - What a path can't express (dates, the crop's name, the yield
    procedures, the organ-count guard, the organic-layer clamp) becomes
    derived values with a path of their own, e.g. `crop.primary_yield`. No
    name tables in code then.
  - Needs: the lookup order (document, then built-in, then path), maybe more
    calc operations, and byte-identical results for the old names.
- **Clean up monica-run's command line.** Old and new options are mixed:
  - Single-dash long options (`-sd`, `-ed`, `-op`).
  - The old three-file options (`-c`, `-s`, `-w`).
  - `-o`/`-op` next to `output.file`.
  - `-m` (kept until this cleanup).
  - Modes as flags: `--convert`, `--resolved`, `--schema`, `--reference`,
    `--convert-parameters`.
  - Environment variables as switches (`MONICA_MINERAL_N_AS_RATES`).

  Possibly subcommands (`monica-run convert ...`) and the same style for the
  servers' options. Old options kept with a warning until MONICA 4.0.
- **Performance (low priority):** local slices in the hot per-layer loops
  (`PERFORMANCE.md` O7), a few percent at most. Wanted, but first as a diff to
  judge whether the code gets harder to read.

## 4. Ours: release

- **Odin becomes the default branch**, maybe the week of 2026-12-14. The plan:
  `plan-main-switch.md` in the C++ repo (committed on master, 42933eb9).
  `.github/workflows/release.yml` can only be started by hand once it is on
  the default branch. When the Odin MONICA replaces the C++ one, it gets the
  tag trigger and `on-tag.yml` loses its Windows job.
- **monica-parameters `format2`**: reconverted 2026-12-10 so that values keep
  their units (`[0.002, "d-1"]`, documentation) and the descriptions (a third
  element) are dropped. The suite gives identical results.

## 5. Housekeeping

Branches on GitHub kept for reference:
- `water-uptake-10cm-blocks` (option 1)
- `experiment-static-soil-temperature` (fixed-size arrays, `PERFORMANCE.md` O7)
- `experiment-5cm-diagnosis` (point 2)

## Done since 2026-12-08 (for reference)

- **Servers:** they read format 2 natively, with content hashes,
  `zalfmas_common`'s `monica_format2`, and climate and soil from Cap'n Proto
  sturdy refs (2026-12-09).
- **Linux release:** standalone binaries on Linux (glibc 2.28+, libzmq linked
  in), release packages for Linux and Windows (`tools/package.py`,
  `release.yml`), and format 2 examples in `installer/format2/`.
- **monica-parameters:** branch `format2` (worktree
  `~/GitHub/monica-parameters-format2`).
- **Defaults:** the structs' defaults are `monica-parameters/general/*.json`,
  checked by a test against the pinned parameters. A left-out set reads
  nothing.
- **Soil tables:** the three are built into the binary; a file in
  `${MONICA_PARAMETERS}/soil/` overrides.
- **Housekeeping:** the Amazirh paper is cited by DOI (not open access, not in the repo); the C++ repo's run
  leftovers are deleted.
