# MONICA 4's structure: packages, dependencies, and the crop components

The structure of MONICA 4's code: which package depends on which (section 1),
the files of `core` and how a day runs (sections 2-3), the crop components
and how they exchange values (sections 4-6), the soil components and the
model (section 7), and the reasons behind the design (sections 8-10).

Related documents:

- [`components.md`](components.md): the components as they are - graph,
  state, inputs - generated from the code (`pixi run gen-components-doc`).
- [`CONVENTIONS.md`](CONVENTIONS.md) §9b: the rules a component follows.
- [`process-slots.md`](process-slots.md): where an alternative process can
  replace MONICA's own.
- [`mass-balances.md`](mass-balances.md): the water, N and C balances per
  component.

The dependencies can be scanned with `tools/field_deps.py` (from the
repository root):

    pixi run python tools/field_deps.py files src/monica/core/crop
    pixi run python tools/field_deps.py fields src/monica/core/crop/crop_module.odin Crop_Module cm
    pixi run python tools/field_deps.py fields src/monica/core/soil/soil_moisture.odin Soil_Moisture sm --soil sm.soil_column
    pixi run python tools/field_deps.py writers src/monica/core/shared/soil_column.odin Soil_Layer_Mineral_N src/monica

`files`: which file of a package uses which other file's declarations;
`fields`: per procedure the struct's fields written and read (including those
of the procedures it calls), soil values read, procedures called; `writers`:
which files and procedures assign each field of a struct. It is a text scan,
not a parser: check what matters by hand. The components' declared inputs
are checked by `pixi run check-components` (`tools/component_check.py`).

## 1. Packages

```mermaid
flowchart TB
    subgraph cmd["cmd/ (programs)"]
        RUN[monica-run]
        ZMQS[monica-zmq-server]
        ZMQP[monica-zmq-proxy]
        CAPS[monica-capnp-server]
        FBP[monica-capnp-fbp-component]
        MOD[monica-module]
    end
    subgraph monica["monica/"]
        mrun[run<br/>env, worksteps, cultivation methods,<br/>state files, ZMQ serving]
        mcapnp["capnp<br/>Cap'n Proto service"]
        io[io<br/>outputs, output paths, calc]
        core[core<br/>the model, see below]
        modules[modules<br/>soil_temperature, evapotranspiration,<br/>plugin, crop2ml]
        params[params]
        soilp[soil_params<br/>soil parameters, PTFs]
        names[names<br/>parameter and output names]
        version
    end
    amei[amei/<br/>generated Crop2ML packages]
    subgraph support["support/"]
        climate
        jsonx
        date
        tools
        crmath[cr_math]
        reflectpath
        serde
        deflate
        units
        calc
        zeromq
        capnpdyn[capnp]
        sfbp[fbp]
    end

    RUN --> mrun & mcapnp & io
    ZMQS --> mrun & mcapnp & zeromq
    ZMQP --> zeromq
    CAPS --> mrun & mcapnp
    FBP --> mrun & mcapnp & sfbp
    MOD --> core & modules & mrun & params
    RUN & ZMQS & ZMQP & CAPS & FBP --> version

    mcapnp --> mrun & io & params & capnpdyn
    mrun --> core & io & modules & params & soilp & names & version
    mrun --> zeromq & serde & deflate & units
    io --> core & params & reflectpath & units & calc
    core --> modules & params & soilp
    modules --> amei & params & serde
    params --> soilp & names
    soilp --> names

    core & io & mrun --> climate
    climate --> jsonx & date & tools
    jsonx --> date & tools
    date & tools --> crmath
    sfbp --> capnpdyn
```

(Edges to `support/date`, `tools`, `jsonx`, `reflectpath` and `cr_math`
from most packages left out.) The package level has no cycles, and the
layers are clear - programs → `run`/`capnp` → `io` → `core` → `modules` →
`amei`, with `params`, `soil_params` and `names` below `core`.

### `core` and its packages

The model is split into packages, so the compiler keeps its boundaries: a
package can't use another one it doesn't import, and imports can't form a
cycle.

```mermaid
flowchart TB
    core["core<br/>the model: Monica_Model, the day's order,<br/>mass balances, the module glue,<br/>the crop ↔ soil exchange"]
    crop["core/crop<br/>the crop components"]
    hourly["core/crop/hourly<br/>hourly FvCB photosynthesis, O3, VOC<br/>(research)"]
    soil["core/soil<br/>water, ET, snow, frost, temperature,<br/>organic matter, N, transport"]
    stics["core/soil/stics<br/>STICS nitrification, denitrification, N2O<br/>(research)"]
    ic["core/intercropping<br/>the link between two crops' runs<br/>(research)"]
    shared["core/shared<br/>Soil_Column, Soil_Layer, Crop_To_Soil,<br/>Soil_To_Crop, ET0, radiation"]

    core --> crop & soil & stics & ic & shared
    crop --> hourly & shared
    hourly --> shared
    soil --> shared
    stics --> soil & shared
    ic --> crop & soil & shared
```

- The crop and the soil don't know each other: what both use is in
  `shared`, and what one needs from the other goes through the model
  (`Crop_To_Soil`/`Soil_To_Crop` filled in `crop_soil_exchange.odin`), or
  through a procedure the model gives (the dead roots: `Dead_Roots_Sink`).
- The research packages (marked above) are not part of the calibrated
  model: each one's header says what it is, how it is switched on and how far
  it is tested. MONICA's daily code reaches them only through one call or
  slot: `hourly_photosynthesis` from `photosynthesis_step`; soil organic's
  nitrification/denitrification/N2O slots, which the model fills with STICS'
  procedures (`monica_model_choose_n_processes`); the crop's
  `Crop_Ic_Hooks` and the model's `ic_*` calls for intercropping. The slots
  are described in [`process-slots.md`](process-slots.md).
- Outside `core`, `run`, `io` and `cmd/monica-module` import the packages
  they use (`crop.Crop_Module`, `soil.Soil_Moisture`, ...). Output paths and
  state files name fields, not packages.

## 2. Inside `core`

### The calibrated model at a glance

Only MONICA's own, calibrated components: no research packages (hourly
photosynthesis, O3, VOC, STICS, intercropping) and no Crop2ML modules. The
crop runs first, then the soil components in the order top to bottom; each
reads what the ones before it wrote into the soil column.

```mermaid
flowchart LR
    W[/"weather of the day, CO2,<br/>groundwater depth"/]
    MGMT[/"worksteps: sowing, fertiliser,<br/>irrigation, tillage, harvest"/]
    CROP["crop<br/>(13 components, below)"]
    subgraph SOIL["soil"]
        direction TB
        ST[soil temperature]
        SM["soil moisture<br/>water balance, ET, snow, frost"]
        SO["soil organic<br/>decomposition, urea, volatilisation,<br/>nitrification, denitrification, N2O"]
        TR["soil transport<br/>N movement and leaching"]
        ST --> SM --> SO --> TR
    end
    COL[("soil column<br/>per layer: water, NO3, NH4,<br/>temperature, organic matter")]

    W --> CROP & SOIL
    MGMT --> CROP & COL
    COL -->|"Soil_To_Crop: water, N,<br/>temperature (yesterday's)"| CROP
    SM -->|"snow (Snow_For_Crop)"| CROP
    CROP -->|"soil coverage"| ST
    CROP -->|"Crop_To_Soil: transpiration,<br/>Kc, coverage, net precipitation"| SM
    CROP -->|"NPP; dead roots<br/>(Dead_Roots_Sink)"| SO
    CROP -->|"N uptake per layer"| TR
    SOIL <--> COL
```

The crop and the soil components don't call each other: the model
(`monica_model.odin`) passes the values between them, built in
`crop_soil_exchange.odin` (`Crop_To_Soil`) and `shared/crop_to_soil.odin`
(`Soil_To_Crop`). Section 3 shows the same day as a sequence.

### The crop components at a glance

The crop's calibrated components and the values each passes on the same day
(generated in full, with the values named and the research components O3 and
VOC, in [`components.md`](components.md)). Left out: the previous day's
feedbacks (water and N stress, the leaf increments, the rooting layers, ...;
dashed in `components.md`, from `Crop_Carry_Over`, section 5).

```mermaid
flowchart LR
    RAD[Radiation]
    PHE[Phenology]
    CAN[Canopy]
    MAN[Management]
    STR[Stress]
    PS[Photosynthesis]
    ET0[Et0]
    ROOT[Root_System]
    WUP[Water_Uptake]
    NST[N_Status]
    GRO[Growth]
    NUP[N_Uptake]
    CARB[Carbon]

    RAD --> PHE & PS & ET0
    PHE --> CAN & STR & PS & ROOT & WUP & GRO & NUP
    STR --> PHE & PS & WUP & GRO
    CAN --> PS & WUP
    MAN --> PS & WUP
    PS --> ET0 & GRO & CARB
    ET0 --> WUP
    ROOT --> WUP & NUP & GRO
    WUP --> NUP
    NST --> GRO & NUP
    GRO --> ROOT & NUP
```

`crop_module_step` (`crop/crop_module.odin`) calls them and wires their
inputs; each has its own file (`crop/crop_phenology.odin`, ...) with a state
struct and a declared `*_In` input ([`CONVENTIONS.md`](CONVENTIONS.md) §9b).
Stress and Phenology pass values both ways on the same day because Stress
has two parts: the oxygen deficit before phenology, the heat, frost and
drought effects after photosynthesis. Section 4 describes the components.

### The files of `core`

The files per package and the main references between them (an arrow: uses
declarations of). Research packages are marked.

```mermaid
flowchart LR
    subgraph P_core["core"]
        MM[monica_model]
        CSE[crop_soil_exchange]
        MB[mass_balance]
        STI[soil_temperature_impl]
        ETI[soil_evapotranspiration_impl]
        BMP["builtin_modules,<br/>module_paths"]
    end
    subgraph P_crop["core/crop"]
        CM[crop_module]
        CCOMP["crop_phenology, crop_canopy,<br/>crop_photosynthesis, crop_stress,<br/>crop_n_status, crop_growth,<br/>crop_root_system, crop_et0,<br/>crop_water_uptake, crop_n_uptake,<br/>crop_carbon, crop_management"]
        CCO["crop_carry_over,<br/>crop_events"]
    end
    subgraph P_hourly["core/crop/hourly (research)"]
        HP[crop_photosynthesis_hourly]
        HREST["crop_photosynthesis_fvcb,<br/>crop_o3, crop_o3_impact,<br/>crop_voc, crop_voc_common,<br/>crop_voc_guenther, crop_voc_jjv"]
    end
    subgraph P_soil["core/soil"]
        SM[soil_moisture]
        SMX["soil_evapotranspiration,<br/>soil_snow, soil_frost"]
        STE[soil_temperature]
        SO[soil_organic]
        SOX["soil_organic_matter,<br/>soil_nitrogen"]
        SMN[soil_mineral_n]
        TR[soil_transport]
    end
    subgraph P_stics["core/soil/stics (research)"]
        SP[stics_processes]
        STX[stics]
    end
    subgraph P_ic["core/intercropping (research)"]
        IC[intercropping]
    end
    subgraph P_shared["core/shared"]
        SC[soil_column]
        CTS[crop_to_soil]
        SHX["et0, radiation"]
    end

    MM --> CSE & MB & STI & ETI
    MM --> CM & SM & STE & SO & SMN & TR & SP & IC
    CSE --> CM & SO & SM & CTS
    CM --> CCOMP & CCO
    CCOMP -->|"one call"| HP
    HP --> HREST
    SM --> SMX
    SO --> SOX
    SO <--> SMN
    SMN --> TR
    SP --> STX
    SP -->|"slot types"| SOX
    IC --> CM & SM
    CM & SM & SO & TR & STE --> SC & CTS
    CCOMP & SMX --> SHX
```

`monica_model.odin` owns `Monica_Model` and the day's order (section 3);
`soil_temperature_impl.odin` and `soil_evapotranspiration_impl.odin`
dispatch to MONICA's own soil temperature and ET or to the Crop2ML modules
(`modules/`); `builtin_modules.odin` and `module_paths.odin` register the
built-in modules and their output paths at program start (no calls from the
other files). `soil_mineral_n.odin` is the N step "as rates"
(`use_mineral_n_as_rates`), which runs soil organic's and transport's parts
together. How the research packages are reached (one call or a slot) is in
section 1 and [`process-slots.md`](process-slots.md).

### The crop ↔ soil interface

The crop never writes into the soil column. What crosses between the crop
and the soil is declared in a few types (section 6):

| Type | Direction | What |
|---|---|---|
| `Soil_To_Crop` (`shared/crop_to_soil.odin`) | soil → crop | a read-only view of the layers, plus surface water, surface temperature, snow depth, groundwater layer, organic layers; refreshed before each crop step |
| `Snow_For_Crop` (`shared/crop_to_soil.odin`) | soil moisture → crop | snow and frost depth of the end of yesterday, for frost kill |
| `Crop_To_Soil` (`shared/crop_to_soil.odin`) | crop → soil components | transpiration and N uptake per layer, Kc, Kcb, coverage, height, LAI, ET0, net precipitation, NPP, ...; filled by the model before the soil components run |
| `Dead_Roots_Sink` (`crop/crop_module.odin`) | crop → soil organic | where the dead roots go during the crop step |
| `Irrigation_Crop_Window` (`shared/crop_to_soil.odin`) | crop → automatic irrigation | the crop's temperature sum and the cultivar's irrigation window |
| `Crop_Events` (`crop/crop_events.odin`) | crop → model | the day's events (emergence, anthesis, maturity, stem elongation, stage changes), the crop step's result |

Outside `core`, the outputs read the crop too: `io/build_output.odin`
through getters (`get_primary_crop_yield`, ...), and the output paths name
crop fields (`crop.leaf_area_index`; `reflectpath` looks through the
sub-structs embedded with `using`). The readable output names (`crop.lai`,
...) map onto these paths. So the field names of `Crop_Module` are public:
renaming one changes an output path.

## 3. A day

```mermaid
sequenceDiagram
    participant M as monica_model_step
    participant C as crop_module_step
    participant ST as soil temperature
    participant SM as soil moisture (incl. ET)
    participant SO as soil organic
    participant T as soil transport
    M->>M: CO2 of the day
    M->>C: weather, CO2, O3, ET0 from climate (if any),<br/>Soil_To_Crop (from the soil column),<br/>Snow_For_Crop, Dead_Roots_Sink
    Note over C: writes its own per-layer<br/>uptake arrays
    C->>SO: dead roots (through the sink)
    C-->>M: Crop_Events
    M->>M: automatic irrigation (Irrigation_Crop_Window),<br/>stress sums
    M->>M: Crop_To_Soil from the crop,<br/>groundwater, delayed fertiliser
    M->>ST: weather, soil coverage,<br/>snow (soil moisture, yesterday's)
    M->>SM: weather, groundwater, irrigation, Crop_To_Soil<br/>(transpiration[], Kc, coverage, net precipitation ...)
    M->>SO: tavg, precip, wind, Crop_To_Soil (NPP)
    M->>T: Crop_To_Soil (n_uptake_from_layer[])
```

The crop runs first, on the soil state of the end of yesterday; the soil
components then use the crop's results of today, which the model hands them
as `Crop_To_Soil` (`monica_model_step` and `monica_model_general_step` in
`monica_model.odin`). With `use_mineral_n_as_rates` soil organic and transport
run as one N step (`soil_n_step_as_rates`). Intercropping's calls
(`ic_after_crop_step`, `ic_after_soil_step`) are left out.

## 4. The crop components

The crop module is grouped by the state each part owns and the data the
parts exchange. A conceptual view (solid arrows: the same day's value;
dashed: yesterday's, through `Crop_Carry_Over`, section 5; thick: to the
soil components). The exact edges, with the values named, are generated in
[`components.md`](components.md).

```mermaid
flowchart TB
    W(["weather: tavg, tmin, tmax, globrad,<br/>sunshine, rh, wind, precipitation, CO2, O3"])
    S(["soil: Soil_To_Crop (water, NO3, temperature,<br/>saturation), Snow_For_Crop"])

    RAD["Radiation and day length<br/>(stateless, shared with the soil ET0)"]
    PHE["Phenology<br/>stage, temperature sums,<br/>vernalisation, daylength factor,<br/>dormancy, events"]
    CAN["Canopy<br/>height, diameter, LAI, GAI,<br/>soil coverage, Kc, Kcb"]
    PHO["Photosynthesis and respiration<br/>(daily, or hourly FvCB)"]
    O3C["O3 impact<br/>(research, hourly only)"]
    VOCC["VOC emissions<br/>(research, only reported)"]
    STR["Stress factors<br/>oxygen, heat, frost,<br/>drought on fertility"]
    NST["Crop N status<br/>critical/target conc., N stress"]
    GRO["Growth and partitioning<br/>organ biomass, senescence,<br/>reserves, N demand"]
    ROO["Root system<br/>rooting depth, root density,<br/>dead roots"]
    ET0["Crop reference ET<br/>(FAO-56 PM, crop stomata)"]
    WAT["Water uptake<br/>interception, transpiration<br/>per layer, water stress"]
    NUP["N uptake<br/>per layer, fixation, N contents"]
    CBA["Carbon balance<br/>GPP, NPP"]
    MAN["Management<br/>transplant shock, cutting"]

    W --> RAD & PHE & PHO & STR & ET0 & WAT
    RAD -->|day lengths| PHE
    RAD -->|radiation| PHO & ET0
    S --> PHE & STR & ROO & WAT & NUP
    STR -->|oxygen deficit| PHE & PHO & WAT
    PHE -->|stage, temp. sums| CAN & PHO & STR & GRO & ROO & WAT & NUP
    CAN -->|LAI, coverage, height, Kc| PHO & WAT
    MAN -->|transplant shock, cutting delay| PHO & WAT
    PHO --> O3C & VOCC
    PHO -->|assimilates| GRO
    PHO -->|assimilates, respiration| CBA
    PHO -->|reference photosynthesis| ET0
    STR -->|heat, fertility| GRO
    NST -->|N targets, N stress| GRO & NUP
    GRO -->|root biomass, dead roots| ROO
    ROO -->|root length| GRO
    GRO -->|N demand, biomass| NUP
    ET0 --> WAT
    ROO -->|root density, rooting layers| WAT & NUP
    WAT -->|transpiration| NUP

    WAT -.->|water stress| PHE & PHO & STR & ROO
    NST -.->|N stress| PHE & PHO
    STR -.->|frost| PHO
    GRO -.->|leaf increments| CAN
    GRO -.->|biomass| NST
    NUP -.->|N concentrations| NST & GRO & ROO
    ROO -.->|rooting layers| PHO & STR
    ET0 -.->|ET0| O3C

    WAT ==>|"transpiration[], net precip.,<br/>interception, remaining ET"| SOIL[(soil components)]
    CAN ==>|Kc, Kcb, coverage, height, LAI| SOIL
    NUP ==>|"n_uptake_from_layer[]"| SOIL
    ROO ==>|dead roots, rooting layers| SOIL
    CBA ==>|NPP| SOIL
```

Not shown: the transplant and cutting worksteps, which act between the days
on phenology, canopy, growth, root system, photosynthesis and N uptake
(below), and phenology's own previous-day daylength and vernalisation
factors (section 5).

| Component | File | State | What it computes |
|---|---|---|---|
| Radiation | `shared/radiation.odin` | `Crop_Radiation` (the result of the pure `crop_radiation`) | declination, day lengths, extraterrestrial, clear-sky and overcast radiation, PAR; the soil ET0 calls the same function |
| Phenology | `crop/crop_phenology.odin` | `Crop_Phenology` | developmental stage, temperature sums, vernalisation, daylength factor, dormancy, the events, the perennial reset |
| Canopy | `crop/crop_canopy.odin` | `Crop_Canopy` | Kc, Kcb, height, diameter, LAI, GAI, soil coverage |
| Photosynthesis | `crop/crop_photosynthesis.odin` | `Crop_Photosynthesis` | daily gross and net assimilation, growth and maintenance respiration, the reference photosynthesis for the stomata resistance; with `use_hourly_fvcb_photosynthesis` the hourly FvCB of `crop/hourly` |
| O3 (research) | `crop/hourly/crop_o3.odin` | `Crop_O3` | O3 uptake and damage, with the hourly photosynthesis only |
| VOC (research) | `crop/hourly/crop_voc.odin` | `Crop_Voc` | VOC emissions (Guenther, JJV); nothing in the model reads them, only outputs |
| Stress | `crop/crop_stress.odin` | `Crop_Stress` | oxygen deficiency, heat stress, frost kill, drought impact on fertility |
| N status | `crop/crop_n_status.odin` | `Crop_N_Status` | critical and target N concentration, N stress |
| Growth | `crop/crop_growth.odin` | `Crop_Growth` | organ biomass (green, dead, increments), senescence, reserves, N demand (limited by the root length) |
| Root system | `crop/crop_root_system.odin` | `Crop_Root_System` | rooting depth, layers and zone, root biomass, density, diameter and length, the dead roots per layer |
| ET0 | `crop/crop_et0.odin` | `Crop_Et0` | the crop's reference ET: FAO-56 Penman-Monteith (`shared/et0.odin`) with the crop's stomata resistance; also called by `soil_evapotranspiration_impl.odin` for the ET modules' inputs |
| Water uptake | `crop/crop_water_uptake.odin` | `Crop_Water_Uptake` | interception, potential and actual transpiration per layer, the transpiration deficit (water stress), net precipitation |
| N uptake | `crop/crop_n_uptake.odin` | `Crop_N_Uptake` | N uptake per layer (mass flow and diffusion), N fixation, the crop's N contents and concentrations |
| Carbon | `crop/crop_carbon.odin` | `Crop_Carbon` | GPP, NPP |
| Management | `crop/crop_management.odin` | `Crop_Management` | transplant shock, cutting delay, cut biomass; `force_transplant_state` and `apply_cutting` pass the workstep on to each owning component (`phenology_transplant`, `growth_cut`, `photosynthesis_cut`, ...) |

### Field ownership

`Crop_Module` (`crop/crop_module.odin`) embeds the components' states with
`using`, so `cm.leaf_area_index` and the output paths work unchanged, and
the type shows who owns which field. A component's procedures write only
its own state. Direct fields of `Crop_Module` are the parameters, the
`Soil_To_Crop` view, the intercropping hooks, the error state and a few
counts (organs, stages, storage organ); `Crop_Intercropping` holds the other
crop's height and LAI.

`crop_module_step` itself writes into components' states in a few places,
each from a value it got as a result:

| State | Written by the step | From |
|---|---|---|
| `Crop_Radiation` | all of it | `crop_radiation` |
| `Crop_Phenology` | `day_length_factor`, `vernalization_factor`, `vernalization_days` | the pure `crop_daylength_factor`, `crop_vernalisation_factor` |
| `Crop_Phenology` | `growth_cycle_ended` | `growth_step`'s result |
| `Crop_N_Uptake` | `total_biomass_n_content` | `growth_step`'s result |
| `Crop_Et0` | `reference_evapotranspiration`, `stomata_resistance`, `net_radiation` | `crop_et0`, or the ET0 from the climate data |
| `Crop_Water_Uptake` | `transpiration_deficit` | the clamp of yesterday's water stress to ≥ 0 (below) |
| `Crop_Module` | `error_status`, `error_message` | an irregular developmental stage |

### Couplings to know about

- **The perennial reset replaces the parameters mid-step.** When a
  perennial crop starts a new cycle, `fc_update_crop_parameters_for_perennial`
  replaces `crop_params` (and resets `max_assimilation_rate`, the organ and
  stage counts), then phenology resets with the new parameters. This is why
  the step reads parameters only through pointers.
- **The water-stress clamp.** As in MONICA 3, the drought impact on
  fertility clamps the water stress to ≥ 0. The step does this on
  yesterday's value and writes it back into `transpiration_deficit`: at the
  final developmental stage water uptake doesn't overwrite it, so the
  clamped value is what the next day and the model's stress sum see.
- **Cutting reduces the assimilation rate.** `photosynthesis_cut` reduces
  `Crop_Photosynthesis.max_assimilation_rate`, a copy of the cultivar's
  parameter (MONICA 3 changes the parameter itself).
- **Management and outputs set the stage.** `set_stage` is called by
  transplanting, cutting, and from the outputs (the settable "Stage").
- **Read in place, not through the carry-over.** Photosynthesis reads
  growth's `organ_green_biomass` of the day before (maintenance respiration)
  directly from growth's state, because it is an array (section 5).
- **The ET modules read the crop.** `soil_evapotranspiration_impl.odin` takes
  the whole crop (read only) for the Crop2ML ET modules' inputs and the ET0
  terms (`crop_et0_in`, `crop_et0`).
- **The model reads the stress factors** for its stress sums
  (`crop_n_reduction`, `transpiration_deficit`, `crop_heat_reduction`,
  `oxygen_deficit`).

## 5. Previous-day values: the carry-over struct

Within `crop_module_step`, some components read a value that another
component computes only later in the step - so they get yesterday's value.
These are the real loops between the components:

| Reader | Yesterday's | Writer |
|---|---|---|
| stress (oxygen deficiency) | developmental stage, rooting layers | phenology, root system |
| phenology | water stress (`transpiration_deficit`), N stress (`crop_n_reduction`) | water uptake, N status |
| phenology | daylength and vernalisation factors | phenology - computed *after* the stage |
| canopy (green area) | leaf growth and senescence increments | growth |
| canopy (size, with intercropping) | crop height | canopy |
| photosynthesis | water, N and frost stress, rooting layers, ET0 (O3 uptake) | water uptake, N status, stress, root system, ET0 |
| N status | above- and belowground biomass, N concentrations | growth, N uptake |
| growth, root system | N concentration of the roots | N uptake |
| root system | water stress (clamped) | water uptake |

That phenology uses yesterday's daylength and vernalisation factors is
probably not intended, but it is what MONICA 3 does, and MONICA 4 keeps it
for identical results (`NOTE(c++-quirk)` in the step).

`Crop_Carry_Over` (`crop/crop_carry_over.odin`) holds exactly these values,
and each component gets them as explicit inputs (tagged `lag:"1d"`):

```odin
Crop_Carry_Over :: struct {
	developmental_stage:                 int,  // phenology, read by oxygen deficiency
	water_stress:                        f64,  // water uptake's transpiration_deficit
	n_stress:                            f64,  // N status' crop_n_reduction
	frost_redux:                         f64,  // frost kill's crop_frost_reduction
	day_length_factor:                   f64,  // phenology, computed after the stage
	vernalization_factor:                f64,
	rooting_layers:                      int,  // root system
	leaf_growth_increment:               f64,  // growth, read by the green area
	leaf_senescence_increment:           f64,
	reference_evapotranspiration:        f64,  // ET0, read by photosynthesis (O3 uptake)
	crop_height:                         f64,  // canopy, for the intercropping height reduction
	aboveground_biomass:                 f64,  // growth and N uptake, read by N status
	belowground_biomass:                 f64,
	n_concentration_aboveground_biomass: f64,
	n_concentration_root:                f64,
}

crop_module_step :: proc(cm: ^Crop_Module, ...) -> (events: Crop_Events) {
	...
	prev := crop_carry_over_of(cm) // taken at the START of the day
	...
	phenology_development(&cm.phenology, &cm.crop_params, phenology_in(cm, ...,
		prev.water_stress, prev.n_stress, prev.day_length_factor, prev.vernalization_factor))
	...
}
```

(Units are in the struct tags of the code.)

**Why a small struct and not Crop2ML's `s`/`s1` for the whole crop.** A
Crop2ML model gets its state twice: `s1`, the state at the end of the
previous day, which it reads, and `s`, today's, which it writes; the host
copies `s` to `s1` between the days (section 9). Copying the whole crop every
day would work, but would hide what matters: only these values cross from
one component to another with a day's delay. Most of the rest is a
component's own state, updated in place (temperature sums, organ biomass),
and some values are read the *same* day after they are written,
deliberately. A full `s1` doesn't say which is which.

Three details:

- **Taken at the start of the step, not at the end of the previous one.**
  Between two crop steps, management changes the crop (cutting reduces
  biomass and LAI, `set_stage` from the outputs, transplanting), and the
  components must see those changes. A snapshot at the start of the day is
  exactly what the components would read in place, because they read before
  the writer runs.
- **In-between corrections are explicit.** The clamp of the water stress is
  a line in the step (`water_stress := prev.water_stress < 0.0 ? 0.0 :
  prev.water_stress`), not a hidden write by another component.
- **Only scalars.** The leaf increments are one element of the organ arrays,
  so the element is copied, not the array: a struct copy (`prev := cm^`, or a
  full `s`→`s1`) copies only the *headers* of dynamic arrays, so `prev.x[i]`
  and `cm.x[i]` would be the same memory - a correctness trap - and a deep
  copy would allocate every day. That is why photosynthesis reads growth's
  `organ_green_biomass` in place (section 4).

If a crop component becomes a swappable module, its carry-over values are
part of its inputs, as exogenous inputs are for a Crop2ML model; a module
that needs its *own* previous state can still have an `s1`.

## 6. The crop ↔ soil exchange structs

The soil components don't hold a pointer to the crop, and the crop doesn't
hold one to the soil column. They get declared values, which the model
fills (`crop_soil_exchange.odin`, `shared/crop_to_soil.odin`). Field names
stay those of the crop's fields. As implemented (tags shortened):

```odin
// What the crop gives the soil components on a day. Owned by Monica_Model,
// filled by crop_to_soil_of at the start of monica_model_general_step.
Crop_To_Soil :: struct {
	has_crop:            bool,
	being_cleared:       bool, // harvested or incorporated today
	developmental_stage: int,
	// canopy - soil moisture, soil temperature
	soil_coverage:       f64,
	kc_factor:           f64,
	kcb_factor:          f64,
	crop_height:         f64,
	leaf_area_index:     f64,
	aboveground_biomass: f64,
	// water - soil moisture
	reference_evapotranspiration: f64,
	net_radiation:                f64, // of reference_evapotranspiration
	remaining_evapotranspiration: f64,
	net_precipitation:            f64,
	evaporated_from_intercept:    f64,
	rooting_layers:               int,
	transpiration:                []f64, // per layer; a view of the crop's array
	// nitrogen - soil transport
	n_uptake_from_layer:          []f64, // per layer; a view like transpiration
	// carbon - soil organic
	net_primary_production:       f64,
}

// The crop's side of the automatic irrigation trigger, checked in the crop
// step and by the AutomaticIrrigation workstep.
Irrigation_Crop_Window :: struct {
	has_crop:                      bool,
	current_total_temperature_sum: f64,
	heat_sum_irrigation_start:     f64,
	heat_sum_irrigation_end:       f64,
}

// For frost kill: soil moisture's snow and frost state of the end of
// yesterday (MONICA 3: a callback into the model).
Snow_For_Crop :: struct {
	snow_depth:  f64,
	frost_depth: f64,
}

// What the crop reads from the soil column; refreshed right before the crop
// step. The layers are a view: read them, never write through them.
Soil_To_Crop :: struct {
	layers:                   []Soil_Layer,
	number_of_organic_layers: int,
	groundwater_table_layer:  int,
	surface_water_storage:    f64,
	snow_depth:               f64, // the soil temperature's (yesterday's)
	surface_temperature:      f64,
}

// Where the dead roots go during the crop step (MONICA 3: a callback into
// the model); the model gives soil organic's add_organic_matter.
Dead_Roots_Sink :: struct {
	data: rawptr,
	add:  proc(data: rawptr, params: ^p.Organic_Matter_Parameters,
	           layer_to_amount: map[int]f64, n_concentration: f64),
}

// The crop step's result (MONICA 3: a callback into the model); the model
// adds them to its current events.
Crop_Events :: struct {
	emergence, anthesis, maturity, cereal_stem_elongation: bool,
	stage: int, // "Stage-<stage>" on a stage change; 0: none
}
```

And the use in the model's day (shortened):

```odin
// monica_model_crop_step
model.current_crop_module.soil = shared.soil_to_crop_of(&model.soil_column)
events := crop.crop_module_step(model.current_crop_module, ...,
	snow_for_crop(&model.soil_moisture), monica_model_dead_roots_sink(model))
monica_model_add_crop_events(model, events)

// monica_model_general_step
model.crop_to_soil = crop_to_soil_of(model.current_crop_module, model.clear_crop_upon_next_day)
...
soil.soil_moisture_step(&model.soil_moisture, {crop = model.crop_to_soil, ...})
soil.soil_organic_step(&model.soil_organic, tavg, precip, wind, model.crop_to_soil)
soil.soil_transport_step(&model.soil_transport, model.crop_to_soil)
```

What this gives:

- **The interface is in one place, with units.** Bare soil is
  `has_crop = false` and zero values, which is what every reader uses as its
  default.
- **The soil components don't depend on the crop module.** They can be
  tested, run standalone, or swapped with only a `Crop_To_Soil` (from a file,
  as `monica-module` does), and a different crop model only has to fill this
  struct. The `Input` structs of the soil temperature and evapotranspiration
  modules follow the same pattern: `gather` in `soil_temperature_impl.odin`
  and `soil_evapotranspiration_impl.odin` fills them.
- **No callbacks over a global.** Events come back as values, and the snow
  state is an input of the crop step.

Why the details are as they are (each keeps the results identical to
MONICA 3):

- **The dead roots go to the soil during the crop step**, between the root
  system and N uptake, not after the step. Adding organic matter also adds
  the residue's NH4 and NO3 to the layers, and the crop's N uptake reads the
  NO3 later in the same step (most crop residue parameter files have
  non-zero NH4/NO3 contents). Hence a sink the model gives, not a value the
  step returns.
- **`Crop_To_Soil` is filled right before the soil components run**, not at
  the end of the crop step. Harvest and incorporation happen in worksteps
  before the step; that day the crop step is skipped, but the soil components
  still read the harvested crop's last values (N uptake, NPP, rooting
  layers), while soil moisture treats the crop as absent. `has_crop` and
  `being_cleared` say which is which.
- **The per-layer slices are views** of the crop's arrays, valid for the
  day they are filled; the model owns both the crop and the struct. No daily
  copy or allocation.
- **`Soil_To_Crop` documents what the crop reads.** The soil column is the
  shared state of the soil, so reading it is legitimate; the struct makes
  the crop's reads explicit and read-only.

## 7. The soil components and the model

**`soil_moisture.odin` (about 1000 lines): the water balance.**
Infiltration, percolation with and without groundwater, capillary rise,
groundwater and backwater replenishment (`Soil_Water_Balance`). The
evapotranspiration is a component of its own (`Soil_Evapotranspiration`,
`soil_evapotranspiration.odin`), as are snow and frost (`soil_snow.odin`,
`soil_frost.odin`); `Soil_Moisture` embeds them. The soil ET0 shares the
Penman-Monteith formula (`fao56_et0`, `shared/et0.odin`) and the radiation
(`crop_radiation`) with the crop, with FAO's fixed stomata resistance
instead of the crop's. The ET can be replaced by Crop2ML modules
(`soil_evapotranspiration_impl.odin`).

**`soil_organic.odin` (about 1100 lines) and its components.**
`soil_organic_step` runs the processes in order: urea hydrolysis,
decomposition (`soil_organic_mit` - the AOM/SOM/SMB pools), volatilisation,
nitrification, denitrification, N2O production, pool update. Their states
are embedded in `Soil_Organic` with `using`. Urea, volatilisation,
nitrification, denitrification and N2O have declared inputs
(`soil_nitrogen.odin`); adding organic matter (residues, manure, dead roots)
is in `soil_organic_matter.odin`. For nitrification, denitrification and N2O
there are two models each, MONICA's and STICS', chosen once when the model
is made (a process slot). Decomposition doesn't have declared inputs yet; it
still takes `^Soil_Organic` and reads and writes the layers.

**`soil_column.odin` (about 750 lines): shared state plus management.** It
holds `Soil_Layer`, the soil state all components share, and the management
actions on it: automatic irrigation, tillage, N-min and N-demand
fertilising, delayed fertiliser, top dressing. Open: these actions could
move into one management component, together with the crop's management,
that worksteps and automatic rules act through.

**Shared soil state, owners and changes.** A shared soil column is the right
design: the soil processes and the crop act on the same physical soil, and
handing the soil state around as copies would gain nothing. What matters is
who may change which value. `Soil_Layer`'s fields are grouped by owner
(`Soil_Layer_Properties`, `Soil_Layer_Water`, `temperature`,
`Soil_Layer_Mineral_N`, `Soil_Layer_Organic`, embedded with `using`), and
`field_deps.py writers` shows who writes each group:

| Value | Written during the day by | Written by management / outputs |
|---|---|---|
| `frozen` | frost | |
| `water_flux` | soil moisture | |
| `temperature` | soil temperature (or the integrated module) | tillage |
| `moisture` | soil moisture (infiltration, capillary rise, ET, `soil_water_apply`) or the integrated ET module; intercropping | irrigation, tillage, the settable output `Mois` |
| `urea`, `nh4`, `no2` | soil organic's N processes (each through its `*_apply`); `mineral_n_apply` with N as rates | fertilising, tillage |
| `no3` | soil organic's N processes **and** soil transport (transport, deposition, crop uptake); `mineral_n_apply` with N as rates | fertilising, irrigation, tillage |
| SOM/SMB/AOM pools | soil organic | tillage, adding organic matter |

"One writer per value" fits values like temperature or the frozen state, but
not pools: NO3 and NH4 are changed by several processes on the same day, and
correctly so. The rule that fits both:

- **Every state value has one owner** - the component that holds it and keeps
  it consistent (the soil N processes for NO3 and NH4, soil moisture for the
  water content, ...).
- **Other processes deliver a change, not a new value**, and the owner applies
  it. The crop works this way: it computes `n_uptake_from_layer[]` and
  `transpiration[]`, and soil transport and soil moisture subtract them; the
  crop never writes NO3 or the water content itself.
- **Management changes the state on purpose, between the days** (worksteps,
  settable outputs). Ideally it goes through the owner's procedures ("add
  fertiliser N to layer i") instead of writing fields, so the owner can keep
  derived values consistent - tillage, which mixes layers and writes nearly
  everything, is the extreme case. Today the soil column's management
  actions still write the fields.

By default the processes change NO3 *in sequence* - nitrification sees what
decomposition left, denitrification what nitrification left - as in
MONICA 3. The alternative, every process delivers a rate and the owner
limits and applies them once (also Crop2ML's rate/state separation, section
9), changes the numbers: the order of the floating-point operations and what
each process sees both change. That is a model change, to be decided and
validated as such. It exists behind switches, off by default:
`use_mineral_n_as_rates` (`soil_mineral_n.odin`) and `use_water_as_rates`
(`soil_water_apply`); the open decisions are in
[`open-issues.md`](open-issues.md) (rates behind switches).

**`monica_model.odin` (about 1050 lines).** Mostly orchestration, which is
its job. Two parts could move out: harvest and incorporation of the crop
(`monica_model_harvest_current_crop`) belong to management; CO2, O3 and
groundwater for the day (`co2_for_date`, `groundwater_depth_for_date`, the
selection in the step) are the day's boundary conditions and could be one
small component that gives the other components their weather-like inputs.

**Fine as they are:** `soil_transport.odin` (one purpose: N transport),
`soil_temperature.odin` (swappable with the Crop2ML modules),
`soil_snow.odin`, `soil_frost.odin`, the files of `crop/hourly`. Outside
`core`, `io` and `run` are large but organised by purpose (output
definitions, worksteps).

## 8. What explicit interfaces cost

The declared inputs and the exchange structs copy data that could be read
in place. That cost is negligible:

- **The model step takes about 20 µs per day** in an optimized build
  ([`performance.md`](performance.md)); the time goes into the crop's
  photosynthesis with its exp/log/trig calls, soil organic's per-layer
  processes and the soil water loops.
- **The copies are tiny in comparison.** `Crop_To_Soil` is about 20 numbers
  and two slices, `Crop_Carry_Over` 15 numbers, an `*_In` struct a few dozen.
  Copying that takes nanoseconds to tens of nanoseconds - well under 1 % of a
  day.
- **Many runs don't change the ratio.** Regional runs on the servers multiply
  the cost per day, but the share stays the same.

What does cost, and what the design avoids:

1. **Allocations per day** - a `make`, a growing `append`, a map insert cost
   far more than copying a few hundred bytes. The per-layer slices in the
   exchange structs are views; scalars are copied freely.
2. **Deep copies of structs with dynamic arrays** (a Crop2ML-style full
   `s`→`s1` of the crop) - they would allocate, and a shallow copy instead
   shares the arrays (section 5).

So whether to make an interface explicit is a question of clarity, not of
speed. A component that gets a small struct by value even reads contiguous
memory instead of following pointers into a large struct.

## 9. Crop2ML's s and s1, and rates and states

### s and s1

A Crop2ML model gets its state twice: `s`, today's, which it writes, and
`s1`, the previous day's, which it reads. A model unit asks for yesterday's
value of a state `x` by naming an input `x_t1`; the generator turns that into
a read of `s1.x` (`odinGenerator.py`). SiriusQuality's `LeafNumber`, for
example, becomes

```odin
s.leaf_number = s1.leaf_number + min(a.delta_tt / phyllochron_, 0.999)
```

Filling `s1` is the host's job: before each call to the composite's
`calculate_model`, it copies `s` - still the end state of the previous day -
into `s1`.

In practice `s1` is optional. None of the packages bound so far (the soil
temperature and evapotranspiration models in `amei/`) has a `_t1` input: they
read the state `x` and write `x` in place, which is MONICA's style too.
Phenology models typically do use `_t1`.

**In place, the call order is the dataflow.** With everything updated in
place, a reader gets the latest value and can't tell whether it is today's
from upstream or yesterday's because the writer hasn't run yet. As long as
every reader runs after its writer, that is what is intended. `s1` (or the
carry-over struct of section 5) is only needed where a component reads a
value *before* that day's writer has run - and the point of making it
explicit is that it shows: "the development stage uses yesterday's daylength
factor" is then in a signature, not hidden in the order of the calls.

**How the bindings do it.** Every binding in `src/monica/modules/` calls
`c2m.copy_state(&b.s1, &b.s, allocator)` (`src/monica/modules/crop2ml/state.odin`)
right before `calculate_model`, so a package with `_t1` inputs works when it
is added:

- the copy is deep: `s1`'s lists get their own memory (a plain struct copy
  would share the arrays, and a model writing `s.x[i]` would change
  `s1.x[i]`);
- it doesn't allocate daily: `s1`'s lists are allocated on the first day and
  reused, grown if `s`'s get longer. A dynamic array keeps the allocator of its
  first allocation, and MONICA's first module step gets the model's allocator
  (the later ones a daily scratch arena), so `s1` lives as long as the module;
- it supports what the Odin generator emits for a State: numbers, bools,
  strings, dates, fixed arrays, lists of those; anything else panics with the
  type's name;
- for the current packages it changes nothing (they don't read `s1`) and costs
  a copy of a few hundred bytes a day.

The Python reference (`tools/module_reference.py`, which checks the generated
Odin against the generated Python) does the same: before each day, every
`x_t1` gets a copy of yesterday's `x` (`carry_t1`). PyCrop2ML's own
`test/cyml/odin_reference.py` doesn't yet; that would be a change in the
PyCrop2ML fork.

Checked with the real generator output: a one-unit package made from
SiriusQuality's `LeafNumber` (PyCrop2ML's `pheno_pkg` example), generated with
the pinned PyCrop2ML and stepped four days with ΔTT = 25 °C d and a
phyllochron of 100 °C d leaf-1:

| | Odin | Python |
|---|---|---|
| without the copy | 0.999 0.999 0.999 0.999 (`s1` is zero: the model's zero-phyllochron guard) | 0.25 0.25 0.25 0.25 |
| with the copy | 0.25 0.5 0.75 1 | 0.25 0.5 0.75 1 |

`tests/crop2ml_state_test.odin` covers the copy itself (deep, growing and
shrinking lists, no leaks, the first allocator kept) and a hand-written model
of the same form. (The full phenology package doesn't generate yet: the Odin
target has no rule for Python's `list.index`.)

### Rates and states

Crop2ML's variables are `state`, `rate`, `auxiliary` or `exogenous` (in our
packages' metadata: 294, 25, 128 and 155). The categories make the roles
visible, but Crop2ML doesn't require a parent to do all the integrating:

- **within a unit**, it is normal to compute rates and update the state at
  the end;
- **across units**, upstream units deliver rates (fluxes) and one unit, the
  owner of the state, integrates them - the `rate` category makes that hand-over
  visible.

So the rule is the one of section 7: *a state is changed by its owner; the
others hand over rates.* What the separation gains where several processes
act on the same state:

1. **The order of the processes doesn't change the result** - all see the
   state at the start of the day. In place, nitrification sees what
   decomposition left, and swapping the two changes the numbers.
2. **Who gets limited is explicit.** When several processes draw from one pool
   (NO3: denitrification, crop uptake, leaching), the owner sees all demands
   and can scale them if the pool doesn't suffice. In place, whoever runs
   first wins and the later ones are capped - a priority nobody decided.
3. **Mass balances can be checked**: the sum of the rates is the change of
   the state.
4. **Swapping a process is easier**: a replacement delivers the same rate.

Sequential in-place updating isn't simply wrong, though: as operator splitting
it is an established numerical method, and for fast, tightly coupled processes
(infiltration and redistribution of water) it can be more stable than summing
rates computed from the same start state. And moving a part of MONICA from
sequential updates to summed rates changes its results: a model change, to be
validated, not a restructuring.

**Where MONICA stands.** Already rate/state, or close:

| Where | How |
|---|---|
| crop → soil water | the crop computes `transpiration[]` per layer, soil moisture subtracts it from the water content - a hand-over across components |
| crop → soil NO3 | the crop computes `n_uptake_from_layer[]`, soil transport applies it |
| soil organic carbon | decomposition (`soil_organic_mit`) writes only deltas (`som_fast_delta`, `smb_slow_delta`, the AOM pools' deltas), `soil_organic_pool_update` adds them to the pools at the end and computes the carbon balance - rate/state within a component |
| soil N processes | urea hydrolysis, nitrification, denitrification compute their rates into their state, and their `*_apply` procedures change the layers |
| crop biomass | `organ_growth_increment` and `organ_senescence_increment` are the rates, the organ biomass is updated from them in the same procedure |
| temperature sums, vernalisation days | a daily increment added to a sum |

Where the separation changes results, MONICA has it behind switches, off by
default (MONICA 3's results):

1. **Soil mineral N (urea, NH4, NO2, NO3)** - `use_mineral_n_as_rates`
   (`core/soil/soil_mineral_n.odin`). By default the pools are changed in
   place, in sequence: urea hydrolysis adds NH4; decomposition mineralises or
   immobilises; volatilisation takes NH4, capped at what is there;
   nitrification moves NH4 to NO2 to NO3; denitrification takes NO3; soil
   transport then applies the crop's uptake and leaching. Each step is capped
   at what the previous ones left, so the call order is an undocumented
   priority. With the switch, each process delivers its demand from the
   state at the start of the day, and the owner (`mineral_n_apply`) limits
   and applies them under one explicit rule, described in the file's header.
2. **Soil water within the day** - `use_water_as_rates`. The transport part
   (infiltration, percolation) stays deliberate operator splitting; the
   losses and the capillary rise after it are computed from the same state,
   limited and applied by `soil_water_apply` (`core/soil/soil_moisture.odin`).

What is open about both (validation data, the sharing rule) is in
[`open-issues.md`](open-issues.md). The crop's internals are mostly rate →
state within a unit, which is fine; their questions are the previous-day
reads (section 5) and ownership (section 4), not rates.

## 10. Declared interfaces: global map, parameter lists, or something between

Sub-structs embedded with `using` only *sort* the crop's fields: a component
that reads `cm.leaf_area_index` through `^Crop_Module` declares nothing, and
an adapted algorithm that suddenly needs another component's value just
reads it - nothing shows that a dependency was added. This section explains
how MONICA declares inputs and outputs inside the crop (and the soil
components) without either of two extremes.

### The two extremes

**A global variable map (Simplace).** As far as we know Simplace's design, a
component declares every variable it uses - name, type, unit, range,
description, role (constant, input, output, state, rate) - and reaches other
values only through these declarations, linked by name in the solution file;
transformers adapt outputs to inputs through the same map. Its strength is that
the declaration *is* the access mechanism, so it can't drift from the code, and
users recombine components without recompiling. The costs: every access is a
lookup, a missing producer is found at load time instead of compile time, and
the call order still decides whether a reader sees today's or yesterday's value
(section 9).

**Everything as parameters and return values.** The compiler checks every
dependency, and a signature says exactly what a procedure takes and changes.
At the granularity of single procedures, though, the signatures get long, every
new dependency has to be threaded through several call levels, and the
plumbing outweighs the physics.

MONICA doesn't connect components dynamically, so it doesn't need the map's
runtime flexibility; what it takes from Simplace is the *self-description*.

### Input, state and output per component, wired in one place

MONICA declares at the level of the components (section 4), not of single
procedures. Phenology, for example (shortened, tags as in the code):

```odin
// What phenology_development reads on a day.
Phenology_In :: struct {
	mean_air_temperature: f64 `unit:"°C" src:"weather"`,
	soil_temperature_top: f64 `unit:"°C" src:"soil"`,
	water_stress:         f64 `unit:"0-1" src:"Water_Uptake" lag:"1d"`,
	n_stress:             f64 `unit:"0-1" src:"N_Status" lag:"1d"`,
	day_length_factor:    f64 `unit:"0-1" src:"Phenology" lag:"1d"`,
	oxygen_deficit:       f64 `unit:"0-1" src:"Stress"`,
	...
}

// Owned and persistent; written only by phenology's procedures.
Crop_Phenology :: struct {
	developmental_stage:     int,
	current_temperature_sum: [dynamic]f64 `unit:"°C d"`,
	vernalization_days:      f64 `unit:"d"`,
	...
}

phenology_development :: proc(ph: ^Crop_Phenology, ps: ^p.Crop_Parameters,
	input: Phenology_In) -> (reset_perennial: bool, irregular: bool) {...}
```

`crop_module_step` is the "solution file" - as code the compiler checks: it
fills each `*_In` from the weather, `Soil_To_Crop`, the carry-over and the
other components' states, and calls the components in order. The names
follow [`CONVENTIONS.md`](CONVENTIONS.md) §9b: state `Crop_<Component>`,
inputs `<Process>_In`, procedures `<component>_<process>(state, params,
input)`; `input`, not `in`, which is an Odin keyword.

- **The declaration is the signature.** A component sees its `In`, its own
  state and its parameters, nothing else. A new dependency is one field in
  `In` and one wiring line in the step - visible in the diff and in one
  predictable place, instead of a hidden read or a parameter threaded through
  three call levels.
- **Reading another component's state is free and enforced.** Odin parameters
  are immutable, and large structs are passed by reference internally, so a
  component that gets a struct by value can't write it, at no cost. Caveat:
  slices and dynamic arrays inside such a struct can still be written
  element-wise; read them, never write through them.
- **Inside a component, no ceremony.** Its helper procedures share its state
  freely and take scalars; that is cohesion, not coupling. The question "who
  reads what" matters between components, so that is where it is declared.
- **Metadata in struct tags.** Units, the source component (`src`), the lag
  (`lag:"1d"`) and optionally the role (`cat`: state, rate, auxiliary - the
  Crop2ML categories of section 9) are field tags, which `core:reflect` reads
  at runtime (`reflectpath` resolves the outputs by reflection the same way).
  From this one source, [`components.md`](components.md) - the dependency
  graph, the states and inputs - is generated instead of drawn by hand.
- **Checked.** Odin doesn't warn about struct fields nobody reads.
  `pixi run check-components` (`tools/component_check.py`) reports `In`
  fields a component never reads, same-day inputs filled before their source
  runs, `lag:"1d"` inputs that don't come from the carry-over, fields filled
  from another component than their `src`, and unit mismatches.

This changes only where a value comes from, not the floating-point operations
or their order, so the components give the same results as MONICA 3's
procedures. A new component - an alternative canopy model, say - is written
in this form from the start: its `In` says which phenology, growth and
weather values it needs, and it can be offered as an alternative in a
process slot ([`process-slots.md`](process-slots.md)).

### The order of evaluation

Three ways to handle it, from compatible to not:

1. **In place, with the order made explicit** - MONICA's way: the
   carry-over struct (section 5) holds yesterday's values, the `lag` tags
   mark every feedback, and `check-components` confirms that same-day edges
   follow the call order. Identical to MONICA 3.
2. **A derived order.** Components declare their same-day inputs, and the
   order is the topological sort of the graph. The results stay the same only
   while the derived order equals the current one; mainly a tooling question,
   not done.
3. **Two-phase rate/integrate**, as in DSSAT's CSM (`RATE`, then `INTEGR`):
   every component computes rates from the state at the start of the day, then
   each owner integrates. The order stops mattering, mass balances can be
   checked, and competing claims on a pool are limited explicitly (section 9).
   This changes the results, so MONICA uses it only behind switches, for soil
   mineral N and soil water (section 9).

### Designs not taken up

| Idea | Gain | Same results? |
|---|---|---|
| The perennial reset swaps a parameter reference instead of replacing the contents of `crop_params` | parameters stay immutable during a step (section 4) | probably |
| Unit-carrying types (`Kg_Per_Ha :: distinct f64`) | unit mismatches become compile errors | yes, but many casts; worth it at component boundaries at most (the unit tags and `check-components` cover part of it) |
| Global rate/integrate split (above, 3) | results independent of the order | no |
| Many sites per process, per-layer data as struct-of-arrays (`#soa`) | throughput for regional and HPC runs | per site yes, but a big restructuring |
| A declarative model description generating structs, wiring and docs (Crop2ML taken all the way) | one source of truth | in principle, but replaces handwritten code |
