#include "team.h"
#include "ops.h"
#include <algorithm>
#include <cmath>
#include <arm_neon.h>

namespace xa_util {
namespace {
using Vec = float32x4_t;

} // namespace

// Polynomial and range reduction follow ONNX Runtime MLAS compute.cpp
// (MIT, see THIRD_PARTY.md). Match the four-lane sum and scalar remainder.
static inline Vec neg_exp(Vec x) {
  x = vmaxq_f32(x, vdupq_n_f32(-88.3762626647949f));
  Vec z = vfmaq_n_f32(vdupq_n_f32(12582912.f), x, 1.44269504088896341f);
  Vec m = z - 12582912.f;
  x = vfmaq_n_f32(x, m, -6.93145752e-1f);
  x = vfmaq_n_f32(x, m, -1.42860677e-6f);
  Vec scale = vreinterpretq_f32_u32(vshlq_n_u32(vreinterpretq_u32_f32(z), 23) + 0x3f800000u);
  Vec y = vdupq_n_f32(0x1.694000p-10f);
  for (float c : {0x1.125edcp-7f, 0x1.555b5ap-5f, 0x1.555450p-3f, 0x1.fffff6p-2f, 1.f, 1.f})
    y = vfmaq_f32(vdupq_n_f32(c), x, y);
  return y * scale;
}

// Beam search only needs the normalization constant, not a probability vector.
float log_sum_exp(const float *p, int n, float high) {
  Vec sums = {};
  int j = 0;
#pragma clang loop unroll_count(4)
  for (; j + 4 <= n; j += 4)
    sums += neg_exp(vld1q_f32(p + j) - high);
  float sum = vaddvq_f32(sums);
  for (; j < n; ++j)
    sum += std::exp(p[j] - high);
  return high + std::log(sum);
}

void softmax(float *scores, int rows, int n, int stride) {
  for (int i = 0; i < rows; i++) {
    float *p = scores + i * stride;
    Vec top = vdupq_n_f32(-INFINITY);
    int j = 0;
    Vec top1 = top, top2 = top, top3 = top;
    for (; j + 16 <= n; j += 16) {
      top = vmaxq_f32(top, vld1q_f32(p + j));
      top1 = vmaxq_f32(top1, vld1q_f32(p + j + 4));
      top2 = vmaxq_f32(top2, vld1q_f32(p + j + 8));
      top3 = vmaxq_f32(top3, vld1q_f32(p + j + 12));
    }
    top = vmaxq_f32(vmaxq_f32(top, top1), vmaxq_f32(top2, top3));
    for (; j + 4 <= n; j += 4)
      top = vmaxq_f32(top, vld1q_f32(p + j));
    float mx = vmaxvq_f32(top);
    for (; j < n; j++)
      mx = std::max(mx, p[j]);
    Vec sums = {};
#pragma clang loop unroll_count(4)
    for (j = 0; j + 4 <= n; j += 4) {
      auto v = neg_exp(vld1q_f32(p + j) - mx);
      vst1q_f32(p + j, v);
      sums += v;
    }
    float sum = vaddvq_f32(sums);
    if (j < n) {
      vst1q_f32(p + j, neg_exp(vld1q_f32(p + j) - mx));
      for (; j < n; j++)
        sum += p[j];
    }
    float inv = 1.f / sum;
    for (j = 0; j < n; j += 4)
      vst1q_f32(p + j, vld1q_f32(p + j) * inv);
  }
}

} // namespace xa_util
