// Port of run/run-monica.{h,cpp} of the C++ MONICA 3.
//
// Ports the single-model half of runMonicaIC (the C++ isIC=false path):
// CropRotation/Env/Spec/StoreData, setupStorage, and a genuinely single-model
// runMonica rather than isIC-branch-pruning of the dual-model C++ function.
// Intercropping (the C++ isSyncIC branches, a second MonicaModel stepped in
// the same loop) is run_monica_ic instead: two single-model runs in two
// threads, linked at the exchange points (core/intercropping/intercropping.odin,
// docs/intercropping.md). The state's load-at-start/save-at-end
// (loadSerializedMonicaStateAtStart, serializeMonicaStateAtEnd) are JSON
// of MONICA 4's own (state.odin), not Cap'n Proto. Not ported: env_to_json/
// env_to_string/spec_to_json/crop_rotation_to_json (debug/RPC dumps);
// writeDebugInputs. climateCSV/pathsToClimateCSV/csvViaHeaderOptions/
// sharedId/berestRequestAddress are dropped from Env too - runMonicaIC's own
// body never reads them (pathsToClimateCSV only feeds the Cap'n Proto
// sturdy-ref climate-merging branch in monica-run-main.cpp), and
// create_env_json.odin's create_env_json_from_json_objects already resolves
// climateData to a complete DataAccessor before env_merge ever runs.
package run

import clim "../../support/climate"
import d "../../support/date"
import jx "../../support/jsonx"
import tl "../../support/tools"
import core "../core"
import intercropping "../core/intercropping"
import mio "../io"
import pl "../modules/plugin"
import p "../params"
import "core:fmt"
import "core:log"
import "core:mem"
import "core:strconv"
import "core:strings"
import "core:thread"

// ---------------------------------------------------------------------------
// CropRotation
// ---------------------------------------------------------------------------

// C++: struct monica::CropRotation
Crop_Rotation :: struct {
	start:         d.Date,
	end:           d.Date,
	crop_rotation: [dynamic]Cultivation_Method,
}

// C++: CropRotation monica::makeCropRotation(Date, Date, vector<CultivationMethod>)
make_crop_rotation :: proc(
	start, end: d.Date,
	crop_rotation: [dynamic]Cultivation_Method,
) -> Crop_Rotation {
	return Crop_Rotation{start = start, end = end, crop_rotation = crop_rotation}
}

// C++: Errors monica::extractAndStore(const Json&, vector<CultivationMethod>&) [private]
@(private)
extract_and_store :: proc(
	jv: jx.Value,
	vec: ^[dynamic]Cultivation_Method,
	allocator := context.allocator,
) -> tl.Errors {
	es: tl.Errors
	clear(vec)
	for cmj in jx.array_items(jv) {
		v := Cultivation_Method {
			repeat = true,
		}
		tl.append_errors(&es, cultivation_method_merge(&v, cmj, allocator))
		append(vec, v)
	}
	return es
}

// ---------------------------------------------------------------------------
// Env
// ---------------------------------------------------------------------------

// C++: struct monica::Env - see the file header comment for what's dropped.
Env :: struct {
	climate_data:   clim.Data_Accessor,
	crop_rotation:  [dynamic]Cultivation_Method,
	crop_rotations: [dynamic]Crop_Rotation,
	events:         jx.Value,
	outputs:        jx.Value,
	custom_id:      jx.Value,
	params:         p.Central_Parameter_Provider,
	doc:            jx.Value, // the resolved format 2 document (env_format2.odin)
	// the crops grown together with the one above (format 2's intercrops; the
	// C++ cropRotation2/cropRotations2/events2): run_monica_ic
	intercrops:     [dynamic]Intercrop,
}

// An intercrop: its rotation(s) and its output's events, the rest is the
// env's.
Intercrop :: struct {
	crop_rotation:  [dynamic]Cultivation_Method,
	crop_rotations: [dynamic]Crop_Rotation,
	events:         jx.Value,
}

// C++: Env monica::makeEnv(CentralParameterProvider&&)
make_env :: proc(cpp: p.Central_Parameter_Provider, allocator := context.allocator) -> Env {
	env: Env
	env.params = cpp
	env.climate_data = clim.make_data_accessor(allocator)
	return env
}

// C++: bool monica::env_return_obj_outputs(const Env*)
env_return_obj_outputs :: proc(env: ^Env) -> bool {
	return jx.bool_value_of(jx.get(env.outputs, "obj-outputs?"))
}

// ---------------------------------------------------------------------------
// Spec
// ---------------------------------------------------------------------------

Spec_Expr_Kind :: enum {
	NONE,
	DATE,
	EVENT,
}

// C++: std::function<bool(const MonicaModel&)>, materialised as data plus a
// single dispatcher (spec_expr_eval) instead of a closure. Odin procs can't
// capture; many differently-parameterised expressions coexist at once (each
// shortcut's date pattern, each workstep event name), so the captured data
// has to live somewhere, and a plain struct is the direct Odin equivalent.
Spec_Expr :: struct {
	kind:       Spec_Expr_Kind,
	day:        Maybe(int),
	month:      Maybe(int),
	year:       Maybe(int),
	event_name: string,
}

spec_expr_is_set :: proc(e: Spec_Expr) -> bool {
	return e.kind != .NONE
}

// C++: struct monica::Spec
Spec :: struct {
	orig_spec: jx.Value,
	startf:    Spec_Expr,
	endf:      Spec_Expr,
	fromf:     Spec_Expr,
	tof:       Spec_Expr,
	atf:       Spec_Expr,
	whilef:    Spec_Expr,
}

// C++: Spec monica::makeSpec(Json)
make_spec :: proc(j: jx.Value) -> Spec {
	spec: Spec
	spec_merge(&spec, j)
	return spec
}

// C++: Errors monica::spec_merge(Spec*, Json)
spec_merge :: proc(spec: ^Spec, j: jx.Value) -> tl.Errors {
	spec.startf = spec_create_expression_func(jx.get(j, "start"))
	spec.endf = spec_create_expression_func(jx.get(j, "end"))
	spec.atf = spec_create_expression_func(jx.get(j, "at"))
	spec.fromf = spec_create_expression_func(jx.get(j, "from"))
	spec.tof = spec_create_expression_func(jx.get(j, "to"))
	spec.whilef = spec_create_expression_func(jx.get(j, "while"))
	return {}
}

// C++: template<typename T> Maybe<T> parseInt(const string&) [private]
@(private)
parse_date_component :: proc(s: string) -> Maybe(int) {
	if len(s) == 0 || (len(s) > 1 && s[0:2] == "xx") {
		return nil
	}
	v, ok := strconv.parse_int(s)
	if !ok {
		return nil
	}
	return v
}

// C++: std::function<bool(const MonicaModel&)> monica::spec_create_expression_func(Json)
//
// The j.is_array() branch (buildCompareExpression, the ["while"|"at", [oid,
// "op", value]] comparison-expression syntax) is not ported: grepped
// sim-min.json's "events" section (the "_events"/"__events" siblings are
// underscore-disabled and never read by create_env_json_from_json_objects)
// and confirmed every spec is a shortcut string, a workstep-event-name
// string, or a plain output-id array - never that syntax. "Port on demand".
spec_create_expression_func :: proc(j: jx.Value) -> Spec_Expr {
	if jx.is_array(j) {
		return Spec_Expr{kind = .NONE}
	} else if jx.is_string(j) {
		jts := jx.string_value_of(j)
		if jts != "" {
			s := strings.split(jts, "-", context.temp_allocator)
			// is date event
			if len(jts) == 10 &&
			   len(s) == 3 &&
			   len(s[0]) == 4 &&
			   len(s[1]) == 2 &&
			   len(s[2]) == 2 {
				year := parse_date_component(s[0])
				month := parse_date_component(s[1])
				day := parse_date_component(s[2])
				return Spec_Expr{kind = .DATE, day = day, month = month, year = year}
			} else { 	// treat all other strings as potential workstep event
				return Spec_Expr{kind = .EVENT, event_name = jts}
			}
		}
	}
	return Spec_Expr{kind = .NONE}
}

// C++: the lambda bodies inside spec_create_expression_func's date-string and
// workstep-event-name branches.
spec_expr_eval :: proc(e: Spec_Expr, model: ^core.Monica_Model) -> bool {
	switch e.kind {
	case .DATE:
		cd := model.current_step_date
		// apply min() for day, to allow matching of the last day for each month
		// by choosing 31st
		day := d.day(cd)
		if dv, ok := e.day.?; ok {
			day = min(u8(dv), d.days_in_month(cd))
		}
		month := d.month(cd)
		if mv, ok := e.month.?; ok {
			month = u8(mv)
		}
		year := d.year(cd)
		if yv, ok := e.year.?; ok {
			year = yv
		}
		date := d.make_date(day, month, u16(year), false, true)
		return d.eq(date, cd)
	case .EVENT:
		_, ok := model.current_events[e.event_name]
		return ok
	case .NONE:
	}
	return false
}

// ---------------------------------------------------------------------------
// StoreData
// ---------------------------------------------------------------------------

// C++: struct monica::StoreData
//
// results / intermediate_results: one column per output id
// (io/output_columns.odin), the C++ has a JSON array each. `scratch` holds
// the jx.Values a day's outputs are fetched as, until they are copied into
// the columns (reset after every store); `agg_buf` is aggregation scratch.
// `allocator`: the run's (run_monica's), which every result is made with -
// in the servers the request's arena, so that nothing of a request's results
// stays on the heap after its reply (docs/performance.md O3).
Store_Data :: struct {
	allocator:                    mem.Allocator,
	within_event_start_end_range: Maybe(bool),
	within_event_from_to_range:   Maybe(bool),
	spec:                         Spec,
	orig_columns:                 jx.Value, // the event's columns as given (a state matches its outputs by them)
	output_ids:                   [dynamic]mio.OId,
	intermediate_results:         [dynamic]mio.Column,
	results:                      [dynamic]mio.Column,
	results_obj:                  [dynamic]jx.Value,
	scratch:                      mem.Dynamic_Arena,
	scratch_ready:                bool,
	agg_buf:                      [dynamic]f64,
}

// Frees the scratch memory (not the results).
store_data_destroy_scratch :: proc(sd: ^Store_Data) {
	if sd.scratch_ready {
		mem.dynamic_arena_destroy(&sd.scratch)
		sd.scratch_ready = false
	}
	delete(sd.agg_buf)
	sd.agg_buf = nil
}

// Validation builds (-define:MONICA_POISON_SCRATCH=true) overwrite scratch
// memory before reusing it - the outputs' (store_results) and the day loop's
// temp allocator (run_monica) - so anything still pointing into it shows up
// as garbage in the results.
@(private)
POISON_SCRATCH :: #config(MONICA_POISON_SCRATCH, false)

// Resets a scratch arena (poisoning it first in validation builds).
@(private)
reset_scratch :: proc(a: ^mem.Dynamic_Arena) {
	when POISON_SCRATCH {
		if a.current_block != nil {
			mem.set(a.current_block, 0xff, a.block_size)
		}
		for b in a.used_blocks {
			mem.set(b, 0xff, a.block_size)
		}
	}
	mem.dynamic_arena_reset(a)
}

// C++: void storeResults(const vector<OId>&, vector<J11Array>&, const MonicaModel&) [private]
//
// The values are fetched with the scratch arena as context.allocator (the
// output getters allocate arrays and strings) and copied into the columns,
// which use the caller's allocator. No getter changes model state
// (io/build_output.odin, output_paths.odin, output_calc.odin only read it),
// which the poisoning build checks too.
@(private)
store_results :: proc(
	sd: ^Store_Data,
	results: ^[dynamic]mio.Column,
	model: ^core.Monica_Model,
) {
	allocator := store_data_allocator(sd)
	if results^ == nil {
		results^ = make([dynamic]mio.Column, 0, len(sd.output_ids), allocator)
	}
	if len(results^) < len(sd.output_ids) {
		resize(results, len(sd.output_ids))
	}
	if !sd.scratch_ready {
		mem.dynamic_arena_init(&sd.scratch, allocator, allocator)
		sd.scratch_ready = true
	}
	{
		context.allocator = mem.dynamic_arena_allocator(&sd.scratch)
		for oid, i in sd.output_ids {
			// An oid's value comes from its path plan compiled at setup, a
			// derived value or a calc; oid_get_value (output_paths.odin) picks,
			// and reports false only when the oid has none of them, in which
			// case the C++ appends nothing either.
			if v, ok := mio.oid_get_value(model, oid); ok {
				mio.column_append(&results^[i], v, allocator)
			}
		}
	}
	reset_scratch(&sd.scratch)
}

// The allocator results are made with (Store_Data.allocator; a zero
// Store_Data, as in the unit tests: context.allocator).
@(private)
store_data_allocator :: proc(sd: ^Store_Data) -> mem.Allocator {
	return sd.allocator.procedure != nil ? sd.allocator : context.allocator
}

// C++: void storeResultsObj(const vector<OId>&, vector<J11Object>&, const MonicaModel&) [private]
//
// As store_results: fetched into the scratch arena, copied into the row.
@(private)
store_results_obj :: proc(sd: ^Store_Data, model: ^core.Monica_Model) {
	allocator := store_data_allocator(sd)
	if !sd.scratch_ready {
		mem.dynamic_arena_init(&sd.scratch, allocator, allocator)
		sd.scratch_ready = true
	}
	if sd.results_obj == nil {
		sd.results_obj = make([dynamic]jx.Value, allocator)
	}
	result := make(jx.Object, allocator)
	{
		context.allocator = mem.dynamic_arena_allocator(&sd.scratch)
		for &oid in sd.output_ids {
			if v, ok := mio.oid_get_value(model, oid); ok {
				jx.obj_set(&result, mio.oid_output_name(&oid, context.temp_allocator), jx.clone(v, allocator), allocator)
			}
		}
	}
	reset_scratch(&sd.scratch)
	append(&sd.results_obj, jx.Value(result))
}

// C++: void monica::store_data_aggregate_results(StoreData*)
store_data_aggregate_results :: proc(sd: ^Store_Data) {
	if len(sd.intermediate_results) == 0 {
		return
	}
	allocator := store_data_allocator(sd)
	if sd.results == nil {
		sd.results = make([dynamic]mio.Column, 0, len(sd.intermediate_results), allocator)
	}
	if sd.agg_buf == nil {
		sd.agg_buf = make([dynamic]f64, allocator)
	}
	if len(sd.results) < len(sd.intermediate_results) {
		resize(&sd.results, len(sd.intermediate_results))
	}

	for oid, i in sd.output_ids {
		ivs := &sd.intermediate_results[i]
		if ivs.rows > 0 {
			mio.column_aggregate_into(&sd.results[i], ivs, oid.time_agg_op, &sd.agg_buf, allocator)
			mio.column_clear(ivs)
		}
	}
}

// C++: void monica::store_data_aggregate_results_obj(StoreData*)
//
// Same aggregation as store_data_aggregate_results, collected into one object
// per call instead of appended per column.
//
// NOTE(c++-quirk): the object is appended even when every intermediate list
// was empty. run_monica's final aggregation pass therefore adds one empty
// row ({}) to every while / from-to section whose last range was already
// aggregated, which the array path doesn't. Reproduced.
store_data_aggregate_results_obj :: proc(sd: ^Store_Data) {
	if len(sd.intermediate_results) == 0 {
		return
	}
	allocator := store_data_allocator(sd)
	if sd.results_obj == nil {
		sd.results_obj = make([dynamic]jx.Value, allocator)
	}

	result := make(jx.Object, allocator)
	for &oid, i in sd.output_ids {
		ivs := &sd.intermediate_results[i]
		if v, ok := mio.column_aggregate_value(ivs, oid.time_agg_op, allocator); ok {
			// copied: the column's rows are reused for the next range
			jx.obj_set(&result, mio.oid_output_name(&oid, context.temp_allocator), jx.clone(v, allocator), allocator)
			mio.column_clear(ivs)
		}
	}
	append(&sd.results_obj, jx.Value(result))
}

@(private)
maybe_bool_is_nothing :: proc(m: Maybe(bool)) -> bool {
	_, ok := m.?
	return !ok
}

@(private)
maybe_bool_is_value :: proc(m: Maybe(bool)) -> bool {
	_, ok := m.?
	return ok
}

@(private)
maybe_bool_value :: proc(m: Maybe(bool)) -> bool {
	v, _ := m.?
	return v
}

// C++: void monica::store_data_store_results_if_spec_applies(StoreData*, const MonicaModel&, bool)
//
// Dropped: `string os = spec.origSpec.dump();` - a local that's computed and
// never read anywhere in the C++ body either (dump() is pure, so omitting it
// changes nothing observable).
store_data_store_results_if_spec_applies :: proc(
	sd: ^Store_Data,
	model: ^core.Monica_Model,
	store_obj_outputs := false,
) {
	spec := &sd.spec
	is_currently_end_event := false

	// check for possible start event (if one exists at all; enter only if false)
	if maybe_bool_is_nothing(sd.within_event_start_end_range) ||
	   !maybe_bool_value(sd.within_event_start_end_range) {
		if spec_expr_is_set(spec.startf) {
			sd.within_event_start_end_range = spec_expr_eval(spec.startf, model)
		}
	}

	// check for end event (doesn't need a start event, but if there was one at
	// all, it has to be true)
	//
	// NOTE(c++-quirk): `isNothing() || isValue()` is a tautology for any
	// Maybe(bool) - reproduced as-is rather than simplified to `true`.
	if maybe_bool_is_nothing(sd.within_event_start_end_range) ||
	   maybe_bool_is_value(sd.within_event_start_end_range) {
		if spec_expr_is_set(spec.endf) {
			is_currently_end_event = spec_expr_eval(spec.endf, model)
		}
	}

	// do something if we are in start/end range or nothing is set at all (means
	// do it always)
	if maybe_bool_is_nothing(sd.within_event_start_end_range) ||
	   maybe_bool_value(sd.within_event_start_end_range) {
		// check for at event
		if spec_expr_is_set(spec.atf) && spec_expr_eval(spec.atf, model) {
			if store_obj_outputs {
				store_results_obj(sd, model)
			} else {
				store_results(sd, &sd.results, model)
			}
		} else if spec_expr_is_set(spec.fromf) && spec_expr_is_set(spec.tof) { 	// or from/to range event
			is_currently_to_event := false
			if maybe_bool_is_nothing(sd.within_event_from_to_range) ||
			   !maybe_bool_value(sd.within_event_from_to_range) {
				sd.within_event_from_to_range = spec_expr_eval(spec.fromf, model)
			} else if maybe_bool_is_value(sd.within_event_from_to_range) {
				is_currently_to_event = spec_expr_eval(spec.tof, model)
			}

			if maybe_bool_value(sd.within_event_from_to_range) {
				// if while is specified together with a from/to range, store only if
				// the while is true but aggregate only if the range is left - this
				// means the range specifies the extent of recording
				if spec_expr_is_set(spec.whilef) {
					if spec_expr_eval(spec.whilef, model) {
						store_results(sd, &sd.intermediate_results, model)
					}
				} else {
					store_results(sd, &sd.intermediate_results, model)
				}
				if is_currently_to_event {
					if store_obj_outputs {
						store_data_aggregate_results_obj(sd)
					} else {
						store_data_aggregate_results(sd)
					}
					sd.within_event_from_to_range = false
				}
			}
		} else if spec_expr_is_set(spec.whilef) { 	// or a single while aggregating expression
			if spec_expr_eval(spec.whilef, model) {
				store_results(sd, &sd.intermediate_results, model)
			} else if len(sd.intermediate_results) > 0 && sd.intermediate_results[0].rows > 0 {
				// if while event was not successful but we got intermediate results,
				// they should be aggregated
				if store_obj_outputs {
					store_data_aggregate_results_obj(sd)
				} else {
					store_data_aggregate_results(sd)
				}
			}
		}
	}

	if is_currently_end_event {
		sd.within_event_start_end_range = false
	}
}

// C++: vector<StoreData> monica::setupStorage(const Json&, const Date&, const Date&)
setup_storage :: proc(
	event2oids: jx.Value,
	start_date, end_date: d.Date,
	allocator := context.allocator,
) -> [dynamic]Store_Data {
	shortcuts := make(map[string]jx.Value, 0, context.temp_allocator)
	shortcuts["daily"] = jx.obj(allocator, {"at", jx.sl("xxxx-xx-xx")})
	shortcuts["monthly"] = jx.obj(
		allocator,
		{"from", jx.sl("xxxx-xx-01")},
		{"to", jx.sl("xxxx-xx-31")},
	)
	shortcuts["yearly"] = jx.obj(
		allocator,
		{"from", jx.sl("xxxx-01-01")},
		{"to", jx.sl("xxxx-12-31")},
	)
	shortcuts["run"] = jx.obj(
		allocator,
		{"from", jx.s(d.to_iso_date_string(start_date, "", allocator), allocator)},
		{"to", jx.s(d.to_iso_date_string(end_date, "", allocator), allocator)},
	)
	shortcuts["crop"] = jx.obj(allocator, {"from", jx.sl("Sowing")}, {"to", jx.sl("Harvest")})

	store_data := make([dynamic]Store_Data, 0, allocator)

	e2os := jx.array_items(event2oids)
	for i := 0; i < len(e2os); i += 2 {
		if i + 1 >= len(e2os) {
			break
		}

		sd: Store_Data
		sd.allocator = allocator
		sd.spec.orig_spec = e2os[i]
		spec := sd.spec.orig_spec

		// find shortcut for string or store string as 'at' pattern
		if jx.is_string(spec) {
			ss := jx.string_value_of(spec)
			if sc, ok := shortcuts[ss]; ok {
				spec = sc
			} else {
				spec = jx.obj(allocator, {"at", jx.s(ss, allocator)})
			}
		} else if jx.is_array(spec) &&
		   len(jx.array_items(spec)) == 4 &&
		   jx.is_string(jx.at(spec, 0)) &&
		   (jx.string_value_of(jx.at(spec, 0)) == "while" ||
				   jx.string_value_of(jx.at(spec, 0)) == "at") {
			// an array means it's an expression pattern to be stored at 'at'
			sa := jx.array_items(spec)
			key := jx.string_value_of(sa[0])
			rest := make(jx.Array, 0, len(sa) - 1, allocator)
			for k in 1 ..< len(sa) {
				append(&rest, sa[k])
			}
			spec = jx.obj(allocator, {key, jx.Value(rest)})
		} else if jx.is_array(spec) {
			spec = jx.obj(allocator, {"at", spec})
		} else if !jx.is_object(spec) {
			// everything else (number, bool, null) we ignore; object is the
			// default we assume
			continue
		}

		// if "at" and "while" are missing, add by default an "every day" "at"
		if jx.is_null(jx.get(spec, "at")) &&
		   jx.is_null(jx.get(spec, "while")) &&
		   jx.is_null(jx.get(spec, "from")) &&
		   jx.is_null(jx.get(spec, "to")) {
			o := make(jx.Object, 0, allocator)
			for _m in jx.object_items(spec) {
				k, v := _m.key, _m.value
				jx.obj_set(&o, k, v, allocator)
			}
			jx.obj_set(&o, "at", jx.sl("xxxx-xx-xx"), allocator)
			spec = jx.Value(o)
		}

		spec_merge(&sd.spec, spec)
		sd.orig_columns = e2os[i + 1]
		sd.output_ids = mio.parse_output_ids(
			jx.array_items(e2os[i + 1]),
			allocator = allocator,
		)

		append(&store_data, sd)
	}

	return store_data
}

// ---------------------------------------------------------------------------
// runMonica
// ---------------------------------------------------------------------------

// C++: bool cultivationmethod::areOnlyAbsoluteWorksteps/reinit/... driven
// crop-rotation-cycling closures inside runMonicaIC (checkAndInitShadowOfNextCropRotation_,
// findNextCultivationMethod_) - hoisted to package-level procs here since
// Odin procs can't capture; every captured C++ local becomes an explicit
// parameter instead.

// C++: the checkAndInitShadowOfNextCropRotation_ lambda
@(private)
check_and_init_shadow_of_next_crop_rotation :: proc(
	env_crop_rotations: []Crop_Rotation,
	crit: ^int,
	crop_rotation: ^[dynamic]^Cultivation_Method,
	current_date: d.Date,
) -> bool {
	if crit^ < len(env_crop_rotations) {
		// if current cropRotation is finished, try to move to next
		cr := &env_crop_rotations[crit^]
		if d.is_valid(cr.end) && d.eq(current_date, d.add(cr.end, 1)) {
			crit^ += 1
			clear(crop_rotation)
		}

		// check again, because we might have moved to next cropRotation
		if crit^ < len(env_crop_rotations) {
			// if a new cropRotation starts, copy the pointers to the CMs to the
			// shadow CR
			cr2 := &env_crop_rotations[crit^]
			if d.is_valid(cr2.start) && d.eq(current_date, cr2.start) {
				for i in 0 ..< len(cr2.crop_rotation) {
					append(crop_rotation, &cr2.crop_rotation[i])
				}
				return true
			}
		}
	}
	return false
}

// C++: the findNextCultivationMethod_ lambda
@(private)
find_next_cultivation_method :: proc(
	current_date: d.Date,
	crop_rotation: ^[dynamic]^Cultivation_Method,
	cmit: ^int,
	advance_to_next_cm_in: bool,
	allocator: Allocator,
) -> (
	current_cm: ^Cultivation_Method,
	next_absolute_cm_application_date: d.Date,
) {
	advance_to_next_cm := advance_to_next_cm_in

	// it might be possible that the next cultivation method has to be skipped
	// (if cover/catch crop)
	not_found_next_cm := true
	for not_found_next_cm {
		// (nothing to advance in an empty rotation: the time between two of the
		// document's rotations, or after the last one, has no management)
		if advance_to_next_cm && cmit^ < len(crop_rotation^) {
			// delete fully cultivation methods with only absolute worksteps,
			// because they won't participate in a new run when wrapping the crop
			// rotation
			cm := crop_rotation^[cmit^]
			if cultivation_method_are_only_absolute_worksteps(cm) || !cm.repeat {
				ordered_remove(crop_rotation, cmit^)
			} else {
				cmit^ += 1
			}

			// start anew if we reached the end of the crop rotation
			if cmit^ >= len(crop_rotation^) {
				cmit^ = 0
			}
		}

		// check if there's at least a cultivation method left in cropRotation
		if cmit^ < len(crop_rotation^) {
			advance_to_next_cm = true
			current_cm = crop_rotation^[cmit^]

			// addedYear tells that the start of the cultivation method was before
			// currentDate and thus the whole CM had to be moved into the next year
			// - possible for relative dates
			added_year := cultivation_method_reinit(current_cm, current_date)
			if added_year {
				// current CM is a cover crop, check if the latest sowing date would
				// have been before current date, if so, skip current CM
				if current_cm.is_cover_crop {
					// if current CM's latest sowing date is actually after current
					// date, we have to reinit current CM again, but this time prevent
					// shifting it to the next year
					lsd := d.with_year(
						cultivation_method_abs_latest_sowing_date(current_cm),
						u16(d.year(current_date)),
					)
					not_found_next_cm = d.lt(lsd, current_date)
					if !not_found_next_cm {
						cultivation_method_reinit(current_cm, current_date, true)
					}
				} else {
					not_found_next_cm = current_cm.can_be_skipped // if current CM was marked skipable, skip it
				}
			} else { 	// not added year or CM also had absolute dates
				if current_cm.is_cover_crop {
					not_found_next_cm = d.lt(
						cultivation_method_abs_latest_sowing_date(current_cm),
						current_date,
					)
				} else if current_cm.can_be_skipped {
					not_found_next_cm = d.lt(
						cultivation_method_abs_start_date(current_cm),
						current_date,
					)
				} else {
					not_found_next_cm = false
				}
			}

			if not_found_next_cm {
				next_absolute_cm_application_date = d.Date{}
			} else {
				static_ws := cultivation_method_static_worksteps(current_cm, allocator)
				next_absolute_cm_application_date =
					len(static_ws) == 0 ? d.Date{} : cultivation_method_abs_start_date(current_cm, false)
			}
		} else {
			current_cm = nil
			next_absolute_cm_application_date = d.Date{}
			not_found_next_cm = false
		}
	}

	return
}

// C++: Output monica::runMonica(Env)
//
// This ports the non-Intercropping half of runMonicaIC directly (not as an
// isIC=false branch of a dual-model function) - see the file header comment
// for the full list of what's dropped.
//
// ic_link: the link to the other crop's run when intercropping (run_monica_ic),
// this run being ic_side; nil: a run on its own.
run_monica :: proc(
	env: ^Env,
	allocator := context.allocator,
	ic_link: ^intercropping.Ic_Link = nil,
	ic_side := intercropping.Ic_Side.A,
) -> mio.Output {
	out: mio.Output
	// C++: out.customId = env.customId; (runMonicaIC, run-monica.cpp) - was missing
	// here, which only showed up once the Cap'n Proto server started relying on it:
	// unlike run/serve_zmq.odin, run-monica-capnp.cpp does NOT re-assign customId
	// after the call.
	out.custom_id = env.custom_id

	// NOTE(deviation): no C++ counterpart - runMonicaIC has no such guard.
	//
	// Every soil module indexes the soil column unconditionally (the first to do
	// so is soilTemperature, whose layer lookup reaches for the layer below the
	// last one). With an empty profile that is an out-of-bounds access: undefined
	// behaviour in the C++, and in Odin a bounds-check panic that aborts the
	// process outright. For monica-run that is merely a bad error message, but a
	// server dies on the spot - so any client able to send an env without a soil
	// profile can take monica-zmq-server or monica-capnp-server down. Odin has no
	// exceptions, so the C++'s try/catch around runMonica cannot be ported;
	// refusing the run up front is the equivalent, and it turns the crash into an
	// ordinary entry in Output.errors that every caller already reports.
	//
	// Deliberately checked here rather than in each server: monica-run reaches the
	// same code path, and this is the one place all three entry points share.
	if len(env.params.site_params.soil_parameters) == 0 {
		out.errors = make([dynamic]string, allocator)
		append(
			&out.errors,
			"Error: no soil layers - MONICA cannot run without a soil profile (SiteParameters.SoilProfileParameters)!",
		)
		return out
	}

	// Intercrops are run by run_monica_ic (run_env_monica); a run on its own
	// would silently be the first crop alone.
	if len(env.intercrops) > 0 && ic_link == nil {
		out.errors = make([dynamic]string, allocator)
		append(
			&out.errors,
			"Error: intercropping (intercrops, cropRotation2) runs with run_monica_ic, not run_monica on its own",
		)
		return out
	}

	// NOTE(deviation): no C++ counterpart - sim.json's "Modules" section
	// (docs/crop2ml-modules.md §1.4). An unknown implementation is refused here,
	// for the same reasons as the soil profile above, before make_monica_model
	// would have to. First the module plugin libraries (MONICA_MODULE_PLUGINS,
	// Modules.Plugins; docs/module-plugins.md), whose modules the names may
	// refer to.
	{
		errs := pl.load_from_env(allocator)
		for path in env.params.sim_params.modules.plugins {
			path := tl.fix_system_separator(tl.replace_env_vars(path, allocator), allocator)
			for e in pl.load(path, allocator) {
				append(&errs, e)
			}
		}
		if len(errs) > 0 {
			out.errors = errs
			return out
		}
	}
	if errs := core.check_modules_config(
		&env.params.sim_params.modules,
		env.params.sim_params.dual_kc_method,
		allocator,
	); len(errs) > 0 {
		out.errors = errs
		return out
	}

	// (the rotation made here spans the climate: a continued run doesn't start it anew)
	implicit_rotation := len(env.crop_rotations) == 0 && len(env.crop_rotation) > 0
	// prefer multiple crop rotations, but use a single rotation if there
	if len(env.crop_rotations) == 0 && len(env.crop_rotation) > 0 {
		append(
			&env.crop_rotations,
			make_crop_rotation(
				clim.data_accessor_start_date(&env.climate_data),
				clim.data_accessor_end_date(&env.climate_data),
				env.crop_rotation,
			),
		)
	}

	model := core.make_monica_model(&env.params, allocator)
	if ic_link != nil {
		model.intercropping = intercropping.make_ic_endpoint(ic_link, ic_side, &model.crop_mod_params, &model.soil_column, allocator)
	}
	// as the C++ AMEI branch (run-monica.cpp) for its modules: the climate's
	// tav/tamp if given (climate.csv-options), else calculated from the data
	if core.soil_temperature_modules_configured(model) {
		tamp, tav := clim.data_accessor_get_tamp_and_tav(&env.climate_data, allocator)
		core.soil_temperature_modules_set_tav_tamp(model, tav, tamp)
	}
	// a saved state instead of the env's start (state.odin): the model is the
	// state's, the end date and the state settings are this run's (C++
	// runMonicaIC)
	// With the run's state too (the state's "run"), the run continues the saved
	// one the day after it: its crop rotation, worksteps and outputs in
	// progress (state.odin run_state_decode, below).
	saved_run: jx.Value
	if env.params.sim_params.load_serialized_monica_state_at_start {
		errs := make([dynamic]string, allocator)
		if !state_load(model, env.params.sim_params.path_to_load_serialization_file, &errs, allocator, &saved_run) {
			out.errors = errs
			return out
		}
		state_settings_from(&model.sim_params, &env.params.sim_params)
	} else {
		model.sim_params.start_date = clim.data_accessor_start_date(&env.climate_data)
	}
	model.sim_params.end_date = clim.data_accessor_end_date(&env.climate_data)

	current_date := clim.data_accessor_start_date(&env.climate_data)
	// a continued run starts the day after the state's, skipping the climate
	// before (a climate starting later leaves days out: a warning)
	continue_run := jx.is_object(saved_run) && !env.params.sim_params.load_serialized_model_only
	first_step := 0
	if continue_run {
		from := d.add(model.current_step_date, 1)
		if d.gt(current_date, from) {
			append(
				&out.warnings,
				fmt.aprintf(
					"Warning: the state continues on %s, the climate starts on %s - the days between are left out",
					d.to_iso_date_string(from, "", context.temp_allocator),
					d.to_iso_date_string(current_date, "", context.temp_allocator),
					allocator = allocator,
				),
			)
		} else {
			first_step = d.number_of_days_to(current_date, from)
			current_date = from
		}
	}
	log.debugf(
		"run: %s to %s%s",
		d.to_iso_date_string(model.sim_params.start_date, "", context.temp_allocator),
		d.to_iso_date_string(model.sim_params.end_date, "", context.temp_allocator),
		ic_link == nil ? "" : ic_side == .A ? " (intercropping: the crop)" : " (intercropping: the intercrop)",
	)

	// cropRotation is a shadow of env.cropRotations[crit].cropRotation, holding
	// pointers to CMs, which might shrink if pure absolute CMs are finished -
	// see find_next_cultivation_method / check_and_init_shadow_of_next_crop_rotation
	crop_rotation := make([dynamic]^Cultivation_Method, 0, allocator)
	crit := 0
	cmit := 0

	current_cm, next_absolute_cm_application_date := find_next_cultivation_method(
		current_date,
		&crop_rotation,
		&cmit,
		false,
		allocator,
	)

	return_obj_outputs := env_return_obj_outputs(env)
	// the document's output names (library.outputs) for the columns
	// and whether MONICA 3's names are on (an env without the key: they are)
	mio.set_output_definitions(
		jx.get(env.outputs, "definitions"),
		jx.bool_value_key_d(env.outputs, "monica3-names?", true),
	)
	store := setup_storage(env.events, current_date, clim.data_accessor_end_date(&env.climate_data), allocator)
	run_position := Run_Position {
		crop_rotations = env.crop_rotations[:],
		crit           = &crit,
		cmit           = &cmit,
		shadow         = &crop_rotation,
		current_cm     = &current_cm,
		next_abs_date  = &next_absolute_cm_application_date,
		store          = store[:],
	}
	if continue_run {
		if e, failed := run_state_decode(saved_run, run_position, allocator).?; failed {
			append(
				&out.errors,
				fmt.aprintf("Error: loading the state %q: %s", env.params.sim_params.path_to_load_serialization_file, e, allocator = allocator),
			)
			return out
		}
	} else {
		model.current_events["run-started"] = true
	}
	// save.at: the days to save the state at the end of (state.odin)
	save_at := make([dynamic]Spec_Expr, 0, len(env.params.sim_params.serialize_monica_state_at), allocator)
	if e := state_save_days(&env.params.sim_params, &save_at, allocator); e != "" {
		append(&out.errors, fmt.aprintf("Error: %s", e, allocator = allocator))
		return out
	}

	// The day loop's temp allocations (the model's work arrays, formatting)
	// go to an arena reset after every day (docs/performance.md O2) - not the
	// global temp allocator, which setup has allocated from. Nothing may keep
	// a temp allocation from one day to the next.
	day_temp: mem.Dynamic_Arena
	mem.dynamic_arena_init(&day_temp, allocator, allocator)
	defer mem.dynamic_arena_destroy(&day_temp)
	outer_temp_allocator := context.temp_allocator
	context.temp_allocator = mem.dynamic_arena_allocator(&day_temp)

	nods := clim.data_accessor_no_of_steps_possible(&env.climate_data)
	for step_no in first_step ..< nods {
		// (a continued run's rotation spanning the climate is the saved one)
		if !(continue_run && implicit_rotation && step_no == first_step) &&
		   check_and_init_shadow_of_next_crop_rotation(
			env.crop_rotations[:],
			&crit,
			&crop_rotation,
			current_date,
		) {
			cmit = 0
			current_cm, next_absolute_cm_application_date = find_next_cultivation_method(
				current_date,
				&crop_rotation,
				&cmit,
				false,
				allocator,
			)
		}

		core.monica_model_daily_reset(model, allocator)

		// intercropping: the first crop takes over the second one's soil moisture
		// of yesterday (C++ runMonicaIC: twoWaySync && sequentialWaterUse)
		if model.intercropping != nil {
			intercropping.ic_day_start(model.intercropping, step_no)
		}

		model.current_step_date = current_date
		day := clim.data_accessor_all_data_for_step(&env.climate_data, step_no, env.params.site_params.latitude)
		// intercropping with sequential water use: the second crop gets no
		// precipitation, the first one's soil has had it (C++ runMonicaIC)
		if model.intercropping != nil &&
		   ic_side == .B &&
		   (model.intercropping.use_sequential_water_use || model.intercropping.use_shared_water_use) {
			day.values[.precip] = 0
		}
		append(&model.climate_data, day.values)
		model.climate_present = day.present

		// test if monica's crop has been dying in the previous step; if yes, it
		// will be incorporated into soil
		if model.current_crop_module != nil && model.current_crop_module.dying_out {
			core.monica_model_incorporate_current_crop(model, allocator)
		}

		// try to apply dynamic worksteps marked to run before everything else
		// that day
		if current_cm != nil {
			cultivation_method_apply(current_cm, model, true)
		}

		// apply worksteps and cycle through crop rotation
		if current_cm != nil && d.eq(next_absolute_cm_application_date, current_date) {
			cultivation_method_abs_apply(
				current_cm,
				next_absolute_cm_application_date,
				model,
				allocator,
			)
			next_absolute_cm_application_date = cultivation_method_next_abs_date(
				current_cm,
				next_absolute_cm_application_date,
			)
		}

		// monica main stepping method
		core.monica_model_step(model, allocator)

		// what worksteps record for their conditions (C++: applyDailyFuncs,
		// after the step - a workstep applied before the step sees the
		// values up to yesterday)
		for &cr in env.crop_rotations {
			for &cm in cr.crop_rotation {
				for ws in cm.all_worksteps {
					workstep_record_daily(ws, model, allocator)
				}
			}
		}

		// try to apply dynamic worksteps marked to run AFTER everything else
		// that day
		if current_cm != nil {
			cultivation_method_apply(current_cm, model, false)
		}

		// store results
		for &s in store {
			store_data_store_results_if_spec_applies(&s, model, return_obj_outputs)
		}

		// the SaveState worksteps applied today (saved below, at the end of the day)
		ws_saves := make([dynamic]Save_State_Data, 0, context.temp_allocator)
		if current_cm != nil {
			for ws in current_cm.all_worksteps {
				if s, ok := &ws.data.(Save_State_Data); ok && s.pending {
					s.pending = false
					append(&ws_saves, s^)
				}
			}
		}

		// if the next application date is not valid, we're at the end of the
		// application list of this cultivation method and go to the next one in
		// the crop rotation
		if current_cm != nil &&
		   cultivation_method_all_dynamic_worksteps_finished(current_cm) &&
		   !d.is_valid(next_absolute_cm_application_date) {
			core.monica_model_reset_fertiliser_counter(model)
			current_cm, next_absolute_cm_application_date = find_next_cultivation_method(
				d.add(current_date, 1),
				&crop_rotation,
				&cmit,
				true,
				allocator,
			)
		}

		// the states to save at the end of this day (save.at, SaveState
		// worksteps): the day complete, as a run continuing them starts
		// (state.odin)
		save_today := false
		for e in save_at {
			save_today ||= spec_expr_eval(e, model)
		}
		if save_today || len(ws_saves) > 0 {
			save_states_of_the_day(model, run_position, save_today, ws_saves[:], &out, allocator)
		}

		current_date = d.add(current_date, 1)
		reset_scratch(&day_temp)
	}
	context.temp_allocator = outer_temp_allocator

	// C++ runMonicaIC: serializeMonicaStateAtEnd (state.odin; JSON only)
	if sp := &env.params.sim_params; sp.serialize_monica_state_at_end {
		if !sp.serialize_monica_state_at_end_to_json {
			append(&out.warnings, "Warning: the state is saved as JSON - MONICA 4 has no Cap'n Proto state (serialized_state.save.to_json)")
		}
		save_states_of_the_day(model, run_position, true, nil, &out, allocator)
	}

	for &sd in store {
		// aggregate results of while events or unfinished other from/to ranges
		// (where the to event didn't happen yet)
		if return_obj_outputs {
			store_data_aggregate_results_obj(&sd)
		} else {
			store_data_aggregate_results(&sd)
		}
		append(
			&out.data,
			mio.Output_Data {
				orig_spec = jx.dump(sd.spec.orig_spec, allocator),
				output_ids = sd.output_ids,
				results = sd.results,
				results_obj = sd.results_obj,
			},
		)
		store_data_destroy_scratch(&sd)
	}

	return out
}

// ---------------------------------------------------------------------------
// Intercropping
// ---------------------------------------------------------------------------

// Intercropping (docs/intercropping.md): the env's crop and its intercrop,
// each a run_monica of its own in its own thread, linked at the exchange
// points (core/intercropping/intercropping.odin) - instead of the C++ runMonicaIC's second
// MonicaModel stepped in the same loop. The outputs: the env's crop's, then
// the intercrop's. Exactly one intercrop: the light competition is between
// two crops.
run_monica_ic :: proc(env: ^Env, allocator := context.allocator) -> (outs: [2]mio.Output) {
	if len(env.intercrops) != 1 {
		outs[0].custom_id = env.custom_id
		outs[0].errors = make([dynamic]string, allocator)
		append(
			&outs[0].errors,
			fmt.aprintf(
				"Error: intercropping is between two crops - one intercrop, not %d",
				len(env.intercrops),
				allocator = allocator,
			),
		)
		return
	}
	// The light competition needs both crops' extinction coefficients. Their
	// default 0 would make every intercepted fraction 0/0 (NaN outputs), and
	// there are no general values to default to: they belong to the crop pair
	// (Yu et al. 2024 fitted 0.8/0.6 for winter wheat with soybean).
	if cmp := &env.params.crop_params; !(cmp.intercropping_k_t > 0) || !(cmp.intercropping_k_s > 0) {
		outs[0].custom_id = env.custom_id
		outs[0].errors = make([dynamic]string, allocator)
		append(
			&outs[0].errors,
			fmt.aprintf(
				"Error: intercropping needs the light extinction coefficients of both crops, parameters.crop_module.intercropping.k_t (the taller crop) and k_s (the smaller one), both > 0 (now %v and %v) - they depend on the two crops, e.g. 0.8 and 0.6 for winter wheat with soybean (Yu et al. 2024)",
				cmp.intercropping_k_t,
				cmp.intercropping_k_s,
				allocator = allocator,
			),
		)
		return
	}

	// both runs allocate from the caller's allocator: made thread-safe
	ma: mem.Mutex_Allocator
	mem.mutex_allocator_init(&ma, allocator)
	a := mem.mutex_allocator(&ma)

	link := intercropping.make_ic_link(a)
	defer intercropping.destroy_ic_link(link)

	// the intercrop's env: the env with the intercrop's rotation(s) and events
	// (its own copy: a run changes its env's rotations and the climate's
	// cached statistics)
	ic := &env.intercrops[0]
	env_b := env^
	env_b.crop_rotation = ic.crop_rotation
	env_b.crop_rotations = ic.crop_rotations
	env_b.events = ic.events
	env_b.intercrops = nil

	Side_Run :: struct {
		env:       ^Env,
		link:      ^intercropping.Ic_Link,
		side:      intercropping.Ic_Side,
		allocator: mem.Allocator,
		logger:    log.Logger,
		out:       mio.Output,
	}
	runs := [2]Side_Run {
		{env = env, link = link, side = .A, allocator = a, logger = context.logger},
		{env = &env_b, link = link, side = .B, allocator = a, logger = context.logger},
	}
	side_proc :: proc(t: ^thread.Thread) {
		r := (^Side_Run)(t.data)
		// the thread's own default context (its own temp allocator, freed when
		// it ends), the runs' allocator
		context.allocator = r.allocator
		// and the caller's logger (a server's collects the request's warnings)
		context.logger = r.logger
		// whatever happens, the other side mustn't wait for this one anymore
		defer intercropping.ic_close(r.link, r.side)
		r.out = run_monica(r.env, r.allocator, r.link, r.side)
	}
	threads: [2]^thread.Thread
	for &r, i in runs {
		threads[i] = thread.create(side_proc)
		threads[i].data = &r
		thread.start(threads[i])
	}
	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}
	return {runs[0].out, runs[1].out}
}

// An env's run, with or without intercropping: run_monica, or run_monica_ic
// when the env has intercrops. ic_out: the intercrop's output, nil without
// intercropping. For monica-run and the servers.
run_env_monica :: proc(env: ^Env, allocator := context.allocator) -> (out: mio.Output, ic_out: ^mio.Output) {
	if len(env.intercrops) == 0 {
		return run_monica(env, allocator), nil
	}
	outs := run_monica_ic(env, allocator)
	outs[1].custom_id = env.custom_id
	return outs[0], new_clone(outs[1], allocator)
}

// The servers' reply: the output's JSON, or with intercropping both crops'
// outputs as {"1": ..., "2": ...} - the C++ zmq server's reply for
// intercropping (serve-monica-zmq.cpp:591-594).
// NOTE(deviation): the Cap'n Proto server and the FBP component reply the
// same way; their C++ didn't run intercropping.
outputs_to_json :: proc(out: ^mio.Output, ic_out: ^mio.Output, allocator := context.allocator) -> jx.Value {
	if ic_out == nil {
		return mio.output_to_json(out, allocator)
	}
	return jx.obj(
		allocator,
		{"1", mio.output_to_json(out, allocator)},
		{"2", mio.output_to_json(ic_out, allocator)},
	)
}
