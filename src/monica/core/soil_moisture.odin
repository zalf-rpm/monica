// Port of src/core/soilmoisture.{h,cpp}: SoilMoisture, make_soil_moisture,
// step, and every soilmoisture:: proc.
//
// Deliberate deviations, both following soil_temperature.odin's precedent of
// dropping the `monica: *MonicaModel` back-pointer:
//
//  1. No `monica` field. The C++ struct's `MonicaModel &monica` is read in two
//     shapes: (a) `sm->monica.currentCropModule.get()->X` at 10 call sites
//     across `step`/`evapotranspiration`, and (b) `sm->monica.simPs.X` /
//     `sm->monica.dailySumIrrigationWater` (2 sites). For (a): the crop
//     values come as a `Crop_To_Soil` parameter (crop_to_soil.odin) -
//     neither `monica` nor the C++'s own `cropModule` field is ported. For
//     (b): `dualKcMethod`/`dailySumIrrigationWater` become explicit
//     parameters on `step`/`evapotranspiration`/`dual_kc_precomputation`,
//     the same move used for `p_timeStep` in `make_soil_temperature`.
//
// `siteParameters`/`envPs`/`cropPs` ARE kept as genuine fields (pointers, not
// values - Odin has no reference type): the C++ struct already stores these as
// direct `const X&` members, not read through `monica`, so there's no
// deviation to make there.
package core

import p "../params"
import "../soil"
import libc "core:c/libc"
import "core:log"

// C++: struct monica::SoilMoisture
//
// The fields are grouped by the process that owns them into sub-structs
// embedded with `using` (as Crop_Module's): `sm.actual_evaporation` still
// works, output paths (`soil_moisture.<field>`) too (reflectpath looks
// through `using`). Snow and frost are components of their own already.
Soil_Moisture :: struct {
	// NOTE(deviation): the evapotranspiration modules, nil without
	// (soil_evapotranspiration_impl.odin)
	modules:                  ^Modules,
	soil_column:              ^Soil_Column,
	site_params:              ^p.Site_Parameters,
	mod_params:               p.Soil_Moisture_Module_Parameters,
	env_params:               ^p.Environment_Parameters,
	crop_mod_params:          ^p.Crop_Module_Parameters,
	no_of_soil_layers:        int `unit:"layer#" unit_guess:"high"`,
	layer_thickness:          f64 `unit:"m" unit_guess:"high"`,
	leaching_depth_layer_idx: int `unit:"layer#" unit_guess:"high"`,
	// the processes: each a group of fields, snow and frost components
	using water:              Soil_Water_Balance,
	using et:                 Soil_Evapotranspiration,
	snow_component:           Snow_Component,
	frost_component:          Frost_Component,
}

// The water balance of the layers: infiltration, percolation, groundwater,
// capillary rise (soil_moisture_step)
Soil_Water_Balance :: struct {
	net_precipitation:       f64 `unit:"mm" unit_guess:"high"`,
	infiltration:            f64 `unit:"mm"`,
	surface_runoff:          f64 `unit:"mm"`,
	sum_surface_runoff:      f64 `unit:"mm" unit_guess:"high"`,
	percolation_rate:        [dynamic]f64 `unit:"mm d-1"`,
	gravitational_water:     [dynamic]f64 `unit:"mm" unit_guess:"high"`,
	water_flux_below:        f64 `unit:"mm" unit_guess:"high"`,
	moisture_below:          f64 `unit:"m3 m-3" unit_guess:"high"`,
	field_capacity_below:    f64 `unit:"m3 m-3" unit_guess:"high"`,
	pore_volume_below:       f64 `unit:"m3 m-3" unit_guess:"high"`,
	lambda_below:            f64 `unit:"1" unit_guess:"high"`,
	groundwater_table_layer: int `unit:"layer#" unit_guess:"high"`, // C++ size_t
	groundwater_added:       f64 `unit:"mm" unit_guess:"high"`,
	// NOTE(deviation): for the water balance (mass_balance.odin) with a
	// groundwater table within 10 m (percolation_with_groundwater,
	// groundwater_replenishment): the water the groundwater gives the profile
	// today, net (< 0: takes) - the layers at the table set to saturation, the
	// percolation into the table and below the profile, the excess the
	// replenishment can't place. Replaces water_flux_below in the balance then.
	groundwater_inflow:      f64 `unit:"mm"`,
	with_groundwater:        bool,
	capillary_water:         [dynamic]f64 `unit:"mm"`,
	capillary_water70:       [dynamic]f64 `unit:"mm"`,
	// NOTE(deviation): the water capillary rise added today, for the water
	// balance (mass_balance.odin)
	capillary_rise_added:    f64 `unit:"mm"`,
	// intercropping with shared water use, the first crop's soil: the other
	// crop's actual transpiration per layer and its sum (soil_water_apply)
	shared_transpiration:     [dynamic]f64 `unit:"mm"`,
	shared_transpiration_sum: f64 `unit:"mm"`,
	// NOTE(deviation): the water added today to keep the minimum moisture
	// after evapotranspiration (0.01), for the water balance (mass_balance.odin)
	minimum_moisture_added:  f64 `unit:"mm"`,
	available_water:         [dynamic]f64 `unit:"mm"`,
	soil_moisture_deficit:   f64 `unit:"m3 m-3"`,
	heat_conductivity:       [dynamic]f64 `unit:"J m-1 d-1"`,
	total_water_removal:     f64 `unit:"m3" unit_guess:"low"`,
}

// C++: kj::Own<SoilMoisture> monica::makeSoilMoisture(MonicaModel&, const
//        SoilMoistureModuleParameters&)
//
// Takes soil_column/site_parameters/env_ps/crop_ps/p_layer_thickness directly
// instead of a MonicaModel& - see the package comment. Returns by value,
// matching make_soil_column/make_soil_temperature's precedent. Inlines C++'s
// soilmoisture::initializeFromParams(SoilMoisture*), which has no other
// caller; p_layer_thickness stands in for the C++'s `mm.simPs.p_LayerThickness`
// - see the package comment.
make_soil_moisture :: proc(
	soil_column: ^Soil_Column,
	site_parameters: ^p.Site_Parameters,
	mod_params: p.Soil_Moisture_Module_Parameters,
	env_params: ^p.Environment_Parameters,
	crop_mod_params: ^p.Crop_Module_Parameters,
	layer_thickness: f64,
	allocator := context.allocator,
) -> Soil_Moisture {
	sm: Soil_Moisture
	sm.kc_factor = 0.6
	sm.irrigation_wetted_fraction = 1.0
	sm.reference_evapotranspiration = 6.0

	sm.soil_column = soil_column
	sm.site_params = site_parameters
	sm.mod_params = mod_params
	sm.env_params = env_params
	sm.crop_mod_params = crop_mod_params

	sc := sm.soil_column

	sm.no_of_soil_layers = len(sc.layers)
	no_of_mois_layers := sm.no_of_soil_layers + 1

	resize(&sm.available_water, no_of_mois_layers)
	resize(&sm.capillary_water, no_of_mois_layers)
	resize(&sm.capillary_water70, no_of_mois_layers)
	resize(&sm.evaporation, no_of_mois_layers)
	resize(&sm.evapotranspiration, no_of_mois_layers)
	resize(&sm.gravitational_water, no_of_mois_layers)
	resize(&sm.heat_conductivity, no_of_mois_layers)
	resize(&sm.percolation_rate, no_of_mois_layers)
	resize(&sm.residual_evapotranspiration, no_of_mois_layers)
	resize(&sm.transpiration, no_of_mois_layers)

	sm.layer_thickness = layer_thickness
	sm.leaching_depth_layer_idx =
		int(libc.floor(0.5 + (sm.env_params.leaching_depth / layer_thickness))) - 1

	initialize_snow_component(&sm.snow_component, sc, &sm.mod_params)
	initialize_frost_component(
		&sm.frost_component,
		sc,
		sm.mod_params.hydraulic_conductivity_reduction,
		sm.env_params.time_step,
		allocator,
	)

	return sm
}

// What the soil moisture reads on a day (filled by monica_model_general_step)
Soil_Moisture_In :: struct {
	// C++: monica.currentCropModule, monica.clearCropUponNextDay() (crop_to_soil.odin)
	crop:                 Crop_To_Soil `src:"crop"`,
	groundwater_depth:    f64 `unit:"m" src:"site"`,
	precipitation:        f64 `unit:"mm" src:"weather"`,
	max_air_temperature:  f64 `unit:"°C" src:"weather"`,
	min_air_temperature:  f64 `unit:"°C" src:"weather"`,
	mean_air_temperature: f64 `unit:"°C" src:"weather"`,
	relative_humidity:    f64 `unit:"0-1" src:"weather"`,
	wind_speed:           f64 `unit:"m s-1" src:"weather"`,
	wind_speed_height:    f64 `unit:"m" src:"site"`,
	global_radiation:     f64 `unit:"MJ m-2" src:"weather"`,
	// NOTE(deviation): for the ET0's global radiation when there is none
	// (crop_radiation), as the crop's ET0 has it; < 0 without them in the climate data
	sunshine_hours:       f64 `unit:"h" src:"weather"`,
	julian_day:           int `unit:"" src:"weather"`,
	// from the climate data; < 0: none, MONICA's own
	external_et0:         f64 `unit:"mm" src:"weather"`,
	// C++: monica.dailySumIrrigationWater
	irrigation:           f64 `unit:"mm" src:"irrigation"`,
	// C++: monica.simPs.dualKcMethod
	dual_kc_method:       bool `unit:"" src:"simulation parameters"`,
	// intercropping with shared water use, the first crop's soil: the other
	// crop's transpiration per layer (nil: none; non-nil takes the rates path)
	other_transpiration:  []f64 `unit:"mm" src:"intercropping"`,
}

// C++: void monica::soilmoisture::step(SoilMoisture*, double, double, double,
//        double, double, double, double, double, int, double)
//
// Named soil_moisture_step, not step - see soil_temperature_step's comment on
// why (this package mirrors the C++ src/core/, not individual C++ namespaces).
// The C++'s parameters and what it reads through `monica` are `input`. The
// order of the processes is the C++'s: snow, frost, infiltration,
// percolation and groundwater, evapotranspiration, capillary rise.
soil_moisture_step :: proc(sm: ^Soil_Moisture, input: Soil_Moisture_In) {
	crop := input.crop
	groundwater_depth_m := input.groundwater_depth
	precipitation_mm := input.precipitation
	avg_air_temp_deg_c := input.mean_air_temperature

	sc := sm.soil_column

	for i in 0 ..< sm.no_of_soil_layers {
		sc.layers[i].water_flux = 0.0
	}

	sm.moisture_below = sc.layers[sm.no_of_soil_layers - 1].moisture
	sm.water_flux_below = 0.0
	sm.field_capacity_below = sc.layers[sm.no_of_soil_layers - 1].field_capacity
	sm.pore_volume_below = sc.layers[sm.no_of_soil_layers - 1].pore_volume
	sm.lambda_below = sc.layers[sm.no_of_soil_layers - 1].lambda

	dev_stage := 0
	// C++: if (monica.isCropPlanted() && !monica.clearCropUponNextDay()): a
	// harvested crop, whose step no longer runs, is no crop here
	if crop.has_crop && !crop.being_cleared {
		dev_stage = crop.developmental_stage
		if dev_stage > 0 {
			sm.net_precipitation = crop.net_precipitation
		} else {
			sm.net_precipitation = precipitation_mm
		}
	} else {
		sm.net_precipitation = precipitation_mm
	}
	evapotranspiration_cover(&sm.et, &sm.mod_params, crop)

	// Recalculates current depth of groundwater table
	sm.groundwater_table_layer = sm.no_of_soil_layers + 2
	for i := sm.no_of_soil_layers - 1;
	    i >= 0 &&
	    int(sc.layers[i].moisture * 10000) == int(sc.layers[i].pore_volume * 10000); {
		sm.groundwater_table_layer = i
		i -= 1
	}

	oscill_ground_water_layer := int(groundwater_depth_m / sc.layers[0].thickness)
	if (sm.groundwater_table_layer > oscill_ground_water_layer &&
		   sm.groundwater_table_layer < sm.no_of_soil_layers + 2) ||
	   sm.groundwater_table_layer >= sm.no_of_soil_layers + 2 {
		sm.groundwater_table_layer = oscill_ground_water_layer
	}

	sc.groundwater_table_layer = sm.groundwater_table_layer

	// calculates snow layer water storage and release
	calc_snow_layer(&sm.snow_component, avg_air_temp_deg_c, sm.net_precipitation)

	// Calculates frost and thaw depth and switches lambda
	calc_soil_frost(&sm.frost_component, avg_air_temp_deg_c, sm.snow_component.snow_depth)

	// calculates infiltration of water from surface
	// NOTE(deviation): with use_infiltration_by_depth, what went straight into the
	// layers below the top one (see infiltration)
	deep_fill: []f64
	if sm.mod_params.use_infiltration_by_depth {
		deep_fill = make([]f64, sm.no_of_soil_layers, context.temp_allocator)
	}
	sm.groundwater_inflow = 0.0 // the water balance, see the field
	infiltration(sm, sm.snow_component.water_to_infiltrate, deep_fill)

	if 0.0 < groundwater_depth_m && groundwater_depth_m <= 10.0 {
		percolation_with_groundwater(sm, oscill_ground_water_layer)
		groundwater_replenishment(sm)
	} else {
		percolation_without_groundwater(sm)
		backwater_replenishment(sm)
	}

	// the water that went straight into deeper layers passed the upper
	// boundaries of the layers it went to (soil transport moves solutes with it)
	if sm.mod_params.use_infiltration_by_depth {
		passed := 0.0
		for j := len(deep_fill) - 1; j >= 1; j -= 1 {
			passed += deep_fill[j]
			sc.layers[j].water_flux += passed
		}
	}

	et_in := Evapotranspiration_In {
		max_air_temperature         = input.max_air_temperature,
		min_air_temperature         = input.min_air_temperature,
		mean_air_temperature        = input.mean_air_temperature,
		relative_humidity           = input.relative_humidity,
		wind_speed                  = input.wind_speed,
		wind_speed_height           = input.wind_speed_height,
		global_radiation            = input.global_radiation,
		sunshine_hours              = input.sunshine_hours,
		precipitation               = input.precipitation,
		julian_day                  = input.julian_day,
		external_et0                = input.external_et0,
		irrigation                  = input.irrigation,
		dual_kc_method              = input.dual_kc_method,
		developmental_stage         = dev_stage,
		crop                        = crop,
		snow_depth                  = sm.snow_component.snow_depth,
		surface_water_storage       = sc.surface_water_storage,
		soil_layers                 = sc.layers[:],
		layer_thickness             = sm.layer_thickness,
		latitude                    = sm.site_params.latitude,
		elevation                   = sm.site_params.elevation,
		reference_albedo            = sm.crop_mod_params.reference_albedo,
		latent_heat_of_vaporization = sm.crop_mod_params.latent_heat_of_vaporization,
	}
	// NOTE(deviation): evapotranspiration modules (soil_evapotranspiration_impl.odin)
	if sm.mod_params.use_water_as_rates || input.other_transpiration != nil {
		// the losses and the capillary rise from this state, then applied
		// together (soil_water_apply)
		if sm.modules == nil {
			evapotranspiration(&sm.et, &sm.mod_params, et_in)
			sc.surface_water_storage -= sm.evaporated_from_surface
		} else {
			evapotranspiration_with_modules(sm, et_in)
		}
		cr_layer, cr_water := capillary_rise_rate(sm, crop)
		soil_water_apply(sm, cr_layer, cr_water, input.other_transpiration)
		return
	}
	if sm.modules == nil {
		evapotranspiration(&sm.et, &sm.mod_params, et_in)
		soil_moisture_take_evapotranspiration(sm)
	} else {
		evapotranspiration_with_modules(sm, et_in)
	}

	capillary_rise(sm, crop)
}

// use_water_as_rates: the layers' evaporation and transpiration (the crop's)
// and the capillary rise, all computed from the state after infiltration and
// percolation, limited and applied together. The rule, as mineral_n_apply's:
// - a layer can give its water above the minimum moisture (0.01) plus what
//   the capillary rise brings into it today;
// - the transpiration is a committed claim (the crop has computed its water
//   stress and growth with it), cut only if it alone exceeds that;
// - the evaporation gets what is left.
// No water is added to keep the minimum moisture (minimum_moisture_added
// stays 0); the reported evaporation and transpiration are the actual ones.
soil_water_apply :: proc(sm: ^Soil_Moisture, cr_layer: int, cr_water: f64, other_transpiration: []f64 = nil) {
	sc := sm.soil_column
	sm.minimum_moisture_added = 0.0
	sm.shared_transpiration_sum = 0.0
	if other_transpiration != nil {
		resize(&sm.shared_transpiration, sm.no_of_soil_layers)
	}
	if cr_layer >= 0 {
		capillary_rise_apply(sm, cr_layer, cr_water)
	}
	if !sm.took_from_layers && other_transpiration == nil {
		return
	}
	cut_evaporation, cut_transpiration := 0.0, 0.0
	for i in 0 ..< sm.no_of_soil_layers {
		layer := &sc.layers[i]
		// the capillary rise is in the layer's moisture already
		available := max(0.0, moisture_to_mm(layer.moisture - MINIMUM_MOISTURE, sm.layer_thickness))
		// (without a potential ET today: no evaporation, no own transpiration)
		own := sm.took_from_layers ? sm.transpiration[i] : 0.0
		evaporation_demand := sm.took_from_layers ? sm.evaporation[i] : 0.0
		transpiration: f64
		taken: f64 // by the crops
		if other_transpiration == nil {
			transpiration = min(own, available)
			taken = transpiration
		} else {
			// intercropping, shared water use: both crops' transpiration, cut
			// by the same factor if together they exceed the water there
			other := other_transpiration[i]
			claim := own + other
			if claim > available {
				factor := available / claim
				transpiration = own * factor
				other *= factor
			} else {
				transpiration = own
			}
			sm.shared_transpiration[i] = other
			sm.shared_transpiration_sum += other
			taken = transpiration + other
		}
		evaporation := max(0.0, min(evaporation_demand, available - taken))
		cut_transpiration += own - transpiration
		cut_evaporation += evaporation_demand - evaporation
		sm.transpiration[i] = transpiration
		sm.evaporation[i] = evaporation
		sm.evapotranspiration[i] = evaporation + transpiration
		layer.moisture -= (sm.evapotranspiration[i] + (taken - transpiration)) / 1000.0 / sm.layer_thickness
	}
	sm.actual_transpiration -= cut_transpiration
	sm.actual_evaporation -= cut_evaporation
	sm.actual_evapotranspiration -= cut_transpiration + cut_evaporation
}

// the moisture evapotranspiration leaves a layer at least with [m3 m-3]
MINIMUM_MOISTURE :: 0.01

// The layers lose the water the evapotranspiration took, the surface water
// what evaporated from it (evapotranspiration, soil_evapotranspiration.odin).
soil_moisture_take_evapotranspiration :: proc(sm: ^Soil_Moisture) {
	sc := sm.soil_column
	sc.surface_water_storage -= sm.evaporated_from_surface
	sm.minimum_moisture_added = 0.0
	if !sm.took_from_layers {
		return
	}
	for i_layer in 0 ..< sm.no_of_soil_layers {
		scl_i := &sc.layers[i_layer]
		scl_i.moisture -= (sm.evapotranspiration[i_layer] / 1000.0 / sm.layer_thickness)

		// Generelle Begrenzung des Evaporationsentzuges
		if scl_i.moisture < MINIMUM_MOISTURE {
			sm.minimum_moisture_added += moisture_to_mm(MINIMUM_MOISTURE - scl_i.moisture, sm.layer_thickness)
			scl_i.moisture = MINIMUM_MOISTURE
		}
	}
}

// NOTE(deviation): the number of layers down to mod_params.infiltration_depth
// (at least the top one)
infiltration_layers :: proc(sm: ^Soil_Moisture) -> int {
	n := int(sm.mod_params.infiltration_depth / sm.layer_thickness + 0.5)
	return clamp(n, 1, sm.no_of_soil_layers)
}

// C++: void monica::soilmoisture::infiltration(SoilMoisture*, double)
//
// NOTE(deviation): with mod_params.use_infiltration_by_depth the infiltration is
// limited by the free pore space down to infiltration_depth instead of the top
// layer's, the moisture deficit is the mean over that depth, and the water
// fills these layers from the top; deep_fill gets what went into each layer
// below the top one. Off, the C++.
infiltration :: proc(sm: ^Soil_Moisture, water_to_infiltrate: f64, deep_fill: []f64 = nil) {
	sc := sm.soil_column
	scl_0 := &sc.layers[0]

	sm.infiltration = 0.0
	sm.interception = 0.0
	sm.surface_runoff = 0.0
	sm.groundwater_added = 0.0
	sm.actual_transpiration = 0.0

	surface_water_storage_old := sc.surface_water_storage

	sc.surface_water_storage += water_to_infiltrate

	sm.soil_moisture_deficit = (scl_0.pore_volume - scl_0.moisture) / scl_0.pore_volume
	// the free pore space the day's infiltration may fill [mm]
	free_pore_space := (scl_0.pore_volume - scl_0.moisture) * 1000.0 * sm.layer_thickness
	by_depth := sm.mod_params.use_infiltration_by_depth
	n_inf := 1
	if by_depth {
		n_inf = infiltration_layers(sm)
		free_pore_space = 0.0
		pore_volume := 0.0
		for i in 0 ..< n_inf {
			l := sc.layers[i]
			free_pore_space += max(0.0, l.pore_volume - l.moisture) * 1000.0 * sm.layer_thickness
			pore_volume += l.pore_volume * 1000.0 * sm.layer_thickness
		}
		sm.soil_moisture_deficit = free_pore_space / pore_volume
	}
	reduced_hydraulic_conductivity :=
		sm.mod_params.saturated_hydraulic_conductivity *
		sm.mod_params.hydraulic_conductivity_reduction

	if reduced_hydraulic_conductivity > 0.0 {
		potential_infiltration :=
			reduced_hydraulic_conductivity *
			0.2 *
			sm.soil_moisture_deficit *
			sm.soil_moisture_deficit

		sm.infiltration = min(sc.surface_water_storage, potential_infiltration)

		sm.infiltration = min(sm.infiltration, free_pore_space)

		sm.infiltration = max(0.0, sm.infiltration)
	} else {
		sm.infiltration = 0.0
	}

	if sm.infiltration > 0.0 {
		sc.surface_water_storage -= sm.infiltration
	}

	if sc.surface_water_storage >
	   (10.0 * sm.mod_params.surface_roughness / (sm.site_params.slope + 0.001)) {
		run_off_factor :=
			0.02 + (sm.mod_params.surface_roughness / 4.0) + (sm.soil_coverage / 15.0)
		if sm.site_params.slope < 0.0 || sm.site_params.slope > 1.0 {
			log.warn("Slope value out ouf boundary")
		} else if sm.site_params.slope == 0.0 {
			sm.surface_runoff = 0.0
		} else if sm.site_params.slope > run_off_factor {
			sm.surface_runoff += sc.surface_water_storage
		} else {
			sm.surface_runoff +=
				((sm.site_params.slope * run_off_factor) /
					(run_off_factor * run_off_factor)) *
				sc.surface_water_storage
		}

		sc.surface_water_storage -= sm.surface_runoff
	}

	if by_depth {
		// fill the layers from the top, each up to its saturation
		left := sm.infiltration
		for i in 0 ..< n_inf {
			l := &sc.layers[i]
			add := left
			if i < n_inf - 1 {
				add = min(left, max(0.0, l.pore_volume - l.moisture) * 1000.0 * sm.layer_thickness)
			}
			l.moisture += add / 1000.0 / sm.layer_thickness
			if i > 0 && i < len(deep_fill) {
				deep_fill[i] = add
			}
			left -= add
		}
	} else {
		scl_0.moisture += (sm.infiltration / 1000.0 / sm.layer_thickness)
	}

	scl_0.water_flux = sm.infiltration

	if scl_0.moisture > scl_0.field_capacity {
		sm.gravitational_water[0] =
			(scl_0.moisture - scl_0.field_capacity) * 1000.0 * sm.layer_thickness
		lambda_reduced := scl_0.lambda * sm.frost_component.lambda_reduction[0]
		percolation_factor := 1 + lambda_reduced * sm.gravitational_water[0]
		sm.percolation_rate[0] =
			(sm.gravitational_water[0] * sm.gravitational_water[0] * lambda_reduced) /
			percolation_factor
		if sm.percolation_rate[0] > sm.mod_params.max_percolation_rate {
			sm.percolation_rate[0] = sm.mod_params.max_percolation_rate
		}
		sm.gravitational_water[0] = sm.gravitational_water[0] - sm.percolation_rate[0]
		sm.gravitational_water[0] = max(0.0, sm.gravitational_water[0])

		scl_0.moisture =
			scl_0.field_capacity + (sm.gravitational_water[0] / 1000.0 / sm.layer_thickness)

		if sm.groundwater_table_layer <= 1 {
			// the water balance: the percolation went to the groundwater
			sm.groundwater_inflow -= sm.percolation_rate[0]
			sm.percolation_rate[0] = 0.0
		}

		if sm.groundwater_table_layer == 0 {
			sm.percolation_rate[0] = 0.0

			if scl_0.moisture > scl_0.pore_volume {
				sm.surface_runoff +=
					(scl_0.moisture - scl_0.pore_volume) * 1000.0 * sm.layer_thickness
				scl_0.moisture = scl_0.pore_volume
				return
			}
		}
	} else if scl_0.moisture <= scl_0.field_capacity {
		sm.percolation_rate[0] = 0.0
		sm.gravitational_water[0] = 0.0
	}

	// Check water balance
	if libc.fabs(
		   (surface_water_storage_old + water_to_infiltrate) -
		   (sm.surface_runoff + sm.infiltration + sc.surface_water_storage),
	   ) >
	   0.01 {
		log.warn("water balance wrong!")
	}

	sc.layers[1].water_flux = sm.percolation_rate[0]
	sm.sum_surface_runoff += sm.surface_runoff
}

// C++: void monica::soilmoisture::capillaryRise(SoilMoisture*)
//
// `crop.rooting_depth` is read for a crop being cleared too, as in the C++.
capillary_rise :: proc(sm: ^Soil_Moisture, crop: Crop_To_Soil, allocator := context.allocator) {
	layer, water := capillary_rise_rate(sm, crop, allocator)
	if layer >= 0 {
		capillary_rise_apply(sm, layer, water)
	}
}

// The layer the capillary rise fills today and the water [m3 m-2] (-1: none)
capillary_rise_rate :: proc(
	sm: ^Soil_Moisture,
	crop: Crop_To_Soil,
	allocator := context.allocator,
) -> (
	layer: int,
	water: f64,
) {
	layer = -1
	sc := sm.soil_column
	sm.capillary_rise_added = 0.0

	rooting_depth := crop.has_crop ? crop.rooting_layers : 0

	// NOTE(c++-quirk): C++ computes this as size_t arithmetic
	// (max(size_t(1), groundwater_table_layer - vc_RootingDepth)): if
	// vc_RootingDepth ever exceeds groundwater_table_layer the subtraction
	// wraps to a huge positive number rather than going negative, reproduced
	// here with explicit uint arithmetic. Dormant without a crop
	// (vc_RootingDepth always 0); matters for a crop whose roots reach below
	// a shallow water table.
	groundwater_distance := max(
		uint(1),
		uint(sm.groundwater_table_layer) - uint(rooting_depth),
	)

	if f64(groundwater_distance) * sm.layer_thickness <= 2.70 {
		for i in 0 ..< sm.no_of_soil_layers {
			scl_i := &sc.layers[i]
			sm.capillary_water[i] = scl_i.field_capacity - scl_i.permanent_wilting_point
			sm.available_water[i] = scl_i.moisture - scl_i.permanent_wilting_point

			if sm.available_water[i] < 0.0 {
				sm.available_water[i] = 0.0
			}

			sm.capillary_water70[i] = 0.7 * sm.capillary_water[i]
		}

		start_layer_idx := min(sm.groundwater_table_layer, sm.no_of_soil_layers - 1)
		cr := soil.read_capillary_rise_rates(allocator)
		for i := start_layer_idx; i >= 0; i -= 1 {
			scl_i := &sc.layers[i]
			assert(len(scl_i.ka5_texture_class) > 0)
			rate := min(
				0.01,
				soil.capillary_rise_rates_get_rate(
					cr,
					scl_i.ka5_texture_class,
					// NOTE(deviation): the distance in dm, as the table is
					// (the C++: in layers, which is that with 10 cm layers)
					max(1, int(libc.round(f64(groundwater_distance) * sm.layer_thickness * 10.0))),
				),
			)
			if sm.available_water[i] < sm.capillary_water70[i] {
				return i, rate
			}
		}
	}
	return
}

// The capillary rise's water into layer `layer`, through the layers below it
// up from the groundwater
capillary_rise_apply :: proc(sm: ^Soil_Moisture, layer: int, water: f64) {
	sc := sm.soil_column
	start_layer_idx := min(sm.groundwater_table_layer, sm.no_of_soil_layers - 1)
	sm.capillary_rise_added += water * 1000.0
	sc.layers[layer].moisture += water / sm.layer_thickness
	for j := start_layer_idx; j >= layer; j -= 1 {
		sc.layers[j].water_flux -= water * 1000.0
	}
}

// C++: void monica::soilmoisture::percolationWithGroundwater(SoilMoisture*, size_t)
percolation_with_groundwater :: proc(sm: ^Soil_Moisture, oscill_groundwater_layer: int) {
	sm.groundwater_added = 0.0
	sm.with_groundwater = true
	sc := sm.soil_column
	groundwater_discharge := sm.mod_params.groundwater_discharge
	// the water balance: the water on its way from layer i to ib that has
	// really left layer i (infiltration took the top layer's from it; a
	// percolation rate that wasn't taken from a layer is 0 here)
	in_transit := sm.percolation_rate[0]

	for i in 0 ..< sm.no_of_soil_layers {
		ib := i + 1
		// below the profile (ib == no_of_soil_layers) is outside the balance:
		// what goes there leaves
		below_profile := ib == sm.no_of_soil_layers
		if below_profile {
			sm.groundwater_inflow -= in_transit
		}

		soil_moisture_ib := &sm.moisture_below
		water_flux_ib := &sm.water_flux_below
		field_capacity_ib := &sm.field_capacity_below
		lambda_ib := &sm.lambda_below
		pore_volume_ib := &sm.pore_volume_below

		if ib < sm.no_of_soil_layers {
			scl_ib := &sc.layers[ib]
			soil_moisture_ib = &scl_ib.moisture
			water_flux_ib = &scl_ib.water_flux
			field_capacity_ib = &scl_ib.field_capacity
			lambda_ib = &scl_ib.lambda
			pore_volume_ib = &scl_ib.pore_volume
		}

		if sm.groundwater_table_layer > ib {
			// well above groundwater table
			soil_moisture_ib^ += sm.percolation_rate[i] / 1000.0 / sm.layer_thickness
			water_flux_ib^ = sm.percolation_rate[i]

			if soil_moisture_ib^ > field_capacity_ib^ {
				sm.gravitational_water[ib] =
					(soil_moisture_ib^ - field_capacity_ib^) * 1000.0 * sm.layer_thickness

				lambda_reduced := lambda_ib^ * sm.frost_component.lambda_reduction[ib]
				percolation_factor := 1 + lambda_reduced * sm.gravitational_water[ib]
				sm.percolation_rate[ib] =
					(sm.gravitational_water[ib] * sm.gravitational_water[ib] * lambda_reduced) /
					percolation_factor

				sm.gravitational_water[ib] = sm.gravitational_water[ib] - sm.percolation_rate[ib]

				if sm.gravitational_water[ib] < 0 {
					sm.gravitational_water[ib] = 0.0
				}

				soil_moisture_ib^ =
					field_capacity_ib^ +
					(sm.gravitational_water[ib] / 1000.0 / sm.layer_thickness)

				if soil_moisture_ib^ > pore_volume_ib^ {
					sm.gravitational_water[ib] =
						(soil_moisture_ib^ - pore_volume_ib^) * 1000.0 * sm.layer_thickness
					soil_moisture_ib^ = pore_volume_ib^
					sm.percolation_rate[ib] += sm.gravitational_water[ib]
				}
			} else {
				sm.percolation_rate[ib] = 0.0
				sm.gravitational_water[ib] = 0.0
			}
			in_transit = sm.percolation_rate[ib] // taken from layer ib
		} else if sm.groundwater_table_layer == ib {
			// when the layer directly above groundwater table is reached
			if sm.groundwater_table_layer >= oscill_groundwater_layer {
				soil_moisture_ib^ += sm.percolation_rate[i] / 1000.0 / sm.layer_thickness
				sm.percolation_rate[ib] = groundwater_discharge
				water_flux_ib^ = sm.percolation_rate[i]
				in_transit = 0.0 // the discharge isn't taken from layer ib
			} else {
				soil_moisture_ib^ +=
					(sm.percolation_rate[i] - groundwater_discharge) /
					1000.0 /
					sm.layer_thickness
				sm.percolation_rate[ib] = groundwater_discharge
				water_flux_ib^ = groundwater_discharge
				in_transit = groundwater_discharge // kept back from layer ib
			}

			if soil_moisture_ib^ >= pore_volume_ib^ {
				sm.groundwater_added =
					(soil_moisture_ib^ - pore_volume_ib^) * 1000.0 * sm.layer_thickness

				soil_moisture_ib^ = pore_volume_ib^

				if sm.groundwater_added <= 0.0 {
					sm.groundwater_added = 0.0
				}
				// from below the profile: the replenishment brings it in
				if below_profile {
					sm.groundwater_inflow += sm.groundwater_added
				}
			}
		} else if sm.groundwater_table_layer < ib {
			// when the groundwater table is reached: saturated, what
			// percolates into it goes to the groundwater
			if !below_profile {
				sm.groundwater_inflow +=
					moisture_to_mm(pore_volume_ib^ - soil_moisture_ib^, sm.layer_thickness) - in_transit
			}
			in_transit = 0.0
			soil_moisture_ib^ = pore_volume_ib^

			if sm.groundwater_table_layer >= oscill_groundwater_layer {
				sm.percolation_rate[ib] = sm.percolation_rate[i]
				sc.layers[i].water_flux = sm.percolation_rate[ib]
			} else {
				sm.percolation_rate[ib] = groundwater_discharge
				sc.layers[i].water_flux = groundwater_discharge
			}
		}
	}

	if sm.leaching_depth_layer_idx == sm.no_of_soil_layers {
		sc.flux_at_lower_boundary = sm.water_flux_below
	} else {
		sc.flux_at_lower_boundary = sc.layers[sm.leaching_depth_layer_idx].water_flux
	}
}

// C++: void monica::soilmoisture::groundwaterReplenishment(SoilMoisture*)
groundwater_replenishment :: proc(sm: ^Soil_Moisture) {
	start_layer := sm.groundwater_table_layer
	if start_layer > sm.no_of_soil_layers - 1 {
		start_layer = sm.no_of_soil_layers - 1
	}

	sc := sm.soil_column

	for i := start_layer; i >= 0; i -= 1 {
		ib := i + 1

		soil_moisture_i := &sc.layers[i].moisture
		pore_volume_i := &sc.layers[i].pore_volume

		water_flux_ib := &sm.water_flux_below

		if ib < sm.no_of_soil_layers {
			water_flux_ib = &sc.layers[ib].water_flux
		}

		soil_moisture_i^ += sm.groundwater_added / 1000.0 / sm.layer_thickness

		if i == start_layer {
			sm.percolation_rate[i] = sm.mod_params.groundwater_discharge
		} else {
			sm.percolation_rate[i] -= sm.groundwater_added
			water_flux_ib^ = sm.percolation_rate[i]
		}

		if soil_moisture_i^ > pore_volume_i^ {
			sm.groundwater_added =
				(soil_moisture_i^ - pore_volume_i^) * 1000.0 * sm.layer_thickness
			soil_moisture_i^ = pore_volume_i^
			sm.groundwater_table_layer -= 1 // Groundwater table rises

			if i == 0 && sm.groundwater_table_layer == 0 {
				// if groundwater reaches surface
				sc.surface_water_storage += sm.groundwater_added
				sm.groundwater_added = 0.0
			}
		} else {
			sm.groundwater_added = 0.0
		}
	}
	// the water balance: what the top layer couldn't take any more (the table
	// not at the surface) goes back to the groundwater
	sm.groundwater_inflow -= sm.groundwater_added

	if sm.leaching_depth_layer_idx > sm.groundwater_table_layer - 1 {
		if sm.groundwater_table_layer - 1 < 0 {
			sc.flux_at_lower_boundary = 0.0
		} else {
			if sm.groundwater_table_layer - 1 == sm.no_of_soil_layers {
				sc.flux_at_lower_boundary = sm.water_flux_below
			} else {
				sc.flux_at_lower_boundary =
					sc.layers[sm.groundwater_table_layer - 1].water_flux
			}
		}
	} else {
		if sm.leaching_depth_layer_idx == sm.no_of_soil_layers {
			sc.flux_at_lower_boundary = sm.water_flux_below
		} else {
			sc.flux_at_lower_boundary = sc.layers[sm.leaching_depth_layer_idx].water_flux
		}
	}
}

// C++: void monica::soilmoisture::percolationWithoutGroundwater(SoilMoisture*)
percolation_without_groundwater :: proc(sm: ^Soil_Moisture) {
	sm.with_groundwater = false
	max_percolation_rate := sm.mod_params.max_percolation_rate
	sc := sm.soil_column

	for i in 0 ..< sm.no_of_soil_layers {
		ib := i + 1

		soil_moisture_ib := &sm.moisture_below
		water_flux_ib := &sm.water_flux_below
		field_capacity_ib := &sm.field_capacity_below
		lambda_ib := &sm.lambda_below

		if ib < sm.no_of_soil_layers {
			scl_ib := &sc.layers[ib]
			soil_moisture_ib = &scl_ib.moisture
			water_flux_ib = &scl_ib.water_flux
			field_capacity_ib = &scl_ib.field_capacity
			lambda_ib = &scl_ib.lambda
		}

		soil_moisture_ib^ += sm.percolation_rate[i] / 1000.0 / sm.layer_thickness

		if soil_moisture_ib^ > field_capacity_ib^ {
			// too much water for this layer so some water is released to layers below
			sm.gravitational_water[ib] =
				(soil_moisture_ib^ - field_capacity_ib^) * 1000.0 * sm.layer_thickness
			lambda_reduced := lambda_ib^ * sm.frost_component.lambda_reduction[ib]
			percolation_factor := 1.0 + (lambda_reduced * sm.gravitational_water[ib])
			sm.percolation_rate[ib] =
				(sm.gravitational_water[ib] * sm.gravitational_water[ib] * lambda_reduced) /
				percolation_factor

			if sm.percolation_rate[ib] > max_percolation_rate {
				sm.percolation_rate[ib] = max_percolation_rate
			}

			sm.gravitational_water[ib] = sm.gravitational_water[ib] - sm.percolation_rate[ib]

			if sm.gravitational_water[ib] < 0.0 {
				sm.gravitational_water[ib] = 0.0
			}

			soil_moisture_ib^ =
				field_capacity_ib^ + (sm.gravitational_water[ib] / 1000.0 / sm.layer_thickness)
		} else {
			// no water will be released in other layers
			sm.percolation_rate[ib] = 0.0
			sm.gravitational_water[ib] = 0.0
		}

		water_flux_ib^ = sm.percolation_rate[i]
		sm.groundwater_added = sm.percolation_rate[ib]
	}

	if sm.leaching_depth_layer_idx > 0 && sm.leaching_depth_layer_idx < sm.no_of_soil_layers {
		sc.flux_at_lower_boundary = sc.layers[sm.leaching_depth_layer_idx].water_flux
	} else {
		sc.flux_at_lower_boundary = sc.layers[sm.no_of_soil_layers - 1].water_flux
	}
}

// C++: void monica::soilmoisture::backwaterReplenishment(SoilMoisture*)
backwater_replenishment :: proc(sm: ^Soil_Moisture) {
	start_layer_idx := sm.no_of_soil_layers
	backwater_table := sm.no_of_soil_layers
	backwater_added := 0.0

	sc := sm.soil_column

	// find first layer from top where the water content exceeds pore volume
	for i in 0 ..< sm.no_of_soil_layers {
		scl_i := &sc.layers[i]
		if scl_i.moisture > scl_i.pore_volume {
			start_layer_idx = i
			backwater_table = i
		}
	}

	// if there is no such thing nothing will happen
	if backwater_table == 0 {
		return
	}

	// Backwater replenishment upwards
	for i := start_layer_idx; i >= 0; i -= 1 {

		soil_moisture_i := &sm.moisture_below
		pore_volume_i := &sm.pore_volume_below

		if i < sm.no_of_soil_layers {
			scl_i := &sc.layers[i]
			soil_moisture_i = &scl_i.moisture
			pore_volume_i = &scl_i.pore_volume
		}

		soil_moisture_i^ += backwater_added / 1000.0 / sm.layer_thickness
		if i > 0 {
			sc.layers[i - 1].water_flux -= backwater_added
		}

		if soil_moisture_i^ > pore_volume_i^ {
			backwater_added = (soil_moisture_i^ - pore_volume_i^) * 1000.0 * sm.layer_thickness
			soil_moisture_i^ = pore_volume_i^
			backwater_table -= 1 // Backwater table rises

			if i == 0 && backwater_table == 0 {
				// if backwater reaches surface
				sc.surface_water_storage += backwater_added
				backwater_added = 0.0
			}
		} else {
			backwater_added = 0.0
		}
	}
}

// C++: double monica::soilmoisture::meanWaterContent(const SoilMoisture*, double)
mean_water_content_to_depth :: proc(sm: ^Soil_Moisture, depth_m: f64) -> f64 {
	lsum := 0.0
	sum := 0.0
	count := 0

	for i in 0 ..< sm.no_of_soil_layers {
		count += 1
		smm3 := sm.soil_column.layers[i].moisture
		fc := sm.soil_column.layers[i].field_capacity
		pwp := sm.soil_column.layers[i].permanent_wilting_point
		sum += smm3 / (fc - pwp) //[%nFK]
		lsum += sm.soil_column.layers[i].thickness
		if lsum >= depth_m {
			break
		}
	}

	return sum / f64(count)
}

// C++: double monica::soilmoisture::meanWaterContent(const SoilMoisture*, int, int)
mean_water_content :: proc(sm: ^Soil_Moisture, layer, number_of_layers: int) -> f64 {
	sum := 0.0
	count := 0

	if layer + number_of_layers > sm.no_of_soil_layers {
		return -1
	}

	for i in layer ..< layer + number_of_layers {
		count += 1
		smm3 := sm.soil_column.layers[i].moisture
		fc := sm.soil_column.layers[i].field_capacity
		pwp := sm.soil_column.layers[i].permanent_wilting_point
		sum += smm3 / (fc - pwp) //[%nFK]
	}

	return sum / f64(count)
}

// C++: std::pair<double,double> monica::soilmoisture::
//        getSnowDepthAndCalcTemperatureUnderSnow(const SoilMoisture*, double)
get_snow_depth_and_calc_temperature_under_snow :: proc(
	sm: ^Soil_Moisture,
	avg_air_temp: f64,
) -> (
	snow_depth: f64,
	temperature_under_snow: f64,
) {
	snow_depth = sm.snow_component.snow_depth
	temperature_under_snow = calc_temperature_under_snow(&sm.frost_component, avg_air_temp, snow_depth)
	return
}
