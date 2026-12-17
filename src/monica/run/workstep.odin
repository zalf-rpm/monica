// Port of run/workstep.{h,cpp} of the C++ MONICA 3 (the WorkstepType tag, the
// WorkstepData tagged union, the Workstep struct, the common/central-dispatch
// functions) plus every concrete workstep's own payload + merge/apply/
// condition/reinit, spread across the C++'s src/worksteps/*.{h,cpp} - kept in
// one file here since Odin's `union` (the direct translation of
// std::variant) requires every member's full type to exist at the point the
// union itself is declared, unlike C++ where each payload struct/its
// functions can live in separate translation units compiled independently.
//
// SaveMonicaState (format 2: SaveState): Save_State_Data below, saved at the
// end of its day (state.odin, run_monica).
//
// SetValue: see Set_Value_Data below and set_value_merge/set_value_apply/
// make_set_value_workstep in worksteps.odin.
//
// to_json is not ported for any workstep: its only real callers are
// cultivation-method::to_json/toString (CLI workflow dumps) and env
// round-tripping - "port on demand" once a workflow-dump feature needs it.
//
// Debug logging (Tools::debug()) isn't ported; workstep_apply logs the
// applied worksteps instead (log.debugf, monica-run --log debug).
package run

import clim "../../support/climate"
import "../names"
import d "../../support/date"
import jx "../../support/jsonx"
import tl "../../support/tools"
import core "../core"
import crop "../core/crop"
import mio "../io"
import p "../params"
import "core:fmt"
import "core:log"
import "core:mem"

// ---------------------------------------------------------------------------
// WorkstepType / WorkstepData / Workstep
// ---------------------------------------------------------------------------

// C++: enum class monica::WorkstepType
Workstep_Type :: enum {
	Sowing,
	Automatic_Sowing,
	Transplant,
	Harvest,
	Automatic_Harvest,
	Cutting,
	Mineral_Fertilization,
	N_Demand_Fertilization,
	Organic_Fertilization,
	Tillage,
	Irrigation,
	Automatic_Irrigation,
	Set_Value,
	Save_State,
}

// ---------------------------------------------------------------------------
// Concrete workstep payloads (src/worksteps/*.h)
// ---------------------------------------------------------------------------

// C++: struct SowingData
Sowing_Data :: struct {
	is_valid:                       bool,
	sowing_date:                    d.Date, // set by an automatic sowing (not read: the workstep has "date")
	harvest_date:                   d.Date,
	is_perennial_crop:              Maybe(bool),
	crop_params:                    p.Crop_Parameters,
	separate_perennial_crop_params: ^p.Crop_Parameters,
	residue_params:                 p.Crop_Residue_Parameters,
	plant_density:                  int `unit:"plants m-2" unit_guess:"high"`, // C++ default: -1
	initial_kcb:                    f64 `unit:"1" unit_guess:"high"`, // C++ default: 0.15 - FAO-56 Dual Kc initial Kcb at planting
}

// C++: struct TransplantData : SowingData
//
// NOTE(c++-quirk): TransplantData declares its OWN initialKcb, which SHADOWS
// (not shares) SowingData's - two distinct storage locations in C++, both
// parsed from the same JSON "initialKcb" key during merge (kept in sync by
// redundant parsing, not by aliasing); only the derived one is actually read
// in apply() (C++ unqualified-name lookup prefers the derived member).
// Unlike C++, Odin's `using` field promotion does NOT allow an outer field
// to share a name with a promoted one (a hard redeclaration error, not a
// shadow) - so this struct has no second initial_kcb at all. Since both C++
// storage locations always hold the same value (same JSON key, parsed
// twice), reusing the single promoted `sowing.initial_kcb` (reachable as
// `t.initial_kcb` via `using`) for both merge and apply is behaviourally
// identical to the C++, not an approximation - transplant_merge below
// simply doesn't repeat sowing_merge's already-done "initialKcb" parse.
Transplant_Data :: struct {
	using sowing:          Sowing_Data,
	initial_stage:           int `unit:"" unit_guess:"high"`, // C++ default: 2 (size_t)
	initial_temperature_sum: f64 `unit:"°C d" unit_guess:"high"`,
	initial_root_biomass:    f64 `unit:"kgDM ha-1" unit_guess:"medium"`,
	initial_leaf_biomass:    f64 `unit:"kgDM ha-1" unit_guess:"medium"`,
	initial_shoot_biomass:   f64 `unit:"kgDM ha-1" unit_guess:"medium"`,
	initial_lai:             f64 `unit:"m2 m-2" unit_guess:"high"`,
	post_transplant_delay:   int `unit:"d" unit_guess:"high"`,
}

// C++: struct AutomaticSowingData : SowingData
//
// avg_soil_temps: the average soil temperature down to
// soil_depth_for_averaging, one value per day, recorded after each day's
// step (workstep_record_daily, called by run_monica) while
// check_for_soil_temperature is on. The C++ keeps these lists in
// run-monica.cpp (registerDailyFunction/applyDailyFuncs); here each
// AutomaticSowing has its own.
Automatic_Sowing_Data :: struct {
	using sowing:                  Sowing_Data,
	abs_earliest_date:             d.Date,
	earliest_date:                 d.Date,
	latest_date:                   d.Date,
	abs_latest_date:               d.Date,
	min_temperature:               f64 `unit:"°C" unit_guess:"high"`,
	days_in_temperature_window:    int `unit:"d" unit_guess:"high"`,
	min_asw:                       f64 `unit:"0-1"`, // of the available soil water (the top layer's); the C++'s min-%-asw
	max_asw:                       f64 `unit:"0-1"`, // C++ default: 100 %
	max_precip_3_days:             f64 `unit:"mm" unit_guess:"high"`,
	max_precip_current_day:        f64 `unit:"mm" unit_guess:"high"`,
	temperature_sum_above_base:    f64 `unit:"°C d" unit_guess:"high"`,
	base_temperature:              f64 `unit:"°C" unit_guess:"high"`,
	check_for_soil_temperature:    bool,
	soil_depth_for_averaging:      f64 `unit:"m" unit_guess:"high"`, // C++ default: 0.30
	days_in_soil_temp_window:      int `unit:"d" unit_guess:"high"`,
	sowing_if_above_avg_soil_temp: f64 `unit:"°C" unit_guess:"high"`,
	avg_soil_temps:                [dynamic]f64 `unit:"°C"`,
	in_sowing_range:               bool,
	crop_seeded:                   bool,
}

// C++: struct HarvestData
Harvest_Data :: struct {
	sowing:             ^Sowing_Data, // non-owning, points into another workstep's variant payload
	export:             bool, // C++ default: true
	spec:               core.Harvest_Spec,
	opt_carb_mgmt_data: core.Harvest_Opt_Carbon_Management_Data,
	layer:              int `unit:"layer#" unit_guess:"medium"`, // C++ default: 1
}

// C++: struct AutomaticHarvestData : HarvestData
Automatic_Harvest_Data :: struct {
	using harvest:              Harvest_Data,
	harvest_time:           string, // C++ default: "maturity"
	latest_date:            d.Date,
	abs_latest_date:        d.Date,
	min_asw:                f64 `unit:"0-1"`, // of the available soil water (the top layer's); the C++'s min-%-asw
	max_asw:                f64 `unit:"0-1"`, // C++ default: 999 %
	max_precip_3_days:      f64 `unit:"mm" unit_guess:"high"`, // C++ default: 9999
	max_precip_current_day: f64 `unit:"mm" unit_guess:"high"`, // C++ default: 9999
	crop_harvested:         bool,
}

// C++: struct CuttingData - CuttingData::Value/Unit/CL are hoisted into
// `core` (Cutting_Value/Cutting_Unit/Cutting_Cl) since crop_module.odin's
// applyCutting needs them and cannot import this `run` package back.
Cutting_Data :: struct {
	organ_id_2_cutting_spec:            map[int]crop.Cutting_Value,
	organ_id_2_biom_after_cutting:      map[int]f64,
	organ_id_2_export_fraction:         map[int]f64,
	max_assimilation_rate_after_cut:    f64 `unit:"0-1" unit_guess:"high"`, // of the rate before the cut; the C++'s cut-max-assimilation-rate (in %, default 100)
}

// C++: struct MineralFertilizationData
Mineral_Fertilization_Data :: struct {
	fertilizer: p.Mineral_Fertilizer_Parameters,
	amount:     f64 `unit:"kgN ha-1" unit_guess:"high"`,
	// NOT in the C++: placed fertiliser, e.g. injected anhydrous ammonia.
	// at_layer is 1-based, 0 = into the top layer as usual; or the depth [m]
	// of the layer, used if at_layer isn't given (0 = the top layer). As
	// Irrigation_Data's.
	layer: int `unit:"layer#" unit_guess:"medium"`,
	depth: f64 `unit:"m"`,
}

// C++: struct NDemandFertilizationData
N_Demand_Fertilization_Data :: struct {
	initial_date:       d.Date,
	fertilizer:         p.Mineral_Fertilizer_Parameters,
	n_demand:           f64 `unit:"kgN ha-1" unit_guess:"high"`,
	depth:              f64 `unit:"m" unit_guess:"high"`,
	stage:              int `unit:"" unit_guess:"high"`, // C++ default: 1
	applied_fertilizer: bool,
}

// C++: struct OrganicFertilizationData
Organic_Fertilization_Data :: struct {
	fertilizer:    p.Organic_Matter_Parameters,
	amount:        f64 `unit:"kgFM ha-1" unit_guess:"high"`,
	incorporate:   bool,
	layer:         int `unit:"layer#" unit_guess:"medium"`, // C++ default: 1
}

// C++: struct TillageData
Tillage_Data :: struct {
	depth: f64 `unit:"m" unit_guess:"high"`, // C++ default: 0.3
}

// C++: struct IrrigationData
Irrigation_Data :: struct {
	amount: f64 `unit:"mm" unit_guess:"high"`,
	params: p.Irrigation_Parameters,
	// NOT in the C++ master (the AMEI branch's "atLayer", which never reached
	// the soil column there): subsurface irrigation, e.g. buried drip lines.
	// at_layer is 1-based, 0 = at the surface as usual; or the depth [m] of the
	// layer, used if at_layer isn't given (0 = at the surface).
	layer: int `unit:"layer#" unit_guess:"medium"`,
	depth: f64 `unit:"m"`,
}

// C++: struct AutomaticIrrigationData
Automatic_Irrigation_Data :: struct {
	abs_start_date:     d.Date,
	abs_end_date:       d.Date,
	irrigate_when_crop: bool,
	start_stage:        int `unit:"" unit_guess:"high"`, // C++ default: -1
	end_stage:          int `unit:"" unit_guess:"high"`, // C++ default: -1
	params:             p.Automatic_Irrigation_Parameters,
	done:               bool,
	crop_planted:       bool,
}

// C++: std::function<json11::Json(const MonicaModel*)> SetValueData::getValue
//
// Materialised as data + a dispatcher (set_value_get_value, worksteps.odin)
// instead of a closure - Odin procs can't capture, the same shape used for
// run_monica.odin's Spec_Expr. NONE matches the C++ empty/falsy
// std::function (SetValueData::merge leaves it unset when its expression
// can't be resolved; SetValueData::apply's `if (!s->getValue) return true;`
// becomes a `kind == .NONE` check).
Set_Value_Get_Value_Kind :: enum {
	NONE,
	CONSTANT, // return SetValueData::value unchanged
	OID_LOOKUP, // read source_oid - a registered lambda or a compiled path
	CALC_EXPR, // the ["=", a, op, b] arithmetic form
}

Set_Value_Get_Value :: struct {
	kind:       Set_Value_Get_Value_Kind,
	source_oid: mio.OId, // used when kind == .OID_LOOKUP
	calc:       mio.Calc_Expr, // used when kind == .CALC_EXPR
}

// C++: struct SetValueData
Set_Value_Data :: struct {
	oid:       mio.OId,
	value:     jx.Value,
	get_value: Set_Value_Get_Value,
}

// C++: class SaveMonicaState (cultivation-method.cpp): saves the state. Unlike
// the C++ (which saves when applied, in the middle of the day), the run saves
// at the end of the day the workstep is applied on (run_monica:
// save_states_of_the_day), so that a run can continue the state exactly.
Save_State_Data :: struct {
	path:         string, // "{date}" is replaced by the day
	to_json:      bool, // MONICA 4 always writes JSON
	climate_days: int `unit:"d" unit_guess:"high"`, // the climate days to keep; -1: the simulation's
	pending:      bool, // applied today, saved at the end of the day
}

// C++: using WorkstepData = std::variant<...>
Workstep_Data :: union {
	Sowing_Data,
	Automatic_Sowing_Data,
	Transplant_Data,
	Harvest_Data,
	Automatic_Harvest_Data,
	Cutting_Data,
	Mineral_Fertilization_Data,
	N_Demand_Fertilization_Data,
	Organic_Fertilization_Data,
	Tillage_Data,
	Irrigation_Data,
	Automatic_Irrigation_Data,
	Set_Value_Data,
	Save_State_Data,
}

// C++: struct Workstep
Workstep :: struct {
	date:                             d.Date,
	abs_date:                         d.Date,
	days:                             int `unit:"d" unit_guess:"high"`,
	after:                            string,
	days_after_event_count:           int `unit:"d" unit_guess:"high"`,
	days_after_event_count_activated: bool,
	is_active:                        bool, // C++ default: true
	run_at_start_of_day:              bool, // C++ default: true
	errors:                           tl.Errors,
	data:                             Workstep_Data,
}

// Heap-allocates a Workstep with the C++ in-class defaults applied
// (isActive{true}, runAtStartOfDay{true}) - Odin's `new()` zero-initialises,
// which would silently give both `false`. Every make_*_workstep factory
// uses this instead of a raw `new(Workstep, allocator)`.
new_workstep :: proc(allocator := context.allocator) -> ^Workstep {
	ws := new(Workstep, allocator)
	ws.is_active = true
	ws.run_at_start_of_day = true
	return ws
}

// ---------------------------------------------------------------------------
// Shared helpers (workstep::, used by more than one concrete workstep)
// ---------------------------------------------------------------------------

// C++: std::pair<Date,bool> workstep::makeInitAbsDate(Date, Date, bool, bool)
make_init_abs_date :: proc(
	date: d.Date,
	init_date: d.Date,
	add_year: bool,
	force_init_year: bool = false,
) -> (
	abs_date: d.Date,
	added_year: bool,
) {
	if d.is_absolute_date(date) {
		return date, false
	}

	abs_date = d.to_absolute_date(date, u16(d.year(init_date)))
	if !force_init_year && (add_year || d.lt(abs_date, init_date)) {
		added_year = true
		d.add_years(&abs_date, 1)
	}

	return abs_date, added_year
}

// C++: int workstep::organIdFromName(const string&, Tools::Errors&)
organ_id_from_name :: proc(organ_name: string, err: ^tl.Errors) -> int {
	os := tl.to_lower(organ_name)
	switch os {
	case "root":
		return 0
	case "leaf":
		return 1
	case "shoot":
		return 2
	case "fruit":
		return 3
	case "struct":
		return 4
	case "sugar":
		return 5
	}
	tl.append_error(err, "organ id could not be resolved")
	return -1 // default error
}

// C++: string workstep::organNameFromId(int)
organ_name_from_id :: proc(organ_id: int) -> string {
	switch organ_id {
	case 0:
		return "Root"
	case 1:
		return "Leaf"
	case 2:
		return "Shoot"
	case 3:
		return "Fruit"
	case 4:
		return "Struct"
	case 5:
		return "Sugar"
	}
	return "unknown"
}

// C++: bool workstep::isSoilMoistureOk(MonicaModel*, double, double)
is_soil_moisture_ok :: proc(
	model: ^core.Monica_Model,
	min_asw, max_asw: f64, // fractions of the available soil water
) -> bool {
	pwp := model.soil_column.layers[0].permanent_wilting_point
	sm := max(0.0, model.soil_column.layers[0].moisture - pwp)
	asw := model.soil_column.layers[0].field_capacity - pwp
	current_asw := sm / asw
	return min_asw <= current_asw && current_asw <= max_asw
}

// C++: bool workstep::isPrecipitationOk(const vector<map<ACD,double>>&,
//        double, double)
//
// Sums exactly the last 3 entries (not clamped to size), matching the C++'s
// unclamped `climateData.rbegin(), climateData.rbegin() + 3` - reproduced
// as-is; both sides only ever call this well past day 3 of a real run.
is_precipitation_ok :: proc(
	climate_data: [dynamic][clim.ACD]f64,
	present: bit_set[clim.ACD],
	max3day_precip_sum: f64,
	max_current_day_precip_sum: f64,
) -> bool {
	n := len(climate_data)
	psum3d := 0.0
	for i := n - 1; i >= n - 3; i -= 1 {
		if .precip in present {
			psum3d += climate_data[i][.precip]
		}
	}
	currentp := climate_data[n - 1][.precip]
	return psum3d <= max3day_precip_sum && currentp <= max_current_day_precip_sum
}

// C++: Errors workstep::mergeCommon(Workstep*, json11::Json)
workstep_merge_common :: proc(ws: ^Workstep, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Workstep, j)
	res := p.default_merge(ws, j, workstep_merge_common)

	jx.set_iso_date_value(&ws.date, j, "date")
	// at is a shortcut for after=event and days=1
	at := jx.string_value(j, "at")
	if at != "" {
		ws.after = at
		ws.days = 1
	}
	jx.set_int_value(&ws.days, j, "days")
	jx.set_string_value(&ws.after, j, "after")
	jx.set_bool_value(&ws.run_at_start_of_day, j, "run_at_start_of_day")

	return res
}

// C++: bool workstep::applyCommon(Workstep*, MonicaModel*)
workstep_apply_common :: proc(ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	model.current_events["Workstep"] = true
	return true
}

// C++: bool workstep::conditionCommon(Workstep*, MonicaModel*)
workstep_condition_common :: proc(ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	if ws.after == "" || ws.days <= 0 {
		return false
	}

	_, curr_ok := model.current_events[ws.after]
	_, prev_ok := model.previous_days_events[ws.after]

	if ws.days_after_event_count_activated {
		ws.days_after_event_count += 1
	} else if curr_ok || prev_ok {
		ws.days_after_event_count_activated = true
	}

	return ws.days_after_event_count == ws.days
}

// C++: bool workstep::reinitCommon(Workstep*, Date, bool, bool)
workstep_reinit_common :: proc(
	ws: ^Workstep,
	date: d.Date,
	add_year: bool = false,
	force_init_year: bool = false,
) -> bool {
	added_year := false

	if d.is_valid(ws.date) {
		ws.abs_date, added_year = make_init_abs_date(ws.date, date, add_year, force_init_year)
	} else {
		ws.abs_date = d.Date{}
	}

	ws.is_active = true
	ws.days_after_event_count = 0
	ws.days_after_event_count_activated = false

	return added_year
}

// ---------------------------------------------------------------------------
// Central dispatch (workstep::, switches on type(ws))
// ---------------------------------------------------------------------------

// C++: WorkstepType workstep::type(const Workstep*)
//
// A type switch, not std::variant::index() - more robust than mirroring the
// union's declaration order, and Odin has no direct index() equivalent
// anyway.
workstep_type :: proc(ws: ^Workstep) -> Workstep_Type {
	switch _ in ws.data {
	case Sowing_Data:
		return .Sowing
	case Automatic_Sowing_Data:
		return .Automatic_Sowing
	case Transplant_Data:
		return .Transplant
	case Harvest_Data:
		return .Harvest
	case Automatic_Harvest_Data:
		return .Automatic_Harvest
	case Cutting_Data:
		return .Cutting
	case Mineral_Fertilization_Data:
		return .Mineral_Fertilization
	case N_Demand_Fertilization_Data:
		return .N_Demand_Fertilization
	case Organic_Fertilization_Data:
		return .Organic_Fertilization
	case Tillage_Data:
		return .Tillage
	case Irrigation_Data:
		return .Irrigation
	case Automatic_Irrigation_Data:
		return .Automatic_Irrigation
	case Set_Value_Data:
		return .Set_Value
	case Save_State_Data:
		return .Save_State
	}
	unreachable()
}

// C++: bool workstep::isDynamicWorkstep(const Workstep*)
is_dynamic_workstep :: proc(ws: ^Workstep) -> bool {
	return !d.is_valid(ws.date)
}

// C++: Date workstep::absDate(const Workstep*)
workstep_abs_date :: proc(ws: ^Workstep) -> d.Date {
	return d.is_absolute_date(ws.date) ? ws.date : ws.abs_date
}

// C++: Date workstep::earliestDate(const Workstep*)
workstep_earliest_date :: proc(ws: ^Workstep) -> d.Date {
	if workstep_type(ws) == .Automatic_Sowing {
		return ws.data.(Automatic_Sowing_Data).earliest_date
	}
	return ws.date
}

// C++: Date workstep::absEarliestDate(const Workstep*)
workstep_abs_earliest_date :: proc(ws: ^Workstep) -> d.Date {
	if workstep_type(ws) == .Automatic_Sowing {
		return ws.data.(Automatic_Sowing_Data).abs_earliest_date
	}
	return workstep_abs_date(ws)
}

// C++: Date workstep::latestDate(const Workstep*)
workstep_latest_date :: proc(ws: ^Workstep) -> d.Date {
	#partial switch workstep_type(ws) {
	case .Automatic_Sowing:
		return ws.data.(Automatic_Sowing_Data).latest_date
	case .Automatic_Harvest:
		return ws.data.(Automatic_Harvest_Data).latest_date
	case:
		return ws.date
	}
}

// C++: Date workstep::absLatestDate(const Workstep*)
workstep_abs_latest_date :: proc(ws: ^Workstep) -> d.Date {
	#partial switch workstep_type(ws) {
	case .Automatic_Sowing:
		return ws.data.(Automatic_Sowing_Data).abs_latest_date
	case .Automatic_Harvest:
		return ws.data.(Automatic_Harvest_Data).abs_latest_date
	case:
		return workstep_abs_date(ws)
	}
}

// C++: Errors workstep::merge(Workstep*, json11::Json)
//
// mergeCommon already applies the DEFAULT/"=" unwrap - not repeated here.
workstep_merge :: proc(ws: ^Workstep, j: jx.Value) -> tl.Errors {
	res := workstep_merge_common(ws, j)

	switch _ in ws.data {
	case Sowing_Data:
		tl.append_errors(&res, sowing_merge(&ws.data.(Sowing_Data), j))
	case Automatic_Sowing_Data:
		tl.append_errors(&res, automatic_sowing_merge(&ws.data.(Automatic_Sowing_Data), j))
	case Transplant_Data:
		tl.append_errors(&res, transplant_merge(&ws.data.(Transplant_Data), j))
	case Harvest_Data:
		tl.append_errors(&res, harvest_merge(&ws.data.(Harvest_Data), j))
	case Automatic_Harvest_Data:
		tl.append_errors(&res, automatic_harvest_merge(&ws.data.(Automatic_Harvest_Data), j))
	case Cutting_Data:
		tl.append_errors(&res, cutting_merge(&ws.data.(Cutting_Data), j))
	case Mineral_Fertilization_Data:
		tl.append_errors(
			&res,
			mineral_fertilization_merge(&ws.data.(Mineral_Fertilization_Data), j),
		)
	case N_Demand_Fertilization_Data:
		tl.append_errors(
			&res,
			n_demand_fertilization_merge(&ws.data.(N_Demand_Fertilization_Data), ws, j),
		)
	case Organic_Fertilization_Data:
		tl.append_errors(
			&res,
			organic_fertilization_merge(&ws.data.(Organic_Fertilization_Data), j),
		)
	case Tillage_Data:
		tl.append_errors(&res, tillage_merge(&ws.data.(Tillage_Data), j))
	case Irrigation_Data:
		tl.append_errors(&res, irrigation_merge(&ws.data.(Irrigation_Data), j))
	case Automatic_Irrigation_Data:
		tl.append_errors(&res, automatic_irrigation_merge(&ws.data.(Automatic_Irrigation_Data), j))
	case Set_Value_Data:
		tl.append_errors(&res, set_value_merge(&ws.data.(Set_Value_Data), j))
	case Save_State_Data:
		tl.append_errors(&res, save_state_merge(&ws.data.(Save_State_Data), j))
	}

	return res
}

// C++: bool workstep::isActive(const Workstep*)
workstep_is_active :: proc(ws: ^Workstep) -> bool {
	#partial switch workstep_type(ws) {
	case .Automatic_Sowing:
		return !ws.data.(Automatic_Sowing_Data).crop_seeded
	case .Automatic_Harvest:
		return !ws.data.(Automatic_Harvest_Data).crop_harvested
	case .N_Demand_Fertilization:
		return !ws.data.(N_Demand_Fertilization_Data).applied_fertilizer
	case:
		return ws.is_active
	}
}

// C++: bool workstep::apply(Workstep*, MonicaModel*)
workstep_apply :: proc(ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	applied := workstep_apply_by_type(ws, model)
	// NOTE(deviation): no C++ counterpart - for --log debug
	if applied && context.logger.lowest_level <= .Debug {
		log.debugf(
			"%s: %s",
			d.to_iso_date_string(model.current_step_date, "", context.temp_allocator),
			workstep_description(ws, context.temp_allocator),
		)
	}
	return applied
}

@(private)
workstep_apply_by_type :: proc(ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	switch _ in ws.data {
	case Sowing_Data:
		return sowing_apply(&ws.data.(Sowing_Data), ws, model, model.allocator)
	case Automatic_Sowing_Data:
		return automatic_sowing_apply(&ws.data.(Automatic_Sowing_Data), ws, model, model.allocator)
	case Transplant_Data:
		return transplant_apply(&ws.data.(Transplant_Data), ws, model, model.allocator)
	case Harvest_Data:
		return harvest_apply(&ws.data.(Harvest_Data), ws, model, model.allocator)
	case Automatic_Harvest_Data:
		return automatic_harvest_apply(&ws.data.(Automatic_Harvest_Data), ws, model, model.allocator)
	case Cutting_Data:
		return cutting_apply(&ws.data.(Cutting_Data), ws, model)
	case Mineral_Fertilization_Data:
		return mineral_fertilization_apply(&ws.data.(Mineral_Fertilization_Data), ws, model)
	case N_Demand_Fertilization_Data:
		return n_demand_fertilization_apply(&ws.data.(N_Demand_Fertilization_Data), ws, model)
	case Organic_Fertilization_Data:
		return organic_fertilization_apply(&ws.data.(Organic_Fertilization_Data), ws, model)
	case Tillage_Data:
		return tillage_apply(&ws.data.(Tillage_Data), ws, model)
	case Irrigation_Data:
		return irrigation_apply(&ws.data.(Irrigation_Data), ws, model)
	case Automatic_Irrigation_Data:
		return automatic_irrigation_apply(&ws.data.(Automatic_Irrigation_Data), model)
	case Set_Value_Data:
		return set_value_apply(&ws.data.(Set_Value_Data), ws, model)
	case Save_State_Data:
		return save_state_apply(&ws.data.(Save_State_Data), ws, model)
	}
	return false // unreachable, all WorkstepType values handled above
}

// NOTE(deviation): no C++ counterpart - what an applied workstep did, for the
// debug log
workstep_description :: proc(ws: ^Workstep, allocator := context.allocator) -> string {
	crop :: proc(s: ^Sowing_Data, allocator: mem.Allocator) -> string {
		if s == nil {
			return "?"
		}
		cp := &s.crop_params
		if cp.cultivar_params.name == "" {
			return cp.species_params.name
		}
		return fmt.aprintf("%s/%s", cp.species_params.name, cp.cultivar_params.name, allocator = allocator)
	}
	switch &w in ws.data {
	case Sowing_Data:
		return fmt.aprintf("sowing %s", crop(&w, allocator), allocator = allocator)
	case Automatic_Sowing_Data:
		return fmt.aprintf("automatic sowing %s", crop(&w.sowing, allocator), allocator = allocator)
	case Transplant_Data:
		return fmt.aprintf("transplanting %s", crop(&w.sowing, allocator), allocator = allocator)
	case Harvest_Data:
		return fmt.aprintf("harvest %s", crop(w.sowing, allocator), allocator = allocator)
	case Automatic_Harvest_Data:
		return fmt.aprintf("automatic harvest %s", crop(w.sowing, allocator), allocator = allocator)
	case Cutting_Data:
		return "cutting"
	case Mineral_Fertilization_Data:
		return fmt.aprintf("mineral fertilization, %v kg N/ha %s", w.amount, w.fertilizer.id, allocator = allocator)
	case N_Demand_Fertilization_Data:
		return fmt.aprintf("N demand fertilization, %s", w.fertilizer.id, allocator = allocator)
	case Organic_Fertilization_Data:
		return fmt.aprintf("organic fertilization, %v kg FM/ha", w.amount, allocator = allocator)
	case Tillage_Data:
		return fmt.aprintf("tillage, %v m deep", w.depth, allocator = allocator)
	case Irrigation_Data:
		return fmt.aprintf("irrigation, %v mm", w.amount, allocator = allocator)
	case Automatic_Irrigation_Data:
		return "automatic irrigation ends"
	case Set_Value_Data:
		return fmt.aprintf("setting %s", w.oid.json_input, allocator = allocator)
	case Save_State_Data:
		return fmt.aprintf("saving the state to %s", w.path, allocator = allocator)
	}
	return ""
}

// C++: bool workstep::applyWithPossibleCondition(Workstep*, MonicaModel*)
workstep_apply_with_possible_condition :: proc(ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	workstep_finished := false
	if workstep_is_active(ws) {
		if is_dynamic_workstep(ws) {
			workstep_finished = workstep_condition(ws, model) ? workstep_apply(ws, model) : false
		} else {
			workstep_finished = workstep_apply(ws, model)
		}
		ws.is_active = !workstep_finished
	}
	return workstep_finished
}

// C++: bool workstep::condition(Workstep*, MonicaModel*)
workstep_condition :: proc(ws: ^Workstep, model: ^core.Monica_Model) -> bool {
	#partial switch workstep_type(ws) {
	case .Automatic_Sowing:
		return automatic_sowing_condition(&ws.data.(Automatic_Sowing_Data), model)
	case .Automatic_Harvest:
		return automatic_harvest_condition(&ws.data.(Automatic_Harvest_Data), model)
	case .N_Demand_Fertilization:
		return n_demand_fertilization_condition(&ws.data.(N_Demand_Fertilization_Data), ws, model)
	case .Automatic_Irrigation:
		return automatic_irrigation_condition(&ws.data.(Automatic_Irrigation_Data), model)
	case:
		return workstep_condition_common(ws, model)
	}
}

// C++: bool workstep::reinit(Workstep*, Date, bool, bool)
workstep_reinit :: proc(
	ws: ^Workstep,
	date: d.Date,
	add_year: bool = false,
	force_init_year: bool = false,
) -> bool {
	#partial switch workstep_type(ws) {
	case .Automatic_Sowing:
		return automatic_sowing_reinit(
			&ws.data.(Automatic_Sowing_Data),
			ws,
			date,
			add_year,
			force_init_year,
		)
	case .Automatic_Harvest:
		return automatic_harvest_reinit(
			&ws.data.(Automatic_Harvest_Data),
			ws,
			date,
			add_year,
			force_init_year,
		)
	case .N_Demand_Fertilization:
		return n_demand_fertilization_reinit(
			&ws.data.(N_Demand_Fertilization_Data),
			ws,
			date,
			add_year,
			force_init_year,
		)
	case .Automatic_Irrigation:
		return automatic_irrigation_reinit(
			&ws.data.(Automatic_Irrigation_Data),
			ws,
			date,
			add_year,
			force_init_year,
		)
	case:
		return workstep_reinit_common(ws, date, add_year, force_init_year)
	}
}

// What a workstep records each day, after the day's step, for its condition
// later (C++: workstep::registerDailyFunction and run-monica.cpp's
// applyDailyFuncs): an AutomaticSowing with check_for_soil_temperature the
// day's average soil temperature.
workstep_record_daily :: proc(ws: ^Workstep, model: ^core.Monica_Model, allocator := context.allocator) {
	if as, ok := &ws.data.(Automatic_Sowing_Data); ok {
		automatic_sowing_record_daily(as, model, allocator)
	}
}

// C++: WSPtr monica::makeWorkstep(json11::Json)
//
// Returns nil on an unrecognised/dropped type, matching the C++ empty
// WSPtr{} return - the caller (cultivation_method.odin) skips
// nil worksteps the same way cultivation-method.cpp's `if (!ws) continue;`
// does.
make_workstep :: proc(j: jx.Value, allocator := context.allocator) -> ^Workstep {
	_, kind, _ := names.workstep_type(jx.string_value_of(jx.get(j, "type")))
	#partial switch kind {
	case .Sowing:
		return make_sowing_workstep(j, allocator)
	case .Transplant:
		return make_transplant_workstep(j, allocator)
	case .Automatic_Sowing:
		return make_automatic_sowing_workstep(j, allocator)
	case .Harvest:
		return make_harvest_workstep(j, allocator)
	case .Automatic_Harvest:
		return make_automatic_harvest_workstep(j, allocator)
	case .Cutting:
		return make_cutting_workstep(j, allocator)
	case .Mineral_Fertilization:
		return make_mineral_fertilization_workstep(j, allocator)
	case .N_Demand_Fertilization:
		return make_n_demand_fertilization_workstep(j, allocator)
	case .Organic_Fertilization:
		return make_organic_fertilization_workstep(j, allocator)
	case .Tillage:
		return make_tillage_workstep(j, allocator)
	case .Irrigation_Workstep:
		return make_irrigation_workstep(j, allocator)
	case .Automatic_Irrigation:
		return make_automatic_irrigation_workstep(j, allocator)
	case .Set_Value:
		return make_set_value_workstep(j, allocator)
	case .Save_State:
		return make_save_state_workstep(j, allocator)
	}

	return nil
}
