// The built-in output names' safety net (outputs.jsonc, docs/CONVENTIONS.md
// §9).
//
// Each of MONICA 3's output names is one definition, mostly a path. The
// failure mode of a path is silent: a typo in a path, or
// a field the Odin port spells differently from the C++, compiles fine and
// then emits 0.0 for every day of every run. Nothing downstream notices.
//
// So: every row is asserted to compile against the real Monica_Model and to
// land on a leaf the CSV writer can print. That is a weaker claim than "this
// column matches the C++" - only the rows exercised by
// tests/diff_outputs.sh get that - but it is the claim that turns a
// mistyped path from a silent zero into a failing test.
package tests

import "core:log"
import "core:slice"
import "core:strings"
import "core:testing"
import mio "../src/monica/io"
import mcore "../src/monica/core"
import rp "../src/support/reflectpath"
import jx "../src/support/jsonx"

@(test)
test_every_alias_compiles :: proc(t: ^testing.T) {
	for e in mio.builtin_alias_entries(context.temp_allocator) {
		if strings.has_prefix(e.alias.path, mio.DERIVED_PREFIX) {
			// derived.odin's table, not a field
			_, found := mio.derived_value(e.alias.path)
			testing.expectf(t, found, "%q -> %q: no such derived value", e.name, e.alias.path)
			continue
		}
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

// Every built-in name gives a column (its path, a derived value or a calc).
@(test)
test_every_builtin_name_resolves :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	for m in jx.object_items(mio.builtin_output_definitions()) {
		oids := mio.parse_output_ids([]jx.Value{jx.s(m.key, context.temp_allocator)}, allocator = context.temp_allocator)
		testing.expectf(t, len(oids) == 1 && mio.oid_has_getter(oids[0]), "%q doesn't resolve", m.key)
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

// The output names the C++ MONICA registered (src/io/build-output.cpp of the
// last C++ version, 3.7.x; "Tra" was registered twice there).
@(private = "file")
CPP_OUTPUT_NAMES := []string{
	"Count", "CM-count", "Date", "days-since-start", "DOY", "Month", "Year", "Crop", "TraDef",
	"PotTraDef", "ActTraDef", "Tra", "TraRed", "Ass", "NDef", "RootNDef", "HeatRed", "FrostRed",
	"OxRed", "TimeUnderAnoxia", "Stage", "TempSum", "VernF", "DaylF", "IncRoot", "IncLeaf",
	"IncShoot", "IncFruit", "RelDev", "LT50", "AbBiom", "OrgBiom", "OrgGreenBiom", "Yield",
	"SecondaryYield", "sumExportedCutBiomass", "exportedCutBiomass", "sumResidueCutBiomass",
	"residueCutBiomass", "optCarbonExportedResidues", "optCarbonReturnedResidues",
	"humusBalanceCarryOver", "GroPhot", "NetPhot", "MaintR", "GrowthR", "StomRes", "Height", "LAI",
	"RootDep", "EffRootDep", "TotBiomN", "AbBiomN", "SumNUp", "ActNup", "RootWaUptak", "PotNup",
	"NFixed", "Target", "CritN", "AbBiomNc", "Nstress", "YieldNc", "YieldN", "Protein", "NPP",
	"NPP-Organs", "GPP", "LightInterception1", "LightInterception2", "Ra", "Ra-Organs", "Mois",
	"ActNupLayer", "Irrig", "Infilt", "Surface", "RunOff", "SnowD", "FrostD", "ThawD", "PASW",
	"SurfTemp", "STemp", "Act_Ev", "Pot_ET", "Evaporated_from_surface", "Act_ET", "Act_ET2", "ET0",
	"Kc", "Kcb", "Ke", "AtmCO2", "AtmO3", "Groundw", "Recharge", "NLeach", "NO3", "Carb", "NH4",
	"NO2", "SOC", "SOC-X-Y", "OrgN", "AOMf", "AOMs", "SMBf", "SMBs", "SOMf", "SOMs", "CBal",
	"Nmin", "NetNmin", "Denit", "N2O", "N2Onit", "N2Odenit", "SoilpH", "NEP", "NEE", "Rh", "Tmin",
	"Tavg", "Tmax", "Tmax>=40", "Precip", "Wind", "Globrad", "Relhumid", "Sunhours", "BedGrad",
	"N", "Co", "NH3", "NFert", "SumNFert", "NOrgFert", "SumNOrgFert", "WaterContent", "AWC",
	"CapillaryRise", "PercolationRate", "SMB-CO2-ER", "Evapotranspiration",
	"Evaporation_from_intercept", "Evaporation", "ETa/ETc", "Act_Trans", "Transpiration", "GrainN",
	"Fc", "Pwp", "Sat", "guenther-isoprene-emission", "guenther-monoterpene-emission",
	"jjv-isoprene-emission", "jjv-monoterpene-emission", "Nresid", "Sand", "Clay", "Silt", "Stone",
	"pH", "O3-short-damage", "O3-long-damage", "O3-WS-gs-reduction", "O3-total-uptake", "NO3conv",
	"NO3disp", "noOfAOMPools", "CN_Ratio_AOM_Fast", "AOM_Fast", "AOM_Slow", "rootNConcentration",
	"actammoxrate", "actnitrate", "actdenitrate", "rootDensity", "rootingZone", "WaterFlux",
	"net_radiation",
}

// An alias's key is the output name a sim.json asks for, so it must stay the
// C++'s registered name - only its *path* follows Odin renames. A bulk
// snake_case rename once rewrote three keys along with their paths
// (humusBalanceCarryOver -> humus_balance_carry_over), silently breaking
// those outputs for every existing sim.json; test_every_alias_compiles can't
// see that, since the paths still compiled.
@(test)
test_every_alias_is_a_cpp_output_name :: proc(t: ^testing.T) {
	for e in mio.builtin_alias_entries(context.temp_allocator) {
		if slice.contains(ODIN_ONLY_ALIASES, e.name) {
			continue
		}
		testing.expectf(
			t,
			slice.contains(CPP_OUTPUT_NAMES, e.name),
			"alias %q is not an output name of the C++ MONICA",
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

// The readable names (outputs-named.jsonc): each gives a column, its path
// compiles to a number, and no name is also one of MONICA 3's.
@(test)
test_every_named_output_resolves :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	context.logger = log.nil_logger() // the per-layer ones warn: no layers given
	old := mio.builtin_output_definitions()
	n := 0
	for m in jx.object_items(mio.builtin_named_output_definitions()) {
		n += 1
		testing.expectf(t, !jx.is_object(jx.get(old, m.key)), "%q is a MONICA 3 name too", m.key)
		testing.expectf(t, jx.is_string(jx.get(m.value, "description")), "%q has no description", m.key)
		testing.expectf(t, !jx.is_number(jx.get(m.value, "round")), "%q rounds (the readable names don't)", m.key)
		oids := mio.parse_output_ids([]jx.Value{jx.s(m.key, context.temp_allocator)}, allocator = context.temp_allocator)
		testing.expectf(t, len(oids) == 1 && mio.oid_has_getter(oids[0]), "%q doesn't resolve", m.key)
		path := jx.string_value_of(jx.get(m.value, "path"))
		if strings.has_prefix(path, mio.DERIVED_PREFIX) {
			_, found := mio.derived_value(path)
			testing.expectf(t, found, "%q -> %q: no such derived value", m.key, path)
			continue
		}
		plan, err := rp.compile(typeid_of(mcore.Monica_Model), path, context.temp_allocator)
		if testing.expectf(t, !rp.failed(err), "%q -> %q: %s (at %q)", m.key, path, err.msg, err.at) {
			testing.expectf(t, rp.leaf_is_numeric(&plan), "%q -> %q: not a number", m.key, path)
		}
	}
	testing.expectf(t, n > 150, "outputs-named.jsonc has %d names", n)
}

// The ICASA codes (outputs-icasa.jsonc, "include": "monica:icasa"): each
// resolves, through the readable names, when a document includes the set.
@(test)
test_icasa_output_set_resolves :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	context.logger = log.nil_logger()
	set, found := mio.builtin_output_set("icasa", context.temp_allocator)
	if !testing.expect(t, found) {
		return
	}
	_, unknown := mio.builtin_output_set("dssat", context.temp_allocator)
	testing.expect(t, !unknown)
	mio.set_output_definitions(set)
	defer mio.set_output_definitions(nil)
	n := 0
	for m in jx.object_items(set) {
		n += 1
		testing.expectf(t, mio.output_definition_problem(m.value) == "", "%q: %s", m.key, mio.output_definition_problem(m.value))
		oids := mio.parse_output_ids([]jx.Value{jx.s(m.key, context.temp_allocator)}, allocator = context.temp_allocator)
		testing.expectf(t, len(oids) == 1 && mio.oid_has_getter(oids[0]), "%q doesn't resolve", m.key)
	}
	testing.expectf(t, n > 40, "outputs-icasa.jsonc has %d codes", n)
}

// [n] is layer n alone, like n and [n, n] (issue #10: [n] left the to-layer
// unset, so a SetValue set nothing and an output column stayed empty)
@(test)
test_output_single_layer_list :: proc(t: ^testing.T) {
	lock_output_tables()
	defer unlock_output_tables()
	jr := jx.parse_json_string(`[["Mois", [3]], ["Mois", 3], ["Mois", [3, 3]]]`, context.temp_allocator)
	oids := mio.parse_output_ids(jx.array_items(jr.result), allocator = context.temp_allocator)
	if !testing.expectf(t, len(oids) == 3, "3 valid, got %d", len(oids)) {
		return
	}
	for oid in oids {
		testing.expect(t, oid.from_layer == 2 && oid.to_layer == 2)
	}
}
