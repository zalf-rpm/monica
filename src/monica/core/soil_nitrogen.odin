// The nitrification, denitrification and N2O production of soil organic as
// components (plan-code-structure.md B2). Moved from soilorganic.cpp's
// fo_Nitrification, fo_Denitrification, fo_N2OProduction, their STICS
// variants and the response functions only they use.
//
// MONICA's or STICS' procedure (Soil_Organic_Module_Parameters.stics_params
// use_nit/use_denit/use_n2o) is chosen once, by make_soil_organic, instead of
// on every day. Each reads its input and writes only its state: the rates per
// layer. soil_organic_n_processes then takes them as the demands
// (use_mineral_n_as_rates) or applies them to the layers
// (soil_nitrification_apply, soil_denitrification_apply), with the
// operations the procedures used to do in their loop - a layer's rate depends
// only on that layer, so the results are the same bits.
package core

import "../../support/cr_math"
import p "../params"
import "../soil"
import libc "core:c/libc"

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
	soil_layers:              []Soil_Layer `src:"soil"`,
	number_of_organic_layers: int `unit:"layer#" src:"soil"`,
}

// What the denitrification reads on a day
Denitrification_In :: struct {
	soil_layers:              []Soil_Layer `src:"soil"`,
	number_of_organic_layers: int `unit:"layer#" src:"soil"`,
	smb_co2_evolution_rate:   []f64 `unit:"kgC m-3 d-1" src:"Decomposition"`, // per layer
}

// What the N2O production reads on a day
N2O_In :: struct {
	soil_layers:                 []Soil_Layer `src:"soil"`,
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
			n_moist_on_nitrification(soil_moisture_pf(layi))

		n.actual_ammonia_oxidation_rate[i] = ammonia_oxidation_rate_coeff * nh4_i

		nitrite_oxidation_rate_coeff :=
			nitrite_oxidation_rate_coeff_standard *
			n_temp_on_nitrification(layi.temperature) *
			n_moist_on_nitrification(soil_moisture_pf(layi)) *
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
		sbdi := soil_bulk_density(layi) // kg-soil/m3-soil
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
soil_nitrification_apply :: proc(layers: []Soil_Layer, nools: int, n: ^Soil_Nitrification) {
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
		sbdi := soil_bulk_density(layi) // kg-soil/m3-soil
		no3_i := layi.no3

		kg_n_per_m3_to_mg_n_per_kg := 1000.0 * 1000.0 / sbdi
		mg_n_per_kg_to_kg_n_per_m3 := 1 / kg_n_per_m3_to_mg_n_per_kg

		d.actual_denitrification_rate[i] = stics_vdenit(
				stics_params,
				soil_organic_carbon(layi), // kg-C/kg-soil
				no3_i * kg_n_per_m3_to_mg_n_per_kg, // kg-NO3-N/m3-soil -> mg-NO3-N/kg-soil
				layi.temperature,
				smi / layi.pore_volume, // soil water-filled pore space []
				smi * 1000 / sbdi, // gravimetric soil water content kg-water/kg-soil
			) * mg_n_per_kg_to_kg_n_per_m3 // mg-N -> kg-N
	}
}

// The layers' NO3 after the denitrification's rates (in place, without
// use_mineral_n_as_rates): a rate above the NO3 is cut to it
soil_denitrification_apply :: proc(layers: []Soil_Layer, nools: int, d: ^Soil_Denitrification) {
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
soil_denitrification_totals :: proc(layers: []Soil_Layer, nools: int, d: ^Soil_Denitrification) {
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
	pka_hno2 := soil.PKA_HNO2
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
		sbdi := soil_bulk_density(layi) // kg-soil/m3-soil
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
				d_soil_nh4 * (1 - 1 / (1.0 + cr_math.pow(10.0, d_soil_ph - soil.PKA_NH3))))

	return fo_nh3_on_nitrite_oxidation
}
