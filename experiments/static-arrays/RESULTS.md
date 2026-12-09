# Experiment: fixed-size per-layer arrays (soil temperature), 2026-12-09

Question: would fixed-size soil arrays (e.g. `[60]f64` plus the number of
layers in use) make MONICA faster than today's `[dynamic]f64`?

## Variants (branch `experiment-static-soil-temperature`)

- **base**: today's code (`simplify_copilot` 5d30e304).
- **A** (commit ec903603): the 14 per-layer arrays of `Soil_Temperature` as
  `[MAX_SOIL_LAYERS + 3]f64` (MAX_SOIL_LAYERS = 60), the loops unchanged.
- **C** (commit 0ad0b2a0): dynamic arrays as before, but `soil_temperature_step`
  takes slices of them once (`solution := st.solution[:n]`, ...) and loops over
  those.

## Results

Linux x86-64, `-o:speed`.

`soil_temperature_step` alone (`bench_soil_temperature.odin`: 2 million steps,
best of 5; compiled against each tree with `-collection:monica=<tree>/odin/monica`):

| layers | base | A (fixed) | C (local slices) | base, `-no-bounds-check` |
|---|---|---|---|---|
| 20 | 635 ns | 377 ns | 363 ns | 358 ns |
| 40 | 1220 ns | 756-814 ns | 716-725 ns | 652 ns |
| 60 | 1800 ns | 1110 ns | 1067 ns | 984 ns |

The checksums (the sum of the layer temperatures) are identical in all variants.

Whole runs: Hohenfinow2 1991-1997 (format 2 example, only `Date` as daily output),
median of 15 alternating runs:

| layers | base | A | base, `-no-bounds-check` |
|---|---|---|---|
| 20 x 10 cm | 59 ms | 58 ms | 57 ms |
| 40 x 5 cm | 85 ms | 83 ms | 78 ms |

The test suite with A: identical with the C++ (65 output files).

## What it shows

- The step got 40 % faster, but **not because the arrays are fixed-size**:
  without bounds checks base is as fast as A, and C (still dynamic arrays)
  is as fast as A. With `st.solution[i]` on a `[dynamic]` field, the
  compiler reloads the array's pointer and length from memory at every
  access (a store through another pointer could have changed them) and
  checks the index against that length. A fixed array is checked against a
  constant; a local slice keeps pointer and length in registers. Either way
  the reloads go.
- **For a whole run it hardly matters**: soil temperature is ~3 % of a day
  (~0.6 of ~20 us); even all bounds checks off saves only 3 % (20 layers) to
  8 % (40 layers) of a 7-year run. The day's time is mostly elsewhere
  (`cr_math` exp/pow/log, the per-layer pF and organic-matter work).
- **Odin's array arithmetic** (`a + b` on `[N]f64`) would hardly apply here:
  the solver's loops are recurrences (each layer needs the one before), and
  the remaining element-wise loop reads the layers' thickness from the
  `Soil_Layer` structs, not from an array.

## Conclusion

Fixed-size arrays aren't worth the refactor for speed. Where a hot loop
indexes `[dynamic]` fields through a struct pointer, local slices (C) give
the same gain without changing any types, one procedure at a time.
