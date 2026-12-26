#include "kernels.h"
#include <arm_neon.h>
#include <cmath>
#include "activation.h"
namespace xa {
template <bool stable> static inline V activate(V x, float offset, float bias) {
  V t = x - offset;
  V u = log4(1.f + exp4(stable ? -vabsq_f32(t) : t));
  if constexpr (stable)
    u += vmaxq_f32(t, vdupq_n_f32(0.f));
  else
    u = vbslq_f32(vcgtq_f32(t, vdupq_n_f32(88.72f)), t, u);
  return (u - x * .08f) - bias;
}
template <bool stable> static void apply(float *x, int n, bool right) {
  float shift = right ? 1.f : 4.f, bias = right ? .3132616877555847f : .035f;
#pragma clang loop unroll_count(4)
  for (int j = 0; j < n; j += 4)
    vst1q_f32(x + j, activate<stable>(vld1q_f32(x + j), shift, bias));
}
void stem_activation(float *x, int n, bool right) { apply<true>(x, n, right); }
void swoosh(float *x, int n, bool right) {
  chunks(n / 16, n < 18000 ? 1 : 3,
         [&](int a, int z, int) { apply<false>(x + a * 16, (z - a) * 16, right); });
}
void gated(const float *x, float *y, int m, int d) {
  for (int i = 0; i < m; i++, x += d * 2, y += d) {
#pragma clang loop unroll_count(4)
    for (int j = 0; j < d; j += 4) {
      V z = vld1q_f32(x + d + j);
      vst1q_f32(y + j, vld1q_f32(x + j) * sigmoid4(z));
    }
  }
}
void tangent(const float *x, float *y, int m, int d) {
  for (int i = 0; i < m; i++, x += d * 3, y += d) {
#pragma clang loop unroll_count(4)
    for (int j = 0; j < d; j += 4)
      vst1q_f32(y + j, tanh4(vld1q_f32(x + j)) * vld1q_f32(x + d + j));
  }
}
void combine(float *y, const float *x, const float *a, int m, int d) {
  for (int i = 0; i < m; i++, x += d, y += d)
    for (int j = 0; j < d; j++)
      y[j] = x[j] + (y[j] - x[j]) * a[j];
}
void norm(float *v, const Norm &b, int m, int d) {
  float factor = std::exp(*b.log_scale);
  for (int i = 0; i < m; i++, v += d) {
    V t[2] = {};
    for (int j = 0; j < d; j += 8)
      for (int k = 0; k < 2; k++) {
        V u = vld1q_f32(v + j + k * 4) - vld1q_f32(b.bias + j + k * 4);
        t[k] += u * u;
      }
    float sum = vaddvq_f32(t[0] + t[1]);
    float inv = factor * std::pow(sum / d, -.5f);
    for (int j = 0; j < d; j++)
      v[j] *= inv;
  }
}

void channel_conv(const float *x, float *y, int m, int d, int kernel, const Conv &c) {
  int radius = kernel / 2;
  chunks(m, m * d < 10000 ? 1 : 3, [&](int first, int end, int) {
    for (int i = first; i < end; i++) {
      int lo = std::max(-radius, -i), last = std::min(radius, m - i - 1);
      for (int j = 0; j < d; j += 16) {
        V a[4] = {}, b[4] = {};
        for (int r = lo; r <= 0; r++) {
          const float *src = x + (i + r) * d + j, *cw = c.causal.weight + (r + radius) * d + j,
                      *dw = c.chunk.weight + (r + radius) * d + j;
          for (int v = 0; v < 4; v++) {
            V f = vld1q_f32(src + v * 4);
            a[v] = vfmaq_f32(a[v], f, vld1q_f32(cw + v * 4));
            b[v] = vfmaq_f32(b[v], f, vld1q_f32(dw + v * 4));
          }
        }
        for (int r = 1; r <= last; r++) {
          const float *src = x + (i + r) * d + j, *dw = c.chunk.weight + (r + radius) * d + j;
          for (int v = 0; v < 4; v++)
            b[v] = vfmaq_f32(b[v], vld1q_f32(src + v * 4), vld1q_f32(dw + v * 4));
        }
        int last_idx = i + kernel - m;
        for (int v = 0; v < 4; v++) {
          int u = j + v * 4;
          V scale = {};
          if (i < kernel)
            scale = vld1q_f32(c.left + i * d + u);
          if (last_idx >= 0)
            scale += vld1q_f32(c.right + last_idx * d + u);
          V f = (b[v] + vld1q_f32(c.chunk.bias + u)) * (scale + 1.f) +
                (a[v] + vld1q_f32(c.causal.bias + u));
          vst1q_f32(y + i * d + u, activate<false>(f, 1.f, .3132616877555847f));
        }
      }
    }
  });
}

void quantize(const float *x, int rows, int k, xa_util::Quant &q) {
  V lo[4] = {}, hi[4] = {};
  for (int j = 0; j < rows * k; j += 16)
    for (int v = 0; v < 4; v++) {
      V z = vld1q_f32(x + j + 4 * v);
      lo[v] = vminq_f32(lo[v], z);
      hi[v] = vmaxq_f32(hi[v], z);
    }
  float l = vminvq_f32(vminq_f32(vminq_f32(lo[0], lo[1]), vminq_f32(lo[2], lo[3])));
  float h = vmaxvq_f32(vmaxq_f32(vmaxq_f32(hi[0], hi[1]), vmaxq_f32(hi[2], hi[3])));
  q.scale = l == h ? 1.f : (h - l) / 255.f;
  q.zero = std::clamp<int>(std::nearbyint(-l / q.scale), 0, 255);
  // Keep a strictly forward traversal. The stem's output aliases the
  // consumed prefix of x, with one entire packed panel of headroom.
  {
    auto scale = vdupq_n_f32(q.scale);
    auto zero = vdupq_n_s16(q.zero);
    for (int i = 0; i < rows; i += 4) {
      auto dest = q.packed + (i / 32) * 32 * k + (i % 32) * 4;
      const float *src[4];
      for (int r = 0; r < 4; r++)
        src[r] = x + std::min(i + r, rows - 1) * k;
      for (int j = 0; j < k; j += 16, dest += 512) {
        uint32x4_t u[4];
        for (int r = 0; r < 4; r++)
          u[r] = quant16(src[r] + j, scale, zero);
        auto a = vtrnq_u32(u[0], u[1]), b = vtrnq_u32(u[2], u[3]);
        for (int r = 0; r < 2; r++) {
          auto low = vcombine_u32(vget_low_u32(a.val[r]), vget_low_u32(b.val[r]));
          auto high = vcombine_u32(vget_high_u32(a.val[r]), vget_high_u32(b.val[r]));
          vst1q_u8(dest + 128 * r, vreinterpretq_u8_u32(low));
          vst1q_u8(dest + 128 * r + 256, vreinterpretq_u8_u32(high));
        }
      }
    }
  }
}
} // namespace xa
