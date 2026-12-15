# Plan: intercropping with two MONICA instances in two threads

Goal: bring back the intercropping of the C++ MONICA 3 (two crops on one field,
competing for light and optionally sharing the soil water) without doubling the
setup in `run_monica` as the C++ `runMonicaIC` did. Two unchanged single-model
runs in two threads, communicating only at the exchange points (like the Cap'n
Proto variant), but as fast as the sequential variant.

Written 2026-12-14 on main-next (9a0324cc). Implemented 2026-12-15 on the
branch `intercropping`, as below with the answers to the open questions (the
hand-over of 6; format 2's general `intercrops`; no Cap'n Proto variant) -
what it became and how close it is to the C++: `docs/intercropping.md`. Not
byte-identical to the C++ sequential variant by design, but close enough.

## What the C++ does

Two variants (`run-monica.cpp`, `crop-module.cpp`, `monica-model.cpp`):

1. **Sequential (`isSyncIC`), the one in use.** `runMonicaIC` creates `monica`
   and `monica2`; rotations, CM iterators, daily functions, stores and
   `findNextCultivationMethod2` all exist twice. Each day
   `monica->step()` then `monica2->step()`. The coupling:
   - **Height/LAI:** `setOtherCropHeightAndLAIt` before each step, so `monica`
     sees `monica2`'s values of *yesterday*, `monica2` those of `monica` of
     *today* - the time dependency of this variant.
   - **Water (`sequential_water_use`, `two_way_sync`):** `monica2` gets
     precipitation 0, takes over `monica`'s end-of-day soil moisture before its
     step; the next morning `monica` takes over `monica2`'s.
   - **`auto_PHredux`:** on `monica2`'s sowing day the run loop computes
     `phRedux` from `monica`'s temperature sums and writes it into both models'
     crop parameters.
2. **Cap'n Proto (`isAsync`), too slow, never used.** Each instance runs the
   normal single loop; the models only talk at the exchange points:
   `icSendRcv` in the crop step (height or no-crop, at dev stage 0 and > 0),
   the no-crop branch in `MonicaModel::step`, and the LAI exchange inside
   `fc_CropPhotosynthesis` (the smaller crop sends `LAI_s`, the taller `LAI_t2`).
   No water coupling.

**The Odin port today:** the parameters are read (`site_sim_parameters.odin`),
`Crop_Intercropping` exists, `crop_module_ic_send_rcv` is a no-op stub,
photosynthesis dropped the intercropping branch and inlined its `code` lambda.
`hohenfinow2/sim-min-ic` (winter wheat + soybean, `sequential_water_use` and
`two_way_sync` on) is in `versions.json`'s ignore list for the C++ comparison.

## Approach

### 1. Two threads, each the unchanged `run_monica`

A new `run_monica_ic(env) -> (Output, Output)` builds side B's env view
(`cropRotation2`/`cropRotations2`, `events2`; climate and parameters shared,
read-only), starts two threads (`core:thread`), each running the normal
single-model `run_monica` with a link in the model, and joins them. No
duplicated run loop. The only side-specific detail in the loop: side B gets
precipitation 0 with `sequential_water_use`.

### 2. The link: a rendezvous, not a queue

`Ic_Link`: two slots, mutex, condition variable.
`ic_exchange(link, side, msg) -> other_msg` writes its slot, waits until the
partner has written its slot, reads it. Fixed pairing, so the results are
**deterministic** regardless of thread scheduling. A `closed` flag: if one side
stops (error, early return), the other gets "no crop" instead of hanging. Each
message carries the day; a mismatch is an error, not a deadlock.

### 3. One exchange per day (instead of two)

Right after `canopy_growth` in `crop_module_step`, where height and LAI of
today are both updated. Each side calls it exactly once a day:

- growing crop: after `canopy_growth`,
- crop at dev stage 0: where the stub is now,
- no crop: in `monica_model_step`'s else branch (as the Cap'n Proto `noCrop`).

Message: `{day, has_crop, height, lai}` (+ the `auto_PHredux` data, see 5).
With today's height and LAI of both crops each side computes the light split
itself: `LAI_t2 = max(0.001, phr * LAI_t)` comes out the same on both sides
(`phr` is symmetric), so the second (LAI) exchange of the Cap'n Proto variant
is not needed. `max_crop_height` keeps using the other crop's height of
yesterday, as both C++ variants do.

### 4. Photosynthesis

Bring back the C++ intercropping branch (`crop-module.cpp` ~2580-2690). The
inlined `code` body becomes a procedure again, taking an interception
descriptor (single crop | F_t1 | F_s | F_t2, with k_s, k_t, the partner's LAI,
1 - F_t1) - a small struct and a switch, since Odin procs don't capture. The
biggest change; review it against the C++ most carefully.

### 5. `auto_PHredux`

The current `ph_reduction` becomes state in `Crop_Intercropping`, not a write
into the parameters (both threads share `env.params` - that would be a data
race). Side A also sends the temperature sums the formula needs; side B
computes the value on its sowing day and sends it back with the next exchange;
A takes it over one exchange later. No effect: on the sowing day the new crop's
height is <= 0, so neither use of `phRedux` applies.

### 6. Water (`sequential_water_use` + `two_way_sync`)

Keep the shared soil with two more hand-overs, between crop step and soil step:

- A: take over B's moisture of yesterday -> crop step (exchange) -> soil step
  -> send its moisture
- B: crop step (exchange) -> take over A's moisture -> soil step -> send its
  moisture

The crop steps run in parallel, the soil steps alternate; the water balance
stays one shared soil as in the C++. Difference: B's water uptake is computed
from its moisture of the morning, not from A's end of day. Without
`sequential_water_use` the two soils are independent (as the Cap'n Proto
variant).

### 7. Inputs and outputs

- Format 1: `cropRotation2`, `cropRotations2`, `events2` are already passed on
  by `create_env_json.odin`; `Env` needs the fields.
- monica-run writes `file-name2` as the C++ did.
- Format 2: open (question 2).
- Servers (zmq, capnp, FBP): both crops' outputs as `{"1": ..., "2": ...}`,
  the C++ zmq server's reply for intercropping.

## Expected differences from the C++ sequential variant

- A sees B's values of today, not yesterday (the intended fix).
- B's water uptake from the morning's moisture.
- `max(0.001, ...)` on the receiving side.
- Equal heights: the C++ treats both crops as "taller"; here A is the taller.

`sim-min-ic` is compared against `build/results-cpp/hohenfinow2/sim-min-ic`
with tolerances (yield, AbBiom, LAI, Mois curves, both outputs), not byte for
byte. All other suites stay **byte-identical**: without a link every new hook
is a branch never taken.

## Rejected: splitting the step instead of threads

Without threads, `crop_module_step` and `monica_model_step` could be split at
the exchange point and the run loop drive both models in lockstep. But then the
run loop knows both models again - the doubling this plan removes - and every
new exchange point (water) splits the step further. With threads the model code
stays linear and an exchange is a function call waiting for the partner.

## To check before starting

- Globals touched during a run: plugin loading (`pl.load_from_env`), the lazy
  `g_builtin_outputs`, whether the climate `Data_Accessor` is really read-only.
  Soil tables (locked) and output definitions (thread-local) are fine already.
- Allocators: one arena per side, living until its output is written.
- Overhead: about one wake-up per day and side; measure it, add a short spin
  before blocking if it shows.

## Steps

1. Link and protocol, with a protocol test using two dummy threads (no model).
2. Photosynthesis refactor, single-crop path only - all suites byte-identical.
3. Exchange points, intercropping branch, `run_monica_ic`; soils independent.
   Compare `sim-min-ic` without water coupling.
4. Water hand-overs and `auto_PHredux`; tolerance comparison; `sim-min-ic` from
   `ignore` to a tolerance comparison.
5. Format 2 keys, docs (`docs/open-issues.md` §5, `docs/format2/reference.md`),
   server refusal.

## Open questions

1. **Water:** is the hand-over of 6 close enough to the sequential water use,
   or should B's crop wait for A's whole day (closer to the C++, but nearly
   sequential again)?
2. **Format 2:** how to describe the second crop - e.g. `rotation2`/`rotations2`
   + `output.events2`, or a general `intercrops: [{rotation, events}]` leaving
   room for more than two crops?
3. **Cap'n Proto variant (`reader_sr`/`writer_sr`):** drop it for good? The link
   could get a Cap'n Proto implementation behind the same `ic_exchange` later,
   but not now.
