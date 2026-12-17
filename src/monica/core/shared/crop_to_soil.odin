package shared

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

// What the crop's frost kill needs from soil moisture's snow and frost
// components (their state at the end of yesterday's soil step), instead of
// the C++'s `getSnowDepthAndCalcTempUnderSnow` callback into the model. The
// crop step doesn't change soil moisture, so taking it before the step reads
// the same values the callback read during it.
Snow_For_Crop :: struct {
	snow_depth:  f64 `unit:"mm" unit_guess:"high"`,
	frost_depth: f64 `unit:"m" unit_guess:"high"`,
}

// C++: frostcomponent::calcTemperatureUnderSnow on values: the soil frost's
// (calc_temperature_under_snow) and the crop's frost kill's (Snow_For_Crop),
// which has no Frost_Component.
temperature_under_snow :: proc(mean_air_temperature, snow_depth, frost_depth: f64) -> f64 {
	temperature_under_snow := 0.0
	if snow_depth / 100.0 < 0.01 {
		temperature_under_snow = mean_air_temperature
	} else if frost_depth < 0.01 {
		temperature_under_snow = mean_air_temperature
	} else {
		temperature_under_snow =
			mean_air_temperature / (1.0 + (10.0 * snow_depth / 100.0) / frost_depth)
	}
	return temperature_under_snow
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
