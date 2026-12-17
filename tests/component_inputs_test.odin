// The crop components' declared inputs (docs/component-interfaces.md D,
// CONVENTIONS.md §9b): every number they read has a unit, and every `src` and
// `lag` tag uses the documented vocabulary.
package tests

import "core:reflect"
import "core:slice"
import "core:testing"
import mcrop "../src/monica/core/crop"
import mhourly "../src/monica/core/crop/hourly"
import mshared "../src/monica/core/shared"
import msoil "../src/monica/core/soil"

@(private = "file")
COMPONENT_INPUTS := []typeid {
	mshared.Radiation_In,
	mcrop.Daylength_Factor_In,
	mcrop.Vernalisation_In,
	mcrop.Canopy_Kc_In,
	mcrop.Canopy_Growth_In,
	mcrop.Oxygen_Deficiency_In,
	mcrop.Heat_Stress_In,
	mcrop.Frost_Kill_In,
	mcrop.Drought_Impact_In,
	mcrop.N_Status_In,
	mcrop.Root_System_In,
	mhourly.O3_Hourly_In,
	mhourly.Voc_In,
	mcrop.Crop_Et0_In,
	mcrop.Phenology_In,
	mcrop.Phenology_Events_In,
	mcrop.Growth_In,
	mcrop.Growth_N_Limit_In,
	mcrop.Water_Uptake_In,
	mcrop.N_Uptake_In,
	mcrop.Photosynthesis_In,
	mcrop.Carbon_In,
	// soil
	msoil.Soil_Moisture_In,
	msoil.Evapotranspiration_In,
	msoil.Urea_In,
	msoil.Volatilisation_In,
	msoil.Manure_Volatilisation_In,
	msoil.Nitrification_In,
	msoil.Denitrification_In,
	msoil.N2O_In,
}

// Where a value comes from: a crop component (its state struct without the
// Crop_ prefix) or one of the model's other sources.
@(private = "file")
SOURCES := []string {
	// crop components
	"Radiation", "Phenology", "Canopy", "Photosynthesis", "O3", "Voc", "Stress", "N_Status", "Growth",
	"Root_System", "Et0", "Water_Uptake", "N_Uptake", "Carbon", "Management", "Intercropping",
	// the rest of the model
	"weather", "site", "soil", "soil moisture", "species", "cultivar", "crop parameters", "intercropping",
	"crop module parameters", "soil moisture parameters", "simulation parameters",
	// the soil components' (Crop_To_Soil, the snow component, the irrigation worksteps, the organic matter added)
	"crop", "snow", "irrigation", "organic matter",
	"Decomposition", "Nitrification", "Denitrification",
}

@(test)
test_component_inputs_are_tagged :: proc(t: ^testing.T) {
	for T in COMPONENT_INPUTS {
		for f in reflect.struct_fields_zipped(T) {
			ti := reflect.type_info_base(f.type)
			if s, is_slice := ti.variant.(reflect.Type_Info_Slice); is_slice {
				ti = reflect.type_info_base(s.elem)
			}
			#partial switch _ in ti.variant {
			case reflect.Type_Info_Float, reflect.Type_Info_Integer, reflect.Type_Info_Boolean:
				_, ok := reflect.struct_tag_lookup(f.tag, "unit")
				testing.expectf(t, ok, "%v.%s has no unit tag", T, f.name)
			}
			if src, ok := reflect.struct_tag_lookup(f.tag, "src"); ok {
				testing.expectf(t, slice.contains(SOURCES, src), "%v.%s: unknown src %q", T, f.name, src)
			}
			if lag, ok := reflect.struct_tag_lookup(f.tag, "lag"); ok {
				testing.expectf(t, lag == "1d", "%v.%s: lag %q, only \"1d\" is used", T, f.name, lag)
				_, has_src := reflect.struct_tag_lookup(f.tag, "src")
				testing.expectf(t, has_src, "%v.%s: a lag without src", T, f.name)
			}
		}
	}
}
