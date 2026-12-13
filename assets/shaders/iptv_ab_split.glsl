//!HOOK LUMA
//!BIND HOOKED
//!BIND ORIG_LUMA
//!DESC IPTV A/B Split Luma
#define SPLIT_X 0.50
vec4 hook() {
    if (HOOKED_pos.x < SPLIT_X) {
        return ORIG_LUMA_tex(ORIG_LUMA_pos);
    }
    return HOOKED_tex(HOOKED_pos);
}

//!HOOK CHROMA
//!BIND HOOKED
//!BIND ORIG_CHROMA
//!DESC IPTV A/B Split Chroma
#define SPLIT_X 0.50
vec4 hook() {
    if (HOOKED_pos.x < SPLIT_X) {
        return ORIG_CHROMA_tex(ORIG_CHROMA_pos);
    }
    return HOOKED_tex(HOOKED_pos);
}

//!HOOK MAIN
//!BIND HOOKED
//!BIND ORIG_MAIN
//!DESC IPTV A/B Split Main
#define SPLIT_X 0.50
vec4 hook() {
    if (HOOKED_pos.x < SPLIT_X) {
        return ORIG_MAIN_tex(ORIG_MAIN_pos);
    }
    return HOOKED_tex(HOOKED_pos);
}

//!HOOK POSTKERNEL
//!BIND HOOKED
//!BIND ORIG_POST
//!DESC IPTV A/B Split Postkernel
#define SPLIT_X 0.50
vec4 hook() {
    if (HOOKED_pos.x < SPLIT_X) {
        return ORIG_POST_tex(ORIG_POST_pos);
    }
    return HOOKED_tex(HOOKED_pos);
}

//!HOOK OUTPUT
//!BIND HOOKED
//!BIND ORIG_OUT
//!DESC IPTV A/B Split Output
#define SPLIT_X 0.50
vec4 hook() {
    if (HOOKED_pos.x < SPLIT_X) {
        return ORIG_OUT_tex(ORIG_OUT_pos);
    }
    return HOOKED_tex(HOOKED_pos);
}
