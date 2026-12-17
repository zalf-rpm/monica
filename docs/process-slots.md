# Process slots: alternatives to MONICA's processes

MONICA is not a modular model system: its processes are wired in the order
of the day (`core/monica_model.odin`, `crop/crop_module.odin`) and calibrated
together. Swapping processes freely, with transformations between modules at
runtime, would be slow, and every swap would ask for a recalibration. But
research needs a place to try another algorithm without digging through the
model. That place is a **process slot**: one point where MONICA's own
procedure can be replaced by another one.

A slot has

- a declared **input**, an `_In` struct the process reads (filled by plain
  field copies, `CONVENTIONS.md` §9b),
- its own **state** struct, the only thing it writes,
- and **one procedure** (a procedure type, or one call), chosen when the model
  is made: no lookup and no transformation during the run.

MONICA's calibrated procedure is always the default. An alternative is
switched on explicitly by a parameter and is a **research extension**: not
part of the calibrated model, in a package of its own whose header says what
it is and how far it is tested. Slots exist only where an alternative exists
or research has asked for one; a new one is added when it's needed.

## The slots

| Process | The slot | MONICA's own | Alternatives | Switched on by |
|---|---|---|---|---|
| Soil temperature | `Monica_Model.soil_temperature` (`Soil_Temperature_Impl`, `core/soil_temperature_impl.odin`) | `soil/soil_temperature.odin` | modules: Crop2ML/AMEI packages built in or as plugins ([`crop2ml-modules.md`](crop2ml-modules.md), [`module-plugins.md`](module-plugins.md)) | `modules` in the document |
| Evapotranspiration | `Soil_Moisture.et_module` (`Et_Module_Hook`, `soil/soil_moisture.odin`; the glue in `core/soil_evapotranspiration_impl.odin`) | `soil/soil_evapotranspiration.odin` | modules, as for soil temperature | `modules` in the document |
| Nitrification, denitrification, N2O production | `Soil_Organic.nitrify`, `denitrify`, `produce_n2o` (`Nitrification_Proc`, `Denitrification_Proc`, `N2O_Proc`, `soil/soil_nitrogen.odin`) | `soil/soil_nitrogen.odin` | STICS (`soil/stics/`, research) | soil organic parameters: `stics` `use_nit`, `use_denit`, `use_n2o`; the model fills the slots (`monica_model_choose_n_processes`) |
| Photosynthesis | the assimilation in `photosynthesis_step` (`crop/crop_photosynthesis.odin`) | the daily assimilation | hourly FvCB with O3 damage and VOC emissions (`crop/hourly/`, research): one call, `hourly_photosynthesis(Hourly_Photosynthesis_In)` | crop module parameter `use_hourly_fvcb_photosynthesis` (C3 crops) |

Two more connections look like slots but connect rather than replace: the
crop's dead roots go to the soil organic matter through a `Dead_Roots_Sink`,
and intercropping (`core/intercropping/`, research) reaches the crop through
`Crop_Ic_Hooks`. Both are procedures the model gives the crop, so that the
crop needs neither the soil's nor intercropping's code.

Soil temperature and evapotranspiration go further: their modules can also
run as **drivers** beside MONICA's own (only reported, not changing the
state), and can come from a plugin library. A slot with clean `_In` and
state structs can be offered that way later, through the same plugin
interface.

## Adding an alternative to a slot

Say, another N2O model:

1. A package of its own below the component's, e.g. `core/soil/my_n2o/`,
   importing `soil` (for the slot's types) and `shared`. It has a procedure
   of the slot's type - here `proc(o: ^soil.Soil_N2O, ps: ^p.Soil_Organic_Module_Parameters, input: soil.N2O_In)` -
   that reads only its input and writes only the state. `soil/stics/` is the
   example to follow.
2. Its parameters, and a switch, in the parameters (`src/monica/params/`)
   with their names in the formats (`src/monica/names/names.odin`).
3. The model chooses it: one line in `monica_model_choose_n_processes`
   (`core/monica_model.odin`).
4. The package header: a research extension, what it is, how it is switched
   on, how far it is tested.
5. A test scenario that runs it (`tests/extra_scenarios.py`), so that a later
   refactoring can't change it unnoticed. If it is a port, compare it once
   with the original and say so in the header. Tests guard against
   unintended changes; whether the process is right is the scientist's
   question.

MONICA's results don't change, because MONICA's own procedure stays the
default (the refactoring gate, `tests/refactor_gate.sh`, and the suites
check that).

## Adding a slot

When a process has no slot yet: give MONICA's own procedure a declared input
and its own state first (most crop and soil components have them already,
see [`components.md`](components.md)), then a procedure type and a field
holding it, set to MONICA's procedure where the component is made. The
results must stay identical; the gate shows it.
