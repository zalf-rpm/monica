package core

import "base:runtime"
import "core:fmt"

// The crop -> soil interface (architecture.md section 9, plan-component-
// interfaces.md phase A): what the soil components read from the crop,
// declared in one place instead of each holding a ^Crop_Module.

// What the crop gives the soil components on a day. Owned by Monica_Model,
// filled by crop_to_soil_of at the start of monica_model_general_step -
// after the crop step and the worksteps before it, right where the soil
// components used to read the crop - so the values are exactly those they
// read before.
//
// Bare soil (no crop module): all zero, which is what every reader used as
// its default.
//
// A crop that is being cleared (harvested or incorporated today, gone
// tomorrow; Monica_Model.clear_crop_upon_next_day) still has_crop: its step
// didn't run today, and the values are those it was left with. As in the
// C++, soil moisture treats such a crop as absent (`being_cleared`), while
// soil transport (N uptake), soil organic (NPP) and soil moisture's rooting
// depth read the values anyway.
Crop_To_Soil :: struct {
	has_crop:            bool,
	being_cleared:       bool,
	developmental_stage: int `unit:"" unit_guess:"high"`,
	// canopy - soil moisture, soil temperature
	soil_coverage:       f64 `unit:"0-1" unit_guess:"high"`,
	kc_factor:           f64 `unit:"1"`,
	kcb_factor:          f64 `unit:"1"`,
	crop_height:         f64 `unit:"m"`,
	leaf_area_index:     f64 `unit:"m2 m-2"`,
	aboveground_biomass: f64 `unit:"kgDM ha-1"`,
	// water - soil moisture
	reference_evapotranspiration: f64 `unit:"mm"`,
	net_radiation:                f64 `unit:"MJ m-2"`, // of reference_evapotranspiration
	remaining_evapotranspiration: f64 `unit:"mm"`,
	net_precipitation:            f64 `unit:"mm" unit_guess:"high"`,
	evaporated_from_intercept:    f64 `unit:"mm"`,
	rooting_layers:               int `unit:"layer#"`,
	// per layer; views of the crop's arrays (valid for the day they are filled)
	transpiration: []f64 `unit:"mm"`,
	// nitrogen - soil transport; per layer, a view like transpiration
	n_uptake_from_layer: []f64 `unit:"kgN m-2" unit_guess:"high"`,
	// carbon - soil organic
	net_primary_production: f64 `unit:"kgC ha-1"`,
}

crop_to_soil_of :: proc(cm: ^Crop_Module, being_cleared: bool) -> (cts: Crop_To_Soil) {
	if cm == nil {
		return
	}
	cts.has_crop = true
	cts.being_cleared = being_cleared
	cts.developmental_stage = cm.developmental_stage
	cts.soil_coverage = cm.soil_coverage
	cts.kc_factor = cm.kc_factor
	cts.kcb_factor = cm.kcb_factor
	cts.crop_height = cm.crop_height
	cts.leaf_area_index = cm.leaf_area_index
	cts.aboveground_biomass = cm.aboveground_biomass
	cts.reference_evapotranspiration = cm.reference_evapotranspiration
	cts.net_radiation = cm.et0.net_radiation
	cts.remaining_evapotranspiration = cm.remaining_evapotranspiration
	cts.net_precipitation = cm.net_precipitation
	cts.evaporated_from_intercept = cm.evaporated_from_intercept
	cts.rooting_layers = cm.rooting_layers
	cts.transpiration = cm.transpiration[:]
	cts.n_uptake_from_layer = cm.n_uptake_from_layer[:]
	cts.net_primary_production = cm.net_primary_production
	return
}

// The crop's side of the automatic irrigation trigger
// (apply_irrigation_via_trigger). Separate from Crop_To_Soil because the
// trigger is checked at other times of the day: in the crop step and by the
// AutomaticIrrigation workstep.
Irrigation_Crop_Window :: struct {
	has_crop:                      bool,
	current_total_temperature_sum: f64 `unit:"°C d"`,
	heat_sum_irrigation_start:     f64 `unit:"°C d"`,
	heat_sum_irrigation_end:       f64 `unit:"°C d"`,
}

irrigation_crop_window :: proc(cm: ^Crop_Module) -> Irrigation_Crop_Window {
	if cm == nil {
		return {}
	}
	return {
		has_crop = true,
		current_total_temperature_sum = cm.current_total_temperature_sum,
		heat_sum_irrigation_start = cm.crop_params.cultivar_params.heat_sum_irrigation_start,
		heat_sum_irrigation_end = cm.crop_params.cultivar_params.heat_sum_irrigation_end,
	}
}

// The events of a crop step (crop_module_step's result), instead of the
// C++'s `fireEvent` callback into the model. Their names in the model's
// current events: crop_event_names.
Crop_Events :: struct {
	emergence:              bool,
	anthesis:               bool,
	maturity:               bool,
	cereal_stem_elongation: bool,
	stage:                  int `unit:"" unit_guess:"high"`, // "Stage-<stage>" (1-based) on a stage change or right after sowing; 0: none
}

// The C++ event names, in the order the C++ step fires them. They stay in the
// model's event maps until the next day, so they must outlive the day's temp
// allocations: "Stage-<n>" comes from a table (formatted onto the heap beyond
// it, a few bytes per stage change).
crop_event_names :: proc(e: Crop_Events) -> (names: [5]string, n: int) {
	if e.emergence {names[n] = "emergence"; n += 1}
	if e.anthesis {names[n] = "anthesis"; n += 1}
	if e.maturity {names[n] = "maturity"; n += 1}
	if e.cereal_stem_elongation {names[n] = "cereal-stem-elongation"; n += 1}
	if e.stage > 0 {
		names[n] = e.stage < len(STAGE_EVENT_NAMES) ? STAGE_EVENT_NAMES[e.stage] : fmt.aprintf("Stage-%d", e.stage, allocator = runtime.heap_allocator())
		n += 1
	}
	return
}

@(private = "file", rodata)
STAGE_EVENT_NAMES := [?]string {
	"", "Stage-1", "Stage-2", "Stage-3", "Stage-4", "Stage-5", "Stage-6", "Stage-7", "Stage-8",
	"Stage-9", "Stage-10", "Stage-11", "Stage-12", "Stage-13", "Stage-14", "Stage-15", "Stage-16",
}

// What the crop's frost kill needs from soil moisture's snow and frost
// components (their state at the end of yesterday's soil step), instead of
// the C++'s `getSnowDepthAndCalcTempUnderSnow` callback into the model. The
// crop step doesn't change soil moisture, so taking it before the step reads
// the same values the callback read during it.
Snow_For_Crop :: struct {
	snow_depth:  f64 `unit:"mm" unit_guess:"high"`,
	frost_depth: f64 `unit:"m" unit_guess:"high"`,
}

snow_for_crop :: proc(sm: ^Soil_Moisture) -> Snow_For_Crop {
	return {snow_depth = sm.snow_component.snow_depth, frost_depth = sm.frost_component.frost_depth}
}

// The soil -> crop interface: what the crop reads from the soil column,
// instead of a ^Soil_Column (C++: the crop module's soilColumn reference).
// The layers are a view of the column's (read them, never write through
// them); the column's other values are copies, refreshed by soil_to_crop_of
// right before the crop's step. The crop step doesn't change the column, so
// they are what the crop read through the pointer during it.
Soil_To_Crop :: struct {
	layers:                   []Soil_Layer,
	number_of_organic_layers: int `unit:"layer#"`,
	groundwater_table_layer:  int `unit:"layer#"`,
	surface_water_storage:    f64 `unit:"mm"`,
	snow_depth:               f64 `unit:"mm"`, // the soil temperature's (yesterday's)
	surface_temperature:      f64 `unit:"°C"`,
}

soil_to_crop_of :: proc(sc: ^Soil_Column) -> Soil_To_Crop {
	return {
		layers = sc.layers[:],
		number_of_organic_layers = sc.number_of_organic_layers,
		groundwater_table_layer = sc.groundwater_table_layer,
		surface_water_storage = sc.surface_water_storage,
		snow_depth = sc.snow_depth,
		surface_temperature = sc.surface_temperature,
	}
}
