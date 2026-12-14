package monica_evapotranspiration

Evapotranspiration_State :: struct {
	surface_water_storage: f64 `unit:"mm"`, // Simulates a virtual layer that contains the surface water
	soil_moisture: [dynamic]f64 `unit:"m3/m3"`, // soil moisture array
}

destroy_evapotranspiration_state :: proc(x: ^Evapotranspiration_State) {
	delete(x.soil_moisture)
}