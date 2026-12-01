package monica_reference_evapotranspiration_plus

Amei_Ref_Et_Plus_Auxiliary :: struct {
	stomata_resistance: f64 `unit:"s/m"`, // stomata resistance (FAO default value is 100)
	declination: f64 `unit:"degree"`, // declination
	astronomic_daylength: f64 `unit:"h"`, // astronomic_daylength
	effective_daylength: f64 `unit:"h"`, // effective_daylength
	photoperiodic_daylength: f64 `unit:"h"`, // photoperiodic_daylength
	actual_global_radiation: f64 `unit:"MJ/m2"`, // global radiation: the input global_radiation if > 0, otherwise estimated from sunshine_hours and extraterrestrial radiation
	clear_day_radiation: f64 `unit:"J/m2"`, // clear_day_radiation
	overcast_day_radiation: f64 `unit:"J/m2"`, // overcast_day_radiation
	phot_act_radiation_mean: f64 `unit:"J/m2"`, // phot_act_radiation_mean
	reference_evapotranspiration: f64 `unit:"mm"`, // reference evapotranspiration (ET0)
	extraterrestrial_radiation: f64 `unit:"MJ/m2"`, // extraterrestrial_radiation
	saturated_vapor_pressure: f64 `unit:"kPa"`, // saturated vapor pressure
	vapor_pressure: f64 `unit:"kPa"`, // vapor pressure from relative humidity and saturated vapor pressure
	net_radiation: f64 `unit:"MJ/m2"`, // net_radiation
	saturation_vapor_pressure_deficit: f64 `unit:"kPa"`, // saturation vapor pressure deficit
}

destroy_amei_ref_et_plus_auxiliary :: proc(x: ^Amei_Ref_Et_Plus_Auxiliary) {
}