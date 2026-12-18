# Calibration

Regional cultivars calibrated against the measurements of the test suites
(`tests/suites.toml`) whose `monica-test.toml` has `[[observed]]` entries -
the same measurements the validation (`tests/validate.py`, the
[monica_validation](https://zalf-rpm.github.io/monica_validation/) page)
compares with.

    pixi run -e calibrate calibrate muencheberg_v140
    pixi run -e calibrate calibrate muencheberg_v140 --crops "winter wheat" --steps growth water

`tools/calibrate.py` reads `calibration/<suite>/calibration.toml` and writes to
`calibration/<suite>/out/<crop>/`: per step `best.csv` (the values before and
after), `cultivar.json` and `seeds.json`, the final regional cultivar
`<cultivar>_<region>.json` (for monica-parameters) and `report.md`.

## The approach

- **Steps, in order.** Per crop the steps of `calibration.toml` run one after
  the other, each starting from the cultivar the previous step left (as in the
  AMEI calibrations): first phenology, then the yield level, then the drought
  response. A step has few free parameters (a CSV like the AMEI ones: name,
  position in array, low, high, optguess, derived params - factors on whole
  arrays are derived rows) and one target:
  - `maturity`: the crop is ripe shortly before it is harvested (harvest date
    minus simulated maturity within `window-days`). For data sets without
    phenology observations: the harvest dates are known. A crop not ripe at
    harvest counts as the days its remaining temperature sum would need.
  - `yield`: the `[[observed]]` yields, as treatment-year means over the plots.
- **Calibration and evaluation years.** Only every other harvest year of a crop
  goes into the objective (`calibration-years = "alternate"`); the report
  shows the statistics for both sets. A step that improves the calibration
  years and worsens the evaluation years is overfitting. (Not odd/even years:
  a fixed rotation can put a crop into even years only. Not early/late:
  decades of breeding.) A step without measurements (`maturity`) can use all
  years (`years = "all"`).
- **A step is adopted only if the evaluation years don't get worse**
  (`max-evaluation-worsening`, default 0): otherwise the next step starts from
  the previous cultivar, and the step is marked rejected (report, `REJECTED`
  in its directory). The calibration years always improve; that alone says
  nothing.
- **Parameters at a bound** are flagged in the report: the data wants more
  than the range allows, often a sign that the parameter compensates for
  something else (the model, the soil, the inputs).
- **Close to the starting values.** A pull towards the starting values
  (`regularization`, in the target's unit per parameter range) keeps
  parameters the data doesn't determine where they were.
- **Two seeds** (SCE-UA, spotpy): both results are in `seeds.json` and the
  report; the better one is adopted. If they disagree, the data doesn't
  determine the parameters.
- **Regional variants.** The result is a new cultivar file
  `<cultivar>_<region>.json`; the default cultivars stay as they are. They
  change only if a calibration improves all suites.
- **Nothing is changed** while calibrating: the simulations run with a copy
  of monica-parameters (symlinks) in which only the calibrated cultivar file
  differs.

## After a model change

Run the steps again: each starts from the default cultivar and takes minutes
(a V140 evaluation, 48 simulations over 62 years, takes about 1 s on 48
cores). Compare the new `best.csv` with the committed one: a parameter that
has to move a lot points to the model change rather than to the cultivar.

## A new suite

`calibration/<suite>/calibration.toml` (suite, region, the `[[observed]]`
entry with the yields, the crops with their cultivar file and their name in
MONICA's output, the steps) and the steps' parameter CSVs.

## muencheberg_v140: what the data says before calibrating

Findings of the diagnosis (MONICA 4, default parameters, 2026-12-18) that a
calibration of cultivar parameters must not paper over:

- **Silage maize** barely grows: maximum LAI 0.4, 2.7 t/ha simulated against
  11.7 t/ha measured (whole plant; the cultivar's primary yield is the whole
  plant). A model or parameter problem, not a matter of calibration.
- **Linseed** is simulated as phacelia (the crop files' `OEL`), so its
  statistics say nothing about linseed.
- **Sugar beet and phacelia** use cultivar files named `.json`
  (`crops/sugar-beet/.json`, `crops/phacelia/.json`).
- **Winter wheat** was not ripe at more than half of its harvests (stage 5,
  grain filling); in the years it was ripe, the yields were too high. Its
  small overall bias came from errors cancelling out - the reason for the
  phenology step.
- **Spring barley, spring wheat, field pea, potato and sugar beet** are far
  too high in all fertilised treatments (spring barley 8.5 instead of 2.9
  t/ha) with almost no drought stress on the sandy soil (TraDef 0.95-0.97);
  the unfertilised control (T10) fits much better.
- **SOC** is too high in all treatments, growing with the fertilisation: the
  soil organic matter or the organic fertiliser input, not the crops.
