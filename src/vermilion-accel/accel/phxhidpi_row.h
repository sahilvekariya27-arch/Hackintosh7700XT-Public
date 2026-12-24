// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// QHD output. x86_64 SSSE3, separate integer weights for B, G, R and A.
// Like nvIopRowSSE, restore the caller's XMM state before leaving this leaf.
// No calls, allocation, locks, AVX or floating point in the row loop.
#pragma once
#include "phxhidpi.h"
namespace phxhidpi {
static_assert(sizeof(Pair)==48 && offsetof(Pair,offset)==32,"filter table layout");
// L10R is 2:10:10:10. Match the native copy's truncation to B,G,R.
alignas(16) static constexpr uint32_t rowConstants[5][4] = {
    {0x04004000,0x04004000,0x04004000,0x04004000},{65280,65280,65280,65280},
    {0xff00ff,0xff00ff,0xff00ff,0xff00ff},
    {0xff000000u,0xff000000u,0xff000000u,0xff000000u},
    {0x200020,0x200020,0x200020,0x200020}
};

template<bool ten>
static inline void row(const Pair *pairs, const uint8_t *top, const uint8_t *bottom,
                       uint8_t *dst, unsigned frac) {
    alignas(16) unsigned char saved[16*10];
    const Pair *end = pairs + width/2;
    __asm__ volatile(
        "movdqa %%xmm0, 0(%[save])\n\t"  "movdqa %%xmm1, 16(%[save])\n\t"
        "movdqa %%xmm2, 32(%[save])\n\t" "movdqa %%xmm3, 48(%[save])\n\t"
        "movdqa %%xmm4, 64(%[save])\n\t" "movdqa %%xmm5, 80(%[save])\n\t"
        "movdqa %%xmm6, 96(%[save])\n\t" "movdqa %%xmm7, 112(%[save])\n\t"
        "movdqa %%xmm8, 128(%[save])\n\t" "movdqa %%xmm9, 144(%[save])\n\t"
        "movd %[vertical], %%xmm4\n\t"
        "pshuflw $0, %%xmm4, %%xmm4\n\t" "punpcklqdq %%xmm4, %%xmm4\n\t"
        "movdqa 0(%[c]), %%xmm5\n\t"  "movdqa 16(%[c]), %%xmm6\n\t"
        "movdqa 32(%[c]), %%xmm7\n\t" "movdqa 48(%[c]), %%xmm8\n\t"
        "movdqa 64(%[c]), %%xmm9\n\t"
        "1:\n\t"
        "movl 32(%[p]), %%eax\n\t"
        "movdqu (%[t],%%rax), %%xmm0\n\t" "movdqu (%[b],%%rax), %%xmm1\n\t"
        ".if %c[ten]\n\t"
        // One unsigned high-half multiply shifts alternate 16-bit lanes by
        // two (B) and six (R) bits. Green crosses the 16-bit boundary.
        "movdqa %%xmm0, %%xmm2\n\t" "movdqa %%xmm1, %%xmm3\n\t"
        "pmulhuw %%xmm5, %%xmm0\n\t" "pmulhuw %%xmm5, %%xmm1\n\t"
        "psrld $4, %%xmm2\n\t" "psrld $4, %%xmm3\n\t"
        "pand %%xmm7, %%xmm0\n\t" "pand %%xmm7, %%xmm1\n\t"
        "pand %%xmm6, %%xmm2\n\t" "pand %%xmm6, %%xmm3\n\t"
        "por %%xmm2, %%xmm0\n\t" "por %%xmm3, %%xmm1\n\t"
        ".endif\n\t"
        "movdqa (%[p]), %%xmm2\n\t" "movdqa 16(%[p]), %%xmm3\n\t"
        "pshufb %%xmm2, %%xmm0\n\t" "pshufb %%xmm2, %%xmm1\n\t"
        "pmaddubsw %%xmm3, %%xmm0\n\t" "pmaddubsw %%xmm3, %%xmm1\n\t"
        "psubw %%xmm0, %%xmm1\n\t" "pmulhrsw %%xmm4, %%xmm1\n\t"
        "paddw %%xmm9, %%xmm0\n\t" "paddw %%xmm1, %%xmm0\n\t"
        "psrlw $6, %%xmm0\n\t" "packuswb %%xmm0, %%xmm0\n\t"
        ".if %c[ten]\n\t" "por %%xmm8, %%xmm0\n\t" ".endif\n\t"
        "movq %%xmm0, %%rax\n\t" "movnti %%rax, (%[d])\n\t"
        "addq $48, %[p]\n\t" "addq $8, %[d]\n\t" "cmpq %[end], %[p]\n\t" "jne 1b\n\t"
        "movdqa 0(%[save]), %%xmm0\n\t"  "movdqa 16(%[save]), %%xmm1\n\t"
        "movdqa 32(%[save]), %%xmm2\n\t" "movdqa 48(%[save]), %%xmm3\n\t"
        "movdqa 64(%[save]), %%xmm4\n\t" "movdqa 80(%[save]), %%xmm5\n\t"
        "movdqa 96(%[save]), %%xmm6\n\t" "movdqa 112(%[save]), %%xmm7\n\t"
        "movdqa 128(%[save]), %%xmm8\n\t" "movdqa 144(%[save]), %%xmm9\n\t"
        : [p] "+&r"(pairs), [d] "+&r"(dst)
        : [t] "r"(top), [b] "r"(bottom), [end] "r"(end), [c] "r"(rowConstants), [save] "r"(saved),
          [ten] "i"(ten), [vertical] "r"(frac << 9)
        : "rax", "memory", "cc");
}

// At 4608 -> 2560, ten output pixels cover exactly 18 input pixels.
// The shuffles and weights repeat every five pairs. Process two such groups
// together for 16-byte stores. Keep the original loop for every other ratio
// and for destinations that are only eight-byte aligned.
inline bool useNineFifths(unsigned w, const void *dst, uint32_t dp) {
    return 5ull*w == 9ull*width && !(((uintptr_t)dst | dp) & 15);
}
template<bool ten, bool singleRow>
static inline void rowNineFifths(const Pair *pairs, const uint8_t *top, const uint8_t *bottom,
                                 uint8_t *dst, unsigned frac) {
    static_assert(width % 20 == 0 && width > 16*20, "complete groups and bounded lookahead");
    alignas(16) unsigned char saved[16*13];
    const uint8_t *end = dst + width*4;
    // One group advances by 80 output and 144 input bytes. Stop issuing
    // prefetches 16 groups before the end, including on the final row.
    const uint8_t *limit = dst + (width-16*20)*4;
    __asm__ volatile(
        "movdqa %%xmm0, 0(%[save])\n\t"  "movdqa %%xmm1, 16(%[save])\n\t"
        "movdqa %%xmm2, 32(%[save])\n\t" "movdqa %%xmm3, 48(%[save])\n\t"
        "movdqa %%xmm4, 64(%[save])\n\t" "movdqa %%xmm5, 80(%[save])\n\t"
        "movdqa %%xmm6, 96(%[save])\n\t" "movdqa %%xmm7, 112(%[save])\n\t"
        "movdqa %%xmm8, 128(%[save])\n\t" "movdqa %%xmm9, 144(%[save])\n\t"
        "movd %[vertical], %%xmm4\n\t"
        "pshuflw $0, %%xmm4, %%xmm4\n\t" "punpcklqdq %%xmm4, %%xmm4\n\t"
        "movdqa 0(%[c]), %%xmm5\n\t"  "movdqa 16(%[c]), %%xmm6\n\t"
        "movdqa 32(%[c]), %%xmm7\n\t" "movdqa 48(%[c]), %%xmm8\n\t"
        "movdqa 64(%[c]), %%xmm9\n\t"
        "movdqa %%xmm10, 160(%[save])\n\t" "movdqa %%xmm11, 176(%[save])\n\t"
        "movdqa %%xmm12, 192(%[save])\n\t"
        "movdqa 0(%[p]), %%xmm10\n\t" "movdqa 48(%[p]), %%xmm11\n\t"
        "1:\n\t"
        "cmpq %[limit], %[d]\n\t" "jae 2f\n\t"
        "prefetcht0 2304(%[t])\n\t"
        ".if %c[both]\n\t" "prefetcht0 2304(%[b])\n\t" ".endif\n\t"
        "2:\n\t"
        // All conditionals inside .irp are evaluated by the assembler.
        // For pair j the first source index is floor((18*j+2)/5).
        ".irp j,0,1,2,3,4,5,6,7,8,9\n\t"
        "movdqu (((18*\\j+2)/5)*4)(%[t]), %%xmm0\n\t"
        ".if %c[both]\n\t" "movdqu (((18*\\j+2)/5)*4)(%[b]), %%xmm1\n\t" ".endif\n\t"
        ".if %c[ten]\n\t"
        // Shift B and R with one multiply. Green crosses a lane boundary.
        "movdqa %%xmm0, %%xmm2\n\t" "pmulhuw %%xmm5, %%xmm0\n\t"
        "psrld $4, %%xmm2\n\t" "pand %%xmm7, %%xmm0\n\t"
        "pand %%xmm6, %%xmm2\n\t" "por %%xmm2, %%xmm0\n\t"
        ".if %c[both]\n\t"
        "movdqa %%xmm1, %%xmm3\n\t" "pmulhuw %%xmm5, %%xmm1\n\t"
        "psrld $4, %%xmm3\n\t" "pand %%xmm7, %%xmm1\n\t"
        "pand %%xmm6, %%xmm3\n\t" "por %%xmm3, %%xmm1\n\t"
        ".endif\n\t"
        ".endif\n\t"
        "movdqa (16+48*(\\j %% 5))(%[p]), %%xmm3\n\t"
        // Only the second pair in each period uses overlapping taps.
        ".if (\\j %% 5) == 1\n\t"
        "pshufb %%xmm11, %%xmm0\n\t"
        ".if %c[both]\n\t" "pshufb %%xmm11, %%xmm1\n\t" ".endif\n\t"
        ".else\n\t"
        "pshufb %%xmm10, %%xmm0\n\t"
        ".if %c[both]\n\t" "pshufb %%xmm10, %%xmm1\n\t" ".endif\n\t"
        ".endif\n\t"
        "pmaddubsw %%xmm3, %%xmm0\n\t"
        ".if %c[both]\n\t"
        "pmaddubsw %%xmm3, %%xmm1\n\t"
        "psubw %%xmm0, %%xmm1\n\t" "pmulhrsw %%xmm4, %%xmm1\n\t"
        "paddw %%xmm1, %%xmm0\n\t"
        ".endif\n\t"
        "paddw %%xmm9, %%xmm0\n\t" "psrlw $6, %%xmm0\n\t"
        ".if (\\j & 1)\n\t"
        "packuswb %%xmm0, %%xmm12\n\t"
        ".if %c[ten]\n\t" "por %%xmm8, %%xmm12\n\t" ".endif\n\t"
        "movntdq %%xmm12, (8*(\\j-1))(%[d])\n\t"
        ".else\n\t"
        "movdqa %%xmm0, %%xmm12\n\t"
        ".endif\n\t"
        ".endr\n\t"
        "addq $144, %[t]\n\t" "addq $144, %[b]\n\t"
        "addq $80, %[d]\n\t" "cmpq %[end], %[d]\n\t" "jne 1b\n\t"
        "movdqa 160(%[save]), %%xmm10\n\t" "movdqa 176(%[save]), %%xmm11\n\t"
        "movdqa 192(%[save]), %%xmm12\n\t"
        "movdqa 0(%[save]), %%xmm0\n\t"  "movdqa 16(%[save]), %%xmm1\n\t"
        "movdqa 32(%[save]), %%xmm2\n\t" "movdqa 48(%[save]), %%xmm3\n\t"
        "movdqa 64(%[save]), %%xmm4\n\t" "movdqa 80(%[save]), %%xmm5\n\t"
        "movdqa 96(%[save]), %%xmm6\n\t" "movdqa 112(%[save]), %%xmm7\n\t"
        "movdqa 128(%[save]), %%xmm8\n\t" "movdqa 144(%[save]), %%xmm9\n\t"
        : [d] "+&r"(dst),
          [t] "+&r"(top), [b] "+&r"(bottom)
        : [p] "r"(pairs), [both] "i"(!singleRow), [limit] "r"(limit),
          [end] "r"(end), [c] "r"(rowConstants), [save] "r"(saved),
          [ten] "i"(ten), [vertical] "r"(frac << 9)
        : "memory", "cc");
}
template<bool ten>
static inline void scaleNineFifths(const Pair *pairs, const uint8_t *src, uint32_t pitch,
                                  uint8_t *dst, unsigned fraction) {
    // At a pixel center the second row has zero weight.
    if (fraction) rowNineFifths<ten,false>(pairs,src,src+pitch,dst,fraction);
    else rowNineFifths<ten,true>(pairs,src,src+pitch,dst,0);
}
inline bool copy(const Plan &plan, const Mode &m, const void *src, uint32_t pitch, uint64_t srcBytes,
                 void *dst, uint32_t dp, uint64_t dstBytes, bool l10r) {
    if (!src || !dst || plan.id != m.id || lookup(m.id) != &m || m.id == 1 || ((uintptr_t)dst & 7) || (dp & 7) ||
        !fits(m.w,m.h,pitch,srcBytes) || !fits(width,height,dp,dstBytes)) return false;
    const bool fixed = useNineFifths(m.w,dst,dp);
    for (uint32_t y=0; y<height; ++y) {
        const Tap a=plan.rows[y];
        const uint8_t *s=(const uint8_t *)src+(uint64_t)a.i*pitch;
        uint8_t *d=(uint8_t *)dst+(uint64_t)y*dp;
        if (fixed) {
            if (l10r) scaleNineFifths<true>(plan.pairs,s,pitch,d,a.fraction);
            else scaleNineFifths<false>(plan.pairs,s,pitch,d,a.fraction);
        } else if (l10r) row<true>(plan.pairs,s,s+pitch,d,a.fraction);
        else row<false>(plan.pairs,s,s+pitch,d,a.fraction);
    }
    __asm__ volatile("sfence" ::: "memory");
    return true;
}
}
