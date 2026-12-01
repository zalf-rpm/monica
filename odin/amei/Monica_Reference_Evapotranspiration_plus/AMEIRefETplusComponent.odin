package monica_reference_evapotranspiration_plus

// - Name: AMEIRefETplus -Version: 1, -Time step: 1
// - Description:
//             * Title: AMEI ET MONICA reference evapotranspiration model including net radiation and VPD calculation
//             * Authors: Claas Nendel (transcription into Crop2ML by Michael Berg-Mohnicke)
//             * Reference: None
//             * Institution: ZALF e.V.
//             * ExtendedDescription: None
//             * ShortDescription: Calculates the MONICA reference evapotranspiration for AMEI ET exercise
Amei_Ref_E_Tplus_Component :: struct {
	radiation: Radiation,
	net_radiation: Net_Radiation,
	saturated_vapor_pressure: Saturated_Vapor_Pressure,
	saturation_vapor_pressure_deficit: Saturation_Vapor_Pressure_Deficit,
	reference_evapotranspiration: Reference_Evapotranspiration,
}

make_amei_ref_e_tplus_component :: proc(allocator := context.allocator) -> (c: Amei_Ref_E_Tplus_Component) {
	context.allocator = allocator
	c.radiation = make_radiation()
	c.net_radiation = make_net_radiation()
	c.saturated_vapor_pressure = make_saturated_vapor_pressure()
	c.saturation_vapor_pressure_deficit = make_saturation_vapor_pressure_deficit()
	c.reference_evapotranspiration = make_reference_evapotranspiration()
	return
}

destroy_amei_ref_e_tplus_component :: proc(c: ^Amei_Ref_E_Tplus_Component) {
	destroy_radiation(&c.radiation)
	destroy_net_radiation(&c.net_radiation)
	destroy_saturated_vapor_pressure(&c.saturated_vapor_pressure)
	destroy_saturation_vapor_pressure_deficit(&c.saturation_vapor_pressure_deficit)
	destroy_reference_evapotranspiration(&c.reference_evapotranspiration)
}

amei_ref_e_tplus_component_set_latitude :: proc(c: ^Amei_Ref_E_Tplus_Component, value: f64) {
	c.radiation.latitude = value
}

amei_ref_e_tplus_component_set_reference_albedo :: proc(c: ^Amei_Ref_E_Tplus_Component, value: f64) {
	c.net_radiation.reference_albedo = value
}

amei_ref_e_tplus_component_set_height_nn :: proc(c: ^Amei_Ref_E_Tplus_Component, value: f64) {
	c.net_radiation.height_nn = value
	c.reference_evapotranspiration.height_nn = value
}

amei_ref_e_tplus_component_set_latent_heat_of_vaporization :: proc(c: ^Amei_Ref_E_Tplus_Component, value: f64) {
	c.reference_evapotranspiration.latent_heat_of_vaporization = value
}

amei_ref_e_tplus_component_calculate_model :: proc(c: ^Amei_Ref_E_Tplus_Component, s: ^Amei_Ref_E_Tplus_State, s1: ^Amei_Ref_E_Tplus_State, r: ^Amei_Ref_E_Tplus_Rate, a: ^Amei_Ref_E_Tplus_Auxiliary, ex: ^Amei_Ref_E_Tplus_Exogenous, allocator := context.allocator) {
	context.allocator = allocator
	radiation_calculate_model(&c.radiation, s, s1, r, a, ex)
	saturated_vapor_pressure_calculate_model(&c.saturated_vapor_pressure, s, s1, r, a, ex)
	net_radiation_calculate_model(&c.net_radiation, s, s1, r, a, ex)
	saturation_vapor_pressure_deficit_calculate_model(&c.saturation_vapor_pressure_deficit, s, s1, r, a, ex)
	reference_evapotranspiration_calculate_model(&c.reference_evapotranspiration, s, s1, r, a, ex)
}