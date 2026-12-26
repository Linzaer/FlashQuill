#pragma once
#include "network.h"
#include <unordered_map>
#include <vector>

namespace xa {
// Matching affects candidate scores during transducer search. An unfinished
// prefix earns temporary credit only, which must be removed on a miss or EOS.
class Bias {
  struct Node {
    std::unordered_map<int, int> next;
    int depth = 0, fail = 0, match = 0, pending = 0;
    bool technical = false, personal = false;
  };
  std::vector<Node> trie{1};
  static float hint(const Node &n, bool mixed) {
    if (n.personal && n.depth >= 2) return 2.5f;
    return mixed && n.technical && n.depth >= 3 ? 2.f : 0.f;
  }
  int follow(int state, int token) const;

public:
  const int width;
  Bias(const Decoder &vocab, std::string_view phrases, bool wide);
  // Sparse search hint only. It must not increase the final path score.
  void propose(int state, bool mixed, float *logits) const;
  float step(int &state, int token, bool mixed) const;
  float finish(int state) const { return -2.f * trie[state].pending; }
};
} // namespace xa
