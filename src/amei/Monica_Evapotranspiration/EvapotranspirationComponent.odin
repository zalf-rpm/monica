package monica_evapotranspiration

// - Name: Evapotranspiration -Version: 1, -Time step: 1
// - Description:
//             * Title: MONICA evapotranspiration model
//             * Authors: Claas Nendel (transcription into Crop2ML by Michael Berg-Mohnicke)
//             * Reference: None
//             * Institution: ZALF e.V.
//             * ExtendedDescription: None
//             * ShortDescription: Calculates the MONICA evapotranspiration
Evapotranspiration_Component :: struct {
	radiation: Radiation,
	net_radiation: Net_Radiation,
	stomata_resistance: Stomata_Resistance,
	calc_stomata_resistance: Calc_Stomata_Resistance,
	saturated_vapor_pressure: Saturated_Vapor_Pressure,
	saturation_vapor_pressure_deficit: Saturation_Vapor_Pressure_Deficit,
	reference_evapotranspiration: Reference_Evapotranspiration,
	potential_evapotranspiration: Potential_Evapotranspiration,
	actual_evapotranspiration: Actual_Evapotranspiration,
	use_ext_et0: Use_Ext_Et0,
	use_ext_vapor_pressure: Use_Ext_Vapor_Pressure,
}

make_evapotranspiration_component :: proc(allocator := context.allocator) -> (c: Evapotranspiration_Component) {
	context.allocator = allocator
	c.radiation = make_radiation()
	c.net_radiation = make_net_radiation()
	c.stomata_resistance = make_stomata_resistance()
	c.calc_stomata_resistance = make_calc_stomata_resistance()
	c.saturated_vapor_pressure = make_saturated_vapor_pressure()
	c.saturation_vapor_pressure_deficit = make_saturation_vapor_pressure_deficit()
	c.reference_evapotranspiration = make_reference_evapotranspiration()
	c.potential_evapotranspiration = make_potential_evapotranspiration()
	c.actual_evapotranspiration = make_actual_evapotranspiration()
	c.use_ext_et0 = make_use_ext_et0()
	c.use_ext_vapor_pressure = make_use_ext_vapor_pressure()
	return
}

destroy_evapotranspiration_component :: proc(c: ^Evapotranspiration_Component) {
	destroy_radiation(&c.radiation)
	destroy_net_radiation(&c.net_radiation)
	destroy_stomata_resistance(&c.stomata_resistance)
	destroy_calc_stomata_resistance(&c.calc_stomata_resistance)
	destroy_saturated_vapor_pressure(&c.saturated_vapor_pressure)
	destroy_saturation_vapor_pressure_deficit(&c.saturation_vapor_pressure_deficit)
	destroy_reference_evapotranspiration(&c.reference_evapotranspiration)
	destroy_potential_evapotranspiration(&c.potential_evapotranspiration)
	destroy_actual_evapotranspiration(&c.actual_evapotranspiration)
	destroy_use_ext_et0(&c.use_ext_et0)
	destroy_use_ext_vapor_pressure(&c.use_ext_vapor_pressure)
}

evapotranspiration_component_set_latitude :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.radiation.latitude = value
}

evapotranspiration_component_set_reference_albedo :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.net_radiation.reference_albedo = value
}

evapotranspiration_component_set_height_nn :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.net_radiation.height_nn = value
	c.reference_evapotranspiration.height_nn = value
}

evapotranspiration_component_set_saturation_beta :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.stomata_resistance.saturation_beta = value
}

evapotranspiration_component_set_stomata_conductance_alpha :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.stomata_resistance.stomata_conductance_alpha = value
}

evapotranspiration_component_set_carboxylation_pathway :: proc(c: ^Evapotranspiration_Component, value: int) {
	c.stomata_resistance.carboxylation_pathway = value
}

evapotranspiration_component_set_latent_heat_of_vaporization :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.reference_evapotranspiration.latent_heat_of_vaporization = value
}

evapotranspiration_component_set_evaporation_zeta :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.actual_evapotranspiration.evaporation_zeta = value
}

evapotranspiration_component_set_maximum_evaporation_impact_depth :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.actual_evapotranspiration.maximum_evaporation_impact_depth = value
}

evapotranspiration_component_set_evaporation_reduction_method :: proc(c: ^Evapotranspiration_Component, value: int) {
	c.actual_evapotranspiration.evaporation_reduction_method = value
}

evapotranspiration_component_set_xsa_critical_soil_moisture :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.actual_evapotranspiration.xsa_critical_soil_moisture = value
}

evapotranspiration_component_set_no_of_soil_layers :: proc(c: ^Evapotranspiration_Component, value: int) {
	c.actual_evapotranspiration.no_of_soil_layers = value
}

evapotranspiration_component_set_no_of_soil_moisture_layers :: proc(c: ^Evapotranspiration_Component, value: int) {
	c.actual_evapotranspiration.no_of_soil_moisture_layers = value
}

evapotranspiration_component_set_layer_thickness :: proc(c: ^Evapotranspiration_Component, value: []f64, allocator := context.allocator) {
	context.allocator = allocator
	resize(&c.actual_evapotranspiration.layer_thickness, len(value))
	copy(c.actual_evapotranspiration.layer_thickness[:], value)
}

evapotranspiration_component_set_permanent_wilting_point :: proc(c: ^Evapotranspiration_Component, value: []f64, allocator := context.allocator) {
	context.allocator = allocator
	resize(&c.actual_evapotranspiration.permanent_wilting_point, len(value))
	copy(c.actual_evapotranspiration.permanent_wilting_point[:], value)
}

evapotranspiration_component_set_field_capacity :: proc(c: ^Evapotranspiration_Component, value: []f64, allocator := context.allocator) {
	context.allocator = allocator
	resize(&c.actual_evapotranspiration.field_capacity, len(value))
	copy(c.actual_evapotranspiration.field_capacity[:], value)
}

evapotranspiration_component_set_initial_moisture_of_fc :: proc(c: ^Evapotranspiration_Component, value: f64) {
	c.actual_evapotranspiration.initial_moisture_of_fc = value
}

evapotranspiration_component_calculate_model :: proc(c: ^Evapotranspiration_Component, s: ^Evapotranspiration_State, s1: ^Evapotranspiration_State, r: ^Evapotranspiration_Rate, a: ^Evapotranspiration_Auxiliary, ex: ^Evapotranspiration_Exogenous, allocator := context.allocator) {
	context.allocator = allocator
	radiation_calculate_model(&c.radiation, s, s1, r, a, ex)
	saturated_vapor_pressure_calculate_model(&c.saturated_vapor_pressure, s, s1, r, a, ex)
	a.internal_vapor_pressure = a.vapor_pressure
	use_ext_vapor_pressure_calculate_model(&c.use_ext_vapor_pressure, s, s1, r, a, ex)
	net_radiation_calculate_model(&c.net_radiation, s, s1, r, a, ex)
	saturation_vapor_pressure_deficit_calculate_model(&c.saturation_vapor_pressure_deficit, s, s1, r, a, ex)
	stomata_resistance_calculate_model(&c.stomata_resistance, s, s1, r, a, ex)
	a.calculated_stomata_resistance = a.stomata_resistance
	calc_stomata_resistance_calculate_model(&c.calc_stomata_resistance, s, s1, r, a, ex)
	reference_evapotranspiration_calculate_model(&c.reference_evapotranspiration, s, s1, r, a, ex)
	a.internal_et0 = a.reference_evapotranspiration
	use_ext_et0_calculate_model(&c.use_ext_et0, s, s1, r, a, ex)
	a.reference_evapotranspiration = a.et0
	potential_evapotranspiration_calculate_model(&c.potential_evapotranspiration, s, s1, r, a, ex)
	actual_evapotranspiration_calculate_model(&c.actual_evapotranspiration, s, s1, r, a, ex)
}

evapotranspiration_component_init :: proc(c: ^Evapotranspiration_Component, s: ^Evapotranspiration_State, s1: ^Evapotranspiration_State, r: ^Evapotranspiration_Rate, a: ^Evapotranspiration_Auxiliary, ex: ^Evapotranspiration_Exogenous, allocator := context.allocator) {
	context.allocator = allocator
	actual_evapotranspiration_init(&c.actual_evapotranspiration, s, s1, r, a, ex)
}