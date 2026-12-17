// The urea hydrolysis, NH3 volatilisation, nitrification, denitrification and
// N2O production of soil organic as components (plan-code-structure.md B2).
// Moved from soilorganic.cpp's foUrea, foVolatilisation, fo_Nitrification,
// fo_Denitrification, fo_N2OProduction, their STICS variants and the response
// functions only they use. The decomposition (soil_organic_mit) stays in
// soil_organic.odin: it changes the organic pools soil organic owns.
//
// MONICA's or STICS' procedure (Soil_Organic_Module_Parameters.stics_params
// use_nit/use_denit/use_n2o) is chosen once, by make_soil_organic, instead of
// on every day. Each component reads its input and writes only its state: the
// rates per layer. soil_organic_n_processes then takes them as the demands
// (use_mineral_n_as_rates) or applies them to the layers
// (soil_urea_apply, soil_nitrification_apply, soil_denitrification_apply), with the
// operations the procedures used to do in their loop - a layer's rate depends
// only on that layer, so the results are the same bits.
package soil

import "../../../support/cr_math"
import p "../../params"
import "../../soil_params"
import libc "core:c/libc"
import "../shared"

// The nitrification's state, embedded in Soil_Organic as `using nitrification`
Soil_Nitrification :: struct {
	actual_ammonia_oxidation_rate: [dynamic]f64 `unit:"kgN m-3 d-1"`,
	// MONICA's: NO2 -> NO3; STICS': NH4 -> NO3 (direct)
	actual_nitrification_rate:     [dynamic]f64 `unit:"kgN m-3 d-1"`,
	// actual_nitrification_rate is NH4 -> NO3 (STICS), no NO2 in between
	direct:                        bool,
}

// The denitrification's state, embedded in Soil_Organic as `using denitrification`
Soil_Denitrification :: struct {
	actual_denitrification_rate: [dynamic]f64 `unit:"kgN m-3 d-1"`,
	total_denitrification:       f64 `unit:"kgN m-2" unit_guess:"high"`,
	sum_denitrification:         f64 `unit:"kgN m-2" unit_guess:"high"`, // kg-N/m2
}

// The N2O production's state, embedded in Soil_Organic as `using n2o`
Soil_N2O :: struct {
	n2o_produced:                 f64 `unit:"kgN ha-1"`,
	n2o_produced_nitrification:   f64 `unit:"kgN ha-1"`,
	n2o_produced_denitrification: f64 `unit:"kgN ha-1"`,
	sum_n2o_produced:             f64 `unit:"kgN ha-1" unit_guess:"high"`,
}

// What the nitrification reads on a day
Nitrification_In :: struct {
	soil_layers:              []shared.Soil_Layer `src:"soil"`,
	number_of_organic_layers: int `unit:"layer#" src:"soil"`,
}

// What the denitrification reads on a day
Denitrification_In :: struct {
	soil_layers:              []shared.Soil_Layer `src:"soil"`,
	number_of_organic_layers: int `unit:"layer#" src:"soil"`,
	smb_co2_evolution_rate:   []f64 `unit:"kgC m-3 d-1" src:"Decomposition"`, // per layer
}

// What the N2O production reads on a day
N2O_In :: struct {
	soil_layers:                 []shared.Soil_Layer `src:"soil"`,
	number_of_organic_layers:    int `unit:"layer#" src:"soil"`,
	actual_nitrification_rate:   []f64 `unit:"kgN m-3 d-1" src:"Nitrification"`, // per layer
	actual_denitrification_rate: []f64 `unit:"kgN m-3 d-1" src:"Denitrification"`, // per layer
}

Nitrification_Proc :: #type proc(n: ^Soil_Nitrification, ps: ^p.Soil_Organic_Module_Parameters, input: Nitrification_In)
Denitrification_Proc :: #type proc(d: ^Soil_Denitrification, ps: ^p.Soil_Organic_Module_Parameters, input: Denitrification_In)
N2O_Proc :: #type proc(o: ^Soil_N2O, ps: ^p.Soil_Organic_Module_Parameters, input: N2O_In)

// C++: void monica::soilorganic::fo_Nitrification(SoilOrganic*) - the rates;
// soil_nitrification_apply changes the layers
nitrification_monica :: proc(
	n: ^Soil_Nitrification,
	ps: ^p.Soil_Organic_Module_Parameters,
	input: Nitrification_In,
) {
	ammonia_oxidation_rate_coeff_standard := ps.ammonia_oxidation_rate_coeff_standard
	nitrite_oxidation_rate_coeff_standard := ps.nitrite_oxidation_rate_coeff_standard
	n.direct = false

	for i in 0 ..< input.number_of_organic_layers {
		layi := &input.soil_layers[i]
		nh4_i := layi.nh4

		ammonia_oxidation_rate_coeff :=
			ammonia_oxidation_rate_coeff_standard *
			n_temp_on_nitrification(layi.temperature) *
			n_moist_on_nitrification(shared.soil_moisture_pf(layi))

		n.actual_ammonia_oxidation_rate[i] = ammonia_oxidation_rate_coeff * nh4_i

		nitrite_oxidation_rate_coeff :=
			nitrite_oxidation_rate_coeff_standard *
			n_temp_on_nitrification(layi.temperature) *
			n_moist_on_nitrification(shared.soil_moisture_pf(layi)) *
			n_nh3_on_nitrite_oxidation(ps.inhibitor_nh3, nh4_i, layi.ph)

		n.actual_nitrification_rate[i] = nitrite_oxidation_rate_coeff * layi.no2
	}
}

// C++: void monica::soilorganic::fo_SticsNitrification(SoilOrganic*) - the
// rates; soil_nitrification_apply changes the layers
nitrification_stics :: proc(
	n: ^Soil_Nitrification,
	ps: ^p.Soil_Organic_Module_Parameters,
	input: Nitrification_In,
) {
	stics_params := &ps.stics_params
	n.direct = true

	for i in 0 ..< input.number_of_organic_layers {
		layi := &input.soil_layers[i]
		smi := layi.moisture // m3-water/m3-soil
		sbdi := shared.soil_bulk_density(layi) // kg-soil/m3-soil
		nh4_i := layi.nh4

		kg_n_per_m3_to_mg_n_per_kg := 1000.0 * 1000.0 / sbdi
		mg_n_per_kg_to_kg_n_per_m3 := 1 / kg_n_per_m3_to_mg_n_per_kg

		n.actual_nitrification_rate[i] = stics_vnit(
				stics_params,
				nh4_i * kg_n_per_m3_to_mg_n_per_kg, // kg-NH4-N/m3-soil -> mg-NH4-N/kg-soil
				layi.ph,
				layi.temperature,
				smi / layi.pore_volume, // soil water-filled pore space []
				smi * 1000 / sbdi, // gravimetric soil water content kg-water/kg-soil
				layi.field_capacity,
				layi.pore_volume,
			) * mg_n_per_kg_to_kg_n_per_m3 // mg-N -> kg-N
	}
}

// The layers' NH4, NO2 and NO3 after the nitrification's rates (in place,
// without use_mineral_n_as_rates)
soil_nitrification_apply :: proc(layers: []shared.Soil_Layer, nools: int, n: ^Soil_Nitrification) {
	for i in 0 ..< nools {
		layi := &layers[i]
		nh4_i := layi.nh4
		if n.direct {
			if nh4_i > n.actual_nitrification_rate[i] {
				layi.nh4 -= n.actual_nitrification_rate[i]
				layi.no3 += n.actual_nitrification_rate[i]
			} else {
				layi.no3 += nh4_i
				layi.nh4 = 0.0
			}
			continue
		}

		// Update NH4, NO2 and NO3 content with nitrification balance
		// Stange, F., C. Nendel (2014): N.N., in preparation
		if nh4_i > n.actual_ammonia_oxidation_rate[i] {
			layi.nh4 -= n.actual_ammonia_oxidation_rate[i]
			layi.no2 += n.actual_ammonia_oxidation_rate[i]
		} else {
			layi.no2 += nh4_i
			layi.nh4 = 0.0
		}

		if layi.no2 > n.actual_nitrification_rate[i] {
			layi.no2 -= n.actual_nitrification_rate[i]
			layi.no3 += n.actual_nitrification_rate[i]
		} else {
			layi.no3 += layi.no2
			layi.no2 = 0.0
		}
	}
}

// C++: void monica::soilorganic::fo_Denitrification(SoilOrganic*) - the
// rates; soil_denitrification_apply changes the layers
denitrification_monica :: proc(
	d: ^Soil_Denitrification,
	ps: ^p.Soil_Organic_Module_Parameters,
	input: Denitrification_In,
) {
	spec_anaerob_denitrification := ps.specific_anaerobic_denitrification
	transport_rate_coeff := ps.transport_rate_coeff

	for i in 0 ..< input.number_of_organic_layers {
		layi := &input.soil_layers[i]
		no3_i := layi.no3

		// Temperature function is the same as in Nitrification subroutine
		pot_denitrification_rate :=
			spec_anaerob_denitrification *
			input.smb_co2_evolution_rate[i] *
			n_temp_on_nitrification(layi.temperature)

		d.actual_denitrification_rate[i] = min(
			pot_denitrification_rate *
			n_moist_on_denitrification(ps, layi.moisture, layi.pore_volume),
			transport_rate_coeff * no3_i,
		)
	}
}

// C++: void monica::soilorganic::fo_SticsDenitrification(SoilOrganic*) - the
// rates; soil_denitrification_apply changes the layers
denitrification_stics :: proc(
	d: ^Soil_Denitrification,
	ps: ^p.Soil_Organic_Module_Parameters,
	input: Denitrification_In,
) {
	stics_params := &ps.stics_params

	for i in 0 ..< input.number_of_organic_layers {
		layi := &input.soil_layers[i]
		smi := layi.moisture // m3-water/m3-soil
		sbdi := shared.soil_bulk_density(layi) // kg-soil/m3-soil
		no3_i := layi.no3

		kg_n_per_m3_to_mg_n_per_kg := 1000.0 * 1000.0 / sbdi
		mg_n_per_kg_to_kg_n_per_m3 := 1 / kg_n_per_m3_to_mg_n_per_kg

		d.actual_denitrification_rate[i] = stics_vdenit(
				stics_params,
				shared.soil_organic_carbon(layi), // kg-C/kg-soil
				no3_i * kg_n_per_m3_to_mg_n_per_kg, // kg-NO3-N/m3-soil -> mg-NO3-N/kg-soil
				layi.temperature,
				smi / layi.pore_volume, // soil water-filled pore space []
				smi * 1000 / sbdi, // gravimetric soil water content kg-water/kg-soil
			) * mg_n_per_kg_to_kg_n_per_m3 // mg-N -> kg-N
	}
}

// The layers' NO3 after the denitrification's rates (in place, without
// use_mineral_n_as_rates): a rate above the NO3 is cut to it
soil_denitrification_apply :: proc(layers: []shared.Soil_Layer, nools: int, d: ^Soil_Denitrification) {
	for i in 0 ..< nools {
		layi := &layers[i]
		no3_i := layi.no3
		// update NO3 content of soil layer with denitrification balance [kg N m-3]
		if no3_i > d.actual_denitrification_rate[i] {
			layi.no3 -= d.actual_denitrification_rate[i]
		} else {
			d.actual_denitrification_rate[i] = no3_i
			layi.no3 = 0.0
		}
	}
}

// The day's total and the sum from the (applied) rates
soil_denitrification_totals :: proc(layers: []shared.Soil_Layer, nools: int, d: ^Soil_Denitrification) {
	d.total_denitrification = 0.0
	for i in 0 ..< nools {
		d.total_denitrification += d.actual_denitrification_rate[i] * layers[i].thickness // [kg m-3] --> [kg m-2]
	}
	d.sum_denitrification += d.total_denitrification // [kg N m-2]
}

// C++: double monica::soilorganic::foN2OProduction(SoilOrganic*) - all of it
// from the nitrification
n2o_monica :: proc(o: ^Soil_N2O, ps: ^p.Soil_Organic_Module_Parameters, input: N2O_In) {
	n2o_production_rate := ps.n2o_production_rate
	pka_hno2 := soil_params.PKA_HNO2
	sum_n2o_produced := 0.0

	for i in 0 ..< input.number_of_organic_layers {
		layi := &input.soil_layers[i]
		ph_i := layi.ph
		no2_i := layi.no2
		lti := layi.thickness
		tempi := layi.temperature

		// pKaHNO2 original concept pow10. We used pow2 to allow reactive HNO2
		// being available at higher pH values
		ph_response := 1.0 / (1.0 + cr_math.pow(2.0, ph_i - pka_hno2))

		n2o_production_at_layer :=
			no2_i *
			n_temp_on_nitrification(tempi) *
			n2o_production_rate *
			ph_response *
			lti *
			10000 // convert from kg N-N2O m-3 to kg N-N2O ha-1 (for each layer)

		sum_n2o_produced += n2o_production_at_layer
	}

	o.n2o_produced_nitrification = sum_n2o_produced
	o.n2o_produced_denitrification = 0.0
	o.n2o_produced = o.n2o_produced_nitrification + o.n2o_produced_denitrification
}

// C++: SoilOrganic::NitDenitN2O monica::soilorganic::foSticsN2OProduction(SoilOrganic*)
n2o_stics :: proc(o: ^Soil_N2O, ps: ^p.Soil_Organic_Module_Parameters, input: N2O_In) {
	stics_params := &ps.stics_params
	sum_n2o_produced_nit := 0.0
	sum_n2o_produced_denit := 0.0

	for i in 0 ..< input.number_of_organic_layers {
		layi := &input.soil_layers[i]
		smi := layi.moisture // m3-water/m3-soil
		sbdi := shared.soil_bulk_density(layi) // kg-soil/m3-soil
		lti := layi.thickness

		kg_n_per_m3_to_mg_n_per_kg := 1000.0 * 1000.0 / sbdi
		mg_n_per_kg_to_kg_n_per_m3 := 1 / kg_n_per_m3_to_mg_n_per_kg

		stics_to_monica_units := mg_n_per_kg_to_kg_n_per_m3 * lti * 10000.0 // /kg-soil -> /m3-soil// /m3-soil -> /m2-soil// /m2-soil -> /ha-soil

		n2o_nit, n2o_denit := stics_n2o(
			stics_params,
			layi.no3 * kg_n_per_m3_to_mg_n_per_kg, // kg-NO3-N/m3-soil -> mg-NO3-N/kg-soil
			smi / layi.pore_volume, // soil water-filled pore space []
			layi.ph,
			input.actual_nitrification_rate[i] * kg_n_per_m3_to_mg_n_per_kg, // nitrification rate [mg-N/kg-soil/day]
			input.actual_denitrification_rate[i] * kg_n_per_m3_to_mg_n_per_kg, // denitrification rate [mg-N/kg-soil/day]
		)

		sum_n2o_produced_nit += n2o_nit * stics_to_monica_units
		sum_n2o_produced_denit += n2o_denit * stics_to_monica_units
	}

	o.n2o_produced_nitrification = sum_n2o_produced_nit
	o.n2o_produced_denitrification = sum_n2o_produced_denit
	o.n2o_produced = o.n2o_produced_nitrification + o.n2o_produced_denitrification
}

// The response functions. The C++ set SoilOrganic's error message outside
// their ranges, which nothing reads; they return 0 there, as before.

// C++: double monica::soilorganic::foTempOnNitrification(SoilOrganic*, double)
n_temp_on_nitrification :: proc(soil_temp: f64) -> f64 {
	result := 0.0

	if soil_temp <= 2.0 && soil_temp > -40.0 {
		result = 0.0
	} else if soil_temp > 2.0 && soil_temp <= 6.0 {
		result = 0.15 * (soil_temp - 2.0)
	} else if soil_temp > 6.0 && soil_temp <= 20.0 {
		result = 0.1 * soil_temp
	} else if soil_temp > 20.0 && soil_temp <= 70.0 {
		result = cr_math.exp(0.47 - (0.027 * soil_temp) + (0.00193 * soil_temp * soil_temp))
	}

	return result
}

// C++: double monica::soilorganic::foMoistOnNitrification(SoilOrganic*, double)
n_moist_on_nitrification :: proc(d_soil_moisture_pf: f64) -> f64 {
	fo_moist_on_nitrification := 0.0

	if libc.fabs(d_soil_moisture_pf) <= 1.0e-7 {
		fo_moist_on_nitrification = 0.6
	} else if d_soil_moisture_pf > 0.0 && d_soil_moisture_pf <= 1.5 {
		fo_moist_on_nitrification = 0.6 + 0.4 * (d_soil_moisture_pf / 1.5)
	} else if d_soil_moisture_pf > 1.5 && d_soil_moisture_pf <= 2.5 {
		fo_moist_on_nitrification = 1.0
	} else if d_soil_moisture_pf > 2.5 && d_soil_moisture_pf <= 5.0 {
		fo_moist_on_nitrification = 1.0 - ((d_soil_moisture_pf - 2.5) / 2.5)
	} else if d_soil_moisture_pf > 5.0 {
		fo_moist_on_nitrification = 0.0
	}

	return fo_moist_on_nitrification
}

// C++: double monica::soilorganic::foMoistOnDenitrification(SoilOrganic*, double, double)
n_moist_on_denitrification :: proc(
	ps: ^p.Soil_Organic_Module_Parameters,
	d_soil_moisture_m3, d_saturation: f64,
) -> f64 {
	denit1 := ps.denit1
	denit2 := ps.denit2
	denit3 := ps.denit3
	fo_moist_on_denitrification := 0.0

	if (d_soil_moisture_m3 / d_saturation) <= 0.8 {
		fo_moist_on_denitrification = 0.0
	} else if (d_soil_moisture_m3 / d_saturation) > 0.8 &&
	   (d_soil_moisture_m3 / d_saturation) <= 0.9 {
		fo_moist_on_denitrification =
			denit1 * ((d_soil_moisture_m3 / d_saturation) - denit2) / (denit3 - denit2)
	} else if (d_soil_moisture_m3 / d_saturation) > 0.9 &&
	   (d_soil_moisture_m3 / d_saturation) <= 1.0 {
		fo_moist_on_denitrification =
			denit1 +
			(1.0 - denit1) * ((d_soil_moisture_m3 / d_saturation) - denit3) / (1.0 - denit3)
	}

	return fo_moist_on_denitrification
}

// C++: double monica::soilorganic::foNH3onNitriteOxidation(SoilOrganic*, double, double)
n_nh3_on_nitrite_oxidation :: proc(inhibitor_nh3, d_soil_nh4, d_soil_ph: f64) -> f64 {
	fo_nh3_on_nitrite_oxidation :=
		inhibitor_nh3 /
		(inhibitor_nh3 +
				d_soil_nh4 * (1 - 1 / (1.0 + cr_math.pow(10.0, d_soil_ph - soil_params.PKA_NH3))))

	return fo_nh3_on_nitrite_oxidation
}

// The urea hydrolysis' state, embedded in Soil_Organic as `using urea`
Soil_Urea :: struct {
	// urea -> NH4 per layer, at most the layer's urea
	hydrolysis:      [dynamic]f64 `unit:"kgN m-3 d-1"`,
	// the top layer's dissolved urea (soil_organic_n_processes ends the
	// incorporation with it)
	carbamid_aq_top: f64 `unit:"kmol m-3"`,
}

// The NH3 volatilisation's state, embedded in Soil_Organic as
// `using volatilisation`: from the top layer's NH4 (C++: in foUrea) and
// after manure/slurry application (foVolatilisation)
Soil_Volatilisation :: struct {
	nh4_volatilising:      f64 `unit:"kgN m-3 d-1"`, // from the top layer's NH4, at most its NH4
	manure_volatilised:    f64 `unit:"kgN m-2"`, // after manure application, at most the top layer's NH4 [kg N m-3]
	nh3_volatilized:       f64 `unit:"kgN m-2" unit_guess:"high"`,
	total_nh3_volatilized: f64 `unit:"kgN m-2" unit_guess:"high"`,
	sum_nh3_volatilized:   f64 `unit:"kgN m-2" unit_guess:"high"`,
}

// What the urea hydrolysis reads on a day
Urea_In :: struct {
	soil_layers:              []shared.Soil_Layer `src:"soil"`,
	number_of_organic_layers: int `unit:"layer#" src:"soil"`,
}

// What the NH3 volatilisation from the top layer's NH4 reads (after the
// hydrolysis)
Volatilisation_In :: struct {
	top_layer: shared.Soil_Layer `src:"soil"`,
}

// What the volatilisation after manure application reads (after the
// decomposition)
Manure_Volatilisation_In :: struct {
	top_layer:            shared.Soil_Layer `src:"soil"`,
	mean_air_temperature: f64 `unit:"°C" src:"weather"`,
	wind_speed:           f64 `unit:"m s-1" src:"weather"`,
	organic_matter_added: bool `unit:"" src:"organic matter"`, // today
}

// C++: void monica::soilorganic::foUrea(SoilOrganic*) - the hydrolysis per
// layer; soil_urea_apply changes the layers. The NH3 volatilisation from the
// top layer's NH4 the C++ does in the same loop is volatilisation_nh4.
urea_hydrolysis :: proc(u: ^Soil_Urea, ps: ^p.Soil_Organic_Module_Parameters, input: Urea_In) {
	hydrolysis_km := ps.hydrolysis_km
	hydrolysis_p1 := ps.hydrolysis_p1
	hydrolysis_p2 := ps.hydrolysis_p2
	activation_energy := ps.activation_energy

	for i in 0 ..< input.number_of_organic_layers {
		layer := &input.soil_layers[i]

		// kmol urea m-3 soil
		soil_carbamid_solid := layer.urea / soil_params.UREA_MOLECULAR_WEIGHT / soil_params.UREA_TO_N / 1000.0

		// mol urea kg Solution-1
		soil_carbamid_aq :=
			(-1258.9 +
				13.2843 * (layer.temperature + 273.15) -
				0.047381 *
					((layer.temperature + 273.15) * (layer.temperature + 273.15)) +
				5.77264e-5 * cr_math.pow(layer.temperature + 273.15, 3.0))

		// kmol urea m-3 soil
		soil_carbamid_aq =
			(soil_carbamid_aq / (1.0 + (soil_carbamid_aq * 0.0453))) * layer.moisture

		if soil_carbamid_aq >= soil_carbamid_solid {
			soil_carbamid_aq = soil_carbamid_solid
			soil_carbamid_solid = 0.0
		} else {
			soil_carbamid_solid -= soil_carbamid_aq
		}

		// Calculate urea hydrolysis
		hydrolysis_rate1 :=
			(hydrolysis_p1 * (shared.soil_organic_matter(layer) * 100.0) * soil_params.SOM_TO_C +
				hydrolysis_p2) /
			soil_params.UREA_MOLECULAR_WEIGHT

		hydrolysis_rate2 := hydrolysis_rate1 / cr_math.exp(-activation_energy / (8.314 * 310.0))

		hydrolysis_rate_max :=
			hydrolysis_rate2 *
			cr_math.exp(-activation_energy / (8.314 * (layer.temperature + 273.15)))

		hydrolysis_ph_effect := cr_math.exp(-0.064 * ((layer.ph - 6.5) * (layer.ph - 6.5)))

		// kmol urea kg soil-1 s-1
		hydrolysis_rate :=
			hydrolysis_rate_max *
			n_moist_on_hydrolysis(shared.soil_moisture_pf(layer)) *
			hydrolysis_ph_effect *
			soil_carbamid_aq /
			(hydrolysis_km + soil_carbamid_aq)

		// kmol urea m soil-3 d-1
		hydrolysis_rate = hydrolysis_rate * 86400.0 * shared.soil_bulk_density(layer)

		// kg N m soil-3
		if hydrolysis_rate >= soil_carbamid_aq {
			u.hydrolysis[i] = layer.urea
		} else {
			u.hydrolysis[i] = hydrolysis_rate * soil_params.UREA_MOLECULAR_WEIGHT * soil_params.UREA_TO_N * 1000.0
		}

		if i == 0 {
			u.carbamid_aq_top = soil_carbamid_aq
		}
	}
}

// The layers' urea and NH4 after the hydrolysis (in place, without
// use_mineral_n_as_rates). All of the urea: urea - urea = 0, as the C++'s
// urea = 0.
soil_urea_apply :: proc(layers: []shared.Soil_Layer, nools: int, u: ^Soil_Urea) {
	for i in 0 ..< nools {
		layers[i].urea -= u.hydrolysis[i]
		layers[i].nh4 += u.hydrolysis[i]
	}
}

// C++: the general volatilisation from the top layer's NH4 in
// monica::soilorganic::foUrea(SoilOrganic*). Sets nh3_volatilized; the
// caller takes nh4_volatilising from the top layer's NH4.
volatilisation_nh4 :: proc(v: ^Soil_Volatilisation, input: Volatilisation_In) {
	layer0 := input.top_layer

	h3o_ion_concentration := cr_math.pow(10.0, -layer0.ph) // kmol m-3
	nh3_aq_equilibrium_const := cr_math.pow(
		10.0,
		(-2728.3 / (layer0.temperature + 273.15)) - 0.094219,
	) // K2 in Sadeghi's program

	// kmol m-3, assuming that all NH4 is solved
	soil_nh4_aq := layer0.nh4 / (soil_params.NH4_MOLECULAR_WEIGHT * 1000.0)

	// kmol m-3
	nh3_aq := soil_nh4_aq / (1.0 + (h3o_ion_concentration / nh3_aq_equilibrium_const))

	nh3_gas := nh3_aq

	// kg N m-3 d-1, at most the NH4 there is
	v.nh4_volatilising = min(nh3_gas * soil_params.NH3_MOLECULAR_WEIGHT * 1000.0, layer0.nh4)

	// kg N m-2 d-1
	v.nh3_volatilized = v.nh4_volatilising * layer0.thickness
}

// C++: void monica::soilorganic::foVolatilisation(SoilOrganic*, bool, double, double)
//
// NH3 loss after manure/slurry application (ALFAM model, Soegaard et al.
// 2002). The caller takes manure_volatilised from the top layer's NH4 and
// ages the AOM pools (soil_organic_age_aom_pools).
volatilisation_manure :: proc(v: ^Soil_Volatilisation, input: Manure_Volatilisation_In) {
	soil_wet: f64
	n_pot_volatilised_sum := 0.0
	n_act_volatilised := 0.0
	days_after_application_sum := 0
	mean_air_temperature := input.mean_air_temperature
	wind_speed := input.wind_speed

	lay0 := input.top_layer

	if shared.soil_moisture_pf(&lay0) > 2.5 {
		soil_wet = 0.0
	} else {
		soil_wet = 1.0
	}

	aom_pool := lay0.aom_pool
	for props in aom_pool {
		days_after_application_sum += props.days_after_application
	}

	if days_after_application_sum > 0 || input.organic_matter_added {
		n_pot_volatilised_sum = 0.0

		for props in aom_pool {
			aom_tan_content := props.aom_nh4_content * 1000.0 * props.aom_dry_matter_content

			max_volatilisation :=
				0.0495 *
				cr_math.pow(1.1020, soil_wet) *
				cr_math.pow(1.0223, mean_air_temperature) *
				cr_math.pow(1.0417, wind_speed) *
				cr_math.pow(1.1080, props.aom_dry_matter_content) *
				cr_math.pow(0.8280, aom_tan_content) *
				cr_math.pow(f64(11.300), props.incorporation ? 1.0 : 0.0)

			volatilisation_half_life :=
				1.0380 *
				cr_math.pow(1.1020, soil_wet) *
				cr_math.pow(0.9600, mean_air_temperature) *
				cr_math.pow(0.9500, wind_speed) *
				cr_math.pow(1.1750, props.aom_dry_matter_content) *
				cr_math.pow(1.1060, aom_tan_content) *
				cr_math.pow(f64(1.0000), props.incorporation ? 1.0 : 0.0) *
				(18869.3 * cr_math.exp(-lay0.ph / 0.63321) + 0.70165)

			volatilisation_rate :=
				max_volatilisation *
				(volatilisation_half_life /
						cr_math.pow(
							f64(props.days_after_application) + volatilisation_half_life,
							f64(2.0),
						))

			n_pot_volatilised :=
				volatilisation_rate *
				aom_tan_content *
				(props.aom_slow + props.aom_fast) /
				10000.0 /
				1000.0

			n_pot_volatilised_sum += n_pot_volatilised
		}

		// NOTE(c++-quirk): compares kg m-3 with kg m-2; with
		// use_mineral_n_as_rates the owner limits the demand, which also keeps
		// NH4 from going negative
		if lay0.nh4 > n_pot_volatilised_sum {
			n_act_volatilised = n_pot_volatilised_sum
		} else {
			n_act_volatilised = lay0.nh4
		}
	}

	v.manure_volatilised = n_act_volatilised
	// NH3 volatilised from top layer NH4 pool. See volatilisation_nh4
	v.total_nh3_volatilized = n_act_volatilised + v.nh3_volatilized // [kg N m-2]
}

// C++: double monica::soilorganic::foMoistOnHydrolysis(SoilOrganic*, double)
// (the error message for a pF <= 0 was never read and is dropped)
n_moist_on_hydrolysis :: proc(d_soil_moisture_pf: f64) -> f64 {
	fo_moist_on_hydrolysis := 0.0

	if d_soil_moisture_pf > 0.0 && d_soil_moisture_pf <= 1.1 {
		fo_moist_on_hydrolysis = 0.72
	} else if d_soil_moisture_pf > 1.1 && d_soil_moisture_pf <= 2.4 {
		fo_moist_on_hydrolysis = 0.2207 * d_soil_moisture_pf + 0.4672
	} else if d_soil_moisture_pf > 2.4 && d_soil_moisture_pf <= 3.4 {
		fo_moist_on_hydrolysis = 1.0
	} else if d_soil_moisture_pf > 3.4 && d_soil_moisture_pf <= 4.6 {
		fo_moist_on_hydrolysis = -0.8659 * d_soil_moisture_pf + 3.9849
	} else if d_soil_moisture_pf > 4.6 {
		fo_moist_on_hydrolysis = 0.0
	}

	return fo_moist_on_hydrolysis
}
