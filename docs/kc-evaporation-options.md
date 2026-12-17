# Soil evaporation: the FAO-56 dual Kc options (analysis, 2026-12-08)

For the decision on the texture-based Kr and the HERMES evaporation reducer -
see `open-issues.md`, point 1. The switches below are off by default; until
the texture Kr is on by default, this file and the paper are its
documentation:

Amazirh, A., Merlin, O., Er-Raki, S., Bouras, E., Chehbouni, A. (2021):
Implementing a new texture-based soil evaporation reduction coefficient in the FAO dual crop
coefficient method. Agricultural Water Management 250, 106827,
[doi:10.1016/j.agwat.2021.106827](https://doi.org/10.1016/j.agwat.2021.106827) (not open access).

## What MONICA does today

Soil evaporation per layer is `E_i = E_pot x e_reducer_1 x e_reducer_2 x e_reducer_3`
(`src/monica/core/soil/soil_evapotranspiration.odin`, the per-layer loop in `evapotranspiration`):

- `e_reducer_1` (HERMES): dryness of the layer, from its relative evaporable water
  `(θ - 0.33 pwp) / (fc - 0.33 pwp)`.
- `e_reducer_2`: spreads E over the evaporation depth (the shares add up to 1).
- `e_reducer_3`: 0.1 for a layer drier than the one above.

`E_pot` depends on the method (`simulation.evapotranspiration_method`):

| days | single Kc (default) | `"FAO-56-Dual"` (today) |
|---|---|---|
| without a crop | ET0 x `kc_factor_without_crop` (soil-moisture.json: 0.75) | the same (single Kc) |
| sown, not emerged | ET0 x `kc_factor_before_emergence` (site: 0.4) | the same (single Kc) |
| emerged crop | (1 - cover) x the crop's remaining ET | ET0 x Ke, Ke = Kr x (Kc_max - Kcb), at most few x Kc_max |

With the dual Kc, Kr (FAO-56: TEW/REW from the top layer's depletion) already
reduces for a dry topsoil, and `e_reducer_1` reduces again for the same dryness.

## The switches (Odin only; the defaults are today's behaviour)

In `parameters.soil_moisture`, acting only with `"evapotranspiration_method": "FAO-56-Dual"`:

| switch | default | what it does |
|---|---|---|
| `use_dual_kc_without_crop` | false | the dual Kc also without an emerged crop (bare soil, sown): Ke = Kr x Kc_max (Kcb 0, no height) |
| `use_texture_kr` | false | Kr = [0.5 - 0.5 cos(π θ/θsat)]^P, P from θ½ = 0.20 + 0.28 clay - 0.16 sand (Amazirh et al. 2021, eqs. 9-11), instead of FAO's TEW/REW; FAO's Kr where sand or clay is unknown |
| `use_hermes_reducer_with_dual_kc` | true | `e_reducer_1` also on the dual Kc's E (false: Kr alone reduces for dryness) |

Fixed (Odin and the C++ master): the KA5 REW table compared mixed case
(`"Su2"`), but the KA5 classes are upper case (`"SU2"`) - no case ever matched,
REW always came from the FC-based fallback. θ, θsat, sand and clay are the top
layer's (moisture, pore volume). With sand or clay unknown MONICA derives them
from the KA5 class; only with neither does the FAO Kr remain.

With `use_dual_kc_without_crop` both bare-soil Kc parameters no longer set the soil
evaporation; they remain only in the standing-water evaporation (x 1.1 / Kc).

## The runs

Hohenfinow2 (format 2 example), 1991-1997, 20 x 10 cm, the example's rotation
(rye, silage maize, potato, winter wheat, winter barley cut, spring barley,
winter rape). Three top-soil textures by changing the KA5 class of all
horizons (Sl2 sandy loam, Ut3 silt, Lt3 clay loam; bulk density left at the
example's 1446 kg m-3 - for Lt3 too light, the rye fails there in every
scenario, yields on Lt3 are a weak signal).

| scenario | method | without crop | Kr | HERMES reducer |
|---|---|---|---|---|
| S0 | single Kc | - | - | yes |
| D0bug | dual | single Kc | FAO, REW bug | yes |
| D1 | dual | single Kc | FAO | yes |
| D2 | dual | single Kc | FAO | no |
| D3 | dual | single Kc | texture | yes |
| D4 | dual | single Kc | texture | no |
| B1 | dual | dual | FAO | yes |
| B2 | dual | dual | FAO | no |
| B3 | dual | dual | texture | yes |
| B4 | dual | dual | texture | no (= the paper's FAO-2Kc with Kr,text throughout) |

Sums over the 7 years [mm]: E (soil evaporation; "bare" = days without a crop,
"crop" = days with a crop, sown or emerged), T (transpiration), ET, recharge;
θ 0-10 cm = mean top-layer moisture [m3 m-3]; yields [kg DM ha-1] (rye, maize,
potato, wheat, w. barley, s. barley, rape).

### Sl2 (sandy loam)

| scenario | E total | E bare | E crop | T | ET | recharge | θ 0-10 cm | yields |
|---|---|---|---|---|---|---|---|---|
| S0 | 1496 | 910 | 586 | 949 | 2635 | 864 | 0.209 | 3402, 1110, 9025, 8349, 0, 5056, 0 |
| D0bug | 1587 | 907 | 679 | 921 | 2693 | 807 | 0.206 | 3217, 779, 8738, 8357, 0, 5430, 0 |
| D1 | 1572 | 908 | 664 | 915 | 2673 | 828 | 0.206 | 2771, 818, 8738, 8357, 0, 5411, 0 |
| D2 | 1587 | 906 | 681 | 912 | 2684 | 816 | 0.206 | 2753, 806, 8738, 8357, 0, 5348, 0 |
| D3 | 1539 | 907 | 633 | 916 | 2643 | 857 | 0.207 | 2802, 882, 8737, 8351, 0, 5317, 0 |
| D4 | 1567 | 903 | 664 | 909 | 2662 | 839 | 0.206 | 2777, 872, 8584, 8352, 0, 5364, 0 |
| B1 | 1887 | 1059 | 828 | 904 | 2969 | 533 | 0.196 | 3096, 722, 8722, 8257, 0, 5955, 0 |
| B2 | 1953 | 1067 | 886 | 828 | 2948 | 553 | 0.192 | 3004, 702, 5124, 8352, 0, 5958, 0 |
| B3 | 1778 | 995 | 783 | 900 | 2859 | 643 | 0.200 | 3130, 722, 8572, 8265, 0, 5763, 0 |
| B4 | 1976 | 1070 | 907 | 830 | 2961 | 596 | 0.189 | 3090, 686, 4520, 7515, 0, 5996, 0 |

### Ut3 (silt)

| scenario | E total | E bare | E crop | T | ET | recharge | θ 0-10 cm | yields |
|---|---|---|---|---|---|---|---|---|
| S0 | 1534 | 946 | 588 | 1115 | 2901 | 590 | 0.298 | 5746, 842, 10894, 8503, 0, 5265, 0 |
| D0bug | 1652 | 940 | 711 | 1118 | 3013 | 477 | 0.294 | 5764, 735, 10894, 8504, 0, 5872, 0 |
| D1 | 1652 | 940 | 711 | 1120 | 3014 | 475 | 0.294 | 5770, 733, 10894, 8503, 0, 5913, 0 |
| D2 | 1665 | 940 | 726 | 1121 | 3027 | 463 | 0.293 | 5760, 727, 10894, 8504, 0, 5960, 0 |
| D3 | 1583 | 941 | 642 | 1119 | 2948 | 543 | 0.296 | 5759, 846, 10894, 8487, 0, 5564, 0 |
| D4 | 1592 | 941 | 651 | 1118 | 2955 | 536 | 0.296 | 5762, 833, 10894, 8489, 0, 5574, 0 |
| B1 | 2112 | 1139 | 973 | 947 | 3256 | 237 | 0.273 | 6806, 686, 4656, 6544, 0, 6920, 0 |
| B2 | 2155 | 1147 | 1008 | 933 | 3275 | 217 | 0.267 | 6815, 629, 4383, 5696, 0, 7411, 0 |
| B3 | 1725 | 981 | 744 | 1109 | 3066 | 426 | 0.292 | 6674, 747, 10542, 8504, 0, 5727, 0 |
| B4 | 1769 | 994 | 775 | 1106 | 3104 | 387 | 0.289 | 6579, 756, 10426, 8444, 0, 5742, 0 |

### Lt3 (clay loam)

| scenario | E total | E bare | E crop | T | ET | recharge | θ 0-10 cm | yields |
|---|---|---|---|---|---|---|---|---|
| S0 | 1575 | 952 | 623 | 865 | 2684 | 795 | 0.326 | 0, 638, 7848, 4896, 0, 4604, 0 |
| D0bug | 1739 | 950 | 789 | 840 | 2824 | 655 | 0.321 | 0, 638, 7709, 4896, 0, 5701, 0 |
| D1 | 1743 | 950 | 792 | 837 | 2825 | 653 | 0.321 | 0, 638, 7700, 4896, 0, 5619, 0 |
| D2 | 1751 | 950 | 801 | 837 | 2832 | 647 | 0.320 | 0, 638, 7688, 4896, 0, 5703, 0 |
| D3 | 1643 | 951 | 692 | 857 | 2741 | 737 | 0.324 | 0, 638, 7814, 4899, 0, 4861, 0 |
| D4 | 1648 | 951 | 697 | 855 | 2745 | 733 | 0.324 | 0, 638, 7815, 4896, 0, 4907, 0 |
| B1 | 2338 | 1132 | 1206 | 556 | 3057 | 424 | 0.296 | 0, 224, 0, 0, 0, 8638, 0 |
| B2 | 2390 | 1146 | 1245 | 472 | 3011 | 470 | 0.291 | 0, 162, 0, 0, 0, 8497, 0 |
| B3 | 1685 | 920 | 765 | 848 | 2809 | 671 | 0.326 | 2913, 701, 8160, 8369, 0, 4940, 0 |
| B4 | 1695 | 926 | 770 | 848 | 2817 | 661 | 0.324 | 2908, 701, 8077, 8393, 0, 4971, 0 |

## What the runs show

1. **The REW fix (D0bug → D1)** matters where the table and the fallback
   differ: Sl2 gets REW 3.5 mm instead of 8 (the fallback for FC 0.23): E -15 mm,
   rye -14 %. Ut3 (9.5 instead of 9.1) and Lt3 (10.5 instead of 9.5): hardly a
   difference.
2. **The HERMES reducer with a crop (D1 → D2, D3 → D4)**: switching it off adds
   only 10-30 mm in 7 years - under a crop E is small and the double reduction
   matters little. Without a crop it matters more (B1 → B2: +50-65 mm; B3 → B4 on
   Sl2: +200 mm, see 5).
3. **The texture Kr with a crop (D1 → D3)**: E -30 to -100 mm in 7 years (the
   heavier, the more), recharge up by as much; spring barley's yield moves
   back towards the single Kc's.
4. **The dual Kc also without a crop, with FAO's Kr (D1 → B1)**: E on bare days
   +150 to +200 mm in 7 years, recharge -230 to -300 mm. After rain Ke goes to
   about 1.2 (FAO's intention: a wet bare soil evaporates like a reference
   surface or more), then falls with the topsoil's depletion; TEW lets the
   topsoil dry down to 0.5 x pwp. On Lt3 the seedbed gets so dry that the
   potato doesn't emerge (114 days sown, θ 0-10 cm 0.21 instead of 0.28) and the
   wheat fails; on Ut3 the potato yield more than halves.
5. **The dual Kc without a crop with the texture Kr (B3)**: much milder - E
   on bare days +90 (Sl2), +40 (Ut3), -30 (Lt3) mm against D3, recharge -65 to
   -215 mm, yields stable (the Lt3 rye even survives: a drier topsoil relieves
   the waterlogging of the too light clay). Without the HERMES reducer (B4) the
   sandy Sl2 evaporates 200 mm more: its θ½ is low (0.095), Kr stays about 0.4
   down to a topsoil near the wilting point; the potato halves, the wheat -9 %.

## Points for the scientists

- **Double reduction**: with a crop it is small (point 2); without a crop it
  decides how much a sandy soil evaporates (B3 vs B4). The paper's FAO-2Kc has
  only Kr (= B4).
- **Scale of θ**: the texture Kr was calibrated with 0-5 cm moisture (Merlin's P
  grows with the depth). MONICA gives it the top layer: 0-10 cm with 10 cm
  layers - moister than 0-5 cm, so Kr is overestimated; with 5 cm layers it
  is the calibrated depth. Same for FAO's Kr: Ze = 0.1 m but the top layer's
  moisture (5 cm at 5 cm layers).
- **Where E comes from**: Kr looks at the top layer only, the E is spread by
  `e_reducer_2` down to the evaporation depth; with HERMES off, deeper (moister)
  layers give water at the top layer's Kr.
- **The bare-soil Kc parameters** (0.75 without a crop, 0.4 sown) are two
  time-averaged single Kc values; FAO-56 itself gives Kc_ini for bare soil as a
  function of the wetting interval and ET0 (roughly 0.1 to 1.15, Fig. 29). With the dual
  Kc on every day they are no longer needed for E. In the single Kc path,
  merging them changes results (0.75 vs 0.4).
- **Why the dual Kc at all**: it separates E from T, and E follows the
  wetting events (rain, irrigation, drip's wetted fraction) - high right after,
  falling as the topsoil dries - instead of a constant, time-averaged Kc. Used
  only with a crop (today) the method changes at emergence; the texture Kr,
  made for bare soil, only acts with `use_dual_kc_without_crop`.

The runs: `tools/kc_evaporation_options.py` writes the scenario documents
(from `docs/format2/hohenfinow2.jsonc`), runs them and prints the tables (from the repository
root):

    MONICA_PARAMETERS=/path/to/monica-parameters \
      pixi run python tools/kc_evaporation_options.py --out /tmp/kc-runs

D0bug needs a monica-run from before the REW fix (`--bug-exe`, a build of
f421b199 or earlier); without it the scenario is left out.
