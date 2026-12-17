// Not in the C++: derived values - what an output path can't reach because it
// is computed: the date's parts, the crop's name, the yields, the soil's
// carbon per layer, ... One table, one procedure each, all here: they get the
// model and return a value and whether there is one (no crop: none - written
// as the column's "missing" says, 0 by default).
//
// An output reaches them by path, under `derived.`: "derived.crop.primary_yield",
// ["derived.soil.organic_carbon", [1, 3]]. They are values, not outputs: no
// rounding (the definitions in outputs.jsonc round, as MONICA 3 did), and
// usable like any path - in a calc, a definition, with layers or a depth range.
//
// A procedure may call the model's procedures but must not change the model.
// A new one: an entry below (unit and description are the documentation:
// `monica-run reference` lists them).
package monica_io

import d "../../support/date"
import tl "../../support/tools"
import core "../core"
import crop "../core/crop"
import shared "../core/shared"
import soil "../core/soil"
import p "../params"

Derived_Kind :: enum u8 {
	NUMBER, // number
	TEXT, // text
	PER_LAYER, // at: a value per soil layer
	PER_ORGAN, // at: a value per organ (the column's "organ")
}

Derived_Value :: struct {
	name:        string, // the path after "derived."
	kind:        Derived_Kind,
	unit:        string,
	description: string,
	number:      proc(m: ^core.Monica_Model) -> (f64, bool),
	text:        proc(m: ^core.Monica_Model) -> (string, bool),
	at:          proc(m: ^core.Monica_Model, index: int) -> (f64, bool), // layer or organ
	// optional: SetValue may set it
	set:         proc(m: ^core.Monica_Model, value: f64) -> bool,
}

DERIVED_PREFIX :: "derived."

@(rodata)
DERIVED_VALUES := [?]Derived_Value {
	// the date
	{name = "date.iso", kind = .TEXT, description = "the date, YYYY-MM-DD",
	 text = proc(m: ^core.Monica_Model) -> (string, bool) {return d.to_iso_date_string(m.current_step_date, "", context.allocator), true}},
	{name = "date.year", unit = "", description = "the year",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return f64(d.year(m.current_step_date)), true}},
	{name = "date.month", unit = "", description = "the month (1-12)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return f64(d.month(m.current_step_date)), true}},
	{name = "date.day_of_year", unit = "", description = "the day of the year (1-366)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return f64(d.day_of_year(m.current_step_date)), true}},
	{name = "date.days_since_start", unit = "d", description = "days since the simulation's start",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return f64(d.diff(m.current_step_date, m.sim_params.start_date)), true}},
	{name = "one", unit = "", description = "1 - summed over the days (\"agg\": \"SUM\"): their number",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return 1, true}},

	// the crop (none without one)
	{name = "crop.name", kind = .TEXT, description = "the crop's name: species/cultivar",
	 text = proc(m: ^core.Monica_Model) -> (string, bool) {
		 cm := m.current_crop_module
		 return cm != nil ? p.crop_name(&cm.crop_params, context.allocator) : "", cm != nil
	 }},
	{name = "crop.stage", unit = "1-6/7", description = "the developmental stage, from 1 (SetValue sets it)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {
		 cm := m.current_crop_module
		 return cm != nil ? f64(cm.developmental_stage + 1) : 0, cm != nil
	 },
	 set = proc(m: ^core.Monica_Model, value: f64) -> bool {
		 if m.current_crop_module == nil {
			 return false
		 }
		 crop.set_stage(m.current_crop_module, max(0, int(value) - 1))
		 return true
	 }},
	{name = "crop.primary_yield", unit = "kgDM ha-1", description = "the primary yield (the yield organs' biomass x the yield share)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, crop.get_primary_crop_yield)}},
	{name = "crop.secondary_yield", unit = "kgDM ha-1", description = "the secondary yield",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, crop.get_secondary_crop_yield)}},
	{name = "crop.primary_yield_n", unit = "kgN ha-1", description = "N in the primary yield",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, proc(cm: ^crop.Crop_Module) -> f64 {return crop.get_primary_yield_n_content(cm)})}},
	{name = "crop.primary_yield_n_concentration", unit = "kgN kgDM-1", description = "N concentration of the primary yield",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, proc(cm: ^crop.Crop_Module) -> f64 {return crop.get_primary_yield_n_concentration(cm)})}},
	{name = "crop.aboveground_biomass_n", unit = "kgN ha-1", description = "N in the aboveground biomass",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, crop.get_aboveground_biomass_n_content)}},
	{name = "crop.fruit_biomass_n", unit = "kgN ha-1", description = "N in the fruit (grain)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, crop.get_fruit_biomass_n_content)}},
	{name = "crop.residues_n", unit = "kgN ha-1", description = "N in the crop residues",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, proc(cm: ^crop.Crop_Module) -> f64 {return crop.get_residues_n_content(cm)})}},
	{name = "crop.effective_rooting_depth", unit = "m", description = "the effective rooting depth",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, crop.get_effective_rooting_depth)}},
	{name = "crop.intercepted_radiation_1", unit = "0-1", description = "share of the radiation intercepted by a single crop, or the top layer of a taller one",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, crop.get_fraction_of_intercepted_radiation1)}},
	{name = "crop.intercepted_radiation_2", unit = "0-1", description = "share of the radiation intercepted by the lower layer of a taller crop",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, crop.get_fraction_of_intercepted_radiation2)}},
	{name = "crop.raw_protein_concentration", unit = "kg kg-1", description = "raw protein concentration of the primary yield",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, crop.get_raw_protein_concentration)}},
	{name = "crop.autotrophic_respiration", unit = "kgC ha-1", description = "autotrophic respiration",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return crop_value(m, crop.get_autotrophic_respiration)}},
	{name = "crop.n_stress", unit = "0-1", description = "N stress index: the aboveground biomass' N concentration / the critical one, at most 1 (both rounded to 5 digits first, as in MONICA 3)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {
		 cm := m.current_crop_module
		 if cm == nil {
			 return 0, false
		 }
		 ab_biom_nc := tl.round(cm.n_concentration_aboveground_biomass, 5)
		 crit_n := tl.round(cm.critical_n_concentration, 5)
		 return ab_biom_nc < crit_n ? tl.round(ab_biom_nc / crit_n, 5) : 1, true
	 }},

	// the water balance (mass_balance.odin): its storage and drainage term
	{name = "water.storage", unit = "mm", description = "water in the profile and on its surface (the water balance's storage)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return core.balance_water_storage(&m.soil_moisture), true}},
	{name = "water.drainage", unit = "mm", description = "water leaving the profile at its bottom (the day's; with a groundwater table 0: the exchange is in soil_moisture.groundwater_inflow)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {
		 sm := &m.soil_moisture
		 return sm.with_groundwater ? 0.0 : sm.water_flux_below, true
	 }},

	// the soil
	{name = "soil.denitrification", unit = "kgN ha-1", description = "denitrification (the day's)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return soil.soil_organic_get_denitrification(&m.soil_organic), true}},
	{name = "soil.net_n_mineralization", unit = "kgN ha-1", description = "net N mineralization (the day's)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return soil.soil_organic_get_net_n_mineralisation(&m.soil_organic), true}},
	{name = "soil.nh3_volatilization", unit = "kgN ha-1", description = "NH3 volatilization (the day's)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return soil.soil_organic_get_nh3_volatilised(&m.soil_organic), true}},
	{name = "soil.decomposer_respiration", unit = "kgC ha-1", description = "heterotrophic (decomposer) respiration (the day's)",
	 number = proc(m: ^core.Monica_Model) -> (f64, bool) {return soil.soil_organic_get_decomposer_respiration(&m.soil_organic), true}},

	// per organ: "organ": "leaf", ["OrgBiom", "Leaf"]; only the organs the
	// species has (MONICA 3's guard: the arrays may be longer, a perennial
	// crop's second set of parameters can have fewer organs)
	{name = "crop.organ_biomass", kind = .PER_ORGAN, unit = "kgDM ha-1", description = "an organ's biomass",
	 at = proc(m: ^core.Monica_Model, o: int) -> (f64, bool) {
		 cm := crop_organ(m, o) or_else nil
		 return cm != nil && o < len(cm.organ_biomass) ? cm.organ_biomass[o] : 0, cm != nil && o < len(cm.organ_biomass)
	 }},
	{name = "crop.organ_green_biomass", kind = .PER_ORGAN, unit = "kgDM ha-1", description = "an organ's green (living) biomass",
	 at = proc(m: ^core.Monica_Model, o: int) -> (f64, bool) {
		 cm := crop_organ(m, o) or_else nil
		 return cm != nil && o < len(cm.organ_green_biomass) ? cm.organ_green_biomass[o] : 0, cm != nil && o < len(cm.organ_green_biomass)
	 }},
	{name = "crop.organ_npp", kind = .PER_ORGAN, unit = "kgC ha-1", description = "an organ's share of the net primary production (by its share of the biomass)",
	 at = proc(m: ^core.Monica_Model, o: int) -> (f64, bool) {
		 cm := crop_organ(m, o) or_else nil
		 return cm != nil ? crop.get_organ_specific_npp(cm, o) : 0, cm != nil
	 }},
	{name = "crop.organ_respiration", kind = .PER_ORGAN, unit = "kgC ha-1", description = "an organ's share of the autotrophic respiration (by its share of the biomass)",
	 at = proc(m: ^core.Monica_Model, o: int) -> (f64, bool) {
		 cm := crop_organ(m, o) or_else nil
		 return cm != nil ? crop.get_organ_specific_total_respired(cm, o) : 0, cm != nil
	 }},

	// per soil layer
	{name = "soil.organic_carbon", kind = .PER_LAYER, unit = "kgC kg-1", description = "soil organic carbon content",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := layer(m, i)
		 if !found {
			 return 0, false
		 }
		 return shared.soil_organic_carbon(l), true
	 }},
	{name = "soil.organic_carbon_stock", kind = .PER_LAYER, unit = "gC m-2", description = "soil organic carbon stock: content x bulk density x thickness",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := layer(m, i)
		 if !found {
			 return 0, false
		 }
		 return shared.soil_organic_carbon(l) * shared.soil_bulk_density(l) * l.thickness * 1000, true
	 }},
	{name = "soil.nmin", kind = .PER_LAYER, unit = "kgN m-3", description = "mineral N (NO3 + NH4)",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := layer(m, i)
		 if !found {
			 return 0, false
		 }
		 return shared.soil_nmin(l), true
	 }},
	{name = "soil.nmin_mass", kind = .PER_LAYER, unit = "kgN ha-1", description = "mineral N (NO3 + NH4) in the layer: per volume x thickness",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := layer(m, i)
		 if !found {
			 return 0, false
		 }
		 return shared.soil_nmin(l) * l.thickness * 10000, true
	 }},
	{name = "soil.water_storage", kind = .PER_LAYER, unit = "mm", description = "water in the layer: moisture x thickness",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := layer(m, i)
		 if !found {
			 return 0, false
		 }
		 return l.moisture * l.thickness * 1000, true
	 }},
	{name = "soil.silt", kind = .PER_LAYER, unit = "kg kg-1", description = "silt content (1 - sand - clay)",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := layer(m, i)
		 if !found {
			 return 0, false
		 }
		 return shared.soil_silt_content(l), true
	 }},
	{name = "soil.available_water_capacity", kind = .PER_LAYER, unit = "m3 m-3", description = "available water capacity: field capacity - permanent wilting point",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := layer(m, i)
		 if !found {
			 return 0, false
		 }
		 return l.field_capacity - l.permanent_wilting_point, true
	 }},
	{name = "soil.plant_available_water", kind = .PER_LAYER, unit = "m3 m-3", description = "plant-available water: moisture - permanent wilting point",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := layer(m, i)
		 if !found {
			 return 0, false
		 }
		 if i >= len(m.soil_moisture.soil_column.layers) {
			 return 0, false
		 }
		 return m.soil_moisture.soil_column.layers[i].moisture - l.permanent_wilting_point, true
	 }},
	{name = "soil.relative_available_water", kind = .PER_LAYER, unit = "0-1", description = "water content as a share of the available water capacity",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := layer(m, i)
		 if !found {
			 return 0, false
		 }
		 if i >= len(m.soil_moisture.soil_column.layers) {
			 return 0, false
		 }
		 smm3 := m.soil_moisture.soil_column.layers[i].moisture
		 return (smm3 - l.permanent_wilting_point) / (l.field_capacity - l.permanent_wilting_point), true
	 }},
	// per soil layer, only the organic ones (down to max_mineralization_depth):
	// below them none
	{name = "soil.aom_fast", kind = .PER_LAYER, unit = "kgC m-3", description = "added organic matter, fast pool (sum over the AOM pools); organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {return organic_array(m, i, m.soil_organic.aom_fast_sum[:])}},
	{name = "soil.aom_slow", kind = .PER_LAYER, unit = "kgC m-3", description = "added organic matter, slow pool (sum over the AOM pools); organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {return organic_array(m, i, m.soil_organic.aom_slow_sum[:])}},
	{name = "soil.smb_fast", kind = .PER_LAYER, unit = "kgC m-3", description = "soil microbial biomass, fast pool; organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := organic_layer(m, i)
		 return found ? l.smb_fast : 0, found
	 }},
	{name = "soil.smb_slow", kind = .PER_LAYER, unit = "kgC m-3", description = "soil microbial biomass, slow pool; organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := organic_layer(m, i)
		 return found ? l.smb_slow : 0, found
	 }},
	{name = "soil.som_fast", kind = .PER_LAYER, unit = "kgC m-3", description = "soil organic matter, fast pool; organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := organic_layer(m, i)
		 return found ? l.som_fast : 0, found
	 }},
	{name = "soil.som_slow", kind = .PER_LAYER, unit = "kgC m-3", description = "soil organic matter, slow pool; organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 l, found := organic_layer(m, i)
		 return found ? l.som_slow : 0, found
	 }},
	{name = "soil.c_balance", kind = .PER_LAYER, unit = "kgC m-3", description = "the carbon balance; organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {return organic_array(m, i, m.soil_organic.c_balance[:])}},
	{name = "soil.organic_carbon_per_volume", kind = .PER_LAYER, unit = "kgC m-3", description = "organic carbon per volume / bulk density (MONICA 3's Co); organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 if _, found := organic_layer(m, i); !found || i >= len(m.soil_organic.organic_carbon_per_volume) {
			 return 0, false
		 }
		 return soil.soil_organic_get_soil_organic_c(&m.soil_organic, i), true
	 }},
	{name = "soil.organic_n", kind = .PER_LAYER, unit = "kgN m-3", description = "organic N (microbial biomass and organic matter); organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 if _, found := organic_layer(m, i); !found {
			 return 0, false
		 }
		 return soil.soil_organic_get_organic_n(&m.soil_organic, i), true
	 }},
	{name = "soil.net_n_mineralization_rate", kind = .PER_LAYER, unit = "kgN ha-1", description = "net N mineralization in the layer (the day's); organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 v, found := organic_array(m, i, m.soil_organic.net_n_mineralization_rate[:])
		 return v * 10000.0, found
	 }},
	{name = "soil.smb_co2_evolution_rate", kind = .PER_LAYER, unit = "kgC m-3 d-1", description = "CO2 evolution of the soil microbial biomass; organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {return organic_array(m, i, m.soil_organic.smb_co2_evolution_rate[:])}},
	{name = "soil.ammonia_oxidation_rate", kind = .PER_LAYER, unit = "kgN m-3 d-1", description = "actual ammonia oxidation rate; organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {return organic_array(m, i, m.soil_organic.actual_ammonia_oxidation_rate[:])}},
	{name = "soil.nitrification_rate", kind = .PER_LAYER, unit = "kgN m-3 d-1", description = "actual nitrification rate; organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {return organic_array(m, i, m.soil_organic.actual_nitrification_rate[:])}},
	{name = "soil.denitrification_rate", kind = .PER_LAYER, unit = "kgN m-3 d-1", description = "actual denitrification rate; organic layers only",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {return organic_array(m, i, m.soil_organic.actual_denitrification_rate[:])}},

	{name = "crop.n_uptake_from_layer", kind = .PER_LAYER, unit = "kgN ha-1", description = "the crop's N uptake from the layer",
	 at = proc(m: ^core.Monica_Model, i: int) -> (f64, bool) {
		 cm := m.current_crop_module
		 if cm == nil || i < 0 || i >= len(cm.n_uptake_from_layer) {
			 return 0, false
		 }
		 return cm.n_uptake_from_layer[i] * 10000.0, true
	 }},
}

// a value of the crop, if there is one
@(private = "file")
crop_value :: proc(m: ^core.Monica_Model, f: proc(_: ^crop.Crop_Module) -> f64) -> (f64, bool) {
	if m.current_crop_module == nil {
		return 0, false
	}
	return f(m.current_crop_module), true
}

// the crop, if there is one and its species has organ o
@(private = "file")
crop_organ :: proc(m: ^core.Monica_Model, o: int) -> (^crop.Crop_Module, bool) {
	cm := m.current_crop_module
	if cm == nil || o < 0 || o >= p.species_parameters_number_of_organs(&cm.crop_params.species_params) {
		return nil, false
	}
	return cm, true
}

// layer i, if it is an organic layer (down to max_mineralization_depth)
@(private = "file")
organic_layer :: proc(m: ^core.Monica_Model, i: int) -> (^shared.Soil_Layer, bool) {
	if i < 0 || i >= shared.number_of_organic_layers(&m.soil_column) || i >= len(m.soil_column.layers) {
		return nil, false
	}
	return &m.soil_column.layers[i], true
}

// a value of soil_organic's arrays, for an organic layer
@(private = "file")
organic_array :: proc(m: ^core.Monica_Model, i: int, xs: []f64) -> (f64, bool) {
	if _, found := organic_layer(m, i); !found || i >= len(xs) {
		return 0, false
	}
	return xs[i], true
}

// the soil column's layer i, if there is one
@(private = "file")
layer :: proc(m: ^core.Monica_Model, i: int) -> (^shared.Soil_Layer, bool) {
	if i < 0 || i >= len(m.soil_column.layers) {
		return nil, false
	}
	return &m.soil_column.layers[i], true
}

// "derived.<name>" -> its entry
derived_value :: proc(path: string) -> (^Derived_Value, bool) {
	if len(path) <= len(DERIVED_PREFIX) || path[:len(DERIVED_PREFIX)] != DERIVED_PREFIX {
		return nil, false
	}
	name := path[len(DERIVED_PREFIX):]
	for &dv in DERIVED_VALUES {
		if dv.name == name {
			return &dv, true
		}
	}
	return nil, false
}
