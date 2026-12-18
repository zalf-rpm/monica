// The reflection tier of the output table: an OId that names a *path* into
// MonicaModel (or a derived value, derived.odin) - every output is one.
// The user's side: docs/how-to-use.md, "Getting the results out" and "Output
// names"; the rules for adding one: docs/CONVENTIONS.md §9.
//
// Three things live here:
//   - builtin_output_definitions, outputs.jsonc: MONICA 3's output names as
//     definitions (a path plus rounding, or "computed") - built into the binary;
//     builtin_named_output_definitions, outputs-named.jsonc: the readable
//     names (crop.lai, water.et_actual, ...: docs/how-to-use.md, "Output names")
//   - oid_bind_path, which compiles a path onto an OId at SETUP time
//   - resolve_oid_value, the daily read, which hands an open (unindexed)
//     dimension straight to get_complex_values so the layer-range and
//     layer-aggregation semantics are shared with the derived values rather
//     than forked.
package monica_io

import clim "../../support/climate"
import jx "../../support/jsonx"
import rp "../../support/reflectpath"
import tl "../../support/tools"
import core "../core"
import "core:sync"
import "core:fmt"
import "core:log"
import "core:math"
import "core:strings"

// A legacy output name's replacement: where the value lives, and the
// rounding/truncation that its lambda used to apply. `round`/`cast_to` are
// what make byte-identity possible - the CSV writer prints %.6g, so
// round(x, 3) and raw x are visibly different columns.
Alias :: struct {
	path:    string,
	round:   int, // -1 = do not round
	cast_to: OId_Cast,
	unit:    string,
}

Alias_Entry :: struct {
	name:  string,
	alias: Alias,
}

// The built-in output names: outputs.jsonc, built into the binary - the
// C++ MONICA's output names (first generated from its build-output.cpp and
// hand-audited) plus a few of the AMEI branch; each a path, a derived value
// (derived.odin) or a calc over them.
//
// VERIFICATION TIER, read this before trusting a row: every path there is
// checked by output_paths_test.odin to *compile* against Monica_Model and to
// land on a numeric leaf. Only the entries exercised by a fixture
// (tests/diff_outputs.sh) and MONICA's test suites are additionally
// verified to produce the same *value* the C++ does. A row that compiles is
// not a row that is right.
BUILTIN_OUTPUTS_JSONC :: #load("outputs.jsonc", string)

// Not plain paths, deliberately - these are derived values (derived.odin),
// calcs or "missing" rules in outputs.jsonc. A plain path cannot express any
// of them, and faking one would be a silently wrong column:
//
//   Date/DOY/Month/Year/days-since-start
//                 Date's year()/month()/dayOfYear()/toIsoDateString() are
//                 procs, not fields
//   Crop          a string built from the crop params
//   Stage         vc_DevelopmentalStage + 1
//   Count         the literal 1
//   ETa/ETc, Pot_ET, WaterContent, AWC, SOC-X-Y, PASW, Tmax>=40
//                 arithmetic over two or more fields
//   Yield, SecondaryYield, SOC, N, Nmin, NetNmin, Denit, Rh, NH3, Silt,
//   EffRootDep, AbBiomN, YieldN, YieldNc, Protein, GrainN, Nresid, Nstress,
//   PotNup, Ra, LightInterception1/2, ActNupLayer
//                 proc calls
//   OrgBiom, OrgGreenBiom, NPP-Organs, Ra-Organs
//                 guarded by species_params' organ COUNT, not by the array
//                 bound, so an out-of-range organ must read 0.0 even when the
//                 array has an element there
//   OrgN, Co, AOMf, AOMs, SMBf, SMBs, SOMf, SOMs, CBal, SMB-CO2-ER,
//   actammoxrate, actnitrate, actdenitrate
//                 these clamp fromLayer/toLayer to numberOfOrganicLayers()-1
//                 before aggregating, so a range past the organic layers
//                 repeats the last organic layer's value where reflection
//                 would report *missing* -> 0.0. Different numbers, not just
//                 a different route to them.

@(private)
g_builtin_outputs: jx.Value
@(private)
g_builtin_outputs_built: bool

// outputs.jsonc, parsed once: name -> definition (an object). Parsed into the
// process cache (not one request's arena, see tools.process_cache_allocator).
builtin_output_definitions :: proc() -> jx.Value {
	if sync.atomic_load(&g_builtin_outputs_built) {
		return g_builtin_outputs
	}
	sync.guard(&g_output_tables_lock)
	if !g_builtin_outputs_built {
		r := jx.parse(BUILTIN_OUTPUTS_JSONC, "outputs.jsonc", tl.process_cache_allocator())
		// built in and tested: an error here is a broken build
		fmt.assertf(tl.success(r.errs) && jx.is_object(r.result), "outputs.jsonc: %v", r.errs.errors)
		g_builtin_outputs = r.result
		sync.atomic_store(&g_builtin_outputs_built, true)
	}
	return g_builtin_outputs
}

BUILTIN_NAMED_OUTPUTS_JSONC :: #load("outputs-named.jsonc", string)

@(private)
g_builtin_named_outputs: jx.Value
@(private)
g_builtin_named_outputs_built: bool

// outputs-named.jsonc, parsed once: the readable names (crop.lai, ...), next
// to MONICA 3's. No name of one set is a name of the other (a test checks).
builtin_named_output_definitions :: proc() -> jx.Value {
	if sync.atomic_load(&g_builtin_named_outputs_built) {
		return g_builtin_named_outputs
	}
	sync.guard(&g_output_tables_lock)
	if !g_builtin_named_outputs_built {
		r := jx.parse(BUILTIN_NAMED_OUTPUTS_JSONC, "outputs-named.jsonc", tl.process_cache_allocator())
		fmt.assertf(tl.success(r.errs) && jx.is_object(r.result), "outputs-named.jsonc: %v", r.errs.errors)
		g_builtin_named_outputs = r.result
		sync.atomic_store(&g_builtin_named_outputs_built, true)
	}
	return g_builtin_named_outputs
}

// Name sets built in but not on by default: a document takes one with
// "library": {"outputs": {"include": "monica:<name>"}}. "monica3" is
// MONICA 3's names (outputs.jsonc): not definitions copied into the document
// but the switch that makes output_definition look them up
// (set_output_definitions); MONICA 3's files converted take it.
BUILTIN_OUTPUT_SET_PREFIX :: "monica:"
BUILTIN_OUTPUT_SET_NAMES :: "monica:monica3, monica:icasa"
BUILTIN_MONICA3_SET :: "monica3"
BUILTIN_ICASA_OUTPUTS_JSONC :: #load("outputs-icasa.jsonc", string)

// The output shortcuts (output-events.jsonc): name -> an event
// ({"description", "event", "columns"}), for output.events'
// "monica:<name>" (format2.odin).
BUILTIN_OUTPUT_EVENTS_JSONC :: #load("output-events.jsonc", string)

// The shortcut `name`'s event, parsed on each call (into `allocator`).
builtin_output_event :: proc(name: string, allocator := context.allocator) -> (jx.Value, bool) {
	r := jx.parse(BUILTIN_OUTPUT_EVENTS_JSONC, "output-events.jsonc", allocator)
	fmt.assertf(tl.success(r.errs) && jx.is_object(r.result), "output-events.jsonc: %v", r.errs.errors)
	e := jx.get(r.result, name)
	return e, jx.is_object(e)
}

// The shortcuts' names, for messages ("monica:weather, monica:...")
builtin_output_event_names :: proc(allocator := context.allocator) -> string {
	r := jx.parse(BUILTIN_OUTPUT_EVENTS_JSONC, "output-events.jsonc", context.temp_allocator)
	names := make([dynamic]string, context.temp_allocator)
	for m in jx.object_items(r.result) {
		append(&names, strings.concatenate({BUILTIN_OUTPUT_SET_PREFIX, m.key}, context.temp_allocator))
	}
	return strings.join(names[:], ", ", allocator)
}

// The set's definitions (name -> definition), parsed on each call (a
// document's library, in its allocator).
builtin_output_set :: proc(name: string, allocator := context.allocator) -> (jx.Value, bool) {
	text: string
	switch name {
	case "icasa":
		text = BUILTIN_ICASA_OUTPUTS_JSONC
	case:
		return nil, false
	}
	r := jx.parse(text, "outputs-icasa.jsonc", allocator)
	fmt.assertf(tl.success(r.errs) && jx.is_object(r.result), "outputs-icasa.jsonc: %v", r.errs.errors)
	return r.result, true
}

// The built-in names that are a path (not "computed"), as the alias rows they
// were: for the tests and tools.
builtin_alias_entries :: proc(allocator := context.allocator) -> []Alias_Entry {
	out := make([dynamic]Alias_Entry, 0, 160, allocator)
	for m in jx.object_items(builtin_output_definitions()) {
		path := jx.get(m.value, "path")
		if !jx.is_string(path) {
			continue
		}
		a := Alias {
			path  = jx.string_value_of(path),
			round = jx.is_number(jx.get(m.value, "round")) ? jx.int_value_of(jx.get(m.value, "round")) : -1,
			unit  = jx.string_value_of(jx.get(m.value, "unit")),
		}
		if jx.string_value_of(jx.get(m.value, "cast")) == "INT" {
			a.cast_to = .INT
		}
		append(&out, Alias_Entry{m.key, a})
	}
	return out[:]
}


// The model as an `any` for the path engine. Built explicitly rather than by
// letting `model^` coerce: Monica_Model is large, and this makes it obvious
// that no copy happens and that resolve() writes through to the real fields.
@(private)
model_root :: proc(model: ^core.Monica_Model) -> any {
	return any{rawptr(model), typeid_of(core.Monica_Model)}
}

// Compiles `path` onto `oid` at setup time. The plan is heap-allocated in
// `allocator` (the run's arena) because OId is copied by value everywhere.
oid_bind_path :: proc(
	oid: ^OId,
	path: string,
	allocator := context.allocator,
) -> rp.Compile_Error {
	if strings.has_prefix(path, DERIVED_PREFIX) {
		dv, found := derived_value(path)
		if !found {
			return rp.Compile_Error{msg = fmt.tprintf("no derived value %q (monica-run reference lists them)", path[len(DERIVED_PREFIX):])}
		}
		oid.derived = dv
		oid.path = path
		oid.unit = dv.unit
		return rp.Compile_Error{}
	}
	plan, err := rp.compile(typeid_of(core.Monica_Model), path, allocator)
	if rp.failed(err) {
		return err
	}
	p := new(rp.Path_Plan, allocator)
	p^ = plan
	oid.path = p.src
	oid.plan = p
	oid.unit = path_unit(p)
	return rp.Compile_Error{}
}

// The unit of what `plan` reads: the `unit` tag of its last field
// (reflectpath's "Units"), or for a day's climate data
// (climate_data.#last.tavg), whose values are elements of an enumerated array
// rather than fields, the element's from climate.ACD_UNITS.
@(private)
path_unit :: proc(plan: ^rp.Path_Plan) -> string {
	#reverse for s in plan.steps {
		#partial switch s.kind {
		case .FIELD:
			return plan.unit
		case .INDEX:
			if s.key_type == typeid_of(clim.ACD) {
				acd := clim.ACD(s.index + int(min(clim.ACD)))
				if acd >= min(clim.ACD) && acd <= max(clim.ACD) {
					return clim.ACD_UNITS[acd]
				}
			}
		}
	}
	return plan.unit
}

// The daily read of a derived value (derived.odin).
@(private)
derived_oid_value :: proc(model: ^core.Monica_Model, oid: OId, allocator := context.allocator) -> jx.Value {
	dv := oid.derived
	switch dv.kind {
	case .PER_LAYER:
		return get_complex_values(model, oid, nil, oid.round_to_digits, allocator)
	case .PER_ORGAN:
		// one number: the column's organ
		o := oid
		v, ok := 0.0, false
		if oid_is_organ(&o) {
			v, ok = dv.at(model, int(oid.organ))
		}
		return derived_number(v, ok, oid)
	case .TEXT:
		context.allocator = allocator
		s, ok := dv.text(model)
		if !ok && (oid.missing != .ZERO || oid.missing_as_null) {
			return missing_value(oid)
		}
		return jx.s(s, allocator) // missing, 0 (MONICA 3): ""
	case .NUMBER:
	}
	v, ok := dv.number(model)
	return derived_number(v, ok, oid)
}

@(private = "file")
derived_number :: proc(v_: f64, ok: bool, oid: OId) -> jx.Value {
	v := v_
	if !ok {
		if oid.missing != .ZERO || oid.missing_as_null {
			return missing_value(oid)
		}
		v = 0.0
	}
	if oid.cast_to == .INT {
		return jx.i(int(v))
	}
	return jx.f(round_or_not(v, oid.round_to_digits))
}

// The daily read for a reflection-backed oid - the counterpart of
// `ofs[oid.id](model, oid)`.
//
// An open dimension goes through get_complex_values, which is the same
// procedure the layer-based lambdas (Mois/SOC/N) use, so fromLayer/toLayer/
// organ/layerAggOp behave identically on both tiers. Note the asymmetry that
// buys byte-identity: get_complex_values rounds each element of an
// unaggregated range but does NOT round an aggregated one, exactly as the
// C++ does.
resolve_oid_value :: proc(
	model: ^core.Monica_Model,
	oid: OId,
	allocator := context.allocator,
) -> jx.Value {
	if oid.plan.open_step >= 0 {
		v := get_complex_values(model, oid, nil, oid.round_to_digits, allocator)
		if oid.round_aggregate && oid.round_to_digits >= 0 && jx.is_number(v) {
			// aggregated (get_complex_values rounds only the single layers)
			v = jx.f(tl.round(jx.number_value(v), oid.round_to_digits))
		}
		return v
	}

	// A missing value - nil currentCropModule, unset Maybe, absent map key -
	// yields 0.0, matching every legacy lambda's `... ? ... : 0.0` ternary.
	v, ok := rp.resolve_f64(oid.plan, model_root(model))
	if !ok {
		if oid.missing != .ZERO || oid.missing_as_null {
			return missing_value(oid)
		}
		v = 0.0
	}
	if oid.cast_to == .INT {
		return jx.i(int(v))
	}
	return jx.f(round_or_not(v, oid.round_to_digits))
}

// ---------------------------------------------------------------------------
// the tier-agnostic read/write entry points
// ---------------------------------------------------------------------------
//
// Everything that reads or writes an oid goes through these two, so a caller
// never has to know whether the oid is a path, a derived value or a calc:
// store_results, the SetValue workstep, and the primitive-calc expression
// operands all just ask.

// Is there any way to read this oid?
@(require_results)
oid_has_getter :: proc(oid: OId) -> bool {
	if len(oid.calc) > 0 {
		// its operands were checked when the calc was parsed
		base := oid
		base.calc = nil
		return oid_has_getter(base)
	}
	return oid.plan != nil || oid.derived != nil
}

// C++: `ofs[oid.id](monica, oid)`, widened by the path tier.
oid_get_value :: proc(
	model: ^core.Monica_Model,
	oid: OId,
	allocator := context.allocator,
) -> (
	jx.Value,
	bool,
) {
	if len(oid.calc) > 0 {
		return calc_oid_value(model, oid, allocator)
	}
	if oid.derived != nil {
		return derived_oid_value(model, oid, allocator), true
	}
	if oid.plan != nil {
		return resolve_oid_value(model, oid, allocator), true
	}
	return jx.Value{}, false
}

// Is there any way to WRITE this oid?
//
// The path tier is what makes this interesting. Before it, exactly two of the
// C++'s 181 ids had a registered setf (Stage and Mois) - deliberately, but it
// means a model state that no one thought to expose was simply unreachable
// from a SetValue workstep. Any path-backed oid whose leaf is a real,
// writable number now is.
@(require_results)
oid_has_setter :: proc(oid: OId) -> bool {
	if len(oid.calc) > 0 {
		return false // a computed value, not a field
	}
	if oid.plan != nil && rp.is_writable(oid.plan) {
		return true
	}
	return oid.derived != nil && oid.derived.set != nil
}

// C++: `setfs[oid.id](monica, oid, value)`, widened by the path tier.
//
// The path tier is tried FIRST, mirroring the read side's tier order
// (§2.5) so that a name cannot read through one tier and write through the
// other. That is safe for the two ids where both exist: `Mois`' C++ setf is a
// bare assignment to the same field its alias points at, and `Stage` - whose
// setf is *not* a bare assignment - has no alias row at all, because it is in
// the computed tier.
//
// Returns false when nothing was written, which is a real outcome and not
// just an error: a path through a nil `currentCropModule`, or an out-of-range
// layer, resolves to *missing*, and the C++ ternaries this mirrors skip the
// write too.
oid_set_value :: proc(
	model: ^core.Monica_Model,
	oid: OId,
	value: jx.Value,
	allocator := context.allocator,
) -> bool {
	if len(oid.calc) > 0 {
		return false
	}
	if oid.plan != nil && rp.is_writable(oid.plan) {
		if oid.plan.open_step >= 0 {
			// the layer/organ range and the scalar-fills-every-layer rule are
			// set_complex_values', exactly as on the read side
			set_complex_values(model, oid, nil, value, allocator)
			return true
		}
		v, ok := json_to_f64(value)
		if !ok {
			return false
		}
		return rp.write_f64_at(oid.plan, model_root(model), v)
	}
	if oid.derived != nil {
		v, ok := json_to_f64(value)
		return ok && oid.derived.set != nil && oid.derived.set(model, v)
	}
	return false
}

// The value side of a write. Numbers are numbers; a JSON bool is accepted as
// 1/0 so a bool-typed model field can be set the obvious way. Anything else -
// a string, an object, null - is not a write.
@(private)
json_to_f64 :: proc(value: jx.Value) -> (f64, bool) {
	if jx.is_number(value) {
		return jx.number_value(value), true
	}
	if jx.is_bool(value) {
		return jx.bool_value_of(value) ? 1 : 0, true
	}
	return 0, false
}

// The per-index write set_complex_values delegates to for a path-backed oid,
// the counterpart of the resolve_f64 call on the read side.
@(private)
set_plan_value_at :: proc(model: ^core.Monica_Model, oid: OId, i: int, value: jx.Value) {
	v, ok := json_to_f64(value)
	if !ok {
		return
	}
	rp.write_f64_at(oid.plan, model_root(model), v, i)
}

// The value of something that isn't there (oid.missing): 0, a number, NaN
// or null (also whenever oid.missing_as_null).
missing_value :: proc(oid: OId) -> jx.Value {
	if oid.missing_as_null {
		return nil
	}
	switch oid.missing {
	case .ZERO:
		return jx.f(0)
	case .NUMBER:
		return jx.f(oid.missing_number)
	case .NAN:
		return jx.f(math.nan_f64())
	case .LAST:
		return jx.f(0) // no layer to take it from (get_complex_values has them)
	case .NULL:
	}
	return nil
}

// tools.round(v, -1) rounds to TENS (the C++ round_to_digits takes a signed
// digit count and means it), so "do not round" needs its own branch rather
// than a sentinel passed through.
@(private)
round_or_not :: proc(v: f64, digits: int) -> f64 {
	if digits < 0 {
		return v
	}
	return tl.round(v, digits)
}

// Setup-time diagnostics. Reported once, with the offending spec - not once
// per day for 2,500 days.
@(private)
warn_bad_path :: proc(name: string, err: rp.Compile_Error) {
	log.warnf(
		"ignoring output %q - %s%s%s",
		name,
		err.msg,
		err.at == "" ? "" : " at segment ",
		err.at,
	)
}
