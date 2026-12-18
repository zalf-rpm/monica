# ICASA / AgMIP output codes in MONICA

AgMIP exercises and the AMEI model intercomparisons ask for their results
under ICASA codes (v4.1): `LAID`, `CWAD`, `ETAD`, `ADAT`, ... MONICA has most of
these values under its own names. The set `monica:icasa`
(`src/monica/io/outputs-icasa.jsonc`) defines the codes as MONICA output names,
so a document can ask for them directly. It is not on by default; a document
takes it with:

```jsonc
"library": {"outputs": {"include": "monica:icasa"}},
"output": {
  "events": [
    {"event": "daily", "columns": ["Date", "LAID", "CWAD", "ETAD", "EPAD", "ESAD", "RND",
                                   ["SWLD", [1, 42]], ["TSAV", [1, 42]], ["SNLD", [1, 42]]]},
    {"event": "Sowing", "columns": ["PDATE"]},
    {"event": "emergence", "columns": ["PLDAE"]},
    {"event": "anthesis", "columns": ["ADAT", "CWAA", "CNAA"]},
    {"event": "maturity", "columns": ["MDAT", "CWAM", "GWAM", "CNAM", "GNAM"]},
    {"event": {"from": "Sowing", "to": "maturity"},
     "columns": ["LAIX", "RDPM", "ETCM", "EPCM", "ESCM", "DRCM", "ROCM", "NLCM", "NMNCM"]}
  ]
}
```

The set can be combined with a document's own definitions (a list:
`[{"include": "monica:icasa"}, {...}]`), e.g. to rename a code or to give a
MONICA value a code the set does not have.

**When a value is meant.** ICASA's last letters say it: `...D` daily, `...A`
at anthesis, `...M` at maturity, `...X` the season's maximum, `...CM` the
season's sum. In MONICA the event a column is in says it. So `CWAA` and `CWAM`
are the same definition (`crop.aboveground_biomass`); put `CWAA` into the
`anthesis` event and `CWAM` into the `maturity` one. The season codes carry
their aggregation (`"agg": "MAX"`, `"SUM"`) and belong into a from/to event.

**Which event a code belongs in.** MONICA doesn't check it: `CWAA` in a
`daily` event is simply the daily tops weight, and in a from/to event
without `"LAST"` it is averaged over the period. So:

| Codes | Event | Example |
|---|---|---|
| `...D` (`LAID`, `CWAD`, `ETAD`, `SWLD`, ...), `ETO`, `ETP`, `RND`, `TSAV`, ... | `daily` (or a date, `["at", ...]`) | `{"event": "daily", "columns": ["LAID", "CWAD"]}` |
| `PDATE` | `Sowing` | `{"event": "Sowing", "columns": ["PDATE"]}` |
| `PLDAE` | `emergence` | |
| `ADAT`, `CWAA`, `CNAA` | `anthesis` | `{"event": "anthesis", "columns": ["ADAT", "CWAA", "CNAA"]}` |
| `MDAT`, `CWAM`, `GWAM`, `CNAM`, `GNAM` | `maturity` | `{"event": "maturity", "columns": ["MDAT", "CWAM", "GWAM"]}` |
| `HWAM` | `Harvest` (or `maturity`) | |
| `LAIX`, `RDPM` (MAX), `...CM` (SUM) | a period: `{"from": "Sowing", "to": "maturity"}` (or `crop`) | `{"event": {"from": "Sowing", "to": "maturity"}, "columns": ["LAIX", "ETCM"]}` |

The season codes carry their aggregation; in an event without a period
(`daily`, `maturity`) they are the day's value.

A period from `Sowing` to `maturity` needs a crop that reaches maturity: for
a crop that doesn't (a grass that is cut, a crop harvested before maturity),
the period runs on to the next crop's maturity. Use `crop` (sowing to
harvest) for such rotations. The `A`/`M` codes could have
been bound to their event (an output name that is a whole event), but a
user wants them in an event of their own, next to other columns; so the
event stays the document's choice.

## The codes

The MONICA column is the readable name ([how-to-use.md, "Output names"](how-to-use.md#output-names));
the MONICA 3 name is in parentheses.

### Dates (event values)

| Code | Meaning | MONICA | Event |
|---|---|---|---|
| PDATE | planting date | `date` (`Date`) | Sowing |
| PLDAE | emergence date | `date` | emergence |
| ADAT | anthesis date | `date` | anthesis (MONICA: the start of stage 5 of a 6-stage crop such as wheat) |
| MDAT | physiological maturity | `date` | maturity (the start of stage 6) |

### Crop

| Code | Meaning | Unit | MONICA |
|---|---|---|---|
| LAID | leaf area index | m2 m-2 | `crop.lai` (`LAI`) |
| LAIX | maximum LAI of the season | m2 m-2 | `crop.lai`, MAX |
| CWAD, CWAA, CWAM | tops dry weight (daily, at anthesis, at maturity) | kgDM ha-1 | `crop.aboveground_biomass` (`AbBiom`) |
| GWAD, GWAM | grain dry weight | kgDM ha-1 | the fruit organ's biomass (`["OrgBiom", "Fruit"]`) |
| HWAM | harvested yield | kgDM ha-1 | `crop.yield` (`Yield`, the primary yield) |
| CNAD, CNAA, CNAM | N in the tops | kgN ha-1 | `crop.n_aboveground` (`AbBiomN`) |
| GNAD, GNAM | N in the grain | kgN ha-1 | `crop.n_fruit` (`GrainN`) |
| RDPD, RDPM | root depth (daily, season maximum) | m | `crop.effective_rooting_depth` (`EffRootDep`) |
| LIPCD | share of the radiation intercepted | % | `crop.light_interception` x 100 |

### Water

| Code | Meaning | Unit | MONICA |
|---|---|---|---|
| ETO | reference ET | mm | `water.et0` (`ET0`) |
| EOAD, ETP; EOCM | potential ET; season sum | mm | `water.et_potential` (`Pot_ET` = ET0 x Kc) |
| ETAD; ETCM | actual ET | mm | `water.et_actual` (`Act_ET`) |
| ESAD; ESCM | soil evaporation | mm | `water.evaporation` (`Act_Ev`) |
| EPPAD; EPPCM | potential transpiration | mm | `water.transpiration_potential` (no MONICA 3 name) |
| EPAD; EPCM | actual transpiration | mm | `water.transpiration` (`Tra`, `Act_Trans`) |
| DRND; DRCM | drainage at the profile's bottom | mm | `water.drainage` (the last layer's `PercolationRate`) |
| ROFD; ROCM | surface runoff | mm | `water.runoff` (`RunOff`) |
| SWWPD | soil water of the profile | m3 m-3 | `soil.moisture`, the layers' mean |
| SWLD | soil water per layer | m3 m-3 | `soil.moisture` (`Mois`) |
| RND, RHFD | net radiation, the day's mean | W m-2 | `water.net_radiation` (MJ m-2) x 1e6 / 86400 |

### Nitrogen and soil

| Code | Meaning | Unit | MONICA |
|---|---|---|---|
| NIAD | mineral N in the profile | kgN ha-1 | `soil.mineral_n_mass`, summed over the profile |
| SNLD | mineral N per layer | kgN ha-1 | `soil.mineral_n_mass` (`N` x thickness x 10000) |
| NLCD; NLCM | N leaching | kgN ha-1 | `nitrogen.leaching` (`NLeach`) |
| NMND; NMNCM | N mineralization | kgN ha-1 | `nitrogen.mineralization` (`NetNmin`; net) |
| N2OED; N2OECM | N2O emission | kgN ha-1 | `nitrogen.n2o` (`N2O`) |
| NDND; NDNCM | denitrification | kgN ha-1 | `nitrogen.denitrification` (`Denit`) |
| TSSAV | soil surface temperature | °C | `soil.surface_temperature` (`SurfTemp`) |
| TSAV | soil temperature per layer | °C | `soil.temperature` (`STemp`) |

## What MONICA does not have

| Codes | Why |
|---|---|
| LNUM, LnoSM, HnoAM, GWGD, GWGM, GNGD, GNGM | MONICA has no leaf or grain numbers |
| TSMX, TSMN, TSSMX, TSSMN | the soil temperature is a daily mean (some Crop2ML modules compute extremes internally) |
| TGAV, TGMX, TGMN | no canopy temperature |
| GHFD, HHFD, LHFD | no energy balance; LHFD could be derived from ETAD (x 2.45 MJ kg-1) |
| EPSAD, EPSCM (and EPAD in the Ames exercise) | no single potential soil evaporation: MONICA reduces it per layer |
| NIMD, NIMCM | only the net mineralization is an output |
| ETOS, ETRS | no ASCE standardized reference ETs |
| LIPCCM | would need the season's radiation-weighted interception |
| WAVSSM, NIAVSSM | the definitions ("from sowing to maturity") leave open what is meant; `soil.water_storage` and `soil.mineral_n_mass` are the ingredients |
| SLLT, SLLB | layer depths: from the layer thickness |
| GSTZD | the Zadoks stage would need a mapping from MONICA's stages and temperature sums |

## Choices to know

- **ADAT** is MONICA's anthesis event, the start of stage 5. Calibrations that
  compare stage starts with Zadoks stages should use the same mapping
  everywhere (the Maricopa flows of amei_exercises compare the stage 5 start
  with Z71, the reports with Z65).
- **RDPD/RDPM** use the effective rooting depth, as the AMEI exercises did;
  the root front is `crop.rooting_depth`.
- **DRND** is the water leaving the profile's last layer (`water.drainage`);
  `water.recharge` (`Recharge`) is the flux at the lower boundary, which
  differs slightly.
- **NMND** is net mineralization; ICASA pairs it with immobilization (NIMD),
  so it may mean gross mineralization.
- **ETO** is MONICA's ET0: after emergence with the crop's surface resistance,
  not the FAO-56 grass reference.
- **EOAD/ETP** is ET0 x Kc without the 6.5 mm cap the water balance uses.
- **GWAM vs HWAM**: GWAM is the fruit organ's biomass, HWAM MONICA's primary
  yield (the yield share of the yield organs).

## Name clashes between the exercises

- **EPAD** is the actual transpiration in the Maricopa, Bushland and ET
  exercises, but the potential soil evaporation in the Ames exercise (where
  the transpiration has no code). The set follows the first.
- **RHFD** is the Ames exercise's code for the net radiation (RND elsewhere);
  both are in the set.
- **ETO, ETOS, ETRS, ETP** are used for the daily value and the season sum in
  the ET exercise; the set defines the daily value (the sum: `["ETO", "SUM"]`
  in a from/to event).
- **GWGM**: mg per grain in ICASA, but one Bushland workbook has g per grain
  under the same label; the AgMIP wheat template uses HWUM (g per seed).
- The older AgMIP wheat template uses DSSAT-style codes (`L#SM`, `HWAH`,
  `TDRW`) where ICASA v4.1 has `LnoSM`, `HWAM`, `CWAD`.
