//!HOOK LUMA
//!BIND HOOKED
//!DESC IPTV Light Edge-Preserving Deblock & Compression Cleanup
// Removes subtle H.264/HEVC low-bitrate blockiness & mosquito noise
// before neural upscalers (FSRCNNX) run, without blurring real edges.

#define SIGMA_R 0.026
#define STRENGTH 0.65

vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    float c = center.r;

    float inv2SigmaR2 = 1.0 / (2.0 * SIGMA_R * SIGMA_R);
    float sum = c * 1.0;
    float wSum = 1.0;

    // 4-connected cardinal neighbors (weight 0.75)
    vec2 offs[8];
    offs[0] = vec2(-1.0,  0.0);
    offs[1] = vec2( 1.0,  0.0);
    offs[2] = vec2( 0.0, -1.0);
    offs[3] = vec2( 0.0,  1.0);
    // 4-connected diagonal neighbors (weight 0.50)
    offs[4] = vec2(-1.0, -1.0);
    offs[5] = vec2( 1.0, -1.0);
    offs[6] = vec2(-1.0,  1.0);
    offs[7] = vec2( 1.0,  1.0);

    for (int i = 0; i < 8; i++) {
        float s = HOOKED_texOff(offs[i]).r;
        float diff = s - c;
        float spatial = (i < 4) ? 0.75 : 0.50;
        float w = spatial * exp(-(diff * diff) * inv2SigmaR2);
        sum += s * w;
        wSum += w;
    }

    float filtered = sum / wSum;
    center.r = mix(c, filtered, STRENGTH);
    return center;
}
