#include "runtime.h"
#include <arm_neon.h>
#include <cmath>
namespace xa {
namespace {
struct Block {
  static constexpr int tile = 64;
  int m, d, h, step;
  bool tiled;
  Space temp;
  float *state, *scores, *a, *b, *pos, *qkp, *keys;
  QuantBuffer pack;
  const xa_util::Quant &relative;
  explicit Block(int rows, const Stage &s, const xa_util::Quant &positions)
      : m(rows), d(s.dim), h(s.heads), step(round_rows(rows)), tiled(step > 320),
        temp(step * (d * 4 + s.ff * 5 / 4 + h * (tiled ? tile + 100 : step)) + step * 8 * h),
        state(temp.data()), scores(state + step * d), a(scores + step * h * (tiled ? tile : step)),
        b(a + step * s.ff * 5 / 4), pos(b + step * 3 * d), qkp(tiled ? pos + step * 8 * h : a),
        keys(tiled ? qkp + step * h * 68 : b), pack(rows, s.ff * 5 / 4), relative(positions) {}
  void add(const Linear &out, const float *input) {
    xa::quantize(input, m, out.k, pack.q);
    update(out, pack.q, m, state);
  }
  void feed(const Pair &w, bool reuse = false) {
    // The Q/K projection and FF1 receive the same unmodified state.
    if (!reuse)
      xa::quantize(state, m, d, pack.q);
    matmul(w.in, pack.q, m, a, 0, w.in.n);
    swoosh(a, m * w.in.n, false);
    add(w.out, a);
  }
  void conv(const Conv &w, int kernel) {
    pack.project(w.in, state, m, a);
    gated(a, b, m, d);
    channel_conv(b, a, m, d, kernel, w);
    add(w.out, a);
  }
  // Used once on small inputs. For long ones keep Q/K and recompute
  // the score tiles for the two value projections instead of keeping O(m^2).
  void attention(int head, int first, int rows, float *out) const {
    int stride = h * 68;
    auto query = qkp + head * 32 + first * stride;
    auto p = qkp + h * 64 + head * 4 + first * stride;
    gemm(query, stride, keys + head * step * 32, step, out, step, rows, m, 32);
    const float *rel = pos + head * 8 * step;
    for (int i = 0; i < rows; i++) {
      int start = m - 1 - first - i;
      auto v = vld1q_f32(p + i * stride);
      auto dest = out + i * step;
      for (int j = 0; j < m; j += 4) {
        auto offset = rel + start + j;
        auto dot = vmulq_laneq_f32(vld1q_f32(offset), v, 0);
        dot = vfmaq_laneq_f32(dot, vld1q_f32(offset + 2 * step), v, 1);
        dot = vfmaq_laneq_f32(dot, vld1q_f32(offset + 4 * step), v, 2);
        dot = vfmaq_laneq_f32(dot, vld1q_f32(offset + 6 * step), v, 3);
        vst1q_f32(dest + j, vld1q_f32(dest + j) + dot);
      }
    }
    xa_util::softmax(out, rows, m, step);
  }
  void weights(const Layer &l) {
    pack.project(l.qkp, state, m, qkp);
    auto raw = b + h * 32 * step;
    matmul(l.pos, relative, m * 2 - 1, raw, 0, l.pos.n);
    chunks(h, m < 50 ? 1 : 4, [&](int first, int last, int) {
      for (int head = first; head < last; head++) {
        auto key = qkp + head * 32 + h * 32;
        transpose(key, h * 68, keys + head * 32 * step, step, m, 32);
        auto rel = pos + head * 8 * step;
        for (int j = 0; j < m * 2 - 1; j++)
          for (int r = 0; r < 4; r++)
            rel[r * 2 * step + j] = raw[(j * h + head) * 4 + r];
        if (!tiled)
          attention(head, 0, m, scores + head * step * step);
      }
    });
  }
  void nonlinear(const Layer &l) {
    int n = d * 3 / 4;
    pack.project(l.nlin, state, m, b);
    tangent(b, a, m, n);
    float *product = a + step * n;
    float *part = product + step * n;
    // Match the float reduction panels of the reference on long sequences.
    // The two-worker reference partitions the larger axis. When the
    // trailing slice is <=64 columns its reduction panel grows to 256.
    int split = (n + 31) / 32 * 16;
    int width = (m > 128 && m < n && n - split <= 64) ? split : n;
    int batch = tiled ? tile : step;
    chunks((m + batch - 1) / batch, tiled ? 4 : 1, [&](int first, int last, int slot) {
      for (int t = first * batch; t < last * batch; t += batch) {
        auto att = scores + slot * step * batch;
        int rows = std::min(batch, m - t);
        if (tiled)
          attention(0, t, rows, att);
        auto y = product + t * n;
        auto tmp = part + t * n;
        for (int i = 0; i < m; i += 128) {
          gemm(att + i, step, a + i * n, n, i ? tmp : y, n, rows, width, std::min(128, m - i));
          if (i)
            for (int j = 0; j < rows; j++)
              for (int k = 0; k < width; k++)
                y[j * n + k] += tmp[j * n + k];
        }
        if (width < n)
          gemm(att, step, a + width, n, y + width, n, rows, n - width, m);
      }
    });
    for (int i = 0; i < m; i++)
      for (int j = 0; j < n; j++)
        product[i * n + j] *= b[(3 * i + 2) * n + j];
    add(l.nout, product);
  }
  void attend(const Pair &w) {
    pack.project(w.in, state, m, a);
    chunks(h, m < 180 ? 1 : 4, [&](int first, int last, int) {
      int batch = tiled ? tile : step;
      for (int t = first; t < last; t++) {
        auto att = scores + t * step * batch;
        for (int i = 0; i < m; i += batch) {
          int rows = std::min(m - i, batch);
          if (tiled)
            attention(t, i, rows, att);
          gemm(att, step, a + t * 12, h * 12, b + i * h * 12 + t * 12, h * 12, rows, 12, m);
        }
      }
    });
    add(w.out, b);
  }
  void run(const Layer &l, const Stage &s, float *input, xa_util::Prefetch &pf) {
    memcpy(state, input, m * d * sizeof(float));
    pf.submit(l.qkp.start(), l.nlin.start(), l.qkp.start());
    weights(l);
    feed(l.ff1, true);
    pf.submit(l.nlin.start(), l.ff2.in.start(), l.nlin.start());
    nonlinear(l);
    attend(l.att1);
    conv(l.conv1, s.kernel);
    pf.submit(l.ff2.in.start(), l.ff3.in.start(), l.ff2.in.start());
    feed(l.ff2);
    combine(state, input, l.mid, m, d);
    attend(l.att2);
    conv(l.conv2, s.kernel);
    pf.submit(l.ff3.in.start(), l.bypass + d, l.ff3.in.start());
    feed(l.ff3);
    norm(state, l.norm, m, d);
    combine(state, input, l.bypass, m, d);
    memcpy(input, state, m * d * sizeof(float));
  }
};

void reduce(const float *src, int stride, float *dst, int frames, int d, int n, const float *coef) {
  for (int i = 0; i < frames; i += n, dst += d) {
    auto x = src + i * stride;
    for (int j = 0; j < d; j++)
      dst[j] = x[j] * coef[0];
    for (int r = 1; r < n; r++) {
      x = src + std::min(i + r, frames - 1) * stride;
      for (int j = 0; j < d; j++)
        dst[j] += x[j] * coef[r];
    }
  }
}

// Only the first d channels change in each stack, preserving the high
// channels for the final concatenation, including across stacks 4 and 5.
void encoder(Model &net, int fd, Space &features, int m, float *out) {
  Space short_rows(round_rows(m) * 256);
  Space long_rows(round_rows(m) * 768);
  float *x = short_rows.data(), *skip = long_rows.data();
  xa_util::Prefetch pf(net.map, fd);
  pf.submit(net.c1.weight, net.stem.end());
  embedding(net, features.data(), m, x);
  features.clear();
  // Pack each distinct relative position window once before releasing
  // the table. The two shallow stacks revisit earlier window lengths.
  std::array<xa_util::Quant, 4> relative{};
  int relative_rows = 0;
  for (int i = 0; i < 4; i++)
    relative_rows += round_rows(2 * ((m + stages[i].step - 1) / stages[i].step) - 1);
  Space positions(relative_rows * 48 / 4);
  auto storage = reinterpret_cast<uint8_t *>(positions.data());
  for (int i = 0; i < 4; i++) {
    int n = (m + stages[i].step - 1) / stages[i].step;
    relative[i].packed = storage;
    xa::quantize(net.positions + (pos_center + 1 - n) * 48, n * 2 - 1, 48, relative[i]);
    storage += round_rows(2 * n - 1) * 48;
  }
  int idx = 0;
  for (int stage = 0; stage < 6; stage++) {
    auto s = stages[stage];
    int n = (m + s.step - 1) / s.step;
    if (stage)
      reduce(skip, 768, x, m, s.dim, s.step, net.reduce[stage]);
    {
      Block block(n, s, relative[stage <= 3 ? stage : 6 - stage]);
      for (int j = 0; j < s.depth; j++) {
        auto &l = net.layers[idx++];
        block.run(l, s, x, pf);
      }
    }
    for (int i = 0; i < m; i++) {
      auto z = skip + i * 768;
      auto u = x + (i / s.step) * s.dim;
      if (!stage)
        memcpy(z, u, s.dim * sizeof(float));
      else
        for (int j = 0; j < s.dim; j++)
          z[j] += (u[j] - z[j]) * net.combine[stage][j];
    }
  }
  int count = (m + 1) / 2;
  // Reduce in place from pairs into the left half of the buffer.
  reduce(skip, 768, skip, m, 768, 2, net.reduce[6]);
  QuantBuffer q(count, 768);
  q.project(net.final, skip, count, out);
  pf.wait();
  net.map.release_before(net.dec.embedding);
}
} // namespace

void CacheHint::populate(void *context) {
  const auto &file = *static_cast<xa_util::File *>(context);
  // XASR0004 fits the signed length field. Split larger files if needed.
  constexpr size_t request = 256 * 1024 * 1024;
  for (size_t start = 0; start < file.bytes; start += request) {
    radvisory range{off_t(start), int(std::min(file.bytes - start, request))};
    (void)fcntl(file.fd, F_RDADVISE, &range);
  }
}
CacheHint::~CacheHint() {
  if (group) {
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    dispatch_release(group);
  }
}
void CacheHint::start(xa_util::File &file, const xa_util::Mapping &map) {
  if (group && dispatch_group_wait(group, DISPATCH_TIME_NOW))
    return;
  // Probe away from the header and token index touched by validation.
  // A missed hint simply falls back to the regular per-layer reads.
  for (size_t offset : {8u << 20, 80u << 20, 144u << 20}) {
    char status = 0;
    if (offset + map.page > map.bytes || mincore(map.data + offset, map.page, &status))
      return;
    if (!(status & MINCORE_INCORE)) {
      if (!group)
        group = dispatch_group_create();
      dispatch_group_async_f(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &file,
                             populate);
      return;
    }
  }
}
Engine::Engine(const char *path, bool compact) : file(path) {
  cpu_check();
  loaded = std::make_unique<Model>(file, compact);
  if (compact)
    hint.start(file, loaded->map);
}
// Keep the mapping created during validation through the first utterance.
// Dictionary setup needs only its token table. A new mapping is created
// after each compact decode because that decode retired encoder pages.
Model &Engine::prepare() {
  if (!loaded)
    loaded = std::make_unique<Model>(file, true);
  return *loaded;
}
std::string Engine::recognize(const float *pcm, size_t count, const Bias *words) {
  if (count > max_samples)
    throw std::length_error("X-ASR expects segments of at most 15 seconds");
  if (!count)
    return {};
  for (size_t i = 0; i < count; i++)
    if (!(std::abs(pcm[i]) <= 16.f))
      throw std::invalid_argument("Invalid waveform");
  std::vector<float> padded;
  if (count < 4000) {
    padded.resize(4000);
    memcpy(padded.data(), pcm, count * sizeof(float));
    pcm = padded.data();
    count = 4000;
  }
  Model &model = prepare();
  std::unique_ptr<Model> current;
  if (model.map.compact) {
    current = std::move(loaded);
    hint.start(file, model.map);
  }
  int frames = (count + 80) / 160, m = (frames - 7) / 2, rows = (m + 1) / 2;
  Space outputs(round_rows(rows) * 512);
  {
    Space feats(frames * 80);
    chunks(frames, frames < 250 ? 1 : 4, [&](int first, int last, int slot) {
      frontend[slot].extract(pcm, int(count), feats.data(), first, last);
    });
    encoder(model, file.fd, feats, m, outputs.data());
  }
  return decode(model.dec, outputs.data(), rows, words);
}
} // namespace xa
