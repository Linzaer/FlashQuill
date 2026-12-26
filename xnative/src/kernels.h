#pragma once
#include "network.h"
#include "ops.h"
namespace xa {
void cpu_check();
struct Joined {
  alignas(64) uint32_t data[128][16]{};
  float scale[16];
  int zero[16];
};
void joint(const Decoder &d, const Joined &x, int rows, float *dst);
void quantize(const float *x, int rows, int k, xa_util::Quant &q);
void update(const Linear &b, const xa_util::Quant &a, int rows, float *state);
void matmul(const Linear &b, const xa_util::Quant &a, int rows, float *dst, int begin, int end);
void gemm(const float *x, int sx, const float *b, int sb, float *y, int sy, int m, int n, int k,
          const float *bias = nullptr);
void transpose(const float *x, int sx, float *y, int sy, int m, int n);
void stem_activation(float *x, int n, bool right);
void swoosh(float *x, int n, bool right);
void gated(const float *x, float *y, int m, int d);
void tangent(const float *x, float *y, int m, int d);
void combine(float *y, const float *x, const float *a, int m, int d);
void norm(float *v, const Norm &b, int m, int d);
void channel_conv(const float *x, float *y, int m, int d, int kernel, const Conv &c);
} // namespace xa
