// Binding of the Crop2ML package Monica_Reference_Evapotranspiration_plus
// (amei/Monica_Reference_Evapotranspiration_plus/): the reference ET (FAO-56
// Penman-Monteith) of MONICA's own evapotranspiration, like
// Monica_Reference_Evapotranspiration (monica_ref_et.odin), but with the
// intermediates calculated from the weather as MONICA does: the radiation
// (extraterrestrial and global radiation, Radiation), the vapour pressures
// and their deficit, and the net radiation. Only the stomata resistance is an
// input: standalone from the input file, as a driver MONICA's own (the crop
// module's with a crop, the FAO default without, core/evapotranspiration_impl.odin).
//
// The package estimates the global radiation from the sunshine hours when there
// is none (globrad <= 0); MONICA's evapotranspiration doesn't have the sunshine
// hours, so they are 0 here (an overcast day). MONICA's climate input already
// fills a missing globrad from the sunshine hours.
//
// Only a driver: it doesn't give the evaporation, transpiration and soil
// water MONICA needs from its evapotranspiration (`integrated = false`).
package et_monica_ref_et_plus

import etm ".."
import c2m "../../crop2ml"
import rep "../../../../amei/Monica_Reference_Evapotranspiration_plus"

Monica_Ref_Et_Plus :: struct {
	c:     rep.Amei_Ref_E_Tplus_Component,
	s, s1: rep.Amei_Ref_E_Tplus_State, // empty: the model has no state
	r:     rep.Amei_Ref_E_Tplus_Rate,
	a:     rep.Amei_Ref_E_Tplus_Auxiliary,
	ex:    rep.Amei_Ref_E_Tplus_Exogenous,
}

make_monica_ref_et_plus :: proc(allocator: etm.Allocator) -> etm.Module {
	b := new(Monica_Ref_Et_Plus, allocator)
	b.c = rep.make_amei_ref_e_tplus_component(allocator)
	return etm.Module{data = b, type = Monica_Ref_Et_Plus}
}

destroy_monica_ref_et_plus :: proc(b: ^Monica_Ref_Et_Plus, allocator := context.allocator) {
	context.allocator = allocator
	rep.destroy_amei_ref_e_tplus_component(&b.c)
	rep.destroy_amei_ref_e_tplus_state(&b.s)
	rep.destroy_amei_ref_e_tplus_state(&b.s1)
	rep.destroy_amei_ref_e_tplus_rate(&b.r)
	rep.destroy_amei_ref_e_tplus_auxiliary(&b.a)
	rep.destroy_amei_ref_e_tplus_exogenous(&b.ex)
	free(b)
}

// The model has no init; its parameters are the site's latitude and height,
// the reference albedo and λ (<= 0: MONICA's 0.408 and 0.000665 * pressure).
monica_ref_et_plus_init :: proc(b: ^Monica_Ref_Et_Plus, in_: ^etm.Input, allocator := context.allocator) {
	rep.amei_ref_e_tplus_component_set_latitude(&b.c, in_.latitude)
	rep.amei_ref_e_tplus_component_set_height_nn(&b.c, in_.height_nn)
	rep.amei_ref_e_tplus_component_set_reference_albedo(&b.c, in_.reference_albedo)
	rep.amei_ref_e_tplus_component_set_latent_heat_of_vaporization(&b.c, max(in_.latent_heat_of_vaporization, 0))
}

monica_ref_et_plus_step :: proc(b: ^Monica_Ref_Et_Plus, in_: ^etm.Input, out: ^etm.Output, allocator := context.allocator) {
	ex := &b.ex
	ex.julian_day = in_.julian_day
	ex.global_radiation = in_.globrad
	ex.sunshine_hours = 0
	ex.max_air_temperature = in_.tmax
	ex.min_air_temperature = in_.tmin
	ex.mean_air_temperature = in_.tavg
	ex.relative_humidity = in_.relative_humidity // <= 0: Tdew = Tmin, as MONICA
	ex.wind_speed = in_.wind
	ex.wind_speed_height = in_.wind_speed_height
	b.a.stomata_resistance = in_.stomata_resistance
	c2m.copy_state(&b.s1, &b.s, allocator) // the previous day's state, for `_t1` inputs
	rep.amei_ref_e_tplus_component_calculate_model(&b.c, &b.s, &b.s1, &b.r, &b.a, &b.ex, allocator)
	out.reference_evapotranspiration = b.a.reference_evapotranspiration
	out.saturation_vapor_pressure_deficit = b.a.saturation_vapor_pressure_deficit
	out.net_radiation = b.a.net_radiation
}

// The table row (evapotranspiration.odin's `modules`)
monica_ref_et_plus_entry :: etm.Module_Entry {
	name       = "Monica_Reference_Evapotranspiration_plus",
	type       = Monica_Ref_Et_Plus,
	make       = make_monica_ref_et_plus,
	init       = proc(m: etm.Module, in_: ^etm.Input, a: etm.Allocator) {monica_ref_et_plus_init((^Monica_Ref_Et_Plus)(m.data), in_, a)},
	step       = proc(m: etm.Module, in_: ^etm.Input, out: ^etm.Output, a: etm.Allocator) {monica_ref_et_plus_step((^Monica_Ref_Et_Plus)(m.data), in_, out, a)},
	destroy    = proc(m: etm.Module, a: etm.Allocator) {destroy_monica_ref_et_plus((^Monica_Ref_Et_Plus)(m.data), a)},
	integrated = false,
	inputs     = {
		"julian_day",
		"tmin",
		"tavg",
		"tmax",
		"globrad",
		"relative_humidity",
		"wind",
		"wind_speed_height",
		"stomata_resistance",
	},
	outputs    = {"reference_evapotranspiration", "saturation_vapor_pressure_deficit", "net_radiation"},
}
