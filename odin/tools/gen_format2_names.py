"""Generates monica/run/format2_names.odin: per kind of object in a format 2
document, its keys - the new name (snake_case, the Odin field's name), the
old name (what the merge procedures read) and the kind of a nested object.

The keys are taken from the merge procedures themselves (every string a
jx.* call reads in them), so a key a merge reads is never missing here. The
new name is the field the key is read into, else the old name in snake_case;
RENAMES and EXTRA below are what the review of the names decided
(plan-format2.md, "Names").

    pixi run python tools/gen_format2_names.py      (from odin/)
"""
import collections
import glob
import re
import sys

# kind -> the merge procedures whose keys it has
SOURCES = {
    "Site": ["site_parameters_merge"],
    "Soil_Layer": ["soil_parameters_merge", "create_equal_sized_soil_pms"],
    "Simulation": ["simulation_parameters_merge"],
    "Auto_Irrigation": ["automatic_irrigation_parameters_merge"],
    "Irrigation": ["irrigation_parameters_merge"],
    "NMin_Application": ["nmin_application_parameters_merge"],
    "Mineral_Fertilizer": ["mineral_fertilizer_parameters_merge"],
    "Organic_Fertilizer": ["organic_fertilizer_parameters_merge", "organic_matter_parameters_merge"],
    "Crop_Residue": ["crop_residue_parameters_merge", "organic_matter_parameters_merge"],
    "Species": ["species_parameters_merge"],
    "Cultivar": ["cultivar_parameters_merge"],
    "Yield_Component": ["yield_component_merge"],
    "Crop_Module": ["crop_module_parameters_merge"],
    "Environment": ["environment_parameters_merge"],
    "Soil_Moisture": ["soil_moisture_module_parameters_merge"],
    "Soil_Temperature": ["soil_temperature_module_parameters_merge"],
    "Soil_Transport": ["soil_transport_module_parameters_merge"],
    "Soil_Organic": ["soil_organic_module_parameters_merge"],
    "Stics": ["stics_parameters_merge"],
    "Module_Config": ["module_config_merge"],
    "Cultivation_Method": ["cultivation_method_merge"],
    "Workstep": ["workstep_merge_common"],
    "Sowing": ["sowing_merge"],
    "Transplant": ["sowing_merge", "transplant_merge"],
    "Automatic_Sowing": ["sowing_merge", "automatic_sowing_merge"],
    "Harvest": ["harvest_merge"],
    "Automatic_Harvest": ["harvest_merge", "automatic_harvest_merge"],
    "Cutting": ["cutting_merge"],
    "Mineral_Fertilization": ["mineral_fertilization_merge"],
    "N_Demand_Fertilization": ["n_demand_fertilization_merge"],
    "Organic_Fertilization": ["organic_fertilization_merge"],
    "Tillage": ["tillage_merge"],
    "Irrigation_Workstep": ["irrigation_merge"],
    "Automatic_Irrigation": ["automatic_irrigation_merge"],
    "Set_Value": ["set_value_merge"],
    "Csv_Options": ["csv_via_header_options_merge"],
}

# keys that aren't a kind's own: read elsewhere (the structure of format 2),
# not part of format 2 at that place, or internal
DROP = {
    "*": {"DEFAULT", "="},
    "Site": {"NumberOfLayers", "LayerThickness"},  # added back below, once
    "Simulation": {"NumberOfLayers", "LayerThickness", "Modules", "startDate", "endDate",
                   "load", "save", "atStart", "fromJson", "path", "atEnd", "toJson",
                   "noOfPreviousDaysSerializedClimateData"},
    "Soil_Organic": {"stics"},
    "Crop_Module": {"intercropping"},
    "Sowing": {"crop", "cropParams", "species", "cultivar", "perennialCropParams",
               "residueParams", "is-perennial-crop"},
    "Transplant": {"crop", "cropParams", "species", "cultivar", "perennialCropParams",
                   "residueParams", "is-perennial-crop"},
    "Automatic_Sowing": {"crop", "cropParams", "species", "cultivar", "perennialCropParams",
                         "residueParams", "is-perennial-crop", "depth", "days", "Tavg", "avg-soil-temp"},
    "Cultivation_Method": {"worksteps"},
    "Mineral_Fertilization": {"partition"},
    "N_Demand_Fertilization": {"partition"},
    "Organic_Fertilization": {"parameters"},
    "Irrigation_Workstep": {"parameters"},
    "Automatic_Irrigation": {"parameters"},
    "Auto_Irrigation": {"irrigationParameters"},
    "Cultivar": {"OrganIdsForPrimaryYield", "OrganIdsForSecondaryYield", "OrganIdsForCutting"},
    "Csv_Options": {"start-date", "end-date", "latitude", "header-to-acd-names",
                    "name", "pattern", "unit", "calc"},
}

# (kind, new, old, sub-kind): keys with a nested object, or no merge-read string
EXTRA = [
    ("Site", "layer_thickness", "LayerThickness", ""),
    ("Site", "number_of_layers", "NumberOfLayers", ""),
    ("Site", "soil_profile", "SoilProfileParameters", "Soil_Layer"),
    ("Simulation", "auto_irrigation_params", "AutoIrrigationParams", "Auto_Irrigation"),
    ("Simulation", "n_min_user_params", "NMinUserParams", "NMin_Application"),
    ("Simulation", "serialized_monica_state", "serializedMonicaState", "Serialized_State"),
    ("Simulation", "evapotranspiration_method", "evapotranspiration-method", ""),
    ("Serialized_State", "load", "load", "Serialized_Load"),
    ("Serialized_State", "save", "save", "Serialized_Save"),
    ("Serialized_Load", "at_start", "atStart", ""),
    ("Serialized_Load", "from_json", "fromJson", ""),
    ("Serialized_Load", "path", "path", ""),
    ("Serialized_Save", "at_end", "atEnd", ""),
    ("Serialized_Save", "to_json", "toJson", ""),
    ("Serialized_Save", "path", "path", ""),
    ("Serialized_Save", "no_of_previous_days_serialized_climate_data",
     "noOfPreviousDaysSerializedClimateData", ""),
    ("Auto_Irrigation", "irrigation_parameters", "irrigationParameters", "Irrigation"),
    ("Soil_Organic", "stics", "stics", "Stics"),
    ("Crop_Module", "intercropping", "intercropping", ""),
    ("Cultivar", "organ_ids_for_primary_yield", "OrganIdsForPrimaryYield", "Yield_Component"),
    ("Cultivar", "organ_ids_for_secondary_yield", "OrganIdsForSecondaryYield", "Yield_Component"),
    ("Cultivar", "organ_ids_for_cutting", "OrganIdsForCutting", "Yield_Component"),
    ("Automatic_Sowing", "avg_soil_temp", "avg-soil-temp", "Avg_Soil_Temp"),
    ("Avg_Soil_Temp", "depth", "depth", ""),
    ("Avg_Soil_Temp", "days", "days", ""),
    ("Avg_Soil_Temp", "tavg", "Tavg", ""),
    ("Modules", "plugins", "Plugins", ""),
    ("Modules", "soil_temperature", "SoilTemperature", "Module_Config"),
    ("Modules", "evapotranspiration", "Evapotranspiration", "Module_Config"),
    ("Modules", "soil_temperature_drivers", "SoilTemperatureDrivers", ""),
    ("Modules", "evapotranspiration_drivers", "EvapotranspirationDrivers", ""),
]

# (kind, old) -> new: where the field's name isn't the JSON name. The fields
# with a unit in their name (the unit is the tag's, [2, "m"]), the spelling.
RENAMES = {
    ("Environment", "LeachingDepth"): "leaching_depth",
    ("Environment", "WindSpeedHeight"): "wind_speed_height",
    ("Environment", "MaxGroundwaterDepth"): "max_groundwater_depth",
    ("Environment", "MinGroundwaterDepth"): "min_groundwater_depth",
    ("Simulation", "UseNMinMineralFertilisingMethod"): "use_n_min_mineral_fertilizing_method",
    ("Simulation", "JulianDayAutomaticFertilising"): "julian_day_automatic_fertilizing",
    ("Simulation", "NMinFertiliserPartition"): "n_min_fertilizer_partition",
    ("Auto_Irrigation", "calc_nFC_until_depth_m"): "critical_moisture_depth",
    # two old names for one field: the second is an alias of the first's
    ("Auto_Irrigation", "stopDate"): "end_date",
    ("Auto_Irrigation", "trigger_if_nFC_below_%"): "threshold",
    ("Automatic_Irrigation", "irrigateCrop"): "irrigate_when_crop",
    # a soil layer's keys: no "soil_" in soil_profile, the meaning in the name
    # (the fields get these names when the merges read the new names)
    ("Soil_Layer", "Sand"): "sand",
    ("Soil_Layer", "Clay"): "clay",
    ("Soil_Layer", "pH"): "ph",
    ("Soil_Layer", "Sceleton"): "stone_content",
    ("Soil_Layer", "PoreVolume"): "pore_volume",
    ("Soil_Layer", "KA5TextureClass"): "ka5_texture_class",
    ("Soil_Layer", "CN"): "cn_ratio",
    ("Soil_Layer", "SoilAmmonium"): "ammonium",
    ("Soil_Layer", "SoilNitrate"): "nitrate",
    ("Soil_Layer", "SoilMoisturePercentFC"): "moisture_percent_fc",
    ("Soil_Layer", "SoilRawDensity"): "raw_density",
    ("Soil_Layer", "SoilBulkDensity"): "bulk_density",
    ("Soil_Layer", "SoilOrganicCarbon"): "organic_carbon",
    ("Soil_Layer", "SoilOrganicMatter"): "organic_matter",
    ("Species", "SpeciesName"): "species_name",
    ("Cultivar", "CultivarName"): "cultivar_name",
    # the field's name is a C++ abbreviation
    ("Workstep", "days"): "days",
    ("Workstep", "after"): "after",
    ("Transplant", "initialTemperatureSum"): "initial_temperature_sum",
    ("Transplant", "initialRootBiomass"): "initial_root_biomass",
    ("Transplant", "initialLeafBiomass"): "initial_leaf_biomass",
    ("Transplant", "initialShootBiomass"): "initial_shoot_biomass",
    ("Transplant", "initialLAI"): "initial_lai",
    ("Csv_Options", "no-of-climate-file-header-lines"): "no_of_header_lines",
    ("Crop_Module", "__enable_hourly_FvCB_photosynthesis__"): "enable_hourly_fvcb_photosynthesis",
}

# second old names of one field (the merge reads both)
ALIASES = {("Auto_Irrigation", "stopDate"), ("Auto_Irrigation", "trigger_if_nFC_below_%"),
           ("Automatic_Irrigation", "irrigateCrop")}

SUBKIND = {
    ("Simulation", "NMinFertiliserPartition"): "Mineral_Fertilizer",
}

# the old names of keys in the merges that only the kind's merge reads
# (they're in the file of another kind's merge): not needed

sig = re.compile(r'^(\w+)\s*::\s*proc\s*\(([^)]*)\)', re.M)
setter = re.compile(r'jx\.set_(\w+?)\(\s*&(\w+)\.([\w.]+),\s*(\w+),\s*"([^"]+)"', re.S)
anyget = re.compile(r'jx\.(\w+)\(\s*(?:\w+|jx\.Value\(\w+\)),\s*"([^"]+)"', re.S)


def snake(name):
    s = name.replace("%", "percent").replace("?", "").strip("_")
    s = re.sub(r"[-\s]+", "_", s)
    s = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", s)
    s = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", s)
    return re.sub(r"_+", "_", s).lower()


def merge_keys():
    """proc name -> ordered {old key: field or None}"""
    out = {}
    files = sorted(glob.glob("monica/**/*.odin", recursive=True) + glob.glob("support/climate/*.odin"))
    for f in files:
        src = open(f, encoding="utf-8").read()
        procs = [(m.start(), m.group(1)) for m in sig.finditer(src)]
        for i, (start, pname) in enumerate(procs):
            end = procs[i + 1][0] if i + 1 < len(procs) else len(src)
            body = re.sub(r"//[^\n]*", "", src[start:end])
            keys = collections.OrderedDict()
            for m in setter.finditer(body):
                keys.setdefault(m.group(5), m.group(3).split(".")[-1])
            for m in anyget.finditer(body):
                keys.setdefault(m.group(2), None)
            if keys:
                out.setdefault(pname, keys)
    return out


def main():
    procs = merge_keys()
    table = collections.OrderedDict()  # kind -> [(new, old, sub)]
    for kind, sources in SOURCES.items():
        rows = []
        for p in sources:
            if p not in procs:
                sys.exit(f"no merge procedure {p}")
            for old, field in procs[p].items():
                if old in DROP["*"] or old in DROP.get(kind, ()):
                    continue
                if any(r[1] == old for r in rows):
                    continue
                if (kind, old) in RENAMES:
                    new = RENAMES[(kind, old)]
                elif field and not field.startswith("__"):
                    new = field
                else:
                    new = snake(old)
                rows.append((new, old, SUBKIND.get((kind, old), "")))
        table[kind] = rows
    for kind, new, old, sub in EXTRA:
        rows = table.setdefault(kind, [])
        for i, r in enumerate(rows):
            if r[1] == old:
                rows[i] = (new, old, sub)
                break
        else:
            rows.append((new, old, sub))

    # the same new name for different fields: an error (two old names for
    # one field are fine - aliases)
    for kind, rows in table.items():
        seen = {}
        for new, old, _ in rows:
            if new in seen and (kind, old) not in ALIASES:
                sys.exit(f"{kind}: '{new}' for both '{seen[new]}' and '{old}'")
            seen.setdefault(new, old)

    kinds = list(table)
    lines = [
        "// GENERATED by tools/gen_format2_names.py - don't edit, change the script.",
        "//",
        "// Format 2's names: per kind of object the keys as {new name, old name,",
        "// kind of a nested object}. The old names are what the merge procedures",
        "// read; a new name given twice is two old names for one field (the first",
        "// is the one written).",
        "package run",
        "",
        "Names_Kind :: enum u8 {",
        "\tNone,",
    ]
    lines += [f"\t{k}," for k in kinds]
    lines += ["}", "", "Name :: struct {", "\tnew, old: string,", "\tsub:      Names_Kind,", "}", ""]
    for k in kinds:
        lines.append(f"@(rodata)\nNAMES_{k.upper()} := [?]Name{{")
        for new, old, sub in table[k]:
            lines.append(f'\t{{"{new}", "{old}", .{sub or "None"}}},')
        lines.append("}")
        lines.append("")
    lines.append("names_of :: proc(kind: Names_Kind) -> []Name {")
    lines.append("\t#partial switch kind {")
    for k in kinds:
        lines.append(f"\tcase .{k}:\n\t\treturn NAMES_{k.upper()}[:]")
    lines.append("\t}")
    lines.append("\treturn nil")
    lines.append("}")
    open("monica/run/format2_names.odin", "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    print(f"{len(kinds)} kinds, {sum(len(r) for r in table.values())} names")


main()
