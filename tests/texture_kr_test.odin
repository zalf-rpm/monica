package tests

import "core:testing"
import msoil "../src/monica/core/soil"

// The texture-based Kr (Amazirh et al. 2021): 0.5 at θ½ = 0.20 + 0.28 clay -
// 0.16 sand, 1 at saturation, rising with the moisture; a sand dries to a
// smaller Kr later (lower θ½) than a clay.
@(test)
test_texture_kr :: proc(t: ^testing.T) {
	sat := 0.45
	for tex in ([][2]f64{{0.9, 0.03}, {0.4, 0.2}, {0.1, 0.5}}) {
		sand, clay := tex[0], tex[1]
		half := 0.20 + 0.28 * clay - 0.16 * sand
		kr_half := msoil.texture_kr(half, sat, sand, clay)
		testing.expectf(t, abs(kr_half - 0.5) < 1e-12, "sand %v clay %v: Kr(θ½) = %v", sand, clay, kr_half)
		testing.expect(t, msoil.texture_kr(sat, sat, sand, clay) == 1.0)
		testing.expect(t, msoil.texture_kr(0.0, sat, sand, clay) == 0.0)
		testing.expect(t, msoil.texture_kr(0.1, sat, sand, clay) < msoil.texture_kr(0.2, sat, sand, clay))
	}
	testing.expect(t, msoil.texture_kr(0.15, sat, 0.9, 0.03) > msoil.texture_kr(0.15, sat, 0.1, 0.5))
}
