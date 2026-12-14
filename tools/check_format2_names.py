"""Checks monica/names/names.odin against the merge procedures: every key a
merge reads (every string a jx.* call reads in it) is a name of its kind in
the table - so the table, which format 2's reader and the converter use, never
misses a key MONICA reads.

The table was generated from the merges while they read the old names; since
they read the new ones it is maintained by hand (docs/format2/README.md, "Names").

    pixi run check-format2-names      (from the repository root)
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
    "Modules": ["modules_config_merge"],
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

# keys the merges read that aren't a name of the kind: the structure (still in
# the old layout - format 2's is its reader's), the "=" form, internal ones
NOT_NAMES = {
    "*": {"DEFAULT", "="},
    # LayerThickness, NumberOfLayers: format 2 has them in site only
    "Simulation": {"startDate", "endDate", "Modules", "LayerThickness", "NumberOfLayers"},
    "Sowing": {"crop", "cropParams", "species", "cultivar", "perennialCropParams",
               "residueParams", "is-perennial-crop"},
    "Transplant": {"crop", "cropParams", "species", "cultivar", "perennialCropParams",
                   "residueParams", "is-perennial-crop"},
    "Automatic_Sowing": {"crop", "cropParams", "species", "cultivar", "perennialCropParams",
                         "residueParams", "is-perennial-crop"},
    "Cultivation_Method": {"worksteps"},
    # tav, tamp: climate.annual_average_temperature/_amplitude in format 2
    "Csv_Options": {"start-date", "end-date", "latitude", "header-to-acd-names", "tav", "tamp",
                    "name", "pattern", "unit", "calc", "csv-separator",
                    "line-no-of-data-start", "no-of-climate-file-header-lines",
                    "line-no-of-header-line", "line-no-of-data-end",
                    "line-no-of-units-line", "decimal-separator", "missing-values",
                    # climate.csv.columns' new columns, as the reader gets them
                    "new_columns", "value"},
}

sig = re.compile(r'^(\w+)\s*::\s*proc\s*\(', re.M)
setter = re.compile(r'jx\.set_\w+?\(\s*&[\w.]+,\s*\w+,\s*"([^"]+)"', re.S)
anyget = re.compile(r'jx\.(\w+)\(\s*(?:[\w.]+|jx\.Value\(\w+\)),\s*"([^"]+)"', re.S)


def merge_keys():
    """proc name -> {key read}"""
    out = {}
    files = sorted(f.replace("\\", "/") for f in glob.glob("src/monica/**/*.odin", recursive=True) + glob.glob("src/support/climate/*.odin"))
    for f in files:
        if "/names/" in f or "/run/format2" in f:
            continue
        src = open(f, encoding="utf-8").read()
        procs = [(m.start(), m.group(1)) for m in sig.finditer(src)]
        for i, (start, pname) in enumerate(procs):
            end = procs[i + 1][0] if i + 1 < len(procs) else len(src)
            body = re.sub(r"//[^\n]*", "", src[start:end])
            keys = {m.group(2) for m in anyget.finditer(body)} | {m.group(1) for m in setter.finditer(body)}
            if keys:
                out.setdefault(pname, set()).update(keys)
    return out


def table():
    """KIND -> {new name}, with the names of its nested objects' kinds (a merge
    reads those too)"""
    src = open("src/monica/names/names.odin", encoding="utf-8").read()
    own, subs = {}, {}
    for m in re.finditer(r'^NAMES_(\w+) := \[\?\]Name\{(.*?)^\}', src, re.M | re.S):
        rows = re.findall(r'\{"([^"]+)", "[^"]+", \.(\w+)\}', m.group(2))
        own[m.group(1)] = {new for new, _ in rows}
        subs[m.group(1)] = {sub.upper() for _, sub in rows if sub != "None"}
    out = {}
    for k in own:
        seen, todo = set(), [k]
        while todo:
            x = todo.pop()
            if x not in seen:
                seen.add(x)
                todo += subs.get(x, ())
        out[k] = set().union(*(own[x] for x in seen if x in own))
    return out


def main():
    procs, names = merge_keys(), table()
    bad = 0
    for kind, sources in SOURCES.items():
        known = names.get(kind.upper())
        if known is None:
            print(f"{kind}: not in the table"); bad += 1; continue
        for p in sources:
            if p not in procs:
                print(f"no merge procedure {p} (or it reads no keys)"); bad += 1; continue
            for key in sorted(procs[p]):
                if key in NOT_NAMES["*"] or key in NOT_NAMES.get(kind, ()):
                    continue
                # a proc of several kinds reads the union of their names
                if key in known or any(key in names[k.upper()] for k, ps in SOURCES.items() if p in ps):
                    continue
                print(f"{kind}: {p} reads '{key}', which isn't a name of {kind} in monica/names/names.odin")
                bad += 1
    bad += check_unit_transforms()
    if bad:
        sys.exit(1)
    print(f"ok: {len(SOURCES)} kinds, the merges read only names of the table")


def check_unit_transforms():
    """MERGE_UNIT_TRANSFORMS (monica/run/format2_check.odin: the keys whose
    merge converts [v, "%"] / [v, "cm"] itself, which the converter keeps) has
    every key a merge reads with transform_if_percent / transform_if_not_meters"""
    src = open("src/monica/run/format2_check.odin", encoding="utf-8").read()
    listed = {(k, m == "true") for k, m in re.findall(r'\{\.\w+, "(\w+)", (true|false)\}', src)}
    bad = 0
    for f in glob.glob("src/monica/**/*.odin", recursive=True):
        if "/names/" in f.replace("\\", "/") or "format2" in f:
            continue
        text = open(f, encoding="utf-8").read()
        for fn, key in re.findall(r'transform_if_(percent|not_meters)\(\s*\w+,\s*"(\w+)"\)', text):
            if key == "Thickness":
                continue  # the old name, read before renaming (soil_parameters.odin)
            if (key, fn == "not_meters") not in listed:
                print(f"{f}: transform_if_{fn} of '{key}' isn't in MERGE_UNIT_TRANSFORMS (monica/run/format2_check.odin)")
                bad += 1
    return bad


main()
