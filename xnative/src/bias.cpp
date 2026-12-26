#include "bias.h"
#include "xasr.h"
#include <algorithm>
#include <queue>

namespace xa {
int Bias::follow(int state, int token) const {
  for (;;) {
    const auto &x = trie[state];
    auto it = x.next.find(token);
    if (it != x.next.end())
      return it->second;
    if (!state)
      return 0;
    state = x.fail;
  }
}

Bias::Bias(const Decoder &d, std::string_view phrases, bool wide) : width(wide ? 8 : 4) {
  std::unordered_map<std::string_view, int> ids;
  ids.reserve(vocab);
  for (int i = 2; i < vocab; i++)
    ids.emplace(d.token(i), i);
  int count = 0;
  if (phrases.empty() || phrases.size() > (128u << 10))
    throw std::invalid_argument("Invalid phrase list");
  while (!phrases.empty()) {
    auto end = phrases.find('/');
    auto phrase = phrases.substr(0, end);
    if (phrase.empty() || ++count > XA_MAX_PHRASES)
      throw std::invalid_argument("Invalid hotword count");
    // Only the compiler emits this marker, never part of a token.
    bool personal = phrase.front() == '!';
    if (personal) phrase.remove_prefix(1);
    if (phrase.empty()) throw std::invalid_argument("Missing personal phrase");
    // Limit extra proposals to multiword names and abbreviations. A plain
    // word such as Code should not acquire a trailing x from Codex.
    bool compound = phrase.find("▁", 3) != phrase.npos;
    int capitals = std::count_if(phrase.begin(), phrase.end(), [](char c) {
      return c >= 'A' && c <= 'Z';
    });
    int state = 0, pieces = 0;
    while (!phrase.empty()) {
      auto split = phrase.find(' ');
      std::string symbol(phrase.substr(0, split));
      if (symbol.compare(0, 3, "▁") == 0)
        symbol.replace(0, 3, " ");
      auto it = ids.find(symbol);
      if (it == ids.end() || it->second == 4015 || trie[state].depth >= 128)
        throw std::invalid_argument("Unrecognized X-ASR hotword token");
      int token = it->second;
      auto [edge, fresh] = trie[state].next.emplace(token, int(trie.size()));
      int target = edge->second;
      if (fresh) {
        auto depth = trie[state].depth + 1;
        trie.emplace_back();
        trie.back().depth = depth;
      }
      if (personal) trie[target].personal = true;
      // A standalone word separator is not evidence for a particular
      // spelling. For example, "▁ L" still permits Llama, LLM and LoRA.
      if (symbol != " " && ++pieces >= 3 && (compound || capitals >= 2) &&
          uint8_t(symbol.back()) < 128)
        trie[target].technical = true;
      state = target;
      if (split == phrase.npos)
        break;
      phrase.remove_prefix(split + 1);
    }
    trie[state].match = trie[state].depth;
    if (end == phrases.npos)
      break;
    phrases.remove_prefix(end + 1);
  }
  std::queue<int> q;
  q.push(0);
  while (!q.empty()) {
    int state = q.front();
    q.pop();
    const auto &parent = trie[state];
    for (auto [token, id] : parent.next) {
      auto &n = trie[id];
      if (state) n.fail = follow(parent.fail, token);
      if (!n.match) n.match = trie[n.fail].match;
      // A completed prefix is permanent. Keep its outgoing edges for a
      // longer phrase, but never refund or charge the same prefix twice.
      if (n.match) n.fail = 0;
      else n.pending = parent.pending + 1;
      q.push(id);
    }
  }
}

void Bias::propose(int state, bool mixed, float *logits) const {
  if (!state) return;
  for (auto [token, id] : trie[state].next)
    logits[token] += hint(trie[id], mixed);
}

float Bias::step(int &state, int token, bool mixed) const {
  const auto &parent = trie[state];
  int old = parent.pending;
  state = follow(state, token);
  const auto &node = trie[state];
  // Only a direct edge received a proposal bonus. Remove it before
  // accumulating true path scores or combining equivalent alignments.
  float discount = node.depth == parent.depth + 1 ? hint(node, mixed) : 0.f;
  int credit = node.pending;
  if (node.match) {
    credit = std::min(old + 1, node.match);
    if (node.next.empty()) state = 0;
  }
  return 2.f * (credit - old) - discount;
}
} // namespace xa
