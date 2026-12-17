// Package hourly: the crop's hourly photosynthesis, a research extension of
// MONICA - not part of the calibrated model.
//
// What it is: Farquhar-von Caemmerer-Berry (FvCB) photosynthesis per hour for
// sunlit and shaded leaves (crop_photosynthesis_fvcb.odin), the ozone uptake
// and damage (crop_o3.odin, crop_o3_impact.odin) and the volatile organic
// compound emissions after Guenther and after JJV (crop_voc*.odin). Switched
// on by the crop module parameter use_hourly_fvcb_photosynthesis, for C3
// crops; otherwise the crop's photosynthesis is the daily one
// (crop/crop_photosynthesis.odin), and nothing here runs.
//
// How far it is tested: the port is faithful to the C++ MONICA 3 (the same
// results in every value, tests/extra_scenarios.py fvcb_o3_voc, compared
// 2026-12-17). Whether the processes give correct results has not been
// tested; no test suite runs them.
//
// The crop holds the O3 and VOC states (Crop_O3, Crop_Voc), embedded in
// Crop_Module with `using`: their outputs are crop.<field> like the crop's
// own. The daily photosynthesis writes the VOC's crop_photosynthesis_results
// (kc, ko, vcmax, oi, ci, CO2 compensation point), which only the VOC
// emissions read.
//
// This file: the hourly loop, which photosynthesis_step calls instead of the
// daily assimilation.
package hourly

import tl "../../../../support/tools"
import p "../../../params"
import "../../shared"

// What hourly_photosynthesis reads on a day (photosynthesis_step fills it).
Hourly_Photosynthesis_In :: struct {
	global_radiation:              f64 `unit:"MJ m-2" src:"Radiation"`,
	extraterrestrial_radiation:    f64 `unit:"MJ m-2" src:"Radiation"`,
	latitude:                      f64 `unit:"°" src:"site"`,
	julian_day:                    int `unit:"d"`,
	min_air_temperature:           f64 `unit:"°C" src:"weather"`,
	mean_air_temperature:          f64 `unit:"°C" src:"weather"`,
	max_air_temperature:           f64 `unit:"°C" src:"weather"`,
	atmospheric_co2_concentration: f64 `unit:"ppm" src:"weather"`,
	atmospheric_o3_concentration:  f64 `unit:"ppb" src:"weather"`,
	leaf_area_index:               f64 `unit:"m2 m-2" src:"Canopy"`, // the interception call's (intercropping)
	// for the O3 uptake
	rooting_layers:                int `unit:"layer#" src:"Root_System" lag:"1d"`,
	soil_layers:                   []shared.Soil_Layer `src:"soil"`,
	reference_et0:                 f64 `unit:"mm" src:"Et0" lag:"1d"`,
	relative_total_development:    f64 `unit:"0-1" src:"Phenology"`,
	temperature_sum_to_flowering:  f64 `unit:"°C d" src:"Phenology"`,
	total_temperature_sum:         f64 `unit:"°C d" src:"Phenology"`,
	use_water_deficit_response:    bool `unit:"" src:"simulation parameters"`,
	// for the VOC emissions
	leaf_green_biomass:            f64 `unit:"kgDM ha-1" src:"Growth" lag:"1d"`,
	specific_leaf_area:            f64 `unit:"ha kg-1" src:"crop parameters"`, // of today's developmental stage
	n_stress:                      f64 `unit:"0-1" src:"N_Status" lag:"1d"`,
	water_stress:                  f64 `unit:"0-1" src:"Water_Uptake" lag:"1d"`,
}

// C++: the hourly branch of monica::cropmodule::fcCropPhotosynthesis
// (useHourlyFvCBPhotosynthesis). Per hour: the FvCB canopy photosynthesis
// (sunlit and shaded leaves), then the O3 uptake and damage - its damage
// lowers the next hour's vcmax, so the O3 component steps inside the loop -
// and after the 24 hours the VOC emissions (only reported, nothing in the
// crop reads them). Returns the day's gross CO2 assimilation
// [kg CO2 ha-1 d-1]; writes the hours' sunlit and shaded LAI.
//
// NOTE: the C++'s sunrise detection reads `hourlyGlobrads.back()` on a
// still-empty `std::vector` at hour 0 - undefined behaviour (likely a
// null-pointer dereference), not a reproducible quirk. Here an explicit
// "previous hour" tracker seeded at 0.0, which is what the logic clearly
// intends: "is this the first hour with positive radiation".
hourly_photosynthesis :: proc(
	o3: ^Crop_O3,
	voc: ^Crop_Voc,
	ps: ^p.Crop_Parameters,
	input: Hourly_Photosynthesis_In,
	sunlit_leaf_area_index, shaded_leaf_area_index: []f64,
	allocator := context.allocator,
) -> (
	daily_gp: f64,
) {
	hourly_globrads := make([dynamic]f64, 0, 24, context.temp_allocator)
	hourly_extrarad := make([dynamic]f64, 0, 24, context.temp_allocator)
	sunrise_h := 0
	// see the function comment re: this vs. C++'s hourlyGlobrads.back()
	prev_hgr := 0.0

	for h := 0; h < 24; h += 1 {
		hgr := tl.hourly_rad(input.global_radiation, input.latitude, input.julian_day, f64(h))
		if hgr > 0 && prev_hgr == 0.0 {
			sunrise_h = h
		}
		append(&hourly_globrads, hgr)
		prev_hgr = hgr

		append(
			&hourly_extrarad,
			tl.hourly_rad(input.extraterrestrial_radiation, input.latitude, input.julian_day, f64(h)),
		)
	}

	voc_hours: [24]Voc_Hour
	for h := 0; h < 24; h += 1 {
		// hourly photosynthesis
		fvcb_in: Fvcb_Canopy_Hourly_In

		hourly_temp := tl.hourly_t(input.min_air_temperature, input.max_air_temperature, f64(h), f64(sunrise_h))
		fvcb_in.leaf_temp = hourly_temp
		fvcb_in.global_rad = hourly_globrads[h]
		fvcb_in.extra_terr_rad = hourly_extrarad[h]
		fvcb_in.lai = input.leaf_area_index
		fvcb_in.solar_el = tl.solar_elevation(f64(h), input.latitude, input.julian_day)
		fvcb_in.vpd = tl.hourly_vapor_pressure_deficit(
			hourly_temp,
			input.min_air_temperature,
			input.mean_air_temperature,
			input.max_air_temperature,
		)
		fvcb_in.ca = input.atmospheric_co2_concentration

		hps := make_fvcb_canopy_hourly_params()
		hps.vcmax_25 = ps.species_params.vcmax25 * o3.o3_short_term_damage * o3.o3_senescence

		fvcb_res := fvcb_canopy_hourly_c3(fvcb_in, hps)

		sunlit_leaf_area_index[h] = fvcb_res.sunlit.lai
		shaded_leaf_area_index[h] = fvcb_res.shaded.lai

		// [umol CO2 m-2 (h-1)] -> [kg CO2 ha-1 (d-1)]
		daily_gp += fvcb_res.canopy_gross_photos * 44.0 / 100.0 / 1000.0

		// hourly O3 uptake and damage: its damage lowers the next hour's vcmax
		// (above), so the O3 component is stepped inside the hourly loop
		o3_hourly_step(
			o3,
			O3_Hourly_In {
				hour = h,
				sunlit = fvcb_res.sunlit,
				shaded = fvcb_res.shaded,
				rooting_layers = input.rooting_layers,
				soil_layers = input.soil_layers,
				reference_et0 = input.reference_et0,
				atmospheric_o3_concentration = input.atmospheric_o3_concentration,
				relative_total_development = input.relative_total_development,
				temperature_sum_to_flowering = input.temperature_sum_to_flowering,
				total_temperature_sum = input.total_temperature_sum,
				use_water_deficit_response = input.use_water_deficit_response,
			},
		)

		// for the VOC emissions after the loop
		voc_hours[h] = Voc_Hour {
			global_rad = fvcb_in.global_rad,
			leaf_temp  = fvcb_in.leaf_temp,
			sunlit     = fvcb_res.sunlit,
			shaded     = fvcb_res.shaded,
		}
	}

	// VOC emissions: only reported, nothing in the crop reads them, so they
	// are computed from the day's 24 hours after the loop
	voc_step(
		voc,
		ps,
		Voc_In {
			hours = voc_hours,
			lai = input.leaf_area_index,
			leaf_green_biomass = input.leaf_green_biomass,
			specific_leaf_area = input.specific_leaf_area,
			atmospheric_co2_concentration = input.atmospheric_co2_concentration,
			n_stress = input.n_stress,
			water_stress = input.water_stress,
		},
		allocator,
	)
	return
}
