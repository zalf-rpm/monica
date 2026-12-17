// Port of src/soil/constants.{h,cpp}.
package soil_params

// C++: struct Soil::OrganicConstants (all static const double members)
UREA_MOLECULAR_WEIGHT: f64 : 0.06006 // [kg mol-1]
UREA_TO_N: f64 : 0.46667 // converts 1 kg urea to 1 kg N
NH3_MOLECULAR_WEIGHT: f64 : 0.01401 // [kg mol-1]
NH4_MOLECULAR_WEIGHT: f64 : 0.01401 // [kg mol-1]
H2O_ION_CONCENTRATION: f64 : 1.0
PKA_HNO2: f64 : 3.29 // [] pKa value for nitrous acid
PKA_NH3: f64 : 6.5 // [] pKa value for ammonium
SOM_TO_C: f64 : 0.57 // [] converts soil organic matter to carbon
AOM_TO_C: f64 : 0.45 // [] converts added organic matter to carbon
