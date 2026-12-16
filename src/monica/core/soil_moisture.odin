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

import tl "../../support/tools"
import p "../params"
import "../soil"
import libc "core:c/libc"
import "core:log"
import "core:math"
import "../../support/cr_math"

STOMATA_RESISTANCE :: 100 // FAO default value [s m-1]

// C++: struct monica::SoilMoisture
//
// The fields are grouped by the process that owns them into sub-structs
// embedded with `using` (as Crop_Module's): `sm.actual_evaporation` still
// works, output paths (`soil_moisture.<field>`) too (reflectpath looks
// through `using`). Snow and frost are components of their own already.
Soil_Moisture :: struct {
	// NOTE(deviation): the evapotranspiration modules, nil without
	// (evapotranspiration_impl.odin)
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
	capillary_water:         [dynamic]f64 `unit:"mm"`,
	capillary_water70:       [dynamic]f64 `unit:"mm"`,
	// NOTE(deviation): the water capillary rise added today, for the water
	// balance (mass_balance.odin)
	capillary_rise_added:    f64 `unit:"mm"`,
	available_water:         [dynamic]f64 `unit:"mm"`,
	soil_moisture_deficit:   f64 `unit:"m3 m-3"`,
	heat_conductivity:       [dynamic]f64 `unit:"J m-1 d-1"`,
	total_water_removal:     f64 `unit:"m3" unit_guess:"low"`,
}

// The evapotranspiration: ET0, Kc, the evaporation and transpiration taken
// from the layers (evapotranspiration, dual_kc_precomputation)
Soil_Evapotranspiration :: struct {
	evaporated_from_surface:      f64 `unit:"mm"`,
	actual_evaporation:           f64 `unit:"mm"`,
	actual_evapotranspiration:    f64 `unit:"mm"`,
	actual_transpiration:         f64 `unit:"mm"`,
	evaporation:                  [dynamic]f64 `unit:"mm"`,
	evapotranspiration:           [dynamic]f64 `unit:"mm"`,
	transpiration:                [dynamic]f64 `unit:"mm"`,
	residual_evapotranspiration:  [dynamic]f64 `unit:"mm"`,
	reference_evapotranspiration: f64 `unit:"mm"`,
	net_radiation:                f64 `unit:"MJ m-2"`,
	kc_factor:                    f64 `unit:"1"`,
	ke:                           f64 `unit:"1"`,
	soil_coverage:                f64 `unit:"0-1"`,
	interception:                 f64 `unit:"mm" unit_guess:"low"`,
	xsa_critical_soil_moisture:   f64 `unit:"0-1" unit_guess:"medium"`,
	last_wetting_was_rain:        bool,
	irrigation_wetted_fraction:   f64 `unit:"0-1"`,
	irrigation_is_drip:           bool,
	// NOTE(deviation): the water added today to keep the minimum moisture
	// after evapotranspiration (0.01), for the water balance (mass_balance.odin)
	minimum_moisture_added:       f64 `unit:"mm"`,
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

// C++: void monica::soilmoisture::step(SoilMoisture*, double, double, double,
//        double, double, double, double, double, int, double)
//
// Named soil_moisture_step, not step - see soil_temperature_step's comment on
// why (this package mirrors the C++ src/core/, not individual C++ namespaces).
// dual_kc_method stands in for `sm->monica.simPs.dualKcMethod`, daily_sum_irrigation_water
// for `sm->monica.dailySumIrrigationWater` - see the package comment. `crop`
// is what the C++ reads through `monica.currentCropModule` and
// `monica.clearCropUponNextDay()` (crop_to_soil.odin).
soil_moisture_step :: proc(
	sm: ^Soil_Moisture,
	crop: Crop_To_Soil,
	groundwater_depth_m,
	precipitation_mm,
	max_air_temp_deg_c,
	min_air_temp_deg_c,
	relative_humidity_perc,
	avg_air_temp_deg_c,
	wind_speed_m_per_s,
	wind_speed_height_m,
	global_radiation_mj_per_m2: f64,
	julian_day: int,
	reference_evapotranspiration_mm: f64,
	dual_kc_method: bool = false,
	daily_sum_irrigation_water_mm: f64 = 0.0,
	// NOTE(deviation): for the ET0's global radiation when there is none
	// (crop_radiation), as the crop's ET0 has it; < 0 without them in the climate data
	sunshine_hours: f64 = -1.0,
) {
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
		sm.soil_coverage = crop.soil_coverage
		sm.kc_factor = crop.kc_factor
		dev_stage = crop.developmental_stage
		if dev_stage > 0 {
			sm.net_precipitation = crop.net_precipitation
		} else {
			sm.net_precipitation = precipitation_mm
		}
	} else {
		sm.kc_factor = sm.mod_params.kc_factor_without_crop
		sm.net_precipitation = precipitation_mm
		sm.soil_coverage = 0.0
	}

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

	// NOTE(deviation): evapotranspiration modules (evapotranspiration_impl.odin)
	if sm.modules == nil {
		evapotranspiration(
			sm,
			max_air_temp_deg_c,
			min_air_temp_deg_c,
			relative_humidity_perc,
			avg_air_temp_deg_c,
			wind_speed_m_per_s,
			wind_speed_height_m,
			global_radiation_mj_per_m2,
			sunshine_hours,
			precipitation_mm,
			dev_stage,
			julian_day,
			reference_evapotranspiration_mm,
			dual_kc_method,
			daily_sum_irrigation_water_mm,
			crop,
		)
	} else {
		evapotranspiration_with_modules(
			sm,
			max_air_temp_deg_c,
			min_air_temp_deg_c,
			relative_humidity_perc,
			avg_air_temp_deg_c,
			wind_speed_m_per_s,
			wind_speed_height_m,
			global_radiation_mj_per_m2,
			sunshine_hours,
			precipitation_mm,
			dev_stage,
			julian_day,
			reference_evapotranspiration_mm,
			dual_kc_method,
			daily_sum_irrigation_water_mm,
			crop,
		)
	}

	capillary_rise(sm, crop)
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
			capillary_rise_rate := min(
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
				water_added_from_capillary_rise := capillary_rise_rate
				sm.capillary_rise_added += water_added_from_capillary_rise * 1000.0
				scl_i.moisture += water_added_from_capillary_rise / sm.layer_thickness
				for j := start_layer_idx; j >= i; j -= 1 {
					sc.layers[j].water_flux -= water_added_from_capillary_rise * 1000.0
				}
				break
			}
		}
	}
}

// C++: void monica::soilmoisture::percolationWithGroundwater(SoilMoisture*, size_t)
percolation_with_groundwater :: proc(sm: ^Soil_Moisture, oscill_groundwater_layer: int) {
	sm.groundwater_added = 0.0
	sc := sm.soil_column
	groundwater_discharge := sm.mod_params.groundwater_discharge

	for i in 0 ..< sm.no_of_soil_layers {
		ib := i + 1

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
		} else if sm.groundwater_table_layer == ib {
			// when the layer directly above groundwater table is reached
			if sm.groundwater_table_layer >= oscill_groundwater_layer {
				soil_moisture_ib^ += sm.percolation_rate[i] / 1000.0 / sm.layer_thickness
				sm.percolation_rate[ib] = groundwater_discharge
				water_flux_ib^ = sm.percolation_rate[i]
			} else {
				soil_moisture_ib^ +=
					(sm.percolation_rate[i] - groundwater_discharge) /
					1000.0 /
					sm.layer_thickness
				sm.percolation_rate[ib] = groundwater_discharge
				water_flux_ib^ = groundwater_discharge
			}

			if soil_moisture_ib^ >= pore_volume_ib^ {
				sm.groundwater_added =
					(soil_moisture_ib^ - pore_volume_ib^) * 1000.0 * sm.layer_thickness

				soil_moisture_ib^ = pore_volume_ib^

				if sm.groundwater_added <= 0.0 {
					sm.groundwater_added = 0.0
				}
			}
		} else if sm.groundwater_table_layer < ib {
			// when the groundwater table is reached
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

// C++: double monica::soilmoisture::dualKcPrecomputation(SoilMoisture*, double,
//        double, double)
//
// kcb and crop_height: the crop's (the C++ reads them from the crop module);
// 0 and 0 for bare soil (use_dual_kc_without_crop, not in the C++).
// daily_sum_irrigation_water stands in for `sm->monica.dailySumIrrigationWater`
// - see the package comment.
dual_kc_precomputation :: proc(
	sm: ^Soil_Moisture,
	wind_speed, tmin, tmax, precip: f64,
	daily_sum_irrigation_water: f64,
	kcb, crop_height: f64,
) -> f64 {
	e_pot_dual_kc := 0.0 // [mm d-1] replaces (1-beta)*PET per layer

	// ET0 is already in vm_ReferenceEvapotranspiration [mm d-1]
	et0 := sm.reference_evapotranspiration

	// --- Calculate Depletion first (FAO-56 §8.3) to inform memory logic ---
	scl_0 := &sm.soil_column.layers[0]
	fc0 := scl_0.field_capacity
	wp0 := scl_0.permanent_wilting_point
	swc0 := scl_0.moisture
	ze := 0.1 // evaporation depth [m], FAO-56 typical top layer
	tew := 1000.0 * (fc0 - 0.5 * wp0) * ze

	// A. Dynamic REW (FAO-56 Table 19 Mapping via Pedology)
	//
	// NOTE(deviation): the KA5 classes are upper case (soil parameters), so are
	// the cases now; the C++ compared mixed case ("Ss", "Su2", ...), matched
	// nothing and always took the FC0-based fallback below. (Fixed in the C++
	// master too.)
	rew := 0.0
	switch scl_0.ka5_texture_class {
	case "SS":
		rew = 2.5
	case "SU2", "SL2":
		rew = 3.5
	case "SU3", "SL3":
		rew = 4.5
	case "SU4", "SL4", "ST2":
		rew = 5.5
	case "ST3", "LS2", "US2":
		rew = 8.0
	case "UU", "US3", "US4", "UL2", "UL3", "UL4":
		rew = 8.5
	case "LS3", "LS4", "LU2", "LU3", "LU4":
		rew = 9.0
	case "UT2", "UT3":
		rew = 9.5
	case "UT4", "LT2", "LT3", "LTS":
		rew = 10.5
	case "TS2", "TS3", "TS4", "TU2", "TU3", "TU4", "TL":
		rew = 11.5
	case "TT":
		rew = 12.0
	}

	// Fallback if KA5 lookup is unavailable or fails:
	if rew == 0.0 {
		if fc0 < 0.18 {
			// Coarse soils (Sand, Sandy Loams): REW ranges from 2.0 to 7.0 mm
			rew = 2.5 + 25.0 * (fc0 - 0.05)
			rew = max(2.0, min(rew, 7.0))
		} else if fc0 >= 0.28 {
			// Fine soils (Clays): REW ranges from 8.0 to 12.0 mm
			rew = 8.0 + 20.0 * (fc0 - 0.28)
			rew = max(8.0, min(rew, 12.0))
		} else {
			rew = 8.0
		}
	}
	rew = min(rew, tew) // Hard boundary safety clamp

	// Current depletion De [mm] = what the top layer is missing compared to FC
	de := 1000.0 * max(0.0, fc0 - swc0) * ze

	// --- Memory state update for wetting events ---
	// precip := sm.vm_GrossPrecipitation
	irrig_applied := daily_sum_irrigation_water
	if precip > 0.0 {
		sm.last_wetting_was_rain = true
	} else if irrig_applied > 0.0 {
		sm.last_wetting_was_rain = false
	}

	// --- fw: fraction of wetted soil surface (event-level, FAO-56 §8.3) ---
	fw_today: f64
	if precip > 0.0 {
		fw_today = 1.0 // rain wets the full surface
	} else if de <= rew && sm.last_wetting_was_rain {
		fw_today = 1.0 // still in Stage 1 drying from recent rain
	} else {
		fw_today = sm.irrigation_wetted_fraction // carry/use the last Irrigation workstep fw
	}
	fw_today = max(0.0, min(fw_today, 1.0))

	// Drip irrigation shading adjustment (FAO-56 §8.3)
	fw_adj := fw_today
	if sm.irrigation_is_drip && !sm.last_wetting_was_rain && precip == 0.0 {
		fw_adj = fw_today * (1.0 - (2.0 / 3.0) * sm.soil_coverage)
		fw_adj = max(0.0, min(fw_adj, 1.0))
	}

	// --- Kr: evaporation reduction coefficient (FAO-56 §8.3) ---
	kr := 1.0
	if sm.mod_params.use_texture_kr && scl_0.sand >= 0.0 && scl_0.clay >= 0.0 {
		kr = texture_kr(swc0, scl_0.pore_volume, scl_0.sand, scl_0.clay)
	} else if de > rew {
		if (tew - rew) > 0.0 {
			kr = (tew - de) / (tew - rew)
		} else {
			kr = 0.0
		}
	}
	kr = max(0.0, min(kr, 1.0))

	// B. Rigorous Climatic Kc_max (FAO-56 Equation 72)
	u2 := wind_speed > 0.0 ? wind_speed : 2.0
	eo_tmax := 0.6108 * cr_math.exp((17.27 * tmax) / (tmax + 237.3))
	eo_tmin := 0.6108 * cr_math.exp((17.27 * tmin) / (tmin + 237.3))
	rh_min := max(5.0, min(100.0, (eo_tmin / eo_tmax) * 100.0))
	baseline := 1.2 // FAO-56 §6 default for most crops
	h := max(0.01, crop_height) // native simulated height [m]
	kc_max := baseline + (0.04 * (u2 - 2.0) - 0.004 * (rh_min - 45.0)) * cr_math.pow(h / 3.0, 0.3)
	kc_max = max(kc_max, kcb + 0.05)

	// C. few: fraction of exposed and wetted soil (FAO-56 Eq. 74)
	fc := max(0.0, min(sm.soil_coverage, 0.99))
	few := min(1.0 - fc, fw_adj)
	few = max(0.001, few) // guard against zero denominator

	// --- Ke: soil evaporation coefficient (FAO-56 eq. 71) ---
	ke := kr * (kc_max - kcb)
	ke = min(ke, few * kc_max)
	ke = max(0.0, ke)

	// Potential soil evaporation [mm d-1]
	e_pot_dual_kc = et0 * ke
	// Respect the cap from HERMES (6.5 mm/day by default, applies to total, cap E too)
	e_pot_dual_kc = min(e_pot_dual_kc, sm.mod_params.max_potential_evapotranspiration)

	sm.ke = ke

	return e_pot_dual_kc
}

// Not in the C++: the texture-based Kr of Amazirh et al. (2021), Agric. Water
// Manag. 250, 106827, eqs. 9-11 (the soil evaporative efficiency of Merlin et
// al. 2011, θ½ from the PTF of Merlin et al. 2016):
//
//   Kr = [0.5 - 0.5 cos(π θ / θsat)]^P   (θ < θsat; 1 above)
//   P  = ln 0.5 / ln[0.5 - 0.5 cos(π θ½ / θsat)]   (Kr(θ½) = 0.5)
//   θ½ = 0.20 + 0.28 clay - 0.16 sand
//
// θ: the top layer's moisture (calibrated with 0-5 cm), θsat its pore volume
// [m3 m-3]; sand, clay [kg kg-1]. θ½ is kept inside (0, θsat) - a clay soil
// with a small pore volume would otherwise give P = ∞.
texture_kr :: proc(moisture, saturation, sand, clay: f64) -> f64 {
	if saturation <= 0.0 || moisture >= saturation {
		return 1.0
	}
	if moisture <= 0.0 {
		return 0.0
	}
	theta_half := 0.20 + 0.28 * clay - 0.16 * sand // [m3 m-3]
	theta_half = clamp(theta_half, 0.01 * saturation, 0.99 * saturation)
	p := cr_math.log(0.5) / cr_math.log(0.5 - 0.5 * cr_math.cos(math.PI * theta_half / saturation))
	return cr_math.pow(0.5 - 0.5 * cr_math.cos(math.PI * moisture / saturation), p)
}

// C++: void monica::soilmoisture::evapotranspiration(SoilMoisture*, double,
//        double, double, double, double, double, double, double, double,
//        double, int, int, double, double)
//
// dual_kc_method stands in for `sm->monica.simPs.dualKcMethod`,
// daily_sum_irrigation_water for `sm->monica.dailySumIrrigationWater` - see
// the package comment. Threaded through to dual_kc_precomputation.
evapotranspiration :: proc(
	sm: ^Soil_Moisture,
	max_air_temp_deg,
	min_air_temp_deg,
	relative_humidity_perc,
	avg_air_temp_deg_c,
	wind_speed_m_per_s,
	wind_speed_height_m,
	globral_radiation_mj_per_m2,
	sunshine_hours,
	precip_mm: f64,
	developmental_stage: int,
	julian_day: int,
	reference_evapotranspiration_mm: f64,
	dual_kc_method: bool,
	daily_sum_irrigation_water_mm: f64,
	crop: Crop_To_Soil,
) {
	sc := sm.soil_column

	e_reducer_1 := 0.0
	e_reducer_2 := 0.0
	e_reducer_3 := 0.0
	e_reducer := 0.0
	potential_evapotranspiration := 0.0
	evaporated_from_intercept := 0.0
	sm.evaporated_from_surface = 0.0
	evaporation_from_surface := false

	snow_depth := sm.snow_component.snow_depth

	// Berechnung der Bodenevaporation bis max. 4dm Tiefe
	evaporation_zeta := sm.mod_params.evaporation_zeta

	sm.xsa_critical_soil_moisture = sm.mod_params.xsa_critical_soil_moisture

	maximum_evaporation_impact_depth := sm.mod_params.maximum_evaporation_impact_depth

	// If a crop grows, ETp is taken from crop module
	if developmental_stage > 0 {
		if reference_evapotranspiration_mm < 0.0 {
			sm.reference_evapotranspiration = crop.reference_evapotranspiration
			// the net radiation of that ET0, so the output follows the crop as well
			sm.net_radiation = crop.net_radiation
		} else {
			sm.reference_evapotranspiration = reference_evapotranspiration_mm
		}

		potential_evapotranspiration = crop.remaining_evapotranspiration
		evaporated_from_intercept = crop.evaporated_from_intercept
	} else { 	// if no crop grows ETp is calculated from ET0 * kc
		if reference_evapotranspiration_mm < 0.0 {
			sm.reference_evapotranspiration = reference_evapotranspiration(
				sm,
				max_air_temp_deg,
				min_air_temp_deg,
				relative_humidity_perc,
				avg_air_temp_deg_c,
				wind_speed_m_per_s,
				wind_speed_height_m,
				globral_radiation_mj_per_m2,
				sunshine_hours,
				julian_day,
			)
		} else {
			sm.reference_evapotranspiration = reference_evapotranspiration_mm
		}

		potential_evapotranspiration = sm.reference_evapotranspiration * sm.kc_factor
	}

	sm.actual_evaporation = 0.0
	sm.minimum_moisture_added = 0.0
	sm.actual_transpiration = 0.0

	// from HERMES (6.5 mm by default)
	if potential_evapotranspiration > sm.mod_params.max_potential_evapotranspiration {
		potential_evapotranspiration = sm.mod_params.max_potential_evapotranspiration
	}

	// the share of the soil evaporation left once standing water has evaporated
	// (use_pond_evaporation_by_coverage; 1 otherwise)
	soil_evaporation_share := 1.0

	if potential_evapotranspiration > 0.0 {
		if sc.surface_water_storage > 0.0 && sm.mod_params.use_pond_evaporation_by_coverage {
			// NOTE(deviation): the standing water takes the soil's place, not the
			// crop's: it gets the share of the potential that reaches the ground,
			// as open water (Kc 1.1, capped); the soil evaporates only from what
			// the water leaves, and the crop's transpiration stays as the crop
			// computed it (no evaporation_from_surface override below).
			ground_share := 1.0 - clamp(sm.soil_coverage, 0.0, 1.0)
			pond_potential :=
				ground_share *
				min(
					potential_evapotranspiration * 1.1 / sm.kc_factor,
					sm.mod_params.max_potential_evapotranspiration,
				)
			if snow_depth <= 0.0 {
				sm.evaporated_from_surface = min(sc.surface_water_storage, pond_potential)
				sc.surface_water_storage -= sm.evaporated_from_surface
			}
			if pond_potential > 0.0 {
				soil_evaporation_share = 1.0 - sm.evaporated_from_surface / pond_potential
			}
		} else if sc.surface_water_storage > 0.0 {
			// If surface is water-logged, subsequent evaporation from surface water sources
			evaporation_from_surface = true
			// Water surface evaporates with Kc = 1.1.
			potential_evapotranspiration = potential_evapotranspiration * (1.1 / sm.kc_factor)

			// If a snow layer is present no water evaporates from surface water sources
			if snow_depth > 0.0 {
				sm.evaporated_from_surface = 0.0
			} else {
				if sc.surface_water_storage < potential_evapotranspiration {
					potential_evapotranspiration -= sc.surface_water_storage
					sm.evaporated_from_surface = sc.surface_water_storage
					sc.surface_water_storage = 0.0
				} else {
					sc.surface_water_storage -= potential_evapotranspiration
					sm.evaporated_from_surface = potential_evapotranspiration
					potential_evapotranspiration = 0.0
				}
			}
			potential_evapotranspiration = potential_evapotranspiration * (sm.kc_factor / 1.1)
		}

		if potential_evapotranspiration > 0 { 	// Evaporation from soil
			// -----------------------------------------------------------------
			// FAO-56 Dual Kc pathway - precompute potential soil evaporation
			// (E_pot) using the Ke coefficient. Runs ONLY when dualKcMethod is
			// enabled and a crop has emerged (or, with use_dual_kc_without_crop, on
			// every day). Otherwise the Single Kc loop runs unchanged.
			// -----------------------------------------------------------------
			e_pot_dual_kc := 0.0
			crop_emerged := developmental_stage > 0 && crop.has_crop
			// NOTE(deviation): use_dual_kc_without_crop - also bare soil and a sown crop
			// (Kcb 0, no height); the C++ only with an emerged crop
			use_dual_kc :=
				dual_kc_method &&
				(crop_emerged || (developmental_stage <= 0 && sm.mod_params.use_dual_kc_without_crop))
			if use_dual_kc {
				e_pot_dual_kc = dual_kc_precomputation(
					sm,
					wind_speed_m_per_s,
					min_air_temp_deg,
					max_air_temp_deg,
					precip_mm,
					daily_sum_irrigation_water_mm,
					crop_emerged ? crop.kcb_factor : 0.0,
					crop_emerged ? crop.crop_height : 0.0,
				)
			} else {
				sm.ke = 0.0
			}

			sc := sm.soil_column

			for i_layer in 0 ..< sm.no_of_soil_layers {
				e_reducer_1 = get_e_reducer_1(
					sm,
					i_layer,
					sm.soil_coverage,
					potential_evapotranspiration,
				)
				// NOTE(deviation): use_hermes_reducer_with_dual_kc off - Kr alone reduces the
				// dual Kc's soil evaporation for a dry soil
				if use_dual_kc && !sm.mod_params.use_hermes_reducer_with_dual_kc {
					e_reducer_1 = 1.0
				}

				scl_i := &sc.layers[i_layer]

				// NOTE(deviation): the layer's top depth [dm] (the C++: the
				// layer's index, which is that with 10 cm layers)
				if f64(i_layer) * (sm.layer_thickness * 10.0) >= maximum_evaporation_impact_depth {
					// layer is too deep for evaporation
					e_reducer_2 = 0.0
				} else {
					e_reducer_2 = get_deprivation_factor(
						i_layer + 1,
						maximum_evaporation_impact_depth,
						evaporation_zeta,
						sm.layer_thickness,
					)
				}

				if i_layer > 0 {
					if scl_i.moisture < sc.layers[i_layer - 1].moisture {
						e_reducer_3 = 0.1
					} else {
						e_reducer_3 = 1.0
					}
				} else {
					e_reducer_3 = 1.0
				}
				e_reducer = e_reducer_1 * e_reducer_2 * e_reducer_3

				if developmental_stage > 0 {
					// vegetation is present
					if use_dual_kc {
						sm.evaporation[i_layer] = e_reducer * e_pot_dual_kc
					} else {
						// Single Kc: original (1 - beta) * EReducer * PET partitioning
						if sm.soil_coverage >= 0.0 && sm.soil_coverage < 1.0 {
							sm.evaporation[i_layer] =
								((1.0 - sm.soil_coverage) * e_reducer) *
								potential_evapotranspiration
						} else {
							if sm.soil_coverage >= 1.0 {
								sm.evaporation[i_layer] = 0.0
							}
						}
					}

					if snow_depth > 0.0 {
						sm.evaporation[i_layer] = 0.0
					}

					sm.transpiration[i_layer] = crop.transpiration[i_layer]

					// Transpiration is capped in case potential ET after surface
					// and interception evaporation has occurred on same day
					// NOTE(deviation): never with use_pond_evaporation_by_coverage, whose
					// branch above leaves evaporation_from_surface false, so the crop's
					// transpiration stays
					if evaporation_from_surface {
						sm.transpiration[i_layer] =
							sm.soil_coverage * e_reducer * potential_evapotranspiration
					}
				} else {
					// no vegetation present - Single Kc / bare soil (or the dual Kc with
					// use_dual_kc_without_crop)
					if snow_depth > 0.0 {
						sm.evaporation[i_layer] = 0.0
					} else if use_dual_kc {
						sm.evaporation[i_layer] = e_reducer * e_pot_dual_kc
					} else {
						sm.evaporation[i_layer] = potential_evapotranspiration * e_reducer
					}
					sm.transpiration[i_layer] = 0.0
				}

				sm.evaporation[i_layer] *= soil_evaporation_share
				sm.evapotranspiration[i_layer] =
					sm.evaporation[i_layer] + sm.transpiration[i_layer]
				scl_i.moisture -=
					(sm.evapotranspiration[i_layer] / 1000.0 / sm.layer_thickness)

				// Generelle Begrenzung des Evaporationsentzuges
				if scl_i.moisture < 0.01 {
					sm.minimum_moisture_added += moisture_to_mm(0.01 - scl_i.moisture, sm.layer_thickness)
					scl_i.moisture = 0.01
				}

				sm.actual_transpiration += sm.transpiration[i_layer]
				sm.actual_evaporation += sm.evaporation[i_layer]
			}
		}
	}
	sm.actual_evapotranspiration =
		sm.actual_transpiration +
		sm.actual_evaporation +
		evaporated_from_intercept +
		sm.evaporated_from_surface
}

// C++: double monica::soilmoisture::referenceEvapotranspiration(SoilMoisture*,
//        double, double, double, double, double, double, double, double, int,
//        double)
//
// Penman-Monteith method, FAO Irrigation and Drainage Paper 56.
//
// NOTE(deviation): `terms` gets the intermediates the evapotranspiration
// module Monica_AMEI_potential_Evapotranspiration takes as inputs
// (evapotranspiration_impl.odin); nil, as in MONICA's own call, changes nothing.
reference_evapotranspiration :: proc(
	sm: ^Soil_Moisture,
	max_air_temperature,
	min_air_temperature,
	relative_humidity,
	mean_air_temperature,
	wind_speed,
	wind_speed_height,
	global_radiation,
	sunshine_hours: f64,
	julian_day: int,
	terms: ^Et0_Terms = nil,
) -> f64 {
	// Declination, day lengths and radiation: the crop's function, whose
	// formulas this procedure used to repeat (docs/component-interfaces.md G1;
	// tests/radiation_shared_test.odin checks the bits). Of those values the
	// ET0 uses the extraterrestrial radiation and the global radiation; the
	// others (day lengths, PAR, clear and overcast day radiation) were dead
	// stores here, in the C++ too.
	//
	// NOTE(deviation): the global radiation is crop_radiation's - the measured
	// one, or without one estimated from the sunshine hours - as in the crop's
	// ET0 (crop_et0), so that both ET0s treat a missing global radiation alike.
	// The C++ uses the measured one here. No difference with MONICA's climate
	// input, which already estimates a missing global radiation from the
	// sunshine hours.
	radiation := crop_radiation(
		Radiation_In {
			julian_day = f64(julian_day),
			latitude = sm.site_params.latitude,
			global_radiation = global_radiation,
			sunshine_hours = sunshine_hours,
		},
	)
	extraterrestrial_radiation := radiation.extraterrestrial_radiation // [MJ m-2]

	// The Penman-Monteith formulas are the crop's (fao56_et0, et0.odin), which
	// this procedure used to repeat; only the stomata resistance differs: the
	// FAO default here, the crop's from its photosynthesis there.
	et0, t := fao56_et0(
		Et0_In {
			max_air_temperature = max_air_temperature,
			min_air_temperature = min_air_temperature,
			relative_humidity = relative_humidity,
			mean_air_temperature = mean_air_temperature,
			wind_speed = wind_speed,
			wind_speed_height = wind_speed_height,
			elevation = sm.site_params.elevation,
			extraterrestrial_radiation = extraterrestrial_radiation,
			global_radiation = radiation.global_radiation,
			reference_albedo = sm.crop_mod_params.reference_albedo,
			latent_heat_of_vaporization = sm.crop_mod_params.latent_heat_of_vaporization,
		},
		STOMATA_RESISTANCE,
	)
	sm.net_radiation = t.net_radiation
	if terms != nil {
		terms^ = t
	}
	return et0
}


// C++: double monica::soilmoisture::getEReducer1(const SoilMoisture*, int,
//        double, double)
get_e_reducer_1 :: proc(
	sm: ^Soil_Moisture,
	i_layer: int,
	percentage_soil_coverage, reference_evapotranspiration: f64,
) -> f64 {
	e_reduction_factor: f64
	evaporation_reduction_method := 1
	// C++: vm_SoilMoisture[i_Layer] - the current moisture, after the day's
	// infiltration and percolation. C++ used to read the soil column here,
	// which it only writes back at the end of the step, so it saw the
	// moisture of the start of the day (fixed in C++ master and AMEI).
	soil_moisture_m3 := sm.soil_column.layers[i_layer].moisture
	pwp := sm.soil_column.layers[i_layer].permanent_wilting_point
	fk := sm.soil_column.layers[i_layer].field_capacity
	relative_evaporable_water: f64
	critical_soil_moisture: f64
	xsa: f64
	reducer: f64

	if soil_moisture_m3 < (0.33 * pwp) {
		soil_moisture_m3 = 0.33 * pwp
	}

	relative_evaporable_water = (soil_moisture_m3 - (0.33 * pwp)) / (fk - (0.33 * pwp))

	if relative_evaporable_water > 1.0 {
		relative_evaporable_water = 1.0
	}

	if evaporation_reduction_method == 0 {
		// THESEUS
		critical_soil_moisture = 0.65 * fk
		if percentage_soil_coverage > 0 {
			if reference_evapotranspiration > 2.5 {
				xsa = (0.65 * fk - pwp) * (fk - pwp)
				reducer =
					xsa + (((1 - xsa) / 17.5) * (reference_evapotranspiration - 2.5))
			} else {
				reducer = sm.xsa_critical_soil_moisture / 2.5 * reference_evapotranspiration
			}
			critical_soil_moisture = sm.soil_column.layers[i_layer].field_capacity * reducer
		}

		// Calculation of an evaporation-reducing factor in relation to soil water content
		if soil_moisture_m3 > critical_soil_moisture {
			e_reduction_factor = 1.0
		} else {
			if soil_moisture_m3 > (0.33 * pwp) {
				e_reduction_factor = relative_evaporable_water
			} else {
				e_reduction_factor = 0.0
			}
		}
	} else if evaporation_reduction_method == 1 {
		// HERMES
		e_reduction_factor = 0.0
		if relative_evaporable_water > 0.33 {
			e_reduction_factor = 1.0 - (0.1 * (1.0 - relative_evaporable_water) / (1.0 - 0.33))
		} else if relative_evaporable_water > 0.22 {
			e_reduction_factor =
				0.9 - (0.625 * (0.33 - relative_evaporable_water) / (0.33 - 0.22))
		} else if relative_evaporable_water > 0.2 {
			e_reduction_factor =
				0.275 - (0.225 * (0.22 - relative_evaporable_water) / (0.22 - 0.2))
		} else {
			e_reduction_factor = 0.05 - (0.05 * (0.2 - relative_evaporable_water) / 0.2)
		}
	}
	return e_reduction_factor
}

// C++: double monica::soilmoisture::getDeprivationFactor(int, double, double, double)
get_deprivation_factor :: proc(
	layer_no: int,
	deprivation_depth, zeta, layer_thickness: f64,
) -> f64 {
	deprivation_factor: f64

	// factor to introduce layer thickness in this algorithm, to allow layer
	// thickness scaling (Claas Nendel)
	layer_thickness_factor := deprivation_depth / (layer_thickness * 10.0)

	if libc.fabs(zeta) < 0.0003 {
		deprivation_factor =
			(2.0 / layer_thickness_factor) -
			(1.0 / (layer_thickness_factor * layer_thickness_factor)) * f64(2 * layer_no - 1)
		return deprivation_factor
	} else {
		c2 := cr_math.log(
			(layer_thickness_factor + zeta * f64(layer_no)) /
			(layer_thickness_factor + zeta * f64(layer_no - 1)),
		)
		c3 := zeta / (layer_thickness_factor * (zeta + 1.0))
		deprivation_factor = (c2 - c3) / (cr_math.log(zeta + 1.0) - zeta / (zeta + 1.0))
		return deprivation_factor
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
