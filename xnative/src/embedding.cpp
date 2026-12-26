#include "runtime.h"
#include <arm_neon.h>
#include <cstring>
namespace xa {
namespace {
constexpr int block = 8;
constexpr int feat = 19 * 128;
struct Tile {
  // The first two convolutions complete before depthwise filtering.
  float shared[std::max((block * 2 + 5) * 80 * 8 + (block + 2) * 39 * 32, block *feat)];
  float ring[(block + 6) * feat];

  float buffer[block * 19 * 384];
};

void panel_sum(const float *x, const FloatConv &w, float *out, int count, int k) {
  alignas(64) float work[block * feat];
  for (int i = 0; i < k; i += 128) {
    int n = std::min(k - i, 128);
    gemm(x + i, k, w.weight + i * 128, 128, i ? work : out, 128, count, 128, n);
    if (i)
      for (int j = 0; j < count * 128; j++)
        out[j] += work[j];
  }
  for (int i = 0; i < count; i++)
    for (int j = 0; j < 128; j++)
      out[i * 128 + j] += w.bias[j];
}

void features3(const Model &w, const float *input, int n, Tile &a, float *result) {
  float *second = a.shared + (block * 2 + 5) * 80 * 8;
  // Three strides (1x1, 2x2, 1x2). Only the first layer pads the frequency axis.
  {
    for (int t = 0; t < 2 * n + 5; t++) {
      auto x = input + t * 80;
      for (int f = 0; f < 80; f++) {
        float32x4_t lo = {}, hi = {};
        for (int j = 0; j < 3; j++) {
          for (int i = 0; i < 3; i++) {
            int z = f + i - 1;
            float s = z < 0 || z == 80 ? 0.f : x[j * 80 + z];
            auto p = w.c1.weight + (j * 3 + i) * 8;
            lo = vfmaq_n_f32(lo, vld1q_f32(p), s);
            hi = vfmaq_n_f32(hi, vld1q_f32(p + 4), s);
          }
        }
        auto y = a.shared + (t * 80 + f) * 8;
        vst1q_f32(y, lo + vld1q_f32(w.c1.bias));
        vst1q_f32(y + 4, hi + vld1q_f32(w.c1.bias + 4));
      }
    }
    stem_activation(a.shared, (2 * n + 5) * 80 * 8, true);
  }
  {
    for (int i = 0; i < n + 2; i++)
      for (int j = 0; j < 39; j++)
        for (int c = 0; c < 8; c++)
          for (int u = 0; u < 9; u++)
            a.buffer[(i * 39 + j) * 72 + c * 9 + u] =
                a.shared[((2 * i + u / 3) * 80 + 2 * j + u % 3) * 8 + c];
    gemm(a.buffer, 72, w.c2.weight, 32, second, 32, (n + 2) * 39, 32, 72, w.c2.bias);
    stem_activation(second, (n + 2) * 39 * 32, true);
  }
  {
    for (int i = 0; i < n; i++)
      for (int j = 0; j < 19; j++)
        for (int c = 0; c < 32; c++)
          for (int u = 0; u < 9; u++)
            a.buffer[(i * 19 + j) * 288 + c * 9 + u] =
                second[((i + u / 3) * 39 + 2 * j + u % 3) * 32 + c];
    panel_sum(a.buffer, w.c3, result, n * 19, 288);
    stem_activation(result, n * feat, true);
  }
}

void pointwise(const Model &w, int n, Tile &a, float *target) {
  {
    for (int i = 0; i < n; i++)
      for (int j = 0; j < 19; j++) {
        float *y = a.shared + (i * 19 + j) * 128;
        for (int c = 0; c < 128; c += 32) {
          float32x4_t v[8] = {};
          for (int r = 0; r < 7; r++) {
            int lo = std::max(-3, -j), hi = std::min(3, 18 - j);
            for (int u = lo; u <= hi; u++) {
              auto x = a.ring + ((i + r) * 19 + j + u) * 128 + c;
              auto b = w.dw.weight + (r * 7 + u + 3) * 128 + c;
              for (int s = 0; s < 8; s++)
                v[s] = vfmaq_f32(v[s], vld1q_f32(x + s * 4), vld1q_f32(b + s * 4));
            }
          }
          for (int s = 0; s < 8; s++)
            vst1q_f32(y + c + 4 * s, v[s] + vld1q_f32(w.dw.bias + c + 4 * s));
        }
      }
  }
  {
    gemm(a.shared, 128, w.up.weight, 384, a.buffer, 384, n * 19, 384, 128, w.up.bias);
    stem_activation(a.buffer, n * 19 * 384, false);
    panel_sum(a.buffer, w.down, a.shared, n * 19, 384);
  }
  for (int t = 0; t < n; t++) {
    auto x = a.ring + (t + 3) * feat;
    auto y = a.shared + t * feat;
    for (int j = 0; j < feat; j++)
      y[j] += x[j];
    // Original NCHW flattening order.
    for (int c = 0; c < 128; c++)
      for (int j = 0; j < 19; j++)
        target[t * feat + c * 19 + j] = y[j * 128 + c];
  }
}
} // namespace
// Slide a ConvNeXt window over a bounded number of frames. The 384-channel
// residual is never materialized for the whole recording.
void embedding(const Model &model, const float *features, int m, float *out) {
  // Pack into reclaimed input pages in increasing row order. The first
  // 32-row U8 tile fits before the first float. Each later tile ends
  // strictly before its first source row, even on a short final panel.
  Space page((m + 8) * feat);
  float *p = page.data() + 8 * feat;
  {
    int workers = m < 55 ? 1 : 4;
    Space scratch((sizeof(Tile) * workers + 3) / 4);
    chunks(m, workers, [&](int first, int last, int slot) {
      Tile &tile = *::new (scratch.data() + sizeof(Tile) / 4 * slot) Tile;
      int next = std::max(0, first - 3);
      for (int i = first; i < last;) {
        int n = std::min(last - i, i == first ? block - 6 : block);
        int end = std::min(i + n + 3, m);
        if (end > next)
          features3(model, features + 2 * next * 80, end - next, tile,
                    tile.ring + (next + 3 - i) * feat);
        if (end < i + n + 3)
          memset(tile.ring + (end + 3 - i) * feat, 0, (i + n + 3 - end) * feat * sizeof(float));
        pointwise(model, n, tile, p + i * feat);
        memmove(tile.ring, tile.ring + n * feat, 6 * feat * sizeof(float));
        i += n;
        next = end;
      }
    });
  }
  xa_util::Quant q{};
  q.packed = reinterpret_cast<uint8_t *>(page.data());
  xa::quantize(p, m, feat, q);
  matmul(model.stem, q, m, out, 0, model.stem.n);
  norm(out, model.norm, m, 192);
}
} // namespace xa
