// Only this translation unit needs SME2. All blocks use 64 byte streaming vectors.
#include "kernels.h"
#include <arm_sme.h>
namespace xa::sme {
__arm_locally_streaming __attribute__((noinline)) uint64_t width() { return svcntb(); }

// X-ASR has per-tensor symmetric int8 weights, so no activation row sums
// are needed. The input is dynamically quantized to u8 for each projection.
template <int I, bool residual = false>
static inline __attribute__((always_inline)) void emit(float *p, unsigned r, svbool_t pg,
                                                       svint32_t mean, svfloat32_t bias,
                                                       float scale) __arm_streaming __arm_in("za") {
  auto all = svptrue_b32();
  auto val = svread_hor_za32_s32_m(svundef_s32(), all, I, r);
  auto f = svcvt_f32_s32_x(all, svsub_s32_x(all, val, mean));
  auto value = svadd_f32_x(all, svmul_n_f32_x(all, f, scale), bias);
  if constexpr (residual)
    value = svadd_f32_x(pg, svld1_f32(pg, p), value);
  svst1_f32(pg, p, value);
}

template <bool full, bool residual>
static inline __attribute__((always_inline)) void
dot(const uint8_t *l, const int8_t *w, int k, float *y, int n, bool wide, svint32_t lo,
    svint32_t hi, svfloat32_t bl, svfloat32_t bh, float scale) __arm_streaming __arm_inout("za") {
  auto pb = svptrue_b8(), p = svptrue_b32();
  svzero_za();
#pragma clang loop unroll_count(4)
  for (int r = 0; r < k; r += 4, l += 128, w += 128) {
    auto l0 = svld1_u8(pb, l);
    auto w0 = svld1_s8(pb, w), w1 = svld1_s8(pb, w + 64);
    svusmopa_za32_u8_m(0, pb, pb, l0, w0);
    svusmopa_za32_u8_m(1, pb, pb, l0, w1);
    if constexpr (full) {
      auto l1 = svld1_u8(pb, l + 64);
      svusmopa_za32_u8_m(2, pb, pb, l1, w0);
      svusmopa_za32_u8_m(3, pb, pb, l1, w1);
    }
  }
  for (unsigned r = 0; r < 16; r++, y += n) {
    emit<0, residual>(y, r, p, lo, bl, scale);
    if (residual || wide)
      emit<1, residual>(y + 16, r, p, hi, bh, scale);
    if constexpr (full) {
      emit<2, residual>(y + 16 * n, r, p, lo, bl, scale);
      if (residual || wide)
        emit<3, residual>(y + 16 * n + 16, r, p, hi, bh, scale);
    }
  }
}

#ifdef XA_INT4
#include "../int4/panel.h"
#endif
template <bool residual>
static inline __attribute__((always_inline)) void
multiply(const Linear &b, const xa_util::Quant &a, int rows, float *dst, int begin,
         int end) __arm_streaming __arm_inout("za") {
  const auto p = svptrue_b32();
  const int k = b.k, n = b.n;
#ifdef XA_INT4
  if (b.group) {
    multiply4<residual>(b, a, rows, dst, begin, end);
    return;
  }
#endif
  float scale = a.scale * (*b.scale);
  for (int j = begin; j < end; j += 32) {
    auto lo = svmul_n_s32_x(p, svld1_s32(p, b.sums + j), a.zero);
    auto hi = svmul_n_s32_x(p, svld1_s32(p, b.sums + j + 16), a.zero);
    auto bl = svld1_f32(p, b.bias + j), bh = svld1_f32(p, b.bias + j + 16);
    int i = 0;
    for (; i + 16 < rows; i += 32)
      dot<true, residual>(a.packed + i * k, b.weights + j * k, k, dst + i * n + j, n, j + 16 < n,
                          lo, hi, bl, bh, scale);
    if (i < rows)
      dot<false, residual>(a.packed + i * k, b.weights + j * k, k, dst + i * n + j, n, j + 16 < n,
                           lo, hi, bl, bh, scale);
  }
}

__arm_locally_streaming __arm_new("za") void matmul(const Linear &b, const xa_util::Quant &a, int rows,
                                                    float *dst, int begin, int end) {
  multiply<false>(b, a, rows, dst, begin, end);
}
__arm_locally_streaming __arm_new("za") void update(const Linear &b, const xa_util::Quant &a, int rows,
                                                    float *state) {
  // All residual widths are whole 32-channel tiles.
  multiply<true>(b, a, rows, state, 0, b.n);
}

// Transpose a panel directly through ZA. Tail rows and columns may not be read.
static inline __attribute__((always_inline)) void
flip(const float *x, int sx, float *y, int sy, int m, int n) __arm_streaming __arm_inout("za") {
  auto p = svptrue_b32();
  for (int j = 0; j < n; j += 16) {
    int count = std::min(16, n - j);
    auto pn = svwhilelt_b32_s32(0, count);
    for (unsigned r = 0; r < 16; r++) {
      if (r < unsigned(m))
        svld1_hor_za32(0, r, pn, x + r * sx + j);
      else
        svwrite_hor_za32_f32_m(0, r, p, svdup_f32(0.f));
      if (r + 16 < unsigned(m))
        svld1_hor_za32(1, r, pn, x + (16 + r) * sx + j);
      else
        svwrite_hor_za32_f32_m(1, r, p, svdup_f32(0.f));
    }
    for (int r = 0; r < count; r++) {
      auto dst = y + (j + r) * sy;
      svst1_ver_za32(0, r, p, dst);
      svst1_ver_za32(1, r, p, dst + 16);
    }
  }
}
__arm_locally_streaming __arm_new("za") void transpose(const float *x, int sx, float *y, int sy,
                                                       int m, int n) {
  for (int i = 0; i < m; i += 32)
    flip(x + i * sx, sx, y + i, sy, std::min(m - i, 32), n);
}

template <int I>
static inline __attribute__((always_inline)) void
store(float *dst, int r, svbool_t pg, svfloat32_t b) __arm_streaming __arm_in("za") {
  auto val = svread_hor_za32_f32_m(svundef_f32(), pg, I, r);
  svst1_f32(pg, dst, svadd_f32_x(pg, val, b));
}

__arm_locally_streaming __arm_new("za") void gemm(const float *x, int sx, const float *b, int sb,
                                                  float *y, int sy, int m, int n, int k,
                                                  const float *bias) {
  alignas(64) float panel[32 * 768];
  auto p = svptrue_b32();
  for (int i = 0; i < m; i += 32) {
    int nr = std::min(m - i, 32);
    flip(x + i * sx, sx, panel, 32, nr, k);
    for (int j = 0; j < n; j += 32) {
      auto pl = svwhilelt_b32_s32(j, n), ph = svwhilelt_b32_s32(j + 16, n);
      auto a = panel;
      auto w = b + j;
      svzero_za();
      if (j + 16 < n) {
        for (int z = 0; z < k; z++, a += 32, w += sb) {
          auto l = svld1_f32(p, a), h = svld1_f32(p, a + 16);
          auto t = svld1_f32(pl, w), u = svld1_f32(ph, w + 16);
          svmopa_za32_f32_m(0, p, pl, l, t);
          svmopa_za32_f32_m(1, p, ph, l, u);
          svmopa_za32_f32_m(2, p, pl, h, t);
          svmopa_za32_f32_m(3, p, ph, h, u);
        }
      } else {
        for (int z = 0; z < k; z++, a += 32, w += sb) {
          auto t = svld1_f32(pl, w);
          svmopa_za32_f32_m(0, p, pl, svld1_f32(p, a), t);
          svmopa_za32_f32_m(2, p, pl, svld1_f32(p, a + 16), t);
        }
      }
      auto bl = bias ? svld1_f32(pl, bias + j) : svdup_f32(0);
      auto bh = bias && j + 16 < n ? svld1_f32(ph, bias + j + 16) : svdup_f32(0);
      for (int r = 0; r < std::min(nr, 16); r++) {
        auto dst = y + (i + r) * sy + j;
        store<0>(dst, r, pl, bl);
        if (j + 16 < n)
          store<1>(dst + 16, r, ph, bh);
        if (r + 16 < nr) {
          store<2>(dst + sy * 16, r, pl, bl);
          if (j + 16 < n)
            store<3>(dst + sy * 16 + 16, r, ph, bh);
        }
      }
    }
  }
}
// A small set of successive frames or beam paths shares the same read
// of the 5000-token joiner. Keep each path's zero point and scale.
__arm_locally_streaming __arm_new("za") void joint(const Decoder &d, const Joined &x, int rows,
                                                   float *dst) {
  auto pb = svptrue_b8(), p = svptrue_b32();
  auto w = d.join;
  for (int j = 0; j < vocab; j += 64) {
    svzero_za();
    for (int k = 0; k < 128; k++, w += 256) {
      auto a = svld1_u8(pb, reinterpret_cast<const uint8_t *>(x.data[k]));
      svusmopa_za32_u8_m(0, pb, pb, a, svld1_s8(pb, w));
      svusmopa_za32_u8_m(1, pb, pb, a, svld1_s8(pb, w + 64));
      svusmopa_za32_u8_m(2, pb, pb, a, svld1_s8(pb, w + 128));
      svusmopa_za32_u8_m(3, pb, pb, a, svld1_s8(pb, w + 192));
    }
    auto s0 = svld1_s32(p, d.sums + j), s1 = svld1_s32(p, d.sums + j + 16);
    auto s2 = svld1_s32(p, d.sums + j + 32), s3 = svld1_s32(p, d.sums + j + 48);
    auto b0 = svld1_f32(p, d.offset + j), b1 = svld1_f32(p, d.offset + j + 16);
    auto b2 = svld1_f32(p, d.offset + j + 32), b3 = svld1_f32(p, d.offset + j + 48);
    for (int r = 0; r < rows; r++) {
      int z = x.zero[r];
      float sc = x.scale[r] * d.scale;
      auto y = dst + r * vocab_pad + j;
      emit<0>(y, r, p, svmul_n_s32_x(p, s0, z), b0, sc);
      emit<1>(y + 16, r, p, svmul_n_s32_x(p, s1, z), b1, sc);
      emit<2>(y + 32, r, p, svmul_n_s32_x(p, s2, z), b2, sc);
      emit<3>(y + 48, r, p, svmul_n_s32_x(p, s3, z), b3, sc);
    }
  }
}
} // namespace xa::sme
