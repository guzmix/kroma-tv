//!HOOK OUTPUT
//!BIND HOOKED
//!DESC IPTV Broadcast Smart Color, Skin-Safe Vibrance & Contrast Enhancer
// Pure GLES 3.0 fragment shader. Recovers washed-out IPTV blacks with a subtle
// toe/S-curve and boosts dull broadcast colors without oversaturating skin tones.

#define CONTRAST_S   0.10
#define VIBRANCE     0.14
#define BLACK_FLOOR  0.008
#define GAMMA_ADJ    1.00

vec4 hook() {
    vec4 px = HOOKED_tex(HOOKED_pos);
    vec3 rgb = clamp(px.rgb, 0.0, 1.0);

    // 1. Subtle broadcast black-floor recovery (fixes grey washed-out IPTV blacks)
    if (BLACK_FLOOR > 0.0001) {
        rgb = clamp((rgb - BLACK_FLOOR) / max(1.0 - BLACK_FLOOR, 0.001), 0.0, 1.0);
    }

    // 2. Gamma fine-tune
    if (abs(GAMMA_ADJ - 1.0) > 0.001) {
        rgb = pow(max(rgb, vec3(0.0)), vec3(1.0 / GAMMA_ADJ));
    }

    // 3. Smooth S-curve micro-contrast (preserves highlights & shadows without clipping)
    if (abs(CONTRAST_S) > 0.001) {
        vec3 scurve = rgb * rgb * (3.0 - 2.0 * rgb);
        rgb = clamp(mix(rgb, scurve, CONTRAST_S), 0.0, 1.0);
    }

    // 4. Skin-safe smart vibrance (boosts muted colors more than already vivid ones)
    if (abs(VIBRANCE) > 0.001) {
        float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
        float maxC = max(rgb.r, max(rgb.g, rgb.b));
        float minC = min(rgb.r, min(rgb.g, rgb.b));
        float sat = maxC - minC;

        // Protect natural skin hues (warm red > green > blue)
        float isWarm = clamp((rgb.r - rgb.g) * 4.0, 0.0, 1.0) *
                       clamp((rgb.g - rgb.b) * 4.0, 0.0, 1.0);
        float skinGuard = 1.0 - 0.55 * isWarm;

        float boost = VIBRANCE * (1.0 - sat) * skinGuard;
        rgb = clamp(mix(vec3(luma), rgb, 1.0 + boost), 0.0, 1.0);
    }

    return vec4(rgb, px.a);
}
