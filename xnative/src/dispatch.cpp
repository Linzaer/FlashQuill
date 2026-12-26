// The baseline object never enters streaming mode, including at startup.
// The optional SME object may only be called after the OS feature probe.
#include "kernels.h"
#include <arm_neon.h>
#include <cstdlib>
#include <sys/sysctl.h>

namespace xa {
namespace sme {
uint64_t width();
extern decltype(xa::matmul) matmul;
extern decltype(xa::update) update;
extern decltype(xa::transpose) transpose;
extern decltype(xa::gemm) gemm;
extern decltype(xa::joint) joint;
}
static bool accelerated() {
  static const bool available = [] {
    int flag = 0;
    size_t size = sizeof(flag);
    return !std::getenv("XASR_FORCE_NEON") &&
           !sysctlbyname("hw.optional.arm.FEAT_SME2", &flag, &size, nullptr, 0) &&
           flag && sme::width() == 64;
  }();
  return available;
}
void cpu_check() {
#ifdef XA_INT4
  if (!accelerated())
    throw std::runtime_error("Experimental INT4 requires 512-bit SME2");
#else
  (void)accelerated();
#endif
}

// Reuse .xai's four-byte groups. XOR recentres unsigned activations for
// signed SDOT. Compensate by shifting the zero point by the same amount.
template<int aStride, int wStride>
static inline void panel(const uint8_t *a, const int8_t *w, int k, int count,
                         float *dst, int stride, const int32_t *sums, const float *bias,
                         const int *zero, const float *scale, float factor, bool residual) {
  int32x4_t acc[4][4] = {};
  for (int t = 0; t < k / 4; ++t) {
    auto v = vreinterpretq_s8_u8(veorq_u8(vld1q_u8(a + t * aStride), vdupq_n_u8(128)));
#pragma clang loop unroll(full)
    for (int c = 0; c < 4; ++c) {
      auto b = vld1q_s8(w + t * wStride + 16 * c);
      acc[0][c] = vdotq_laneq_s32(acc[0][c], b, v, 0);
      acc[1][c] = vdotq_laneq_s32(acc[1][c], b, v, 1);
      acc[2][c] = vdotq_laneq_s32(acc[2][c], b, v, 2);
      acc[3][c] = vdotq_laneq_s32(acc[3][c], b, v, 3);
    }
  }
  for (int r = 0; r < count; ++r) {
    int index = aStride == 64 ? r : 0;
    for (int c = 0; c < 4; ++c) {
      auto p = dst + r * stride + 4 * c;
      auto centered = vmlsq_n_s32(acc[r][c], vld1q_s32(sums + c * 4), zero[index] - 128);
      auto f = vcvtq_f32_s32(centered) * (scale[index] * factor) + vld1q_f32(bias + c * 4);
      vst1q_f32(p, residual ? vld1q_f32(p) + f : f);
    }
  }
}

static void project(const Linear &b, const xa_util::Quant &a, int rows, float *dst,
                    int begin, int end, bool residual) {
  chunks((end - begin + 31) / 32, rows * b.k * (end - begin) > 1000000 ? 4 : 1,
         [&](int first, int last, int) {
    for (int j = begin + first * 32; j < std::min(end, begin + last * 32); j += 16) {
      auto w = b.weights + (j / 32) * 32 * b.k + (j % 32) * 4;
      for (int i = 0; i < rows; i += 4) {
        auto x = a.packed + (i / 32) * 32 * b.k + (i % 32) * 4;
        panel<128,128>(x, w, b.k, std::min(4, rows - i), dst + i * b.n + j, b.n,
                       b.sums + j, b.bias + j, &a.zero, &a.scale, *b.scale, residual);
      }
    }
  });
}

#ifdef XA_CAPTURE
#define XA_ENTRY(name) base_##name
#else
#define XA_ENTRY(name) name
#endif
void XA_ENTRY(matmul)(const Linear &b, const xa_util::Quant &a, int rows, float *dst, int begin, int end) {
  if (accelerated()) return sme::matmul(b,a,rows,dst,begin,end);
  project(b,a,rows,dst,begin,end,false);
}
void XA_ENTRY(update)(const Linear &b, const xa_util::Quant &a, int rows, float *dst) {
  if (accelerated()) return sme::update(b,a,rows,dst);
  project(b,a,rows,dst,0,b.n,true);
}
void joint(const Decoder &d, const Joined &x, int rows, float *dst) {
  if (accelerated()) return sme::joint(d,x,rows,dst);
  for (int j = 0; j < vocab_pad; j += 16)
    for (int i = 0; i < rows; i += 4)
      panel<64,256>(reinterpret_cast<const uint8_t *>(x.data) + i * 4,
                    d.join + (j / 64) * 64 * 512 + (j % 64) * 4, 512, std::min(4,rows-i),
                    dst + i * vocab_pad + j, vocab_pad, d.sums+j, d.offset+j,
                    x.zero+i, x.scale+i, d.scale, false);
}
void transpose(const float *x, int sx, float *y, int sy, int m, int n) {
  if (accelerated()) return sme::transpose(x,sx,y,sy,m,n);
  for (int j = 0; j < n; ++j) {
    for (int i = 0; i < m; ++i) y[j*sy+i] = x[i*sx+j];
    std::fill(y+j*sy+m, y+j*sy+round_rows(m), 0.f);
  }
}
void gemm(const float *x, int sx, const float *b, int sb, float *y, int sy,
          int m, int n, int k, const float *bias) {
  if (accelerated()) return sme::gemm(x,sx,b,sb,y,sy,m,n,k,bias);
  for (int i = 0; i < m; ++i) {
    int j = 0;
    for (; j + 4 <= n; j += 4) {
      auto v = vdupq_n_f32(0);
      for (int z = 0; z < k; ++z)
        v = vfmaq_n_f32(v, vld1q_f32(b + z*sb + j), x[i*sx+z]);
      vst1q_f32(y + i*sy+j, bias ? v + vld1q_f32(bias+j) : v);
    }
    for (; j < n; ++j) {
      float v = 0;
      for (int z = 0; z < k; ++z) v = __builtin_fmaf(x[i*sx+z],b[z*sb+j],v);
      y[i*sy+j] = bias ? v + bias[j] : v;
    }
  }
}
} // namespace xa
