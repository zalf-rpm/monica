# Hohenfinow2: what format 2 can do

Run each from this directory (Windows: `..\..\bin\monica-run.exe`).

## Sections from files of their own, rotations with time ranges

    ../../bin/monica-run split.jsonc

`split.jsonc` takes its site from `site.jsonc` and its crops and fertilizers
from `library.jsonc` (`{"include": "site.jsonc"}`) - files several
simulations can share. It has two rotations with their own time ranges
(`"rotations"`): automatic sowing and harvest of winter wheat until 1994, then
winter rye with dates relative to the sowing year. The parameter sets it
leaves out are MONICA's defaults (the same as monica-parameters/general/). Writes `split-out.csv` (yearly) and
`split-crops-out.csv` (an output event in a file of its own).

## A climate scenario, a calibrated cultivar

    ../../bin/monica-run climate-scenario.jsonc

The measured weather made 2 °C warmer with 10 % more rain and 550 ppm CO2 -
calculated while `climate.csv` is read (`climate.csv.columns`: `calc`,
`value`). The winter wheat is the library's, with one cultivar parameter
changed (`"override"`); values may have units (`[15, "cm"]`), MONICA converts
them. Writes `climate-scenario-out.csv`: yield, biomass, temperature, rain and
CO2 per crop.

## Converting the old format

`old-format/` is the same simulation as `../Hohenfinow2-single-run` in the
old three files (sim.json, crop.json, site.json). MONICA still runs them:

    ../../bin/monica-run old-format/sim.json

and converts them into one format 2 file (with a warning for each old name
and each value whose meaning needed a guess):

    ../../bin/monica-run --convert converted.jsonc old-format/sim.json
    ../../bin/monica-run converted.jsonc

## What runs

    ../../bin/monica-run --resolved resolved.jsonc split.jsonc

writes the document MONICA runs: the includes read, the old names renamed,
the values in MONICA's units.
