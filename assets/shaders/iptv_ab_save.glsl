//!HOOK LUMA
//!BIND HOOKED
//!SAVE ORIG_LUMA
//!DESC IPTV A/B Save Original Luma
vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}

//!HOOK CHROMA
//!BIND HOOKED
//!SAVE ORIG_CHROMA
//!DESC IPTV A/B Save Original Chroma
vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}

//!HOOK MAIN
//!BIND HOOKED
//!SAVE ORIG_MAIN
//!DESC IPTV A/B Save Original Main
vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}

//!HOOK POSTKERNEL
//!BIND HOOKED
//!SAVE ORIG_POST
//!DESC IPTV A/B Save Original Postkernel
vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}

//!HOOK OUTPUT
//!BIND HOOKED
//!SAVE ORIG_OUT
//!DESC IPTV A/B Save Original Output
vec4 hook() {
    return HOOKED_tex(HOOKED_pos);
}
