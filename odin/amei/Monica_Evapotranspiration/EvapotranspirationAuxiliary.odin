package monica_evapotranspiration

Evapotranspiration_Auxiliary :: struct {
	use_external_vapor_pressure: bool `unit:"mm"`, // boolean condition to be met
	external_vapor_pressure: f64 `unit:"kPa"`, // value to be returned if condition is true
	calc_stomata_resistance: bool `unit:""`, // boolean condition to be met
	fixed_stomata_resistance: f64 `unit:"s/m"`, // value to be returned if condition is false
	gross_photosynthesis_reference_mol: f64 `unit:"[mol m-2 s-1] or [cm3 cm-2 s-1]"`, // gross_photosynthesis_reference_mol (-1 = not supplied = no crop)
	use_external_et0: bool `unit:""`, // boolean condition to be met
	external_et0: f64 `unit:"mm"`, // value to be returned if condition is true
	declination: f64 `unit:"degree"`, // declination
	astronomic_daylength: f64 `unit:"h"`, // astronomic_daylength
	effective_daylength: f64 `unit:"h"`, // effective_daylength
	photoperiodic_daylength: f64 `unit:"h"`, // photoperiodic_daylength
	actual_global_radiation: f64 `unit:"MJ/m2"`, // global radiation: the input global_radiation if > 0, otherwise estimated from sunshine_hours and extraterrestrial radiation
	extraterrestrial_radiation: f64 `unit:"MJ/m2"`, // extraterrestrial_radiation
	clear_day_radiation: f64 `unit:"J/m2"`, // clear_day_radiation
	overcast_day_radiation: f64 `unit:"J/m2"`, // overcast_day_radiation
	phot_act_radiation_mean: f64 `unit:"J/m2"`, // phot_act_radiation_mean
	reference_evapotranspiration: f64 `unit:"mm"`, // reference evapotranspiration (ET0)
	potential_evapotranspiration: f64 `unit:"mm"`, // the potential evapotranspiration
	evaporated_from_surface: f64 `unit:"mm"`, // water evaporated from the surface water storage
	actual_evaporation: f64 `unit:"mm"`, // actual evaporation
	actual_transpiration: f64 `unit:"mm"`, // actual transpiration
	actual_evapotranspiration: f64 `unit:"mm"`, // actual evapotranspiration
	evaporation: [dynamic]f64 `unit:"mm"`, // evaporation array
	transpiration: [dynamic]f64 `unit:"mm"`, // transpiration array
	evapotranspiration: [dynamic]f64 `unit:"mm"`, // evapotranspiration array
	vapor_pressure: f64 `unit:"kPa"`, // vapor pressure from relative humidity and saturated vapor pressure
	internal_vapor_pressure: f64 `unit:"kPa"`, // value to be returned if condition is false
	internal_et0: f64 `unit:"mm"`, // value to be returned if condition is false
	saturated_vapor_pressure: f64 `unit:"kPa"`, // saturated vapor pressure
	saturation_vapor_pressure_deficit: f64 `unit:"kPa"`, // saturation vapor pressure deficit
	stomata_resistance: f64 `unit:"s/m"`, // stomata resistance (FAO default value is 100, 0 if there is no crop)
	calculated_stomata_resistance: f64 `unit:"s/m"`, // value to be returned if condition is true
	net_radiation: f64 `unit:"MJ/m2"`, // net_radiation
	et0: f64 `unit:"mm"`, // the output value
}

destroy_evapotranspiration_auxiliary :: proc(x: ^Evapotranspiration_Auxiliary) {
	delete(x.evaporation)
	delete(x.transpiration)
	delete(x.evapotranspiration)
}