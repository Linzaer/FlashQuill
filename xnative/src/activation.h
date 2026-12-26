#pragma once
#include <arm_neon.h>
namespace xa {
using V = float32x4_t;
// Four four-byte groups, ready to interleave into a panel for USMOPA.
// Preserve division, round-to-nearest-even and zero point separately.
static inline uint32x4_t quant16(const float *src, V scale, int16x8_t zero) {
  int32x4_t c[4];
  for (int t = 0; t < 4; t++)
    c[t] = vcvtnq_s32_f32(vld1q_f32(src + 4 * t) / scale);
  auto low = vqaddq_s16(vqmovn_high_s32(vqmovn_s32(c[0]), c[1]), zero);
  auto high = vqaddq_s16(vqmovn_high_s32(vqmovn_s32(c[2]), c[3]), zero);
  return vreinterpretq_u32_u8(vqmovun_high_s16(vqmovun_s16(low), high));
}

// Exp follows the same MLAS polynomial as the shared softmax. For the
// softplus caller exp(x) may be replaced by 0 once 1+exp(x) rounds to 1.
static inline V exp4(V x) {
  x = vminq_f32(vdupq_n_f32(88.72f), vmaxq_f32(x, vdupq_n_f32(-20.f)));
  V z = vfmaq_n_f32(vdupq_n_f32(12582912.f), x, 1.44269504088896341f);
  V m = z - 12582912.f;
  V r = vfmaq_n_f32(x, m, -.693145752f);
  r = vfmaq_n_f32(r, m, -1.42860677e-6f);
  V scale = vreinterpretq_f32_u32(vshlq_n_u32(vreinterpretq_u32_f32(z), 23) + 0x3f000000u);
  V y = vdupq_n_f32(0x1.694000p-10f);
  for (float c : {0x1.125edcp-7f, 0x1.555b5ap-5f, 0x1.555450p-3f, 0x1.fffff6p-2f, 1.f, 1.f})
    y = vfmaq_f32(vdupq_n_f32(c), r, y);
  return (y + y) * scale;
}

// Rational approximation around 1 for log of a positive normal float.
// Coefficients as used by Eigen 1d8b82b0. Keep the roundings of exp, +1, log.
static inline V log4(V x) {
  auto bits = vreinterpretq_s32_f32(x);
  // Fold the sqrt(0.5) threshold into the exponent extraction. Power
  // of two scaling and subtraction are exact throughout this interval.
  auto exponent = vshrq_n_s32(bits - 0x3f3504f3, 23);
  V e = vcvtq_f32_s32(exponent);
  V r = vreinterpretq_f32_s32(bits - vshlq_n_s32(exponent, 23)) - 1.f;
  V a = vfmaq_n_f32(vdupq_n_f32(1.f), r, .18256296349849254f);
  V b = vfmaq_n_f32(vdupq_n_f32(.5992324959082352f), r, .049616247954120038f);
  b = vfmaq_f32(vdupq_n_f32(1.5f), r, b);
  a = vfmaq_f32(vdupq_n_f32(1.f), r, a);
  b = vfmaq_f32(vdupq_n_f32(1.f), r, b);
  return vfmaq_n_f32(r * a / b, e, .693147180559945309f);
}

// Rational tanh and sigmoid coefficients from ORT 1.28 MLAS (MIT).
template <size_t N> static inline V poly(V t, const float (&c)[N]) {
  V f = vdupq_n_f32(c[0]);
#pragma clang loop unroll(full)
  for (unsigned i = 1; i < N; i++)
    f = vfmaq_f32(vdupq_n_f32(c[i]), f, t);
  return f;
}
static inline V tanh4(V x) {
  constexpr float num[] = {-2.76076847742355e-16f, 2.00018790482477e-13f, -8.60467152213735e-11f,
                           5.12229709037114e-08f,  1.48572235717979e-05f, 6.37261928875436e-04f,
                           4.89352455891786e-03f};
  constexpr float den[] = {1.19825839466702e-06f, 1.18534705686654e-04f, 2.26843463243900e-03f,
                           4.89352518554385e-03f};
  auto v = vmaxq_f32(vdupq_n_f32(-9), vminq_f32(x, vdupq_n_f32(9)));
  return v * poly(v * v, num) / poly(v * v, den);
}
static inline V sigmoid4(V x) {
  constexpr float num[] = {4.37031012579801e-11f, 1.15627324459942e-07f, 6.08574864600143e-05f,
                           8.51377133304701e-03f, 2.48287947061529e-01f};
  constexpr float den[] = {6.10247389755681e-13f, 5.76102136993427e-09f, 6.29106785017040e-06f,
                           1.70198817374094e-03f, 1.16817656904453e-01f, 9.93151921023180e-01f};
  auto v = vmaxq_f32(vdupq_n_f32(-18), vminq_f32(x, vdupq_n_f32(18)));
  return vminq_f32(vdupq_n_f32(1.f),
                   vmaxq_f32(vdupq_n_f32(0), .5f + v * poly(v * v, num) / poly(v * v, den)));
}
} // namespace xa
