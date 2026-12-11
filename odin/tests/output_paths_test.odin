// The alias table's safety net (plan-reflective-outputs.md §5).
//
// The reflection tier restores ~125 legacy output names for the cost of one
// table row each. The failure mode that buys is silent: a typo in a path, or
// a field the Odin port spells differently from the C++, compiles fine and
// then emits 0.0 for every day of every run. Nothing downstream notices.
//
// So: every row is asserted to compile against the real Monica_Model and to
// land on a leaf the CSV writer can print. That is a weaker claim than "this
// column matches the C++" - only the rows exercised by
// odin/tests/diff_outputs.sh get that - but it is the claim that turns a
// mistyped path from a silent zero into a failing test.
package tests

import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import mio "../monica/io"
import mcore "../monica/core"
import rp "../support/reflectpath"
import jx "../support/jsonx"

@(test)
test_every_alias_compiles :: proc(t: ^testing.T) {
	for e in mio.builtin_alias_entries(context.temp_allocator) {
		plan, err := rp.compile(
			typeid_of(mcore.Monica_Model),
			e.alias.path,
			context.temp_allocator,
		)
		if !testing.expectf(
			t,
			!rp.failed(err),
			"alias %q -> %q: %s (at %q)",
			e.name,
			e.alias.path,
			err.msg,
			err.at,
		) {
			continue
		}
		testing.expectf(
			t,
			rp.leaf_is_numeric(&plan),
			"alias %q -> %q: leaf is %v, which the CSV writer cannot print as a number",
			e.name,
			e.alias.path,
			plan.leaf,
		)
	}
}

// A layer-based alias must leave exactly one dimension open, because that
// dimension is what OId.fromLayer/toLayer/organ drives. An alias that acquired
// a stray index (or lost one) would silently stop responding to ["Mois",[1,3]].
@(test)
test_layer_aliases_have_one_open_dimension :: proc(t: ^testing.T) {
	// paths whose open dimension the fixture actually exercises
	layered := []string{"Mois", "Fc", "Pwp", "Sat", "Sand", "Clay", "pH", "STemp", "AOM_Fast"}
	for name in layered {
		e, found := find_alias(name)
		if !testing.expectf(t, found, "alias %q went missing from the table", name) {
			continue
		}
		plan, err := rp.compile(typeid_of(mcore.Monica_Model), e.path, context.temp_allocator)
		testing.expectf(t, !rp.failed(err), "%q: %s", name, err.msg)
		testing.expectf(t, plan.open_step >= 0, "%q -> %q has no open dimension", name, e.path)
	}

	// ... and a scalar alias must not have one, or get_complex_values would
	// wrap it in a one-element array and change the column's shape
	for name in ([]string{"Kc", "Irrig", "LAI", "Tavg", "AbBiom"}) {
		e, found := find_alias(name)
		if !testing.expectf(t, found, "alias %q went missing from the table", name) {
			continue
		}
		plan, err := rp.compile(typeid_of(mcore.Monica_Model), e.path, context.temp_allocator)
		testing.expectf(t, !rp.failed(err), "%q: %s", name, err.msg)
		testing.expectf(t, plan.open_step < 0, "%q -> %q is unexpectedly open", name, e.path)
	}
}

// The table is keyed by name at runtime, so a duplicate row is a silently
// dropped alias.
@(test)
test_alias_names_are_unique :: proc(t: ^testing.T) {
	seen := make(map[string]bool, 256, context.temp_allocator)
	for e in mio.builtin_alias_entries(context.temp_allocator) {
		testing.expectf(t, !seen[e.name], "duplicate alias row for %q", e.name)
		seen[e.name] = true
	}
}

// Tier 1 outranks tier 2, so an alias that shadows a *computed* id would
// replace a correct value with a plausible wrong one. The ids build_output.odin
// keeps as lambdas because they are computed must not appear in the table.
@(test)
test_no_alias_shadows_a_computed_id :: proc(t: ^testing.T) {
	computed := []string{"Date", "Year", "Crop", "Stage", "OrgBiom", "Yield", "SOC", "N", "ETa/ETc"}
	for name in computed {
		_, found := find_alias(name)
		testing.expectf(
			t,
			!found,
			"%q is computed (a proc call, arithmetic or an organ-count guard) but has an alias row, which now outranks its lambda",
			name,
		)
	}
}

@(private = "file")
find_alias :: proc(name: string) -> (mio.Alias, bool) {
	for e in mio.builtin_alias_entries(context.temp_allocator) {
		if e.name == name {
			return e.alias, true
		}
	}
	return {}, false
}

_ :: strings

// Names the Odin MONICA added (not in the C++), on purpose:
@(private = "file")
ODIN_ONLY_ALIASES := []string{"RootingDepth"}

// An alias's key is the output name a sim.json asks for, so it must stay the
// C++'s registered name - only its *path* follows Odin renames. A bulk
// snake_case rename once rewrote three keys along with their paths
// (humusBalanceCarryOver -> humus_balance_carry_over), silently breaking
// those outputs for every existing sim.json; test_every_alias_compiles can't
// see that, since the paths still compiled. Reads the C++ from the repo root,
// where `odin test` runs (see tools/odinw.py).
@(test)
test_every_alias_is_a_cpp_output_name :: proc(t: ^testing.T) {
	data, err := os.read_entire_file("src/io/build-output.cpp", context.temp_allocator)
	if !testing.expectf(t, err == nil, "can't read src/io/build-output.cpp: %v", err) {
		return
	}
	cpp := string(data)
	for e in mio.builtin_alias_entries(context.temp_allocator) {
		if slice.contains(ODIN_ONLY_ALIASES, e.name) {
			continue
		}
		needle := strings.concatenate({"id++, \"", e.name, "\""}, context.temp_allocator)
		testing.expectf(
			t,
			strings.contains(cpp, needle),
			"alias %q is not an output name registered in src/io/build-output.cpp",
			e.name,
		)
	}
}

// A depth range ({"depth": [from, to, op]}) in m or with a length unit; its
// op must aggregate (not NONE); anything else in the object is refused.
@(test)
test_output_depth_range :: proc(t: ^testing.T) {
	lock_output_tables()
	defer unlock_output_tables()
	jr := jx.parse_json_string(
		`[["Mois", {"depth": [0, 0.3]}], ["NO3", {"depth": [[10, "cm"], [0.5, "m"], "SUM"]}],
		  {"path": "soil_column.layers.temperature", "layers": {"depth": [0, 1, "MAX"]}},
		  ["Mois", {"depth": [0.3, 0.3]}], ["Mois", {"depth": [0, 0.3, "NONE"]}],
		  ["Mois", {"dept": [0, 1]}], ["Mois", {"depth": [0, [1, "kg"]]}]]`,
		context.temp_allocator,
	)
	oids := mio.parse_output_ids(jx.array_items(jr.result), allocator = context.temp_allocator)
	if !testing.expectf(t, len(oids) == 3, "3 of the 7 are valid, got %d", len(oids)) {
		return
	}
	testing.expect(t, oids[0].from_depth == 0 && oids[0].to_depth == 0.3 && oids[0].layer_agg_op == .AVG)
	testing.expect(t, abs(oids[1].from_depth - 0.1) < 1e-12 && oids[1].to_depth == 0.5 && oids[1].layer_agg_op == .SUM)
	testing.expect(t, oids[2].to_depth == 1 && oids[2].layer_agg_op == .MAX)
}

// INT integrates over layers or a depth (value x thickness): the column's
// unit times m; not over time, not over organs.
@(test)
test_output_int_op :: proc(t: ^testing.T) {
	lock_output_tables()
	defer unlock_output_tables()
	jr := jx.parse_json_string(
		`[["NO3", [1, 3, "INT"]], ["Mois", {"depth": [0, 0.3, "INT"]}],
		  ["Precip", "INT"], ["OrgBiom", ["Root", "INT"]]]`,
		context.temp_allocator,
	)
	oids := mio.parse_output_ids(jx.array_items(jr.result), allocator = context.temp_allocator)
	if !testing.expectf(t, len(oids) == 2, "2 of the 4 are valid, got %d", len(oids)) {
		return
	}
	testing.expectf(t, oids[0].layer_agg_op == .INT && oids[0].unit == "kgN m-2", "NO3: %v [%s]", oids[0].layer_agg_op, oids[0].unit)
	testing.expectf(t, oids[1].layer_agg_op == .INT && oids[1].unit == "m", "Mois: %v [%s]", oids[1].layer_agg_op, oids[1].unit)
}

// outputs.jsonc has every name of the procedures (as "computed", or with a
// path where it is one), and its computed names are the procedures'.
@(test)
test_builtin_outputs_cover_the_procedures :: proc(t: ^testing.T) {
	lock_output_tables() // other tests tear the procedures' table down
	defer unlock_output_tables()
	defs := mio.builtin_output_definitions()
	for name in mio.build_output_table().name2metadata {
		testing.expectf(t, jx.is_object(jx.get(defs, name)), "%q is computed but not in outputs.jsonc", name)
	}
	for m in jx.object_items(defs) {
		if jx.bool_value_of(jx.get(m.value, "computed")) {
			_, known := mio.build_output_table().name2metadata[m.key]
			testing.expectf(t, known, "outputs.jsonc: %q is \"computed\", but no procedure computes it", m.key)
		}
	}
}
