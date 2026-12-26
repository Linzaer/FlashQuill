#pragma once
#include "model.h"
#include "parallel.h"
#include "team.h"
#include <array>
#include <memory>

namespace xa {
using xa_util::chunks;
#ifdef XA_INT4
// Keep the 344 group sizes together. Scattered tags among the weights
// would fault hundreds of pages during model validation.
struct Reader : xa_util::Reader {
  const uint8_t *groups = nullptr;
};
#else
using xa_util::Reader;
#endif
using xa_util::round_rows;
constexpr int vocab = 5000;
constexpr int vocab_pad = (vocab + 63) / 64 * 64;
constexpr int n_layers = 19;
constexpr int max_samples = 15 * 16000;
constexpr int pos_center = 750;
struct Stage {
  int dim, depth, step, heads, ff, kernel;
};
constexpr Stage stages[] = {{192, 2, 1, 4, 512, 31},  {256, 2, 2, 4, 768, 31},
                            {512, 4, 4, 4, 1536, 15}, {768, 5, 8, 8, 2048, 15},
                            {512, 4, 4, 4, 1536, 15}, {256, 2, 2, 4, 768, 31}};

struct Linear {
  int k, n;
#ifdef XA_INT4
  int group;
  size_t packed_bytes;
#endif
  const float *scale;
  const int32_t *sums;
  const float *bias;
  const int8_t *weights;
  void read(Reader &r, int inputs, int outputs) {
    k = inputs;
    n = outputs;
    int width = round_rows(n);
#ifdef XA_INT4
    group = *r.groups++;
    if (group && ((group != 8 && group != 16 && group != 32 && group != 64) ||
                  k % group || k > 2560))
      throw std::runtime_error("Invalid INT4 group");
#endif
    scale = r.take<float>(1);
    sums = r.take<int32_t>(width);
    bias = r.take<float>(width);
    r.take<uint8_t>(-reinterpret_cast<uintptr_t>(r.p) & 127);
#ifdef XA_INT4
    packed_bytes = size_t(width) * k;
    if (group)
      packed_bytes = ((packed_bytes / 2 + packed_bytes / group + 127) / 128) * 128;
    weights = r.take<int8_t>(packed_bytes);
#else
    weights = r.take<int8_t>(size_t(width) * k);
#endif
  }
  const void *start() const { return scale; }
#ifdef XA_INT4
  const void *end() const { return weights + packed_bytes; }
#else
  const void *end() const { return weights + size_t(round_rows(n)) * k; }
#endif
};
struct Norm {
  const float *log_scale;
  const float *bias;
  void read(Reader &r, int d) {
    log_scale = r.take<float>(1);
    bias = r.take<float>(d);
  }
};
struct FloatConv {
  const float *weight, *bias;
  void read(Reader &r, int k, int d) {
    weight = r.take<float>(k * d);
    bias = r.take<float>(d);
  }
};
struct Pair {
  Linear in, out;
  void read(Reader &r, int d, int hidden) {
    in.read(r, d, hidden);
    out.read(r, hidden, d);
  }
};
struct Conv {
  Linear in, out;
  FloatConv causal, chunk;
  const float *left, *right;
  void read(Reader &r, int d, int kernel) {
    in.read(r, d, d * 2);
    causal.read(r, kernel / 2 + 1, d);
    chunk.read(r, kernel, d);
    left = r.take<float>(kernel * d);
    right = r.take<float>(kernel * d);
    out.read(r, d, d);
  }
};
struct Layer {
  Linear qkp, pos, nlin, nout;
  Pair ff1, att1, ff2, att2, ff3;
  Conv conv1, conv2;
  Norm norm;
  const float *mid, *bypass;
  void read(Reader &r, const Stage &s) {
    int d = s.dim, h = s.heads;
    qkp.read(r, d, h * 68);
    pos.read(r, 48, h * 4);
    ff1.read(r, d, s.ff * 3 / 4);
    nlin.read(r, d, d * 9 / 4);
    nout.read(r, d * 3 / 4, d);
    att1.read(r, d, h * 12);
    conv1.read(r, d, s.kernel);
    ff2.read(r, d, s.ff);
    mid = r.take<float>(d);
    att2.read(r, d, h * 12);
    conv2.read(r, d, s.kernel);
    ff3.read(r, d, s.ff * 5 / 4);
    norm.read(r, d);
    bypass = r.take<float>(d);
  }
};
struct Decoder {
  const float *embedding, *conv, *projection, *bias;
  float scale;
  const float *offset;
  const int32_t *sums;
  const int8_t *join;
  const uint32_t *index;
  const char *tokens;
  void read(Reader &r) {
    embedding = r.take<float>(vocab * 512);
    conv = r.take<float>(512 * 4 * 2);
    projection = r.take<float>(512 * 512);
    bias = r.take<float>(512);
    scale = *r.take<float>(1);
    offset = r.take<float>(vocab_pad);
    sums = r.take<int32_t>(vocab_pad);
    r.take<uint8_t>(-reinterpret_cast<uintptr_t>(r.p) & 127);
    join = r.take<int8_t>(512 * vocab_pad);
    index = r.take<uint32_t>(vocab + 1);
    tokens = reinterpret_cast<const char *>(r.p);
    size_t len = r.end - r.p;
    if (index[0] != 0 || index[vocab] != len)
      throw std::runtime_error("Invalid X-ASR token table");
    for (int i = 0; i < vocab; i++)
      if (index[i] >= index[i + 1])
        throw std::runtime_error("Bad X-ASR token");
  }
  std::string_view token(int i) const { return {tokens + index[i], index[i + 1] - index[i]}; }
};
struct Model {
  xa_util::Mapping map;
  FloatConv c1, c2, c3, dw, up, down;
  Linear stem, final;
  Norm norm;
  const float *positions;
  const float *reduce[7]{}, *combine[6]{};
  Layer layers[n_layers];
  Decoder dec;
  Model(const xa_util::File &file, bool compact) : map(file, compact) {
#ifdef XA_INT4
    Reader r{{map.data, map.data + map.bytes}};
#else
    Reader r{map.data, map.data + map.bytes};
#endif
    const auto *magic = r.take<uint8_t>(8);
#ifdef XA_INT4
    constexpr auto format = "XASRQ402";
#else
    constexpr auto format = "XASR0004";
#endif
    if (memcmp(magic, format, 8) || *r.take<uint64_t>(1) != map.bytes)
      throw std::runtime_error("Incompatible X-ASR weights");
    r.take<uint8_t>(48);
#ifdef XA_INT4
    r.groups = r.take<uint8_t>(384);
#endif
    c1.read(r, 9, 8);
    c2.read(r, 72, 32);
    c3.read(r, 288, 128);
    dw.read(r, 49, 128);
    up.read(r, 128, 384);
    down.read(r, 384, 128);
    stem.read(r, 2432, 192);
    norm.read(r, 192);
    positions = r.take<float>((2 * pos_center + 1) * 48);
    int layer = 0;
    for (int i = 0; i < 6; i++) {
      auto s = stages[i];
      if (i)
        reduce[i] = r.take<float>(s.step);
      for (int j = 0; j < s.depth; j++)
        layers[layer++].read(r, s);
      if (i)
        combine[i] = r.take<float>(s.dim);
    }
    reduce[6] = r.take<float>(2);
    final.read(r, 768, 512);
    dec.read(r);
  }
};
} // namespace xa
