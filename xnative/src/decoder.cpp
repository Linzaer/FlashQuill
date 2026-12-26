#include "runtime.h"
#include "bias.h"
#include <arm_neon.h>
#include <cmath>
#include "activation.h"
#include <algorithm>
namespace xa {
namespace {
// Two-token prediction network. Reuse the projection until a non-blank
// label changes the context. The initial left context -1 has zero embedding.
void predict(const Decoder &d, int left, int right, float *out) {
  float values[512];
  for (int j = 0; j < 512; j++) {
    int base = j & ~3;
    float v = 0.f;
    for (int i = 0; i < 4; i++) {
      auto b = d.conv + j * 8 + i * 2;
      if (left >= 0)
        v = std::fma(d.embedding[left * 512 + base + i], b[0], v);
      v = std::fma(d.embedding[right * 512 + base + i], b[1], v);
    }
    values[j] = std::max(v, 0.f);
  }
  for (int i = 0; i < 512; i++) {
    float32x4_t sum[4] = {};
    auto w = d.projection + i * 512;
    for (int j = 0; j < 512; j += 16)
      for (int r = 0; r < 4; r++)
        sum[r] = vfmaq_f32(sum[r], vld1q_f32(values + j + 4 * r), vld1q_f32(w + j + 4 * r));
    out[i] = vaddvq_f32((sum[0] + sum[1]) + (sum[2] + sum[3])) + d.bias[i];
  }
}

struct InputRow {
  float f[512];
  void set(const float *x, const float *z) {
    for (int i = 0; i < 512; i += 4)
      vst1q_f32(f + i, tanh4(vld1q_f32(x + i) + vld1q_f32(z + i)));
  }
};
// Greedy decoding uses an independent range per frame. Modified beam
// search uses the common range of all hypotheses in the current frame.
void logits(const Decoder &d, const InputRow *in, int count, bool beam, float *dst) {
  Joined batch;
  float lower[16], upper[16];
  for (int r = 0; r < count; r++) {
    V lo[2] = {}, hi[2] = {};
    for (int i = 0; i < 512; i += 8)
      for (int j = 0; j < 2; j++) {
        auto v = vld1q_f32(in[r].f + i + 4 * j);
        lo[j] = vminq_f32(lo[j], v);
        hi[j] = vmaxq_f32(hi[j], v);
      }
    lower[r] = vminvq_f32(vminq_f32(lo[0], lo[1]));
    upper[r] = vmaxvq_f32(vmaxq_f32(hi[0], hi[1]));
    if (beam) {
      lower[0] = std::min(lower[0], lower[r]);
      upper[0] = std::max(upper[0], upper[r]);
    }
  }
  for (int r = 0; r < count; r++) {
    int t = beam ? 0 : r;
    float lo = lower[t], hi = upper[t];
    float scale = batch.scale[r] = lo == hi ? 1.f : (hi - lo) / 255.f;
    int zero = batch.zero[r] = std::clamp<int>(std::nearbyint(-lo / scale), 0, 255);
    for (int i = 0; i < 512; i += 16) {
      auto v = quant16(in[r].f + i, vdupq_n_f32(scale), vdupq_n_s16(zero));
      for (int j = 0; j < 4; j++)
        batch.data[i / 4 + j][r] = v[j];
    }
  }
  joint(d, batch, count, dst);
}

int best(const float *p) {
  V top[2] = {vdupq_n_f32(p[0]), vdupq_n_f32(p[0])};
  for (int i = 0; i < vocab; i += 8)
    for (int j = 0; j < 2; j++)
      top[j] = vmaxq_f32(top[j], vld1q_f32(p + i + j * 4));
  float v = vmaxvq_f32(vmaxq_f32(top[0], top[1]));
  for (int i = 0; i < vocab; i++)
    if (p[i] == v)
      return i;
  return 0;
}

// The checked vocabulary has only ASCII, Han characters, and CJK punctuation.
std::string render(const Decoder &d, const std::vector<int> &tokens) {
  std::string text;
  bool last_han = false;
  for (int id : tokens) {
    auto word = d.token(id);
    bool space = !word.empty() && word[0] == ' ';
    if (space)
      word.remove_prefix(1);
    bool han = !word.empty() && uint8_t(word[0]) >= 0xe3 && uint8_t(word[0]) <= 0xe9;
    if (space && !text.empty() && !(last_han && han) && (id < 2 || id > 14))
      text += ' ';
    text += word;
    last_han = han;
  }
  return text;
}
struct Path {
  std::vector<int> tokens;
  double probability = 0;
  int state = 0;
  bool has_han = false;
};
struct Prediction {
  int left = -2, right = -2;
  float value[512];
};
struct Candidate {
  float score;
  int path, id;
};

// Normalize the acoustic logits first, then promote plausible continuations
// before pruning. The number of paths and joiner work remain bounded.
std::string beam_search(const Decoder &d, const float *x, int m, const Bias &words) {
  int width = words.width;
  std::vector<Path> paths(1), next;
  Space work(width * vocab_pad);
  InputRow in[8];
  Prediction cache[16];
  unsigned entry = 0;
  for (int i = 0; i < m; i++) {
    int count = int(paths.size());
    for (int r = 0; r < count; r++) {
      const auto &history = paths[r].tokens;
      int n = int(history.size());
      int left = n >= 2 ? history[n - 2] : n ? 0 : -1;
      int right = n ? history.back() : 0;
      auto p = std::find_if(std::begin(cache), std::end(cache),
                            [&](const auto &v) { return left == v.left && right == v.right; });
      if (p == std::end(cache)) {
        p = &cache[entry++ % 16];
        p->left = left;
        p->right = right;
        predict(d, left, right, p->value);
      }
      in[r].set(x + i * 512, p->value);
    }
    logits(d, in, count, true, work.data());
    Candidate top[8];
    for (int k = 0; k < width; k++)
      top[k] = {-INFINITY, 0, 0};
    for (int r = 0; r < count; r++) {
      auto p = work.data() + r * vocab_pad;
      float offset = xa_util::log_sum_exp(p, vocab, p[best(p)]);
      words.propose(paths[r].state, paths[r].has_han, p);
      float previous = float(paths[r].probability);
      for (int k = 0; k < vocab; k++) {
        float score = (p[k] - offset) + previous;
        int j = width - 1;
        if (score <= top[j].score)
          continue;
        while (j && score > top[j - 1].score) {
          top[j] = top[j - 1];
          --j;
        }
        top[j] = {score, r, k};
      }
    }
    next.clear();
    for (int j = 0; j < width; j++) {
      auto [score, r, id] = top[j];
      Path v = paths[r];
      if (id && id != 4015) {
        v.tokens.push_back(id);
        score += words.step(v.state, id, v.has_han);
        if (!v.has_han) {
          auto word = d.token(id);
          if (!word.empty() && word.front() == ' ') word.remove_prefix(1);
          v.has_han = !word.empty() && uint8_t(word.front()) >= 0xe4 && uint8_t(word.front()) <= 0xe9;
        }
      }
      v.probability = score;
      auto duplicate = std::find_if(next.begin(), next.end(),
                                    [&](const Path &p) { return p.tokens == v.tokens; });
      if (duplicate == next.end())
        next.push_back(std::move(v));
      else {
        double a = duplicate->probability, b = score;
        duplicate->probability = std::max(a, b) + std::log1p(std::exp(-std::abs(a - b)));
      }
    }
    paths.swap(next);
  }
  auto rank = [&](const Path &p) {
    return (p.probability + words.finish(p.state)) / (p.tokens.size() + 2);
  };
  auto winner = std::max_element(paths.begin(), paths.end(),
                                 [&](const Path &a, const Path &b) { return rank(a) < rank(b); });
  return render(d, winner->tokens);
}
} // namespace
std::string decode(const Decoder &d, const float *x, int m, const Bias *words) {
  if (words)
    return beam_search(d, x, m, *words);
  int left = -1, right = 0;
  std::vector<int> ids;
  // Speculation is exact. The first nonblank invalidates the remaining
  // frames in this batch, which are re-evaluated with the updated history.
  constexpr int lookahead = 8;
  Space work(lookahead * vocab_pad);
  float prediction[512];
  predict(d, left, right, prediction);
  InputRow v[lookahead];
  for (int i = 0; i < m;) {
    int n = std::min(m - i, lookahead);
    for (int j = 0; j < n; j++)
      v[j].set(x + (i + j) * 512, prediction);
    logits(d, v, n, false, work.data());
    for (int j = 0; j < n; j++) {
      int id = best(work.data() + j * vocab_pad);
      i++;
      if (id && id != 4015) {
        ids.push_back(id);
        left = right;
        right = id;
        if (i < m)
          predict(d, left, right, prediction);
        break;
      }
    }
  }
  return render(d, ids);
}
} // namespace xa
