// Organic matter added to the soil (organic fertiliser, crop residues, dead
// roots, cuttings): moved from soilorganic.cpp's addOrganicMatter
// (plan-code-structure.md B3, architecture.md section 7). The worksteps and
// the crop add through soil_organic_add_organic_matter(_amount); it changes
// the soil column's layers (urea, NH4, NO3, SOM fast, the AOM pools) and
// records the day's inputs for soil organic, which reads and resets them.
package soil

import tl "../../../support/tools"
import p "../../params"
import "../../soil_params"
import "../shared"

// The organic matter added today, embedded in Soil_Organic as `using
// additions`; soil_organic_mit reads the inputs, soil_organic_finish resets them.
Soil_Organic_Additions :: struct {
	aom_fast_input:       [dynamic]f64 `unit:"kgC m-3"`,
	aom_slow_input:       [dynamic]f64 `unit:"kgC m-3"`,
	som_fast_input:       [dynamic]f64 `unit:"kgC m-3"`,
	added_organic_matter: bool,
	// True if organic fertilizer has been added with a following
	// incorporation. Automatically set to false if carbamid amount falls
	// below 0.001.
	incorporation:        bool,
}

// C++: void monica::soilorganic::addOrganicMatter(SoilOrganic*, const
//        OrganicMatterParameters&, const map<size_t,double>&, double)
//
// layer2addedOrganicMatterAmount is iterated in ascending key order to match
// C++ std::map's sorted iteration (Odin map iteration order is unspecified).
add_organic_matter :: proc(
	add: ^Soil_Organic_Additions,
	sc: ^shared.Soil_Column,
	aom_fast_max_c_to_n: f64,
	params: ^p.Organic_Matter_Parameters,
	layer_to_added_organic_matter_amount: map[int]f64,
	added_organic_matter_n_concentration: f64 = 0,
	allocator := context.allocator,
) {
	nools := sc.number_of_organic_layers
	layer_thickness := sc.layers[0].thickness

	are_crop_residue_params := int(params.cn_ratio_aom_fast * 10000.0) == 0

	calc_cn_ratio_aom_fast_and_added_corg_amount :: proc(
		params: ^p.Organic_Matter_Parameters,
		aom_fast_max_c_to_n: f64,
		layer_thickness: f64,
		added_organic_matter_amount, added_organic_matter_n_concentration: f64,
	) -> (
		cn_ratio_aom_fast: f64,
		added_corg_amount: f64,
		added_norg_amount: f64,
	) {
		added_corg_amount =
			(params.organic_carbon_content <= 0.0 ? soil_params.AOM_TO_C : params.organic_carbon_content) *
			added_organic_matter_amount *
			params.aom_dry_matter_content /
			10000.0 /
			layer_thickness

		added_norg_amount =
			added_organic_matter_n_concentration <= 0.0 ? 0.01 : (added_organic_matter_amount * params.aom_dry_matter_content * added_organic_matter_n_concentration / 10000.0 / layer_thickness)

		n_for_aom_slow :=
			added_corg_amount * params.part_aom_to_aom_slow / params.cn_ratio_aom_slow
		if n_for_aom_slow < added_norg_amount {
			n_for_aom_fast := added_norg_amount - n_for_aom_slow
			cn_ratio_aom_fast = added_corg_amount * params.part_aom_to_aom_fast / n_for_aom_fast
		} else {
			cn_ratio_aom_fast = aom_fast_max_c_to_n
		}

		cn_ratio_aom_fast = min(cn_ratio_aom_fast, aom_fast_max_c_to_n)
		return
	}

	rounded_aom_slow_dec_coeff_standard := tl.round_shifted_int(
		params.aom_slow_decomposition_coeff_standard,
		4,
	)
	rounded_aom_fast_dec_coeff_standard := tl.round_shifted_int(
		params.aom_fast_decomposition_coeff_standard,
		4,
	)
	rounded_part_aom_slow_to_smb_slow := tl.round_shifted_int(params.part_aom_slow_to_smb_slow, 4)
	rounded_part_aom_slow_to_smb_fast := tl.round_shifted_int(params.part_aom_slow_to_smb_fast, 4)
	rounded_cn_ratio_aom_slow := tl.round_shifted_int(params.cn_ratio_aom_slow, 4)

	are_same_aom_props_as_om_params :: proc(
		props: ^shared.Aom_Properties,
		rounded_aom_slow_dec_coeff_standard,
		rounded_aom_fast_dec_coeff_standard,
		rounded_part_aom_slow_to_smb_slow,
		rounded_part_aom_slow_to_smb_fast,
		rounded_cn_ratio_aom_slow: int,
	) -> bool {
		return(
			tl.round_shifted_int(props.aom_slow_decomposition_coeff_standard, 4) ==
				rounded_aom_slow_dec_coeff_standard &&
			tl.round_shifted_int(props.aom_fast_decomposition_coeff_standard, 4) ==
				rounded_aom_fast_dec_coeff_standard &&
			tl.round_shifted_int(props.part_aom_slow_to_smb_slow, 4) ==
				rounded_part_aom_slow_to_smb_slow &&
			tl.round_shifted_int(props.part_aom_slow_to_smb_fast, 4) ==
				rounded_part_aom_slow_to_smb_fast &&
			tl.round_shifted_int(props.cn_ratio_aom_slow, 4) == rounded_cn_ratio_aom_slow \
		)
	}

	// sorted keys, matching std::map's iteration order
	keys := make([dynamic]int, 0, len(layer_to_added_organic_matter_amount), allocator)
	defer delete(keys)
	for k in layer_to_added_organic_matter_amount {
		append(&keys, k)
	}
	for i in 1 ..< len(keys) {
		k := keys[i]
		j := i - 1
		for j >= 0 && keys[j] > k {
			keys[j + 1] = keys[j]
			j -= 1
		}
		keys[j + 1] = k
	}

	if nools > 0 {
		for k in keys {
			v := layer_to_added_organic_matter_amount[k]
			if k < nools {
				sc.layers[k].urea +=
					v *
					params.aom_dry_matter_content *
					params.aom_urea_content /
					10000.0 /
					layer_thickness
			}
		}
	}

	pool_set_index := -1
	if are_crop_residue_params {
		i := 0
		for &props in sc.layers[0].aom_pool {
			if are_same_aom_props_as_om_params(
				&props,
				rounded_aom_slow_dec_coeff_standard,
				rounded_aom_fast_dec_coeff_standard,
				rounded_part_aom_slow_to_smb_slow,
				rounded_part_aom_slow_to_smb_fast,
				rounded_cn_ratio_aom_slow,
			) {
				pool_set_index = i
				break
			}
			i += 1
		}
	}

	for into_layer_index in keys {
		added_organic_matter_amount := layer_to_added_organic_matter_amount[into_layer_index]
		if into_layer_index >= len(sc.layers) {
			continue
		}
		into_layer := &sc.layers[into_layer_index]

		calced_cn_ratio_aom_fast, added_corg_amount, _ :=
			calc_cn_ratio_aom_fast_and_added_corg_amount(
				params,
				aom_fast_max_c_to_n,
				layer_thickness,
				added_organic_matter_amount,
				added_organic_matter_n_concentration,
			)

		aom_slow_input := 0.0
		aom_fast_input := 0.0

		if pool_set_index < 0 {
			pool: shared.Aom_Properties
			pool.aom_slow_decomposition_coeff_standard = params.aom_slow_decomposition_coeff_standard
			pool.aom_fast_decomposition_coeff_standard = params.aom_fast_decomposition_coeff_standard
			pool.cn_ratio_aom_slow = params.cn_ratio_aom_slow
			pool.cn_ratio_aom_fast =
				are_crop_residue_params ? calced_cn_ratio_aom_fast : params.cn_ratio_aom_fast
			pool.part_aom_slow_to_smb_slow = params.part_aom_slow_to_smb_slow
			pool.part_aom_slow_to_smb_fast = params.part_aom_slow_to_smb_fast
			pool.incorporation = add.incorporation
			pool.no_volatilization = are_crop_residue_params

			for i in 0 ..< nools {
				append(&sc.layers[i].aom_pool, pool)

				if i == into_layer_index {
					cpool := &into_layer.aom_pool[len(into_layer.aom_pool) - 1]
					cpool.days_after_application = 1
					cpool.aom_dry_matter_content = params.aom_dry_matter_content
					cpool.aom_nh4_content = params.aom_nh4_content
					cpool.aom_slow = params.part_aom_to_aom_slow * added_corg_amount
					aom_slow_input = cpool.aom_slow
					cpool.aom_fast = params.part_aom_to_aom_fast * added_corg_amount
					aom_fast_input = cpool.aom_fast
				}
			}

			pool_set_index = len(sc.layers[0].aom_pool) - 1
		} else {
			cpool := &into_layer.aom_pool[pool_set_index]
			aom_slow_input = params.part_aom_to_aom_slow * added_corg_amount
			cpool.aom_slow += aom_slow_input
			added_cn_ratio_aom_fast :=
				are_crop_residue_params ? calced_cn_ratio_aom_fast : params.cn_ratio_aom_fast
			pool_fast_n := cpool.aom_fast / cpool.cn_ratio_aom_fast
			added_fast_n :=
				params.part_aom_to_aom_fast * added_corg_amount / added_cn_ratio_aom_fast
			aom_fast_input = params.part_aom_to_aom_fast * added_corg_amount
			cpool.aom_fast += aom_fast_input
			new_cn_ratio_aom_fast := cpool.aom_fast / (pool_fast_n + added_fast_n)
			cpool.cn_ratio_aom_fast = new_cn_ratio_aom_fast
		}

		soil_nh4_input :=
			params.aom_nh4_content *
			added_organic_matter_amount *
			params.aom_dry_matter_content /
			10000.0 /
			layer_thickness

		soil_no3_input :=
			params.aom_no3_content *
			added_organic_matter_amount *
			params.aom_dry_matter_content /
			10000.0 /
			layer_thickness

		som_fast_input :=
			max(0.0, (1.0 - (params.part_aom_to_aom_slow + params.part_aom_to_aom_fast))) *
			added_corg_amount

		into_layer.nh4 += soil_nh4_input
		into_layer.no3 += soil_no3_input
		into_layer.som_fast += som_fast_input

		add.aom_slow_input[into_layer_index] += aom_slow_input
		add.aom_fast_input[into_layer_index] += aom_fast_input
		add.som_fast_input[into_layer_index] += som_fast_input
	}

	add.added_organic_matter = true
}

// C++: void monica::soilorganic::addOrganicMatter(SoilOrganic*, const
//        OrganicMatterParameters&, double, double, size_t)
