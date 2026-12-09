# Diagnosis: why 40 x 5 cm differs from 20 x 10 cm (2026-12-09)

After the depth-based fixes (water uptake, groundwater, evaporation depth, ...),
Hohenfinow2 1991-1997 still gives different yields with 5 cm layers. Two causes
were suspected: the per-layer soil evaporation and the root zone rounded to
whole layers. This branch tries both - and a third found on the way - as
compile-time switches that make the 5 cm run behave like 10 cm in one respect
each; with 10 cm layers each switch changes nothing (checked: identical output).

## The switches (diagnostic only, not meant to be merged)

| define | file | what the 5 cm run does |
|---|---|---|
| `EXP_ROOT` | `crop_root_system.odin` | rooted layers and root zone rounded to whole 10 cm |
| `EXP_EVAP` | `soil_moisture.odin` | `e_reducer_1` from the moisture of the layer's 10 cm block, `e_reducer_3` compares 10 cm blocks |
| `EXP_EMERGE` | `crop_phenology.odin` | emergence from the mean temperature, moisture, FC and PWP of the top 10 cm (the code comment says "the first 10 cm") |

Build one with e.g. `pixi run python tools/odinw.py build monica-run -- -define:EXP_ROOT=true`
(from `odin/`), then run `doc10.jsonc` / `doc5.jsonc` (the format 2 example with
20 x 10 cm / 40 x 5 cm; `diag*.jsonc`: other outputs, moisture by depth) with
`MONICA_PARAMETERS` set. `cmp.py A.csv B.csv ...` compares yields and sums,
`stages.py` the stage dates, `columns.py COLS "FROM~TO" A.csv B.csv` daily columns.

## Results

Yields [kg DM ha-1], soil evaporation over the 7 years [mm]:

| run | rye | maize | potato | spring barley | evaporation |
|---|---|---|---|---|---|
| 10 cm | 3402 | 1110 | 9025 | 5056 | 1496 |
| 5 cm | 3790 (+11 %) | 1308 (+18 %) | 9635 (+7 %) | 5298 (+5 %) | 1428 |
| 5 cm, ROOT | 3878 | 1308 | 9731 | 5119 | 1429 |
| 5 cm, EVAP | 214 | 1347 | 9264 | 5193 | 1493 |
| 5 cm, EMERGE | 3772 | 1362 | 9988 | 5209 | 1420 |
| 5 cm, all three | 190 | 1359 | 9147 | 5275 | 1490 |

Stage dates: at 5 cm emergence is 2-8 days earlier for rye, maize and potato,
4-5 days later for spring barley and rape; the later stages follow.

## What it shows

**Maize: evaporation and roots in the same top layer - a resolution effect.**
Early June 1993, 10 cm layers: evaporation (2.2-2.9 mm d-1) empties the top
10 cm to θ 0.065, below the wilting point (0.089); 10-20 cm was already below it
before sowing; the young maize (roots to 20 cm) has no transpiration for days
(TraDef 0 on June 10). 5 cm layers: the top 5 cm dries first and then limits
evaporation itself (1.1-1.6 mm d-1, a dry crust), 5-10 cm keeps water for the
roots (TraDef >= 0.68). Early leaf growth is close to exponential: the 10 cm
maize keeps ~20 % less leaf area all season. EVAP matches the total evaporation
but not this split within the top 10 cm. 5 cm is arguably the more physical
result here.

**Rye: a sharp threshold.** Before emergence the temperature sum only grows on
days when the top layer's moisture lies between PWP + 20 % of the plant-available
water (~0.12) and field capacity (0.234, Sl2). In winter the topsoil hovers right
at field capacity (0.22-0.24); a difference of 0.005 decides on how many days the
rye develops, and the emergence date moves by weeks. The 5 cm topsoil is
slightly wetter (mean 0-10 cm Feb-Apr 0.237 vs 0.230); with EVAP slightly wetter
still - the rye emerges in April and is harvested before ripening (214). The
topsoil temperatures hardly differ (4.06 vs 4.04 °C on average).

**Root zone:** rounding to 10 cm brings rye's water stress back (TraDef 0.923 vs
0.925 at 10 cm) and helps spring barley, but rye's yield doesn't follow.

## Conclusion

Local fixes can't make 5 cm equal 10 cm: threshold rules amplify small
resolution differences - the emergence window up to field capacity,
`e_reducer_3` jumping between 0.1 and 1, the wilting point where evaporation
and roots compete. Forcing 5 cm to behave like 10 cm would mean coarsening it.
Questions for the scientists (`open-issues.md`): which fits measured data
better (topsoil moisture, emergence dates), and whether the threshold rules
should become gradual (an emergence moisture window without the hard FC limit,
a continuous `e_reducer_3`).
