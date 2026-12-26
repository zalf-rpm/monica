// The evapotranspiration of the soil moisture as a component of its own:
// ET0, Kc, the evaporation and transpiration per
// layer. Moved from soilmoisture.cpp's evapotranspiration and its helpers.
//
// It reads its input and the soil layers and writes only its state: the water
// it takes per layer (evapotranspiration) and from the surface water
// (evaporated_from_surface); the water balance applies them
// (soil_moisture_take_evapotranspiration). The loop over the layers needs the
// moisture the layer above was left with; it keeps that itself, with the same
// operations as the water balance, so the results are the same bits as when
// the loop changed the layers.
package soil

import p "../../params"
import libc "core:c/libc"
import "core:math"
import "../../../support/cr_math"
import "../shared"

STOMATA_RESISTANCE :: 100 // FAO default value [s m-1]

// The evapotranspiration's state, embedded in Soil_Moisture as `using et`:
// ET0, Kc, the evaporation and transpiration taken from the layers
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
	// evapotranspiration[] is today's: the layers lose it (else nothing today)
	took_from_layers:             bool,
}

// What the evapotranspiration reads on a day (filled by soil_moisture_step;
// evapotranspiration_with_modules gives the modules the same)
Evapotranspiration_In :: struct {
	max_air_temperature:         f64 `unit:"°C" src:"weather"`,
	min_air_temperature:         f64 `unit:"°C" src:"weather"`,
	mean_air_temperature:        f64 `unit:"°C" src:"weather"`,
	relative_humidity:           f64 `unit:"0-1" src:"weather"`,
	wind_speed:                  f64 `unit:"m s-1" src:"weather"`,
	wind_speed_height:           f64 `unit:"m" src:"site"`,
	global_radiation:            f64 `unit:"MJ m-2" src:"weather"`,
	// NOTE(deviation): for the ET0's global radiation when there is none
	// (crop_radiation), as the crop's ET0 has it; < 0 without them in the climate data
	sunshine_hours:              f64 `unit:"h" src:"weather"`,
	precipitation:               f64 `unit:"mm" src:"weather"`,
	julian_day:                  int `unit:"" src:"weather"`,
	// from the climate data; < 0: none, MONICA's own
	external_et0:                f64 `unit:"mm" src:"weather"`,
	// C++: monica.dailySumIrrigationWater
	irrigation:                  f64 `unit:"mm" src:"irrigation"`,
	// C++: monica.simPs.dualKcMethod
	dual_kc_method:              bool `unit:"" src:"simulation parameters"`,
	// the crop's stage, 0 without a crop or a crop being cleared
	developmental_stage:         int `unit:"" src:"crop"`,
	crop:                        shared.Crop_To_Soil `src:"crop"`,
	snow_depth:                  f64 `unit:"mm" src:"snow"`,
	surface_water_storage:       f64 `unit:"mm" src:"soil"`,
	soil_layers:                 []shared.Soil_Layer `src:"soil"`,
	layer_thickness:             f64 `unit:"m" src:"soil"`,
	latitude:                    f64 `unit:"°" src:"site"`,
	elevation:                   f64 `unit:"m" src:"site"`,
	reference_albedo:            f64 `unit:"0-1" src:"crop module parameters"`,
	latent_heat_of_vaporization: f64 `unit:"MJ kg-1" src:"crop module parameters"`,
}

// The day's cover: Kc and soil coverage, the crop's or bare soil's. Before the
// snow, as in the C++ (soil_moisture_step); the modules read them too.
evapotranspiration_cover :: proc(
	et: ^Soil_Evapotranspiration,
	ps: ^p.Soil_Moisture_Module_Parameters,
	crop: shared.Crop_To_Soil,
) {
	// C++: if (monica.isCropPlanted() && !monica.clearCropUponNextDay()): a
	// harvested crop, whose step no longer runs, is no crop here
	if crop.has_crop && !crop.being_cleared {
		et.soil_coverage = crop.soil_coverage
		et.kc_factor = crop.kc_factor
	} else {
		et.kc_factor = ps.kc_factor_without_crop
		et.soil_coverage = 0.0
	}
}

// C++: double monica::soilmoisture::dualKcPrecomputation(SoilMoisture*, double,
//        double, double)
//
// kcb and crop_height: the crop's (the C++ reads them from the crop module);
// 0 and 0 for bare soil (use_dual_kc_without_crop, not in the C++).
dual_kc_precomputation :: proc(
	et: ^Soil_Evapotranspiration,
	ps: ^p.Soil_Moisture_Module_Parameters,
	top_layer: shared.Soil_Layer,
	wind_speed, tmin, tmax, precip: f64,
	daily_sum_irrigation_water: f64,
	kcb, crop_height: f64,
) -> f64 {
	e_pot_dual_kc := 0.0 // [mm d-1] replaces (1-beta)*PET per layer

	// ET0 is already in vm_ReferenceEvapotranspiration [mm d-1]
	et0 := et.reference_evapotranspiration

	// --- Calculate Depletion first (FAO-56 §8.3) to inform memory logic ---
	scl_0 := top_layer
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
	// precip := et.vm_GrossPrecipitation
	irrig_applied := daily_sum_irrigation_water
	if precip > 0.0 {
		et.last_wetting_was_rain = true
	} else if irrig_applied > 0.0 {
		et.last_wetting_was_rain = false
	}

	// --- fw: fraction of wetted soil surface (event-level, FAO-56 §8.3) ---
	fw_today: f64
	if precip > 0.0 {
		fw_today = 1.0 // rain wets the full surface
	} else if de <= rew && et.last_wetting_was_rain {
		fw_today = 1.0 // still in Stage 1 drying from recent rain
	} else {
		fw_today = et.irrigation_wetted_fraction // carry/use the last Irrigation workstep fw
	}
	fw_today = max(0.0, min(fw_today, 1.0))

	// Drip irrigation shading adjustment (FAO-56 §8.3)
	fw_adj := fw_today
	if et.irrigation_is_drip && !et.last_wetting_was_rain && precip == 0.0 {
		fw_adj = fw_today * (1.0 - (2.0 / 3.0) * et.soil_coverage)
		fw_adj = max(0.0, min(fw_adj, 1.0))
	}

	// --- Kr: evaporation reduction coefficient (FAO-56 §8.3) ---
	kr := 1.0
	if ps.use_texture_kr && scl_0.sand >= 0.0 && scl_0.clay >= 0.0 {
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
	fc := max(0.0, min(et.soil_coverage, 0.99))
	few := min(1.0 - fc, fw_adj)
	few = max(0.001, few) // guard against zero denominator

	// --- Ke: soil evaporation coefficient (FAO-56 eq. 71) ---
	ke := kr * (kc_max - kcb)
	ke = min(ke, few * kc_max)
	ke = max(0.0, ke)

	// Potential soil evaporation [mm d-1]
	e_pot_dual_kc = et0 * ke
	// Respect the cap from HERMES (6.5 mm/day by default, applies to total, cap E too)
	e_pot_dual_kc = min(e_pot_dual_kc, ps.max_potential_evapotranspiration)

	et.ke = ke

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
// The C++'s parameters, `monica.simPs.dualKcMethod`,
// `monica.dailySumIrrigationWater` and the crop module's values are `input`.
// Writes only et: the layers lose evapotranspiration[] and the surface water
// evaporated_from_surface in soil_moisture_take_evapotranspiration.
evapotranspiration :: proc(
	et: ^Soil_Evapotranspiration,
	ps: ^p.Soil_Moisture_Module_Parameters,
	input: Evapotranspiration_In,
) {
	crop := input.crop
	developmental_stage := input.developmental_stage
	layers := input.soil_layers

	e_reducer_1 := 0.0
	e_reducer_2 := 0.0
	e_reducer_3 := 0.0
	e_reducer := 0.0
	potential_evapotranspiration := 0.0
	evaporated_from_intercept := 0.0
	et.evaporated_from_surface = 0.0
	et.took_from_layers = false
	evaporation_from_surface := false

	snow_depth := input.snow_depth
	// what the surface water storage has left as it evaporates below
	surface_water_storage := input.surface_water_storage

	// Berechnung der Bodenevaporation bis max. 4dm Tiefe
	evaporation_zeta := ps.evaporation_zeta

	et.xsa_critical_soil_moisture = ps.xsa_critical_soil_moisture

	maximum_evaporation_impact_depth := ps.maximum_evaporation_impact_depth

	// If a crop grows, ETp is taken from crop module
	if developmental_stage > 0 {
		if input.external_et0 < 0.0 {
			et.reference_evapotranspiration = crop.reference_evapotranspiration
			// the net radiation of that ET0, so the output follows the crop as well
			et.net_radiation = crop.net_radiation
		} else {
			et.reference_evapotranspiration = input.external_et0
		}

		potential_evapotranspiration = crop.remaining_evapotranspiration
		evaporated_from_intercept = crop.evaporated_from_intercept
	} else { 	// if no crop grows ETp is calculated from ET0 * kc
		if input.external_et0 < 0.0 {
			terms: shared.Et0_Terms
			et.reference_evapotranspiration, terms = soil_reference_evapotranspiration(input)
			et.net_radiation = terms.net_radiation
		} else {
			et.reference_evapotranspiration = input.external_et0
		}

		potential_evapotranspiration = et.reference_evapotranspiration * et.kc_factor
	}

	et.actual_evaporation = 0.0
	et.actual_transpiration = 0.0

	// from HERMES (6.5 mm by default)
	if potential_evapotranspiration > ps.max_potential_evapotranspiration {
		potential_evapotranspiration = ps.max_potential_evapotranspiration
	}

	// the share of the soil evaporation left once standing water has evaporated
	// (use_pond_evaporation_by_coverage; 1 otherwise)
	soil_evaporation_share := 1.0

	if potential_evapotranspiration > 0.0 {
		if surface_water_storage > 0.0 && ps.use_pond_evaporation_by_coverage {
			// NOTE(deviation): the standing water takes the soil's place, not the
			// crop's: it gets the share of the potential that reaches the ground,
			// as open water (Kc 1.1, capped); the soil evaporates only from what
			// the water leaves, and the crop's transpiration stays as the crop
			// computed it (no evaporation_from_surface override below).
			ground_share := 1.0 - clamp(et.soil_coverage, 0.0, 1.0)
			pond_potential :=
				ground_share *
				min(
					potential_evapotranspiration * 1.1 / et.kc_factor,
					ps.max_potential_evapotranspiration,
				)
			if snow_depth <= 0.0 {
				et.evaporated_from_surface = min(surface_water_storage, pond_potential)
			}
			if pond_potential > 0.0 {
				soil_evaporation_share = 1.0 - et.evaporated_from_surface / pond_potential
			}
		} else if surface_water_storage > 0.0 {
			// If surface is water-logged, subsequent evaporation from surface water sources
			evaporation_from_surface = true
			// Water surface evaporates with Kc = 1.1.
			potential_evapotranspiration = potential_evapotranspiration * (1.1 / et.kc_factor)

			// If a snow layer is present no water evaporates from surface water sources
			if snow_depth > 0.0 {
				et.evaporated_from_surface = 0.0
			} else {
				if surface_water_storage < potential_evapotranspiration {
					potential_evapotranspiration -= surface_water_storage
					et.evaporated_from_surface = surface_water_storage
				} else {
					et.evaporated_from_surface = potential_evapotranspiration
					potential_evapotranspiration = 0.0
				}
			}
			potential_evapotranspiration = potential_evapotranspiration * (et.kc_factor / 1.1)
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
				input.dual_kc_method &&
				(crop_emerged || (developmental_stage <= 0 && ps.use_dual_kc_without_crop))
			if use_dual_kc {
				e_pot_dual_kc = dual_kc_precomputation(
					et,
					ps,
					layers[0],
					input.wind_speed,
					input.min_air_temperature,
					input.max_air_temperature,
					input.precipitation,
					input.irrigation,
					crop_emerged ? crop.kcb_factor : 0.0,
					crop_emerged ? crop.crop_height : 0.0,
				)
			} else {
				et.ke = 0.0
			}

			et.took_from_layers = true
			// the moisture the layer above was left with (the C++ read it from
			// the layer it had just changed)
			moisture_above := 0.0
			for i_layer in 0 ..< len(layers) {
				e_reducer_1 = get_e_reducer_1(
					et,
					layers[i_layer],
					et.soil_coverage,
					potential_evapotranspiration,
				)
				// NOTE(deviation): use_hermes_reducer_with_dual_kc off - Kr alone reduces the
				// dual Kc's soil evaporation for a dry soil
				if use_dual_kc && !ps.use_hermes_reducer_with_dual_kc {
					e_reducer_1 = 1.0
				}

				scl_i := &layers[i_layer]

				// NOTE(deviation): the layer's top depth [dm] (the C++: the
				// layer's index, which is that with 10 cm layers)
				if f64(i_layer) * (input.layer_thickness * 10.0) >= maximum_evaporation_impact_depth {
					// layer is too deep for evaporation
					e_reducer_2 = 0.0
				} else {
					e_reducer_2 = get_deprivation_factor(
						i_layer + 1,
						maximum_evaporation_impact_depth,
						evaporation_zeta,
						input.layer_thickness,
					)
				}

				// moisture_above comes from the layer above's demand, not from
				// its applied state: the same with use_water_as_rates, where
				// soil_water_apply takes the losses afterwards. (Reading the
				// layer above's start-of-step moisture instead is a model
				// change of its own: about -1.5 % actual ET in the suites.)
				if i_layer > 0 {
					if scl_i.moisture < moisture_above {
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
						et.evaporation[i_layer] = e_reducer * e_pot_dual_kc
					} else {
						// Single Kc: original (1 - beta) * EReducer * PET partitioning
						if et.soil_coverage >= 0.0 && et.soil_coverage < 1.0 {
							et.evaporation[i_layer] =
								((1.0 - et.soil_coverage) * e_reducer) *
								potential_evapotranspiration
						} else {
							if et.soil_coverage >= 1.0 {
								et.evaporation[i_layer] = 0.0
							}
						}
					}

					if snow_depth > 0.0 {
						et.evaporation[i_layer] = 0.0
					}

					et.transpiration[i_layer] = crop.transpiration[i_layer]

					// Transpiration is capped in case potential ET after surface
					// and interception evaporation has occurred on same day
					// NOTE(deviation): never with use_pond_evaporation_by_coverage, whose
					// branch above leaves evaporation_from_surface false, so the crop's
					// transpiration stays
					if evaporation_from_surface {
						et.transpiration[i_layer] =
							et.soil_coverage * e_reducer * potential_evapotranspiration
					}
				} else {
					// no vegetation present - Single Kc / bare soil (or the dual Kc with
					// use_dual_kc_without_crop)
					if snow_depth > 0.0 {
						et.evaporation[i_layer] = 0.0
					} else if use_dual_kc {
						et.evaporation[i_layer] = e_reducer * e_pot_dual_kc
					} else {
						et.evaporation[i_layer] = potential_evapotranspiration * e_reducer
					}
					et.transpiration[i_layer] = 0.0
				}

				et.evaporation[i_layer] *= soil_evaporation_share
				et.evapotranspiration[i_layer] =
					et.evaporation[i_layer] + et.transpiration[i_layer]
				// what soil_moisture_take_evapotranspiration leaves the layer with
				moisture_above = scl_i.moisture - (et.evapotranspiration[i_layer] / 1000.0 / input.layer_thickness)
				if moisture_above < 0.01 {
					moisture_above = 0.01
				}

				et.actual_transpiration += et.transpiration[i_layer]
				et.actual_evaporation += et.evaporation[i_layer]
			}
		}
	}
	et.actual_evapotranspiration =
		et.actual_transpiration +
		et.actual_evaporation +
		evaporated_from_intercept +
		et.evaporated_from_surface
}

// C++: double monica::soilmoisture::referenceEvapotranspiration(SoilMoisture*,
//        double, double, double, double, double, double, double, double, int,
//        double)
//
// Penman-Monteith method, FAO Irrigation and Drainage Paper 56. A function:
// the C++ set the net radiation, here the caller from `terms` (the
// intermediates the evapotranspiration module
// Monica_AMEI_potential_Evapotranspiration takes as inputs,
// soil_evapotranspiration_impl.odin).
soil_reference_evapotranspiration :: proc(input: Evapotranspiration_In) -> (et0: f64, terms: shared.Et0_Terms) {
	// Declination, day lengths and radiation: the crop's function, one
	// function for both (tests/radiation_shared_test.odin checks it against
	// the separate formulas MONICA 3 has). Of those values the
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
	radiation := shared.crop_radiation(
		shared.Radiation_In {
			julian_day = f64(input.julian_day),
			latitude = input.latitude,
			global_radiation = input.global_radiation,
			sunshine_hours = input.sunshine_hours,
		},
	)
	extraterrestrial_radiation := radiation.extraterrestrial_radiation // [MJ m-2]

	// The Penman-Monteith formulas are the crop's (fao56_et0, et0.odin), which
	// this procedure used to repeat; only the stomata resistance differs: the
	// FAO default here, the crop's from its photosynthesis there.
	return shared.fao56_et0(
		shared.Et0_In {
			max_air_temperature = input.max_air_temperature,
			min_air_temperature = input.min_air_temperature,
			relative_humidity = input.relative_humidity,
			mean_air_temperature = input.mean_air_temperature,
			wind_speed = input.wind_speed,
			wind_speed_height = input.wind_speed_height,
			elevation = input.elevation,
			extraterrestrial_radiation = extraterrestrial_radiation,
			global_radiation = radiation.global_radiation,
			reference_albedo = input.reference_albedo,
			latent_heat_of_vaporization = input.latent_heat_of_vaporization,
		},
		STOMATA_RESISTANCE,
	)
}


// C++: double monica::soilmoisture::getEReducer1(const SoilMoisture*, int,
//        double, double)
get_e_reducer_1 :: proc(
	et: ^Soil_Evapotranspiration,
	layer: shared.Soil_Layer,
	percentage_soil_coverage, reference_evapotranspiration: f64,
) -> f64 {
	e_reduction_factor: f64
	evaporation_reduction_method := 1
	// C++: vm_SoilMoisture[i_Layer] - the current moisture, after the day's
	// infiltration and percolation. C++ used to read the soil column here,
	// which it only writes back at the end of the step, so it saw the
	// moisture of the start of the day (fixed in C++ master and AMEI).
	soil_moisture_m3 := layer.moisture
	pwp := layer.permanent_wilting_point
	fk := layer.field_capacity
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
				reducer = et.xsa_critical_soil_moisture / 2.5 * reference_evapotranspiration
			}
			critical_soil_moisture = layer.field_capacity * reducer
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
		// f64(...): constant in double, as the C++ (CONVENTIONS §1, constant folding)
		if relative_evaporable_water > 0.33 {
			e_reduction_factor = 1.0 - (0.1 * (1.0 - relative_evaporable_water) / (f64(1.0) - 0.33))
		} else if relative_evaporable_water > 0.22 {
			e_reduction_factor =
				0.9 - (0.625 * (0.33 - relative_evaporable_water) / (f64(0.33) - 0.22))
		} else if relative_evaporable_water > 0.2 {
			e_reduction_factor =
				0.275 - (0.225 * (0.22 - relative_evaporable_water) / (f64(0.22) - 0.2))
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

