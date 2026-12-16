# Mass balances per component

Every day, each soil component's balance is checked: the change of what it
stores against what went in and out (`src/monica/core/mass_balance.odin`,
`plan-code-structure.md` C). The checks are built in only on request and
change no result:

    pixi run check-balances      # the suites with the checks; CI runs it on Linux

That builds `build/monica-run-balance` (`odinw.py build monica-run
--balance-checks`, i.e. `-define:MONICA_BALANCE_CHECKS=true`) and runs the
suites with it. A residual above 1e-6 (mm, kg N ha-1, kg C ha-1; rounding
is about 1e-12) stops the run with the day's terms. With
`-define:MONICA_BALANCE_WARN_ONLY=true` the residuals are only logged, for
looking into one.

## What is checked

| Balance | Bracket | Stored | In | Out |
|---|---|---|---|---|
| water [mm] | soil moisture | layers, surface water | what the snow component passes on, capillary rise, the 0.01 minimum moisture after ET, the groundwater (net, with a table within 10 m) | runoff, evaporation (soil, surface water), transpiration (with shared water use also the other crop's), drainage out of the bottom layer (without a groundwater table) |
| N [kg N ha-1] | soil organic | mineral N (urea, NH4, NO2, NO3), organic N (SOM, SMB, AOM) | | NH3, denitrification |
| N [kg N ha-1] | soil transport | mineral N | deposition, NO3 added to keep it >= 0 | crop uptake, NO3 out of the bottom layer |
| C [kg C ha-1] | soil organic | SOM, SMB, AOM | (see C below) | decomposer respiration |

With `use_mineral_n_as_rates` soil organic and transport are one bracket.
Not checked: the evapotranspiration modules (their terms aren't known to
MONICA), the crop, and what happens between the components (worksteps,
harvest, incorporation, tillage).

Diagnostic values added for this, no C++ counterpart:
`Soil_Moisture.capillary_rise_added`, `.minimum_moisture_added` and
`.groundwater_inflow` (water the model adds or takes),
`Soil_Transport.n_out_at_bottom` (the NO3 leaving the bottom layer),
`.no3_clamp_added` (NO3 the model adds) and `Soil_Organic.c_not_conserved`
(below).

## Findings

Found with the checks on the hohenfinow2, muencheberg_v140 and
microlysimeter suites and the example documents (2026-12-16). All of them are
the same in the C++ MONICA 3. None is changed: each fix changes results
(`docs/open-issues.md` section 4).

**Snow: only a depth.** `calc_potential_infiltration`
(`soil_snow.odin`) returns the day's precipitation and sets the snow's
release into a field the caller then overwrites with it. So the soil gets
the precipitation on the day it falls, even as snow, while the snowpack
stores it too; when the snowpack's depth falls below 0.01 mm its water is set
to 0 (`calc_snow_depth`). Over Hohenfinow2's 1991-1997 the snowpack created
139 mm and lost 124 mm that way. The snow acts as a depth only (soil
temperature, frost, the crop); the soil's water balance closes without it.

**Leaching depth above the bottom.** Soil transport moves NO3 out of the
bottom layer with `flux_at_lower_boundary` - the water flux soil moisture
takes at the leaching depth - not with the drainage out of the bottom layer.
`leaching_at_boundary` (the output) is the NO3 crossing the leaching depth.
Both are the column's real loss only if the leaching depth is its bottom
(Hohenfinow2, muencheberg_v140: 2 m). The microlysimeters set 0.2 m in a
column MONICA fills to 2 m: there the reported leaching includes N that stays
in the column, and NO3 leaves the bottom with the water flux at 0.2 m. The N
check uses the NO3 actually leaving the bottom layer (`n_out_at_bottom`).

**C created and lost by the decomposition** (`soil_organic_mit`), summed up in
`c_not_conserved`, which the C check accounts for:

- `smb_fast_delta` recycles the death of both SMB pools with
  `part_smb_slow_to_som_fast`; the respiration, correctly, the fast pool's
  with `part_smb_fast_to_som_fast`. With the general parameters (0.61, 0.66)
  that creates `0.43 * 0.05 * smb_fast_death` every day: about 12 kg C ha-1
  per year (716 kg C ha-1 in a 61-year muencheberg_v140 run).
- When N limits the decomposition (immobilisation), SOM pools with a high C/N
  get no change (`som_*_delta = 0`), but SMB and the respiration still count
  their decomposition, and the SMB deaths' C meant for SOM fast is dropped. In
  3 of the 48 muencheberg_v140 runs, up to 0.16 kg C ha-1 lost a day on a few
  days.
- The clamps against negative pools set the change to `+pool` instead of
  `-pool` (`som_slow`, `som_fast`; `smb_slow`, `smb_fast` in the N-limited
  branch) - a sign error, not reached in the suites.
- An AOM pool passes `part_aom_slow_to_smb_slow + part_aom_slow_to_smb_fast`
  of its decomposition on; `crop-residues/wheat_aom.json` has 0.3 + 0.3.
  Not used in the suites.

**Water the model adds.** Capillary rise (from groundwater) is a real
inflow; the minimum moisture of 0.01 m3 m-3 after evapotranspiration adds
water when evaporation would dry a layer further.

**The groundwater.** With a groundwater table within 10 m
(`MaxGroundwaterDepth`/`MinGroundwaterDepth`, general/environment.json; the
suites' is deeper) the percolation is MONICA's groundwater variant, which
isn't a flow model: the layers at and below the table are set to saturation,
what percolates into the table goes to the groundwater (also the top layer's
when the table is at layer 0 or 1, in the infiltration), the table layer
loses the groundwater discharge, and what the replenishment can't place in
the top layer goes back. `groundwater_inflow` is the net of these, counted
where it happens (the water in transit between two layers only once, when it
has really left a layer); `water_flux_below` isn't kept up to date in this
variant and isn't used then. Checked with tables at 0.2-0.4, 0.5-1.0,
1.2-1.6, 2.5-3.5 and 6-9.5 m on Hohenfinow2, with `use_water_as_rates` off and
on.

**NO3 the transport adds.** After the transport a layer's NO3 is
`max(0, no3_aqueous * moisture)`: the explicit scheme can overshoot below 0
with large water fluxes, and the clamp then adds NO3. In the suites this
doesn't happen; with a groundwater table within 1 m it does (Hohenfinow2,
0.2-0.4 m: 1.2 kg N ha-1 on one day). Counted as `no3_clamp_added`.
