// The entries of `by_hash::MISS_CODE`: data only, read by the code there (which says what
// an entry means); not part of the translator's identity (`crate::sources`): each
// program's cache key takes what applies to it (`crate::emit::rules_for`).
&[
    // CS_TraceShadowRays_FullAdaptive (dbdbf36298727135): the owner-match branches of trace 2,
    // one in each of its two walks (the light's structure from the view heap, and the pass's
    // fixed view). Each is an `s_cbranch_vccnz` on the lanes whose candidate triangle's owner
    // key (instance +48 / triangle words, 0xae68 / 0xd990) differs from the light's, whose mask
    // the translator refuses ("a lane mask holding lanes elsewhere read as data") and with it
    // the whole program: the local lights' shadow mask then is not written. Both lie in the
    // candidate body, which a walk reaches only at a triangle it hits; under
    // `LARP_SOFT_RT_MISS` every node test answers a miss and no lane gets there, so the
    // branch is never taken and `s_nop` in its place changes nothing the program does. The
    // ray-query replacement (shaders/replace/dbdbf36298727135.compute.hlsl) started from the
    // same two `s_nop`s.
    Code { len: 72512, fnv: 0xb9d235c29630452e, every_host: false, from: 0xae80, to: 0xae84, words: &[] },
    Code { len: 72512, fnv: 0xb9d235c29630452e, every_host: false, from: 0xd9a8, to: 0xd9ac, words: &[] },
]
