#pragma once
#include "kernels.h"
#include "features.h"
#include <cstdlib>
#include <string>
#include <vector>
namespace xa {
// Anonymous pages shared by successive uses in one utterance. Returning
// pages by unmapping avoids retaining a large heap for the next sentence.
class Space {
  size_t bytes;
  void *p;

public:
  explicit Space(size_t floats) : bytes(floats * sizeof(float)) {
#if __has_feature(address_sanitizer)
    // Use red zones around each workspace in instrumented builds.
    p = std::calloc(1, bytes);
    if (!p)
      throw std::bad_alloc();
#else
    p = mmap(nullptr, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p == MAP_FAILED)
      throw std::bad_alloc();
#endif
  }
  ~Space() { clear(); }
  void clear() {
    if (!p)
      return;
#if __has_feature(address_sanitizer)
    std::free(p);
#else
    munmap(p, bytes);
#endif
    p = nullptr;
  }
  Space(const Space &) = delete;
  Space &operator=(const Space &) = delete;
  float *data() { return static_cast<float *>(p); }
};
struct QuantBuffer {
  Space arena;
  xa_util::Quant q{};
  QuantBuffer(int m, int k) : arena(round_rows(m) * k / 4) {
    q.packed = reinterpret_cast<uint8_t *>(arena.data());
  }
  void project(const Linear &b, const float *x, int m, float *y) {
    xa::quantize(x, m, b.k, q);
    matmul(b, q, m, y, 0, b.n);
  }
};

class Bias;
std::string decode(const Decoder &d, const float *x, int m, const Bias *words);
void embedding(const Model &model, const float *features, int m, float *out);
// This advisory read populates the file cache without retaining mapped
// weights. The main worker still faults in and releases individual layers.
class CacheHint {
  dispatch_group_t group = nullptr;
  static void populate(void *context);

public:
  CacheHint() = default;
  CacheHint(const CacheHint &) = delete;
  CacheHint &operator=(const CacheHint &) = delete;
  ~CacheHint();
  void start(xa_util::File &file, const xa_util::Mapping &mapping);
};
class Engine {
  xa_util::File file;
  CacheHint hint; // destroyed before file
  std::unique_ptr<Model> loaded;
  Features frontend[4];
  Model &prepare();

public:
  explicit Engine(const char *path, bool compact = true);
  const Decoder &vocabulary() { return prepare().dec; }
  std::string recognize(const float *pcm, size_t samples, const Bias *words = nullptr);
};
} // namespace xa
