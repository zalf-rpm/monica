package monica_reference_evapotranspiration_plus

Amei_Ref_Et_Plus_Exogenous :: struct {
	global_radiation: f64 `unit:"MJ/m2"`, // global radiation
	julian_day: int `unit:"day"`, // day of year
	sunshine_hours: f64 `unit:"h"`, // number of sunshine hours
	max_air_temperature: f64 `unit:"°C"`, // daily maximum air temperature
	min_air_temperature: f64 `unit:"°C"`, // daily minimum air temperature
	relative_humidity: f64 `unit:"fraction"`, // relative humidity
	mean_air_temperature: f64 `unit:"°C"`, // daily average air temperature
	wind_speed: f64 `unit:"m/s"`, // wind speed measured at wind speed height
	wind_speed_height: f64 `unit:"m"`, // height at which the wind speed has been measured
}

destroy_amei_ref_et_plus_exogenous :: proc(x: ^Amei_Ref_Et_Plus_Exogenous) {
}