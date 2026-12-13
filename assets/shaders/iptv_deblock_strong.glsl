//!HOOK LUMA
//!BIND HOOKED
//!DESC IPTV Strong SD/Low-Bitrate Compression & Mosquito Noise Cleaner
// Designed for heavily compressed SD (480p/576p) or low-bitrate 720p IPTV streams
// prior to neural upscaling. Preserves strong edges while flattening flat-area blocks.

#define SIGMA_R 0.045
#define STRENGTH 0.85

vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    float c = center.r;

    float inv2SigmaR2 = 1.0 / (2.0 * SIGMA_R * SIGMA_R);
    float sum = c * 1.2;
    float wSum = 1.2;

    for (int y = -2; y <= 2; y++) {
        for (int x = -2; x <= 2; x++) {
            if (x == 0 && y == 0) continue;
            float dist2 = float(x * x + y * y);
            float spatial = exp(-dist2 / 4.5);
            float s = HOOKED_texOff(vec2(float(x), float(y))).r;
            float diff = s - c;
            float w = spatial * exp(-(diff * diff) * inv2SigmaR2);
            sum += s * w;
            wSum += w;
        }
    }

    float filtered = sum / wSum;
    center.r = mix(c, filtered, STRENGTH);
    return center;
}
