// Mass balances per component (plan-code-structure.md C, docs/mass-balances.md;
// no C++ counterpart). Built in only with -define:MONICA_BALANCE_CHECKS=true
// (`pixi run check-balances`): monica_model_general_step brackets each soil
// component's step, and the day's residual - the change of what the
// component stores minus what went in and out - must be below
// BALANCE_TOLERANCE; else the run stops with the day's terms (with
// -define:MONICA_BALANCE_WARN_ONLY=true they are logged, log.warnf, and the
// run goes on). Nothing here changes a result.
//
//   water [mm], soil moisture: the layers and the surface water; in: what the
//     snow component passes on (water_to_infiltrate), capillary rise, the
//     0.01 minimum moisture after evapotranspiration, the groundwater's net
//     inflow (groundwater_inflow, with a table within 10 m); out: runoff,
//     evaporation (soil, surface water), transpiration (also the other
//     crop's with shared water use), the drainage out of the bottom layer
//     (without a groundwater table). The snow is not part of it: the snow component passes
//     the precipitation on as it falls (docs/mass-balances.md).
//   N [kg N ha-1], soil organic and soil transport each: mineral N (urea,
//     NH4, NO2, NO3) in all layers, organic N (SOM, SMB, AOM) in the organic
//     layers; soil organic: out NH3, denitrification; soil transport: in
//     deposition, the NO3 added to keep it >= 0 (no3_clamp_added), out crop
//     uptake, the NO3 leaving the bottom layer (not
//     leaching_at_boundary: that is at the leaching depth, which may be above
//     the bottom). With use_mineral_n_as_rates both in one bracket.
//   C [kg C ha-1], soil organic: SOM, SMB, AOM in the organic layers; out:
//     the decomposer respiration; what the decomposition creates by its known
//     inconsistencies (c_not_conserved) is accounted for.
package core

import d "../../support/date"
import "core:fmt"
import "core:log"
import "core:math"
import "shared"
import "soil"

MONICA_BALANCE_CHECKS :: #config(MONICA_BALANCE_CHECKS, false)
MONICA_BALANCE_WARN_ONLY :: #config(MONICA_BALANCE_WARN_ONLY, false)

// per balance, in its unit: mm, kg N ha-1, kg C ha-1 (rounding is ~1e-12)
BALANCE_TOLERANCE :: 1e-6

@(private = "file")
balance_violated :: proc(residual: f64) -> bool {
	return abs(residual) > BALANCE_TOLERANCE || math.is_nan(residual)
}

@(private = "file")
balance_report :: proc(format: string, args: ..any) {
	when MONICA_BALANCE_WARN_ONLY {
		log.warnf(format, ..args)
	} else {
		msg := fmt.tprintf(format, ..args)
		log.error(msg)
		fmt.panicf("mass balance violated (MONICA_BALANCE_CHECKS, mass_balance.odin): %s", msg)
	}
}

balance_water_storage :: proc(sm: ^soil.Soil_Moisture) -> f64 {
	sc := sm.soil_column
	s := sc.surface_water_storage
	for l in sc.layers {
		s += shared.moisture_to_mm(l.moisture, l.thickness)
	}
	return s
}

// [kg N ha-1]
balance_mineral_n :: proc(sc: ^shared.Soil_Column) -> f64 {
	s := 0.0
	for l in sc.layers {
		s += (l.urea + l.nh4 + l.no2 + l.no3) * l.thickness * 10000.0
	}
	return s
}

// [kg N ha-1]
balance_organic_n :: proc(so: ^soil.Soil_Organic) -> f64 {
	sc := so.soil_column
	s := 0.0
	for i in 0 ..< sc.number_of_organic_layers {
		s += soil.soil_organic_get_organic_n(so, i) * sc.layers[i].thickness * 10000.0
	}
	return s
}

// [kg C ha-1]
balance_organic_c :: proc(sc: ^shared.Soil_Column) -> f64 {
	s := 0.0
	for i in 0 ..< sc.number_of_organic_layers {
		l := &sc.layers[i]
		c := l.som_fast + l.som_slow + l.smb_fast + l.smb_slow
		for a in l.aom_pool {
			c += a.aom_fast + a.aom_slow
		}
		s += c * l.thickness * 10000.0
	}
	return s
}

Balance_Start :: struct {
	mineral_n, organic_n, organic_c: f64,
}

balance_water_start :: proc(model: ^Monica_Model) -> f64 {
	return balance_water_storage(&model.soil_moisture)
}

balance_check_water :: proc(model: ^Monica_Model, start: f64) {
	sm := &model.soil_moisture
	if sm.et_module.step != nil {
		return // the evapotranspiration modules' terms aren't known here
	}
	delta := balance_water_storage(sm) - start
	// with a groundwater table its net inflow includes what leaves at the
	// bottom (water_flux_below isn't kept up to date then)
	drainage := sm.with_groundwater ? 0.0 : sm.water_flux_below
	in_ :=
		sm.snow_component.water_to_infiltrate +
		sm.capillary_rise_added +
		sm.minimum_moisture_added +
		sm.groundwater_inflow
	out :=
		sm.surface_runoff +
		sm.actual_evaporation +
		sm.evaporated_from_surface +
		sm.actual_transpiration +
		sm.shared_transpiration_sum +
		drainage
	residual := delta - (in_ - out)
	if balance_violated(residual) {
		balance_report(
			"balance water %s: %.6g mm (storage %+.6g; water to infiltrate %.6g, capillary rise %.6g, minimum moisture %.6g, groundwater %.6g; runoff %.6g, evaporation %.6g + %.6g, transpiration %.6g + %.6g, drainage %.6g)",
			d.to_iso_date_string(model.current_step_date, "", context.temp_allocator),
			residual,
			delta,
			sm.snow_component.water_to_infiltrate,
			sm.capillary_rise_added,
			sm.minimum_moisture_added,
			sm.groundwater_inflow,
			sm.surface_runoff,
			sm.actual_evaporation,
			sm.evaporated_from_surface,
			sm.actual_transpiration,
			sm.shared_transpiration_sum,
			drainage,
		)
	}
}

balance_n_start :: proc(model: ^Monica_Model) -> Balance_Start {
	return {
		mineral_n = balance_mineral_n(&model.soil_column),
		organic_n = balance_organic_n(&model.soil_organic),
		organic_c = balance_organic_c(&model.soil_column),
	}
}

// which part of the day's N processes the bracket held: both (the rates
// path), soil organic alone or soil transport alone
Balance_N_Part :: enum {
	Both,
	Organic,
	Transport,
}

balance_check_n_c :: proc(model: ^Monica_Model, start: Balance_Start, part := Balance_N_Part.Both) {
	so := &model.soil_organic
	st := &model.soil_transport
	sc := &model.soil_column
	date := d.to_iso_date_string(model.current_step_date, "", context.temp_allocator)

	mineral := balance_mineral_n(sc)
	organic := balance_organic_n(so)
	delta_n := mineral + organic - start.mineral_n - start.organic_n
	deposition, nh3, denit, uptake, bottom, clamp: f64
	if part != .Transport {
		nh3 = so.total_nh3_volatilized * 10000.0
		denit = so.total_denitrification * 10000.0
	}
	if part != .Organic {
		deposition = model.site_params.n_deposition / 365.0
		uptake = sc.crop_n_uptake * 10000.0
		bottom = st.n_out_at_bottom
		clamp = st.no3_clamp_added
	}
	residual_n := delta_n - (deposition + clamp - nh3 - denit - uptake - bottom)
	if balance_violated(residual_n) {
		kind := [Balance_N_Part]string {
			.Both      = "N",
			.Organic   = "N-organic",
			.Transport = "N-transport",
		}
		balance_report(
			"balance %s %s: %.6g kg N ha-1 (mineral %+.6g, organic %+.6g; deposition %.6g, NO3 kept >= 0 %.6g; NH3 %.6g, denitrification %.6g, uptake %.6g, out at the bottom %.6g)",
			kind[part],
			date,
			residual_n,
			mineral - start.mineral_n,
			organic - start.organic_n,
			deposition,
			clamp,
			nh3,
			denit,
			uptake,
			bottom,
		)
	}

	if part == .Transport {
		return
	}
	delta_c := balance_organic_c(sc) - start.organic_c
	respiration := so.decomposer_respiration * 10000.0
	not_conserved := so.c_not_conserved * 10000.0
	residual_c := delta_c - (not_conserved - respiration)
	if balance_violated(residual_c) {
		balance_report(
			"balance C %s: %.6g kg C ha-1 (organic C %+.6g; respiration %.6g, known to be created by the decomposition %.6g)",
			date,
			residual_c,
			delta_c,
			respiration,
			not_conserved,
		)
	}
}
