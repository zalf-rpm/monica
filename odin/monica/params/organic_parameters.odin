// Tranche 3a of the src/core/monica-parameters.{h,cpp} port:
// YieldComponent, AutomaticHarvestParameters, NMinCropParameters,
// OrganicMatterParameters, OrganicFertilizerParameters, CropResidueParameters.
package params

import jx "../../support/jsonx"
import "../names"
import tl "../../support/tools"

// ---------------------------------------------------------------------------
// YieldComponent
// ---------------------------------------------------------------------------

// C++: struct monica::YieldComponent
Yield_Component :: struct {
	organ_id:           int `unit:"" unit_guess:"high"`,
	share:              f64 `unit:"0-1" unit_guess:"high"`,
	dry_matter_content: f64 `unit:"kgDM kgFM-1" unit_guess:"high"`,
}

// C++ default: organId{-1}
make_yield_component :: proc() -> Yield_Component {
	return Yield_Component{organ_id = -1}
}

// C++: Errors yieldcomponent::merge(YieldComponent*, Json)
//
// Note: unlike every other merge in this file, this one does NOT call
// defaultMerge, and it always returns an empty Errors.
yield_component_merge :: proc(yc: ^Yield_Component, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Yield_Component, j)
	jx.set_int_value(&yc.organ_id, j, "organ_id")
	jx.set_double_value(&yc.share, j, "share")
	jx.set_double_value(&yc.dry_matter_content, j, "dry_matter_content")

	res: tl.Errors
	return res
}

// C++: json11::Json yieldcomponent::to_json(const YieldComponent*)
yield_component_to_json :: proc(yc: ^Yield_Component, a: Allocator) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("YieldComponent")},
		{"organId", jx.i(yc.organ_id)},
		{"yieldPercentage", jx.f(yc.share)},
		{"yieldDryMatter", jx.f(yc.dry_matter_content)},
	)
}

// ---------------------------------------------------------------------------
// AutomaticHarvestParameters
// ---------------------------------------------------------------------------

// C++: enum AutomaticHarvestParameters::HarvestTime
Harvest_Time :: enum {
	maturity = 0, // crop is harvested when maturity is reached
	unknown  = 1, // default error value
}

// C++: struct monica::AutomaticHarvestParameters
Automatic_Harvest_Parameters :: struct {
	harvest_time:       Harvest_Time,
	latest_harvest_doy: int `unit:"" unit_guess:"high"`,
}

// C++ defaults: _harvestTime{unknown}, _latestHarvestDOY{-1}
make_automatic_harvest_parameters :: proc() -> Automatic_Harvest_Parameters {
	return Automatic_Harvest_Parameters{harvest_time = .unknown, latest_harvest_doy = -1}
}

// C++: Errors automaticharvestparameters::merge(...)
//
// harvestTime is only assigned when the key yields a value > -1, so an absent
// key leaves the default in place.
automatic_harvest_parameters_merge :: proc(
	ahp: ^Automatic_Harvest_Parameters,
	j: jx.Value,
) -> tl.Errors {
	res := default_merge(ahp, j, automatic_harvest_parameters_merge)

	ht := -1
	jx.set_int_value(&ht, j, "harvestTime")
	if ht > -1 {
		ahp.harvest_time = Harvest_Time(ht)
	}
	jx.set_int_value(&ahp.latest_harvest_doy, j, "latestHarvestDOY")

	return res
}

// C++: json11::Json automaticharvestparameters::to_json(...)
//
// NOTE(c++-quirk): the emitted key is "latestHavestDOY" - missing the 'r' -
// while merge reads "latestHarvestDOY". A to_json/merge round trip therefore
// silently loses the value. Reproduced; do not "fix" the spelling.
// Note also that this to_json emits no "type" key, unlike its neighbours.
automatic_harvest_parameters_to_json :: proc(
	ahp: ^Automatic_Harvest_Parameters,
	a: Allocator,
) -> jx.Value {
	return jx.obj(
		a,
		{"harvestTime", jx.i(int(ahp.harvest_time))},
		{"latestHavestDOY", jx.i(ahp.latest_harvest_doy)},
	)
}

// ---------------------------------------------------------------------------
// NMinCropParameters
// ---------------------------------------------------------------------------

// C++: struct monica::NMinCropParameters
NMin_Crop_Parameters :: struct {
	sampling_depth: f64 `unit:"m" unit_guess:"high"`,
	n_target:       f64 `unit:"kgN ha-1" unit_guess:"high"`,
	n_target30:     f64 `unit:"kgN ha-1" unit_guess:"high"`,
}

// C++: Errors nmincropparameters::merge(...)
nmin_crop_parameters_merge :: proc(ncp: ^NMin_Crop_Parameters, j: jx.Value) -> tl.Errors {
	res := default_merge(ncp, j, nmin_crop_parameters_merge)

	jx.set_double_value(&ncp.sampling_depth, j, "samplingDepth")
	jx.set_double_value(&ncp.n_target, j, "nTarget")
	jx.set_double_value(&ncp.n_target30, j, "nTarget30")

	return res
}

// C++: json11::Json nmincropparameters::to_json(...)
nmin_crop_parameters_to_json :: proc(ncp: ^NMin_Crop_Parameters, a: Allocator) -> jx.Value {
	return jx.obj(
		a,
		{"type", jx.sl("NMinCropParameters")},
		{"samplingDepth", jx.f(ncp.sampling_depth)},
		{"nTarget", jx.f(ncp.n_target)},
		{"nTarget30", jx.f(ncp.n_target30)},
	)
}

// ---------------------------------------------------------------------------
// OrganicMatterParameters
// ---------------------------------------------------------------------------

// C++: struct monica::OrganicMatterParameters
Organic_Matter_Parameters :: struct {
	aom_dry_matter_content:                f64 `unit:"kgDM kgFM-1"`,
	aom_nh4_content:                       f64 `unit:"kgN kgDM-1"`,
	aom_no3_content:                       f64 `unit:"kgN kgDM-1"`,
	aom_urea_content:                      f64 `unit:"kgN kgDM-1"`,
	organic_carbon_content:                f64 `unit:"kgC kgDM-1"`,
	aom_slow_decomposition_coeff_standard: f64 `unit:"d-1"`,
	aom_fast_decomposition_coeff_standard: f64 `unit:"d-1"`,
	part_aom_to_aom_slow:                  f64 `unit:"kg kg-1"`,
	part_aom_to_aom_fast:                  f64 `unit:"kg kg-1"`,
	cn_ratio_aom_slow:                     f64 `unit:"1" unit_guess:"high"`,
	cn_ratio_aom_fast:                     f64 `unit:"1" unit_guess:"high"`,
	part_aom_slow_to_smb_slow:             f64 `unit:"kg kg-1"`,
	part_aom_slow_to_smb_fast:             f64 `unit:"kg kg-1"`,
	n_concentration:                       f64 `unit:"kgN kgDM-1"`,
}
// all C++ defaults are 0.0, so the Odin zero value matches

// C++: Errors organicmatterparameters::merge(OrganicMatterParameters*, Json)
organic_matter_parameters_merge :: proc(
	omp: ^Organic_Matter_Parameters,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.Organic_Fertilizer, j)
	res := default_merge(omp, j, organic_matter_parameters_merge)

	jx.set_double_value(&omp.aom_dry_matter_content, j, "aom_dry_matter_content")
	jx.set_double_value(&omp.aom_nh4_content, j, "aom_nh4_content")
	jx.set_double_value(&omp.aom_no3_content, j, "aom_no3_content")
	jx.set_double_value(&omp.aom_urea_content, j, "aom_urea_content")
	jx.set_double_value(&omp.aom_slow_decomposition_coeff_standard, j, "aom_slow_decomposition_coeff_standard")
	jx.set_double_value(&omp.aom_fast_decomposition_coeff_standard, j, "aom_fast_decomposition_coeff_standard")
	jx.set_double_value(&omp.part_aom_to_aom_slow, j, "part_aom_to_aom_slow")
	jx.set_double_value(&omp.part_aom_to_aom_fast, j, "part_aom_to_aom_fast")
	jx.set_double_value(&omp.cn_ratio_aom_slow, j, "cn_ratio_aom_slow")
	jx.set_double_value(&omp.cn_ratio_aom_fast, j, "cn_ratio_aom_fast")
	jx.set_double_value(&omp.part_aom_slow_to_smb_slow, j, "part_aom_slow_to_smb_slow")
	jx.set_double_value(&omp.part_aom_slow_to_smb_fast, j, "part_aom_slow_to_smb_fast")
	jx.set_double_value(&omp.n_concentration, j, "n_concentration")
	jx.set_double_value(&omp.organic_carbon_content, j, "organic_carbon_content")

	return res
}

// C++: json11::Json organicmatterparameters::to_json(const OrganicMatterParameters*)
//
// NOTE(c++-quirk): the C++ initialiser list contains the key "AOM_NO3Content"
// TWICE. The second entry carries the description "Carbamide content in added
// organic matter" and was clearly meant to be "AOM_CarbamidContent", but it
// repeats both the key and the value (aom_no3_content). Because
// json11::Json::object is a std::map and map's initializer-list constructor
// inserts rather than assigns, the FIRST entry wins - so the duplicate is
// silently dropped and aom_carbamid_content is never emitted at all.
//
// Reproduced exactly: only one AOM_NO3Content entry, with the "Nitrate content"
// description, and no AOM_CarbamidContent key. Note this makes to_json lossy -
// a to_json/merge round trip zeroes aom_carbamid_content.
organic_matter_parameters_to_json_object :: proc(
	omp: ^Organic_Matter_Parameters,
	a: Allocator,
) -> jx.Object {
	vud :: proc(v: f64, unit, desc: string, a: Allocator) -> jx.Value {
		return jx.arr(a, jx.f(v), jx.sl(unit), jx.sl(desc))
	}

	o := jx.obj(
	a,
	{"type", jx.sl("OrganicMatterParameters")},
	{
		"AOM_DryMatterContent",
		vud(
			omp.aom_dry_matter_content,
			"kg DM kg FM-1",
			"Dry matter content of added organic matter",
			a,
		),
	},
	{
		"AOM_NH4Content",
		vud(omp.aom_nh4_content, "kg N kg DM-1", "Ammonium content in added organic matter", a),
	},
	// the surviving one of the two duplicate AOM_NO3Content entries
	{
		"AOM_NO3Content",
		vud(omp.aom_no3_content, "kg N kg DM-1", "Nitrate content in added organic matter", a),
	},
	{
		"AOM_SlowDecCoeffStandard",
		vud(
			omp.aom_slow_decomposition_coeff_standard,
			"d-1",
			"Decomposition rate coefficient of slow AOM at standard conditions",
			a,
		),
	},
	{
		"AOM_FastDecCoeffStandard",
		vud(
			omp.aom_fast_decomposition_coeff_standard,
			"d-1",
			"Decomposition rate coefficient of fast AOM at standard conditions",
			a,
		),
	},
	{
		"PartAOM_to_AOM_Slow",
		vud(
			omp.part_aom_to_aom_slow,
			"kg kg-1",
			"Part of AOM that is assigned to the slowly decomposing pool",
			a,
		),
	},
	{
		"PartAOM_to_AOM_Fast",
		vud(
			omp.part_aom_to_aom_fast,
			"kg kg-1",
			"Part of AOM that is assigned to the rapidly decomposing pool",
			a,
		),
	},
	{
		"CN_Ratio_AOM_Slow",
		vud(omp.cn_ratio_aom_slow, "", "C to N ratio of the slowly decomposing AOM pool", a),
	},
	{
		"CN_Ratio_AOM_Fast",
		vud(omp.cn_ratio_aom_fast, "", "C to N ratio of the rapidly decomposing AOM pool", a),
	},
	{
		"PartAOM_Slow_to_SMB_Slow",
		vud(
			omp.part_aom_slow_to_smb_slow,
			"kg kg-1",
			"Part of AOM slow consumed by slow soil microbial biomass",
			a,
		),
	},
	{
		"PartAOM_Slow_to_SMB_Fast",
		vud(
			omp.part_aom_slow_to_smb_fast,
			"kg kg-1",
			"Part of AOM slow consumed by fast soil microbial biomass",
			a,
		),
	},
	{
		"NConcentration",
		vud(omp.n_concentration, "kg N kg DM-1", "Nitrogen content in added organic matter", a),
	},
	{
		"CorgContent",
		vud(omp.organic_carbon_content, "kg C kg DM-1", "Carbon content in added organic matter", a),
	},
	)
	return o.(jx.Object)
}

organic_matter_parameters_to_json :: proc(
	omp: ^Organic_Matter_Parameters,
	a: Allocator,
) -> jx.Value {
	return jx.Value(organic_matter_parameters_to_json_object(omp, a))
}

// ---------------------------------------------------------------------------
// OrganicFertilizerParameters
// ---------------------------------------------------------------------------

// C++: struct monica::OrganicFertilizerParameters : public OrganicMatterParameters
Organic_Fertilizer_Parameters :: struct {
	using base: Organic_Matter_Parameters,
	id:         string,
	name:       string,
}

// C++: Errors organicfertilizerparameters::merge(...)
organic_fertilizer_parameters_merge :: proc(
	ofp: ^Organic_Fertilizer_Parameters,
	j: jx.Value,
) -> tl.Errors {
	j := names.to_new(.Organic_Fertilizer, j)
	res := default_merge(ofp, j, organic_fertilizer_parameters_merge)

	tl.append_errors(&res, organic_matter_parameters_merge(&ofp.base, j))

	jx.set_string_value(&ofp.id, j, "id")
	jx.set_string_value(&ofp.name, j, "name")

	return res
}

// C++: json11::Json organicfertilizerparameters::to_json(...)
//
// The C++ takes the base object_items() and overwrites "type", then adds id/name.
organic_fertilizer_parameters_to_json :: proc(
	ofp: ^Organic_Fertilizer_Parameters,
	a: Allocator,
) -> jx.Value {
	o := organic_matter_parameters_to_json_object(&ofp.base, a)
	jx.obj_set(&o, "type", jx.sl("OrganicFertilizerParameters"), a)
	jx.obj_set(&o, "id", jx.s(ofp.id, a), a)
	jx.obj_set(&o, "name", jx.s(ofp.name, a), a)
	return jx.Value(o)
}

// ---------------------------------------------------------------------------
// CropResidueParameters
// ---------------------------------------------------------------------------

// C++: struct monica::CropResidueParameters : public OrganicMatterParameters
Crop_Residue_Parameters :: struct {
	using base:   Organic_Matter_Parameters,
	species:      string,
	residue_type: string,
}

// C++: Errors cropresidueparameters::merge(...)
crop_residue_parameters_merge :: proc(crp: ^Crop_Residue_Parameters, j: jx.Value) -> tl.Errors {
	j := names.to_new(.Crop_Residue, j)
	res := default_merge(crp, j, crop_residue_parameters_merge)

	tl.append_errors(&res, organic_matter_parameters_merge(&crp.base, j))
	jx.set_string_value(&crp.species, j, "species")
	jx.set_string_value(&crp.residue_type, j, "residue_type")

	return res
}

// C++: json11::Json cropresidueparameters::to_json(...)
crop_residue_parameters_to_json :: proc(crp: ^Crop_Residue_Parameters, a: Allocator) -> jx.Value {
	o := organic_matter_parameters_to_json_object(&crp.base, a)
	jx.obj_set(&o, "type", jx.sl("CropResidueParameters"), a)
	jx.obj_set(&o, "species", jx.s(crp.species, a), a)
	jx.obj_set(&o, "residueType", jx.s(crp.residue_type, a), a)
	return jx.Value(o)
}
