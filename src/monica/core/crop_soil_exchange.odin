package core

import p "../params"
import "crop"
import "shared"
import "soil"

// Fills the crop <-> soil interfaces (crop_to_soil.odin) from the crop and
// the soil moisture: the model's part, since it is the one that has both.

crop_to_soil_of :: proc(cm: ^crop.Crop_Module, being_cleared: bool) -> (cts: shared.Crop_To_Soil) {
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

irrigation_crop_window :: proc(cm: ^crop.Crop_Module) -> shared.Irrigation_Crop_Window {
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

snow_for_crop :: proc(sm: ^soil.Soil_Moisture) -> shared.Snow_For_Crop {
	return {snow_depth = sm.snow_component.snow_depth, frost_depth = sm.frost_component.frost_depth}
}

// The crop's dead roots go to the soil organic matter (Dead_Roots_Sink).
monica_model_dead_roots_sink :: proc(model: ^Monica_Model) -> crop.Dead_Roots_Sink {
	add :: proc(data: rawptr, params: ^p.Organic_Matter_Parameters, layer_to_amount: map[int]f64, n_concentration: f64) {
		soil.soil_organic_add_organic_matter((^soil.Soil_Organic)(data), params, layer_to_amount, n_concentration)
	}
	return {data = &model.soil_organic, add = add}
}
