package stics

// The STICS nitrification, denitrification and N2O production as the
// procedures of soil organic's three slots (soil.Nitrification_Proc,
// Denitrification_Proc, N2O_Proc), instead of MONICA's: the model sets them
// when Soil_Organic_Module_Parameters.stics_params use_nit/use_denit/use_n2o
// are on (monica_model_choose_n_processes). They convert the soil layers'
// units to STICS' (mg N per kg soil) and back; the formulas are in
// stics.odin.

import p "../../../params"
import "../../shared"
import "../../soil"

// C++: void monica::soilorganic::fo_SticsNitrification(SoilOrganic*) - the
// rates; soil_nitrification_apply changes the layers
nitrification :: proc(
	n: ^soil.Soil_Nitrification,
	ps: ^p.Soil_Organic_Module_Parameters,
	input: soil.Nitrification_In,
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

		n.actual_nitrification_rate[i] = vnit(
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

// C++: void monica::soilorganic::fo_SticsDenitrification(SoilOrganic*) - the
// rates; soil_denitrification_apply changes the layers
denitrification :: proc(
	d: ^soil.Soil_Denitrification,
	ps: ^p.Soil_Organic_Module_Parameters,
	input: soil.Denitrification_In,
) {
	stics_params := &ps.stics_params

	for i in 0 ..< input.number_of_organic_layers {
		layi := &input.soil_layers[i]
		smi := layi.moisture // m3-water/m3-soil
		sbdi := shared.soil_bulk_density(layi) // kg-soil/m3-soil
		no3_i := layi.no3

		kg_n_per_m3_to_mg_n_per_kg := 1000.0 * 1000.0 / sbdi
		mg_n_per_kg_to_kg_n_per_m3 := 1 / kg_n_per_m3_to_mg_n_per_kg

		d.actual_denitrification_rate[i] = vdenit(
				stics_params,
				shared.soil_organic_carbon(layi), // kg-C/kg-soil
				no3_i * kg_n_per_m3_to_mg_n_per_kg, // kg-NO3-N/m3-soil -> mg-NO3-N/kg-soil
				layi.temperature,
				smi / layi.pore_volume, // soil water-filled pore space []
				smi * 1000 / sbdi, // gravimetric soil water content kg-water/kg-soil
			) * mg_n_per_kg_to_kg_n_per_m3 // mg-N -> kg-N
	}
}

// C++: SoilOrganic::NitDenitN2O monica::soilorganic::foSticsN2OProduction(SoilOrganic*)
n2o_production :: proc(o: ^soil.Soil_N2O, ps: ^p.Soil_Organic_Module_Parameters, input: soil.N2O_In) {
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

		n2o_nit, n2o_denit := n2o(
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
