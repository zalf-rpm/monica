# Hohenfinow2: a single simulation

Seven years (1991-1997) of a crop rotation - winter rye, silage maize,
potato, winter wheat, winter barley, spring barley, winter rape - on a sandy
soil at Hohenfinow (Brandenburg, Germany), with the measured weather.

| file | |
|---|---|
| `hohenfinow2.jsonc` | the simulation: climate, site and soil, parameters, crops, management, output |
| `climate.csv` | the daily weather, 1991-1997 |

The crops' and MONICA's general parameters come from `monica-parameters/`
(`{"include": "crops/wheat.json"}`, ...).

Run it from this directory:

    ../../bin/monica-run hohenfinow2.jsonc          (Linux)
    ..\..\bin\monica-run.exe hohenfinow2.jsonc      (Windows)

It writes `sim-out.csv`: the daily values, monthly and yearly sums, the
crops' yields, and the state on each 31 March, as the file's `"output"` says.

To see what MONICA actually runs - every include read, every value in
MONICA's units:

    ../../bin/monica-run --resolved resolved.jsonc hohenfinow2.jsonc
