# Intercropping

Two crops on one field at the same time - e.g. soybean sown into winter wheat
in April (relay intercropping). They compete for light (the taller crop shades
the smaller one) and, if wanted, share the soil water. MONICA simulates each
crop with a model of its own; the two models exchange what the other one needs
once a day.

## Using it

In format 2 the document's crop is the first one (its `rotation`/`rotations`
and `output`); `intercrops` lists the crop grown together with it, with its
own rotation(s) and output:

```jsonc
"rotation": [ ... winter wheat ... ],
"output": {"file": "./wheat.csv", "events": [ ... ]},
"intercrops": [
  {
    "rotation": [ ... soybean ... ],
    "output": {"file": "./soybean.csv", "events": [ ... ]}
  }
]
```

A complete example: [`format2/intercropping.jsonc`](format2/intercropping.jsonc).
Exactly one intercrop is possible (the light competition is between two crops); the
list leaves room for more. Each crop's output is written as its `output`
section says; `monica-run -o FILE` is the first crop's file.

The parameters are the crop module's (`parameters.crop_module.intercropping`,
the same for both crops):

| name | what |
|---|---|
| `use_intercropping` | the smaller crop's maximum height is reduced by `ph_reduction` while the other crop is taller |
| `use_sequential_water_use` | one soil: the first crop's run gets the rain, the second one's takes over its soil moisture (below) |
| `use_two_way_sync` | ... and the first one takes over the second one's moisture the next morning (default `true`) |
| `use_shared_water_use` | Odin only, off by default: one water balance for both crops instead (below); takes precedence over `use_sequential_water_use` |
| `k_t`, `k_s` | the light extinction coefficients of the taller and the smaller crop; required (> 0): their default 0 is an error, as they depend on the crop pair (Yu et al. 2024: 0.8 and 0.6 for winter wheat with soybean) |
| `ph_reduction` | the height reduction (0-1) |
| `use_auto_ph_reduction`, `dvs_ph_reduction` | the height reduction computed from the first crop's development when the second one is sown (default `true`) |

MONICA 3's files run as they are: crop.json's `cropRotation2`/`cropRotations2`
and sim.json's `output.events2` and `output.file-name2` become the intercrop -
as in MONICA 3 only with `CropParameters.intercropping.is_intercropping`
(`use_intercropping`) `true`.

`monica-run` writes the intercrop's output to its own file (its `output`
section's). The servers (`monica-zmq-server`, `monica-capnp-server`,
`monica-capnp-fbp-component`) reply with both crops' outputs in one JSON
object, `{"1": <the crop's output>, "2": <the intercrop's output>}` - the reply
of MONICA 3's zmq server for intercropping (MONICA 3's Cap'n Proto server and
FBP component didn't run intercropping). Without intercrops the reply is the
one output. `tests/zmq_intercropping_client.py` and
`tests/capnp/fbp_harness.py --request` check it.

## How it works

`run_monica_ic` (`src/monica/run/run_monica.odin`) runs the two crops as two
ordinary single-crop runs (`run_monica`), each in its own thread, and links
them (`src/monica/core/intercropping/intercropping.odin`). The runs don't know each other;
they only meet at the exchange points:

1. **The crops, once a day.** Right after the crop's canopy growth (height and
   LAI of today), each run sends its crop's height and LAI and waits for the
   other's of the same day - a rendezvous, so the results don't depend on how
   the threads are scheduled. A run without a crop that day (none sown,
   harvested) sends "no crop" before its soil step. With both crops' heights
   and LAIs, photosynthesis splits the light: the taller crop's upper part
   alone (F_t1), its lower part sharing the light with the smaller crop (F_t2,
   F_s) - the C++'s formulas (`crop_photosynthesis.odin`, `Interception`).
2. **The soil moisture** (`use_sequential_water_use`). The first crop's run
   steps its soil with the day's rain; the second one gets no rain and takes
   over the first one's soil moisture of the day, right after the exchange
   (the first run needs nothing more from it that day, so it can wait there);
   with `use_two_way_sync` the first run takes over the second one's moisture
   at the start of the next day. One soil, as in MONICA 3; the crop steps run
   in parallel, the soil steps one after the other.
2b. **Shared water use** (`use_shared_water_use`, Odin only). Both runs'
   soils start the day with the same water, so both crops compute their
   transpiration from the same moisture. The second run sends its crop's
   transpiration per layer at the start of its soil step; the first run's
   soil moisture step takes both crops' as committed claims
   (`soil_water_apply`, the rates path of `use_water_as_rates`): if together
   they exceed the water above the minimum moisture in a layer, both are cut
   by the same factor. The first run then sends the moisture, the water
   fluxes, the recharge and the second crop's actual transpiration; the
   second run takes them over after its own soil moisture step (whose result
   is replaced), before its N processes, so its nitrate moves with the same
   water. One water step a day instead of two. The canopy side stays the
   first crop's: interception and soil evaporation are computed with its
   crop (the second run gets no rain, as with sequential water use), and
   water the second run's worksteps add (irrigation) is lost. Deterministic:
   the same results however the threads are scheduled.
3. **The automatic height reduction**: the first run sends its crop's
   temperature sums at the start of the day; on the second crop's first day
   its run computes the reduction (MONICA 3's formula) and sends it back with
   the next exchange.

Why threads: without them, `crop_module_step` and `monica_model_step` would
have to be split at every exchange point, and the run loop would drive both
models step by step - the run loop would know both models again (MONICA 3's
doubled code), and every new exchange point would split the steps further.
With threads the model code stays linear, and an exchange is a procedure
call that waits for the other run.

A waiting run spins for a moment before it sleeps (`IC_SPIN`): the other run
is mostly only microseconds away. `sim-min-ic` (7 years, both crops) takes
about 120 ms - the C++'s sequential variant 170 ms, one crop alone 80 ms.

## Compared with MONICA 3

MONICA 3 had two variants: a **sequential** one, used, in which one loop
stepped both models one after the other (with the whole setup of the run
loop twice), and a **Cap'n Proto** one, in which the two models were separate
processes exchanging over Cap'n Proto at the exchange points - too slow to use.
MONICA 4 does what the Cap'n Proto variant did, in memory: two unchanged runs,
the exchange points the only places that know about intercropping.

The results are close to the sequential variant's, not identical
(`hohenfinow2/sim-min-ic`, `tests/check_intercropping.py`; CI compares them
with tolerances):

- winter wheat (the first, taller crop): yields within 3% in every season;
- soybean (sown into it): mostly within 10%; in a dry spring (1995) it emerges
  4 days earlier (+25% yield), because a slightly different top-soil moisture
  moves its emergence (a threshold) by days.

Where they differ, and why:

- **Same day.** In MONICA 3 the first crop saw the second one's height and LAI
  of yesterday (the second one wasn't stepped yet), the second one the first
  one's of today. Here both see the other one's of today.
- **The harvest day.** MONICA 3's second crop was still shaded by the first one
  on the day it was harvested; here the harvested crop is gone that day (as in
  the Cap'n Proto variant). Without the water coupling this is the only
  difference that matters: soybean then grows a day earlier after the wheat
  harvest, its biomass 2-3% higher (1992: 8%).
- **The moisture of the second crop's morning.** MONICA 3 gave the second crop
  the first one's moisture of the day before its whole step. Here it takes it
  over after the exchange, so the part of its crop step before (the oxygen
  deficiency, the emergence's moisture control) sees the moisture of the
  morning.
- **Equal heights.** MONICA 3 took both crops for the taller one; here the
  second crop is the smaller one.
- **The automatic height reduction** reaches the first crop a day later - which
  changes nothing: on the second crop's sowing day its height is 0, where no
  reduction applies.

## Sequential and shared water use compared

On `hohenfinow2/sim-min-ic` (7 years) the sequential water use takes water
from the one soil twice a day: the second run's soil step runs the
percolation and the soil evaporation again on the soil the first one has
already stepped. Over the 7 years the soil evaporation adds up to 847 mm
(first run) + 1359 mm (second run), the evapotranspiration to 3624 mm for
3502 mm of rain, and the recharge to 8 mm. With shared water use: 3257 mm
evapotranspiration, 344 mm recharge, and a topsoil about 0.04 m3 m-3
wetter. The yields change accordingly: winter wheat +5 % ... +130 % per
season, soybean, which almost fails in four of six seasons with the
sequential water use, 0.5-3 t ha-1. The water balance check
(`MONICA_BALANCE_CHECKS`) holds on both runs.

## Tests

- `tests/intercropping_test.odin`: the link with two threads and no model (the
  days paired, a side that stops, the moisture hand-over, the shared water
  hand-overs), the light
  interception adding up, the height reduction formula;
- `tests/check_intercropping.py`: `sim-min-ic` against the C++ per season, with
  tolerances (CI, `compare` job);
- every other simulation of the suites is unchanged, byte for byte: without
  intercrops no run has a link, and every exchange point is a branch not taken.
